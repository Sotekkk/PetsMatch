-- ══════════════════════════════════════════════════════════════════════════
-- Annonces ↔ gestion de l'élevage : synchronisation et validation (01/12/2026)
-- ══════════════════════════════════════════════════════════════════════════
-- Une annonce exploite les fiches animales (animal_id, animaux_portee[].animalId),
-- elle ne les copie pas. À appliquer APRÈS migration_destination_animaux.sql.
--
--   • Validation à la publication (serveur) : un chiot ne peut être publié
--     « disponible » (annonce de portée) ni faire l'objet d'une annonce
--     individuelle de vente / don que s'il est présent, non réservé et destiné
--     à la vente — refus ANIMAL_INDISPONIBLE, même si l'écran l'a laissé passer
--     (animal réservé, cédé, décédé ou conservé entre-temps).
--   • Fiche → annonce : statut du chiot dans l'annonce de portée
--       réservé → « reserve » ; présent destiné à la vente → « disponible » ;
--       présent conservé → « non_disponible » ; cédé → « vendu » ;
--       décédé → « non_disponible ».
--   • Statut de l'annonce recalculé (annonces publiées seulement) :
--       tous les chiots liés cédés → « vendu » (clôturée, jamais supprimée) ;
--       plus aucun disponible mais des réservés → « reserve » ;
--       de nouveau un disponible → « disponible » (si non expirée) ;
--       plus aucun chiot proposable → « pause ».
--     Annonce individuelle (animal_id) : même règle sur l'animal.
--   • Aucune donnée client ni réservation n'est copiée dans l'annonce.
-- Reprend pm_sync_fiche_vers_chiots (migration_destination_animaux.sql).
-- ══════════════════════════════════════════════════════════════════════════

BEGIN;

-- Proposable à la vente : présent, non réservé, destiné à la vente.
CREATE OR REPLACE FUNCTION public.pm_animal_commercialisable(p_animal_id text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT coalesce((SELECT coalesce(a.statut, 'present') = 'present' AND coalesce(a.destination, 'vente') = 'vente'
                     FROM animaux a WHERE a.id = p_animal_id), true);  -- pas de fiche : bébé saisi à la main
$function$;

-- Statut d'un chiot dans une annonce de portée, d'après sa fiche.
CREATE OR REPLACE FUNCTION public.pm_statut_chiot_annonce(p_statut text, p_destination text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE
    WHEN p_statut = 'reserve' OR p_statut IN ('en_attente_cession', 'cession_en_cours') THEN 'reserve'
    WHEN p_statut IN ('sorti', 'adopte', 'transfere') THEN 'vendu'
    WHEN p_statut = 'decede' THEN 'non_disponible'
    WHEN coalesce(p_destination, 'vente') <> 'vente' THEN 'non_disponible'
    ELSE 'disponible'
  END;
$function$;

-- ── Statut de l'annonce d'après ses animaux liés ──────────────────────────
CREATE OR REPLACE FUNCTION public.pm_annonce_recalculer(p_annonce_id text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  a record;
  n_lies int; n_dispo int; n_resa int; n_vendu int;
  v_cible text;
  v_expiree boolean;
BEGIN
  SELECT * INTO a FROM annonces WHERE id = p_annonce_id;
  IF NOT FOUND OR a.statut NOT IN ('disponible', 'reserve', 'pause') THEN RETURN; END IF;
  v_expiree := coalesce(a.expires_at, a.expire_at) IS NOT NULL AND coalesce(a.expires_at, a.expire_at) < now();

  IF jsonb_typeof(a.animaux_portee) = 'array'
     AND EXISTS (SELECT 1 FROM jsonb_array_elements(a.animaux_portee) x WHERE x ->> 'animalId' IS NOT NULL) THEN
    SELECT count(*) FILTER (WHERE x ->> 'animalId' IS NOT NULL),
           count(*) FILTER (WHERE x ->> 'statut' = 'disponible'),
           count(*) FILTER (WHERE x ->> 'statut' = 'reserve'),
           count(*) FILTER (WHERE x ->> 'statut' = 'vendu')
      INTO n_lies, n_dispo, n_resa, n_vendu
      FROM jsonb_array_elements(a.animaux_portee) x;
    v_cible := CASE
      WHEN n_dispo > 0 THEN 'disponible'
      WHEN n_resa > 0 THEN 'reserve'
      -- Plus rien à proposer et des chiots partis : annonce clôturée.
      WHEN n_vendu > 0 THEN 'vendu'
      ELSE 'pause'
    END;
  ELSIF a.animal_id IS NOT NULL AND coalesce(a.type_vente, '') IN ('vente', 'don') THEN
    SELECT public.pm_statut_chiot_annonce(n.statut, n.destination) INTO v_cible FROM animaux n WHERE n.id = a.animal_id;
    v_cible := CASE v_cible WHEN 'non_disponible' THEN 'pause' ELSE v_cible END;
  ELSE
    RETURN;
  END IF;

  IF v_cible IS NULL OR v_cible = a.statut THEN RETURN; END IF;
  -- Une annonce mise en pause par l'éleveur ne revient pas seule en ligne,
  -- sauf si c'est la synchronisation qui l'y avait mise (plus rien à proposer).
  IF a.statut = 'pause' AND v_cible IN ('disponible', 'reserve') AND coalesce(a.extra_data ->> 'pause_auto', '') <> 'true' THEN RETURN; END IF;
  -- Annonce expirée : ne se remet en ligne qu'en la renouvelant.
  IF v_expiree AND v_cible IN ('disponible', 'reserve') THEN RETURN; END IF;

  UPDATE annonces SET statut = v_cible, updated_at = now(),
         extra_data = CASE WHEN v_cible = 'pause' THEN coalesce(extra_data, '{}'::jsonb) || '{"pause_auto": "true"}'::jsonb
                           ELSE coalesce(extra_data, '{}'::jsonb) - 'pause_auto' END
   WHERE id = p_annonce_id;
END;
$function$;

-- ── Fiche → annonces (reprend pm_sync_fiche_vers_chiots) ─────────────────
CREATE OR REPLACE FUNCTION public.pm_sync_fiche_vers_chiots()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  cible text;
  r record;
BEGIN
  IF pg_trigger_depth() > 1 THEN RETURN NEW; END IF;
  IF NEW.statut IS NOT DISTINCT FROM OLD.statut AND NEW.destination IS NOT DISTINCT FROM OLD.destination THEN RETURN NEW; END IF;
  cible := public.pm_statut_chiot_annonce(NEW.statut, NEW.destination);
  UPDATE annonces a SET animaux_portee = (
      SELECT jsonb_agg(CASE WHEN x ->> 'animalId' = NEW.id::text THEN jsonb_set(x, '{statut}', to_jsonb(cible)) ELSE x END ORDER BY i)
      FROM jsonb_array_elements(a.animaux_portee) WITH ORDINALITY t(x, i))
    WHERE jsonb_typeof(a.animaux_portee) = 'array'
      AND a.animaux_portee @> jsonb_build_array(jsonb_build_object('animalId', NEW.id::text))
      AND NOT a.animaux_portee @> jsonb_build_array(jsonb_build_object('animalId', NEW.id::text, 'statut', cible));
  FOR r IN SELECT id FROM annonces
            WHERE animal_id = NEW.id::text
               OR (jsonb_typeof(animaux_portee) = 'array'
                   AND animaux_portee @> jsonb_build_array(jsonb_build_object('animalId', NEW.id::text)))
  LOOP
    PERFORM public.pm_annonce_recalculer(r.id);
  END LOOP;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_sync_fiche_vers_chiots ON public.animaux;
CREATE TRIGGER trg_sync_fiche_vers_chiots AFTER UPDATE OF statut, destination ON public.animaux
  FOR EACH ROW EXECUTE FUNCTION public.pm_sync_fiche_vers_chiots();

-- Changement de statut d'un chiot depuis l'annonce (Mes annonces) : statut de
-- l'annonce recalculé.
CREATE OR REPLACE FUNCTION public.pm_annonce_apres_chiots()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF pg_trigger_depth() > 1 THEN RETURN NEW; END IF;
  PERFORM public.pm_annonce_recalculer(NEW.id);
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_annonce_apres_chiots ON public.annonces;
CREATE TRIGGER trg_annonce_apres_chiots AFTER UPDATE OF animaux_portee ON public.annonces
  FOR EACH ROW EXECUTE FUNCTION public.pm_annonce_apres_chiots();

-- ── Validation à la publication ──────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.pm_annonce_animaux_disponibles()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  publiee boolean := NEW.statut IN ('disponible', 'en_attente');
  etait_publiee boolean := TG_OP = 'UPDATE' AND OLD.statut IN ('disponible', 'en_attente', 'reserve', 'vendu', 'pause');
  e jsonb;
  o jsonb;
  v_nom text;
BEGIN
  IF pg_trigger_depth() > 1 OR NOT publiee THEN RETURN NEW; END IF;
  IF coalesce(NEW.type_vente, '') IN ('saillie', 'retraite') THEN RETURN NEW; END IF;

  -- Chiots d'une portée nouvellement proposés « disponibles ».
  IF jsonb_typeof(NEW.animaux_portee) = 'array' THEN
    FOR e IN SELECT * FROM jsonb_array_elements(NEW.animaux_portee) LOOP
      CONTINUE WHEN e ->> 'animalId' IS NULL OR coalesce(e ->> 'statut', 'disponible') <> 'disponible';
      o := NULL;
      IF etait_publiee AND jsonb_typeof(OLD.animaux_portee) = 'array' THEN
        SELECT x INTO o FROM jsonb_array_elements(OLD.animaux_portee) x WHERE x ->> 'animalId' = e ->> 'animalId' LIMIT 1;
      END IF;
      CONTINUE WHEN o IS NOT NULL AND coalesce(o ->> 'statut', 'disponible') = 'disponible';
      IF NOT public.pm_animal_commercialisable(e ->> 'animalId') THEN
        SELECT nom INTO v_nom FROM animaux WHERE id = e ->> 'animalId';
        RAISE EXCEPTION 'ANIMAL_INDISPONIBLE: % n''est plus disponible à la vente (réservé, cédé, décédé ou conservé par l''élevage).', coalesce(v_nom, 'Un chiot')
          USING ERRCODE = 'P0001';
      END IF;
    END LOOP;
  END IF;

  -- Annonce individuelle (vente ou don) d'un animal de l'élevage.
  IF NEW.animal_id IS NOT NULL AND coalesce(NEW.type_vente, 'vente') IN ('vente', 'don')
     AND (NOT etait_publiee OR NEW.animal_id IS DISTINCT FROM OLD.animal_id)
     AND NOT public.pm_animal_commercialisable(NEW.animal_id) THEN
    SELECT nom INTO v_nom FROM animaux WHERE id = NEW.animal_id;
    RAISE EXCEPTION 'ANIMAL_INDISPONIBLE: % n''est plus disponible à la vente (réservé, cédé, décédé ou conservé par l''élevage).', coalesce(v_nom, 'Cet animal')
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_annonce_animaux_disponibles ON public.annonces;
CREATE TRIGGER trg_annonce_animaux_disponibles BEFORE INSERT OR UPDATE OF statut, animaux_portee, animal_id ON public.annonces
  FOR EACH ROW EXECUTE FUNCTION public.pm_annonce_animaux_disponibles();

-- ── Reprise : annonces en ligne alignées sur les fiches ──────────────────
CREATE TEMP TABLE _annonces_avant ON COMMIT PRESERVE ROWS AS
SELECT id, statut FROM annonces WHERE statut IN ('disponible', 'reserve', 'pause');

UPDATE annonces a SET animaux_portee = (
    SELECT jsonb_agg(CASE WHEN n.id IS NOT NULL
                          THEN jsonb_set(x, '{statut}', to_jsonb(public.pm_statut_chiot_annonce(n.statut, n.destination)))
                          ELSE x END ORDER BY i)
      FROM jsonb_array_elements(a.animaux_portee) WITH ORDINALITY t(x, i)
      LEFT JOIN animaux n ON n.id = x ->> 'animalId')
 WHERE jsonb_typeof(a.animaux_portee) = 'array' AND a.statut IN ('disponible', 'reserve', 'pause')
   AND EXISTS (SELECT 1 FROM jsonb_array_elements(a.animaux_portee) x JOIN animaux n ON n.id = x ->> 'animalId'
                WHERE x ->> 'statut' IS DISTINCT FROM public.pm_statut_chiot_annonce(n.statut, n.destination));

DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT id FROM annonces WHERE statut IN ('disponible', 'reserve')
              AND (animal_id IS NOT NULL OR jsonb_typeof(animaux_portee) = 'array') LOOP
    PERFORM public.pm_annonce_recalculer(r.id);
  END LOOP;
END $$;

NOTIFY pgrst, 'reload schema';
COMMIT;

-- ══ Compte rendu ══════════════════════════════════════════════════════════
SELECT b.id, b.titre, av.statut AS statut_avant, b.statut AS statut_apres
  FROM _annonces_avant av JOIN annonces b ON b.id = av.id
 WHERE b.statut IS DISTINCT FROM av.statut
 ORDER BY b.titre;

-- Retour arrière :
-- DROP TRIGGER IF EXISTS trg_annonce_animaux_disponibles ON public.annonces;
-- DROP TRIGGER IF EXISTS trg_annonce_apres_chiots ON public.annonces;
-- DROP FUNCTION IF EXISTS public.pm_annonce_animaux_disponibles(), public.pm_annonce_apres_chiots(),
--   public.pm_annonce_recalculer(text), public.pm_statut_chiot_annonce(text, text), public.pm_animal_commercialisable(text);
-- puis réexécuter pm_sync_fiche_vers_chiots et son déclencheur de migration_destination_animaux.sql.
