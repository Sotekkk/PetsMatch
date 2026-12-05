-- Créneaux des pros « sans fin » : une semaine type (jours, heures, type de
-- prestation, domicile, capacité, praticien, salle) dont les créneaux sont
-- générés sur 12 mois glissants, puis prolongés chaque nuit (Cloud Function
-- etendreCreneauxRecurrents → pm_creneaux_recurrences_etendre_tout).
-- Le renouvellement n'ajoute que des dates AU-DELÀ de ce qui a déjà été
-- généré : un créneau supprimé (congés, jour férié) n'est jamais recréé ; un
-- créneau existant n'est jamais écrasé (ON CONFLICT DO NOTHING).
-- semaine : [{ jour: 1..7 (lundi = 1), heure_debut: 'HH:MM', heure_fin: 'HH:MM',
--             type_prestation, domicile_ok, type_garde, capacite, prestation_id }]
BEGIN;

CREATE TABLE IF NOT EXISTS public.creneaux_recurrence (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  pro_uid              text NOT NULL,
  pro_profile_id       text,
  praticien_profile_id uuid REFERENCES public.user_profiles(id) ON DELETE CASCADE,
  salle_id             uuid REFERENCES public.salles_clinique(id) ON DELETE SET NULL,
  semaine              jsonb NOT NULL,
  depuis               date NOT NULL,
  genere_jusqu         date,
  actif                boolean NOT NULL DEFAULT true,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now()
);
-- Une seule semaine type active par agenda (profil + praticien).
CREATE UNIQUE INDEX IF NOT EXISTS uq_creneaux_recurrence_active
  ON public.creneaux_recurrence (pro_uid, pro_profile_id, praticien_profile_id) NULLS NOT DISTINCT WHERE actif;

ALTER TABLE public.creneaux_pro ADD COLUMN IF NOT EXISTS recurrence_id uuid
  REFERENCES public.creneaux_recurrence(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_creneaux_pro_recurrence ON public.creneaux_pro (recurrence_id, date) WHERE recurrence_id IS NOT NULL;

ALTER TABLE public.creneaux_recurrence ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS creneaux_recurrence_proprio ON public.creneaux_recurrence;
CREATE POLICY creneaux_recurrence_proprio ON public.creneaux_recurrence
  FOR SELECT TO anon, authenticated USING (pro_uid = auth.jwt() ->> 'sub');
GRANT SELECT ON public.creneaux_recurrence TO anon, authenticated;

-- Génération interne (sans contrôle) : jamais appelée directement.
CREATE OR REPLACE FUNCTION public.pm_creneaux_recurrence_generer(p_id uuid, p_jusqu date)
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE r creneaux_recurrence%ROWTYPE; v_debut date; v_n int;
BEGIN
  SELECT * INTO r FROM creneaux_recurrence WHERE id = p_id AND actif;
  IF NOT FOUND THEN RETURN 0; END IF;
  v_debut := greatest(coalesce(r.genere_jusqu + 1, r.depuis), r.depuis, current_date);
  IF v_debut > p_jusqu THEN RETURN 0; END IF;
  INSERT INTO creneaux_pro (pro_uid, pro_profile_id, praticien_profile_id, salle_id, date, heure_debut, heure_fin,
                            statut, type_prestation, domicile_ok, type_garde, capacite, prestation_id, recurrence_id)
  SELECT r.pro_uid, r.pro_profile_id, r.praticien_profile_id, r.salle_id, d::date,
         (s ->> 'heure_debut')::time, (s ->> 'heure_fin')::time, 'disponible',
         nullif(s ->> 'type_prestation', ''), coalesce((s ->> 'domicile_ok')::boolean, false),
         nullif(s ->> 'type_garde', ''), coalesce((s ->> 'capacite')::int, 1),
         nullif(s ->> 'prestation_id', '')::uuid, r.id
    FROM generate_series(v_debut, p_jusqu, interval '1 day') d
    CROSS JOIN jsonb_array_elements(r.semaine) s
   WHERE extract(isodow FROM d)::int = (s ->> 'jour')::int
  ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  UPDATE creneaux_recurrence SET genere_jusqu = greatest(coalesce(genere_jusqu, p_jusqu), p_jusqu), updated_at = now() WHERE id = p_id;
  RETURN v_n;
END $$;

-- Définir (ou remplacer) la semaine type d'un agenda, à partir de p_depuis :
-- l'ancienne est arrêtée et ses créneaux futurs encore libres supprimés, la
-- nouvelle est générée sur 12 mois. Renvoie l'id et le nombre de créneaux créés.
CREATE OR REPLACE FUNCTION public.pm_creneaux_recurrence_definir(
  p_pro_profile_id text, p_praticien uuid, p_salle uuid, p_semaine jsonb, p_depuis date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_uid text := auth.jwt() ->> 'sub'; v_id uuid; v_n int;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Connexion requise.' USING ERRCODE = '42501'; END IF;
  IF p_pro_profile_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM user_profiles WHERE id::text = p_pro_profile_id AND uid = v_uid) THEN
    RAISE EXCEPTION 'Profil inconnu.' USING ERRCODE = '42501';
  END IF;
  IF jsonb_typeof(p_semaine) <> 'array' OR jsonb_array_length(p_semaine) = 0 THEN
    RAISE EXCEPTION 'Semaine type vide.' USING ERRCODE = 'P0001';
  END IF;
  -- Ancienne semaine type : arrêtée, créneaux libres à venir retirés.
  DELETE FROM creneaux_pro c USING creneaux_recurrence r
   WHERE c.recurrence_id = r.id AND r.actif AND r.pro_uid = v_uid
     AND r.pro_profile_id IS NOT DISTINCT FROM p_pro_profile_id AND r.praticien_profile_id IS NOT DISTINCT FROM p_praticien
     AND c.statut = 'disponible' AND c.date >= greatest(p_depuis, current_date);
  UPDATE creneaux_recurrence SET actif = false, updated_at = now()
   WHERE actif AND pro_uid = v_uid AND pro_profile_id IS NOT DISTINCT FROM p_pro_profile_id
     AND praticien_profile_id IS NOT DISTINCT FROM p_praticien;
  INSERT INTO creneaux_recurrence (pro_uid, pro_profile_id, praticien_profile_id, salle_id, semaine, depuis)
  VALUES (v_uid, p_pro_profile_id, p_praticien, p_salle, p_semaine, greatest(p_depuis, current_date))
  RETURNING id INTO v_id;
  v_n := pm_creneaux_recurrence_generer(v_id, current_date + 365);
  RETURN jsonb_build_object('id', v_id, 'crees', v_n);
END $$;

-- Arrêter la semaine type ; p_supprimer : retirer aussi ses créneaux libres à venir.
CREATE OR REPLACE FUNCTION public.pm_creneaux_recurrence_arreter(p_id uuid, p_supprimer boolean)
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_n int := 0;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM creneaux_recurrence WHERE id = p_id AND pro_uid = auth.jwt() ->> 'sub') THEN
    RAISE EXCEPTION 'Semaine type introuvable.' USING ERRCODE = '42501';
  END IF;
  UPDATE creneaux_recurrence SET actif = false, updated_at = now() WHERE id = p_id;
  IF p_supprimer THEN
    DELETE FROM creneaux_pro WHERE recurrence_id = p_id AND statut = 'disponible' AND date >= current_date;
    GET DIAGNOSTICS v_n = ROW_COUNT;
  END IF;
  RETURN v_n;
END $$;

-- Chaque nuit : toutes les semaines types actives prolongées à 12 mois.
CREATE OR REPLACE FUNCTION public.pm_creneaux_recurrences_etendre_tout()
RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE r record; v_n int := 0;
BEGIN
  FOR r IN SELECT id FROM creneaux_recurrence WHERE actif LOOP
    v_n := v_n + pm_creneaux_recurrence_generer(r.id, current_date + 365);
  END LOOP;
  RETURN v_n;
END $$;

REVOKE EXECUTE ON FUNCTION public.pm_creneaux_recurrence_generer(uuid, date) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.pm_creneaux_recurrences_etendre_tout() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pm_creneaux_recurrences_etendre_tout() TO service_role;
GRANT EXECUTE ON FUNCTION public.pm_creneaux_recurrence_definir(text, uuid, uuid, jsonb, date) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pm_creneaux_recurrence_arreter(uuid, boolean) TO anon, authenticated;

COMMIT;
