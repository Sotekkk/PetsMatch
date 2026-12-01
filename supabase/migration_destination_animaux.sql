-- ══════════════════════════════════════════════════════════════════════════
-- Destination des animaux : présence, destination et statut commercial
-- (01/12/2026)
-- ══════════════════════════════════════════════════════════════════════════
-- Trois notions distinctes, sans double saisie :
--   • présence      = animaux.statut (inchangé) : présent (present, reserve,
--                     cession en cours…), cédé (sorti, adopte, transfere),
--                     décédé (decede) ;
--   • destination   = animaux.destination (NOUVEAU, seule saisie) :
--                     vente | futur_reproducteur | reproducteur | retraite | conserve ;
--                     par défaut « vente » (tout animal non reproducteur reste
--                     réservable / cessible comme avant, associations comprises) ;
--                     « conserve » n'est jamais déduit, toujours choisi ;
--   • commercial    = DÉDUIT : cédé (présence), non commercialisable
--                     (destination ≠ vente), réservé (statut reserve / cession
--                     en cours), sinon disponible.
-- animaux.reproducteur et animaux.is_retraite restent (lus partout, anciennes
-- versions de l'appli) mais sont DÉRIVÉS de la destination par la base :
--   reproducteur = futur_reproducteur | reproducteur | retraite ;
--   is_retraite  = retraite.
-- Un ancien écran qui coche encore « Reproducteur » / « Retraite » est
-- traduit en destination ; « Retraite » sur un animal qui n'a jamais été
-- reproducteur est refusé (cause du « Retraité » affiché sur des chiots).
--
-- Règles serveur :
--   • pas de réservation (statut reserve, table reservations_animaux) d'un
--     animal non destiné à la vente ;
--   • passage d'un animal destiné à la vente à une autre destination : ses
--     annonces individuelles actives passent en pause, sa ligne dans une
--     annonce de portée devient « non disponible » ; retour à la vente : la
--     ligne redevient disponible (l'annonce individuelle reste en pause, à
--     réactiver par l'éleveur) ;
--   • saillies : seuls les reproducteurs ACTIFS (pas les futurs) ;
--   • poids saisi à la création d'un petit de portée = poids de naissance,
--     daté du jour de naissance (et non du jour de la saisie).
--
-- Reprise des données : non destructive, voir la section « Reprise ». Les
-- cas ambigus sont listés en fin d'exécution, sans être modifiés au hasard.
-- Site : website/src/lib/statut-animal.ts · appli : lib/utils/statut_animal.dart
-- ══════════════════════════════════════════════════════════════════════════

BEGIN;

ALTER TABLE public.animaux ADD COLUMN IF NOT EXISTS destination text;
ALTER TABLE public.animaux DROP CONSTRAINT IF EXISTS animaux_destination_check;
ALTER TABLE public.animaux ADD CONSTRAINT animaux_destination_check
  CHECK (destination IS NULL OR destination IN ('vente', 'futur_reproducteur', 'reproducteur', 'retraite', 'conserve'));

-- A-t-il déjà reproduit ? (saillie, gestation, parent déclaré d'un petit)
CREATE OR REPLACE FUNCTION public.pm_a_historique_repro(p_animal_id text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (SELECT 1 FROM saillies s WHERE s.animal_id = p_animal_id OR s.partenaire_animal_id = p_animal_id)
      OR EXISTS (SELECT 1 FROM gestations g WHERE g.animal_id = p_animal_id)
      OR EXISTS (SELECT 1 FROM animaux a JOIN animaux c ON c.uid_eleveur = a.uid_eleveur AND c.id <> a.id
                  WHERE a.id = p_animal_id AND nullif(trim(coalesce(a.identification, '')), '') IS NOT NULL
                    AND trim(a.identification) IN (trim(coalesce(c.puce_mere, '')), trim(coalesce(c.puce_pere, ''))));
$function$;

-- ── Reprise des données existantes ───────────────────────────────────────
-- Faite AVANT les déclencheurs : rien d'autre n'est modifié par ricochet.
CREATE TEMP TABLE _destination_a_verifier (animal_id text, nom text, uid_eleveur text, constat text) ON COMMIT PRESERVE ROWS;
CREATE TEMP TABLE _destination_corrigee (animal_id text, nom text, uid_eleveur text, correction text) ON COMMIT PRESERVE ROWS;

-- « Retraité » sur un petit né à l'élevage, de moins d'un an, sans aucune
-- reproduction : incohérence sans ambiguïté → retraite retirée.
INSERT INTO _destination_corrigee
SELECT a.id, a.nom, a.uid_eleveur, 'Mention « Retraité » retirée : petit de moins d''un an, jamais reproducteur'
  FROM animaux a
 WHERE coalesce(a.is_retraite, false) AND NOT coalesce(a.reproducteur, false)
   AND nullif(a.portee_id, '') IS NOT NULL
   AND a.date_naissance IS NOT NULL AND a.date_naissance::date > current_date - interval '1 year'
   AND NOT public.pm_a_historique_repro(a.id);
UPDATE animaux SET is_retraite = false WHERE id IN (SELECT animal_id FROM _destination_corrigee);

-- « Retraité » sans case « Reproducteur » mais avec une reproduction passée :
-- ancien reproducteur → retraité (sans ambiguïté).
-- Sans reproduction connue et adulte : ambigu → laissé retraité, à vérifier.
INSERT INTO _destination_a_verifier
SELECT a.id, a.nom, a.uid_eleveur, 'Marqué « Retraité » sans être reproducteur ni avoir reproduit : retraite à confirmer ou à retirer'
  FROM animaux a
 WHERE coalesce(a.is_retraite, false) AND NOT coalesce(a.reproducteur, false)
   AND NOT public.pm_a_historique_repro(a.id);

UPDATE animaux a SET destination = CASE
    WHEN coalesce(a.is_retraite, false) THEN 'retraite'
    WHEN coalesce(a.reproducteur, false) THEN 'reproducteur'
    ELSE 'vente'
  END
 WHERE a.destination IS NULL;

-- Reproducteur coché sur un petit de moins de 6 mois qui n'a jamais
-- reproduit : il ne peut pas encore être un reproducteur actif → futur
-- reproducteur. La mise en reproduction reste une décision de l'éleveur.
INSERT INTO _destination_corrigee
SELECT a.id, a.nom, a.uid_eleveur, 'Reproducteur de moins de 6 mois → futur reproducteur (à valider par l''éleveur)'
  FROM animaux a
 WHERE a.destination = 'reproducteur'
   AND a.date_naissance IS NOT NULL AND a.date_naissance::date > current_date - interval '6 months'
   AND NOT public.pm_a_historique_repro(a.id);
UPDATE animaux SET destination = 'futur_reproducteur'
 WHERE id IN (SELECT animal_id FROM _destination_corrigee WHERE correction LIKE 'Reproducteur de moins%');

-- Champs dérivés alignés.
UPDATE animaux SET reproducteur = destination IN ('futur_reproducteur', 'reproducteur', 'retraite'),
                   is_retraite  = destination = 'retraite'
 WHERE reproducteur IS DISTINCT FROM (destination IN ('futur_reproducteur', 'reproducteur', 'retraite'))
    OR is_retraite  IS DISTINCT FROM (destination = 'retraite');

-- Réservé mais non destiné à la vente : ambigu (réservation à annuler ou
-- destination à revoir) → signalé, rien n'est modifié.
INSERT INTO _destination_a_verifier
SELECT a.id, a.nom, a.uid_eleveur, 'Réservé alors qu''il n''est pas destiné à la vente : annuler la réservation ou remettre en vente'
  FROM animaux a
 WHERE a.statut = 'reserve' AND a.destination <> 'vente';

-- ── Déclencheur : destination seule saisie, champs dérivés cohérents ─────
CREATE OR REPLACE FUNCTION public.pm_animal_destination()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.destination IS NULL THEN
      NEW.destination := CASE
        WHEN coalesce(NEW.reproducteur, false) AND coalesce(NEW.is_retraite, false) THEN 'retraite'
        WHEN coalesce(NEW.reproducteur, false) THEN 'reproducteur'
        ELSE 'vente'
      END;
    END IF;
  ELSIF NEW.destination IS DISTINCT FROM OLD.destination THEN
    IF NEW.destination IS NULL THEN
      NEW.destination := OLD.destination;
    ELSIF NEW.destination = 'retraite' AND OLD.destination NOT IN ('reproducteur', 'futur_reproducteur') THEN
      RAISE EXCEPTION 'RETRAITE_NON_REPRODUCTEUR: seul un reproducteur peut être mis à la retraite.' USING ERRCODE = 'P0001';
    END IF;
  ELSIF NEW.is_retraite IS DISTINCT FROM OLD.is_retraite OR NEW.reproducteur IS DISTINCT FROM OLD.reproducteur THEN
    -- Ancien écran (case « Reproducteur » / interrupteur « Retraite »).
    IF coalesce(NEW.is_retraite, false) AND NOT coalesce(OLD.is_retraite, false) THEN
      IF OLD.destination IN ('reproducteur', 'futur_reproducteur') THEN
        NEW.destination := 'retraite';
      ELSE
        RAISE EXCEPTION 'RETRAITE_NON_REPRODUCTEUR: seul un reproducteur peut être mis à la retraite.' USING ERRCODE = 'P0001';
      END IF;
    ELSIF NOT coalesce(NEW.is_retraite, false) AND OLD.destination = 'retraite' THEN
      NEW.destination := CASE WHEN NEW.reproducteur IS DISTINCT FROM false THEN 'reproducteur' ELSE 'vente' END;
    ELSIF coalesce(NEW.reproducteur, false) AND NOT coalesce(OLD.reproducteur, false) THEN
      NEW.destination := 'reproducteur';
    ELSIF NOT coalesce(NEW.reproducteur, false) AND coalesce(OLD.reproducteur, false) THEN
      NEW.destination := 'vente';
    END IF;
  END IF;

  NEW.reproducteur := NEW.destination IN ('futur_reproducteur', 'reproducteur', 'retraite');
  NEW.is_retraite  := NEW.destination = 'retraite';

  -- Pas de réservation d'un animal non destiné à la vente.
  IF NEW.statut = 'reserve' AND NEW.destination <> 'vente'
     AND (TG_OP = 'INSERT' OR OLD.statut IS DISTINCT FROM 'reserve' OR OLD.destination IS DISTINCT FROM NEW.destination) THEN
    RAISE EXCEPTION 'NON_COMMERCIALISABLE: cet animal est réservé ou n''est pas destiné à la vente. Annulez d''abord la réservation, ou remettez-le en vente.'
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_animal_destination ON public.animaux;
CREATE TRIGGER trg_animal_destination
  BEFORE INSERT OR UPDATE OF destination, reproducteur, is_retraite, statut ON public.animaux
  FOR EACH ROW EXECUTE FUNCTION public.pm_animal_destination();

-- ── Annonces suivant la destination ──────────────────────────────────────
CREATE OR REPLACE FUNCTION public.pm_animal_destination_annonces()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_de text;
  v_vers text;
BEGIN
  IF NEW.destination IS NOT DISTINCT FROM OLD.destination THEN RETURN NEW; END IF;
  IF OLD.destination = 'vente' THEN
    -- Plus à vendre : annonces individuelles en pause, ligne de portée non disponible.
    UPDATE annonces SET statut = 'pause', updated_at = now()
     WHERE animal_id = NEW.id AND statut IN ('disponible', 'reserve')
       AND coalesce(type, '') NOT IN ('saillie', 'retraite');
    v_de := NULL; v_vers := 'non_disponible';
  ELSIF NEW.destination = 'vente' THEN
    v_de := 'non_disponible'; v_vers := 'disponible';
  ELSE
    RETURN NEW;
  END IF;
  UPDATE annonces a SET animaux_portee = (
      SELECT jsonb_agg(CASE WHEN x ->> 'animalId' = NEW.id::text AND (v_de IS NULL OR x ->> 'statut' = v_de)
                            THEN jsonb_set(x, '{statut}', to_jsonb(v_vers)) ELSE x END ORDER BY i)
        FROM jsonb_array_elements(a.animaux_portee) WITH ORDINALITY t(x, i))
   WHERE jsonb_typeof(a.animaux_portee) = 'array'
     AND a.animaux_portee @> jsonb_build_array(jsonb_build_object('animalId', NEW.id::text));
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_animal_destination_annonces ON public.animaux;
CREATE TRIGGER trg_animal_destination_annonces
  AFTER UPDATE OF destination ON public.animaux
  FOR EACH ROW EXECUTE FUNCTION public.pm_animal_destination_annonces();

-- Fiche → ligne d'annonce de portée (reprend migration_annonces_modif_payante.sql) :
-- un animal présent non destiné à la vente n'y redevient jamais « disponible ».
CREATE OR REPLACE FUNCTION public.pm_sync_fiche_vers_chiots()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE cible text;
BEGIN
  IF pg_trigger_depth() > 1 OR NEW.statut IS NOT DISTINCT FROM OLD.statut THEN RETURN NEW; END IF;
  cible := CASE NEW.statut
    WHEN 'reserve' THEN 'reserve'
    WHEN 'present' THEN CASE WHEN coalesce(NEW.destination, 'vente') = 'vente' THEN 'disponible' ELSE 'non_disponible' END
    WHEN 'sorti' THEN 'vendu' END;
  IF cible IS NULL THEN RETURN NEW; END IF;
  UPDATE annonces a SET animaux_portee = (
      SELECT jsonb_agg(CASE WHEN x ->> 'animalId' = NEW.id::text THEN jsonb_set(x, '{statut}', to_jsonb(cible)) ELSE x END ORDER BY i)
      FROM jsonb_array_elements(a.animaux_portee) WITH ORDINALITY t(x, i))
    WHERE jsonb_typeof(a.animaux_portee) = 'array'
      AND a.animaux_portee @> jsonb_build_array(jsonb_build_object('animalId', NEW.id::text))
      AND NOT a.animaux_portee @> jsonb_build_array(jsonb_build_object('animalId', NEW.id::text, 'statut', cible));
  RETURN NEW;
END;
$$;

-- Lignes d'annonces de portée déjà en ligne pour des animaux non destinés à la vente.
UPDATE annonces a SET animaux_portee = (
    SELECT jsonb_agg(CASE WHEN x ->> 'statut' = 'disponible' AND EXISTS (
                              SELECT 1 FROM animaux n WHERE n.id = x ->> 'animalId' AND n.destination <> 'vente')
                          THEN jsonb_set(x, '{statut}', '"non_disponible"') ELSE x END ORDER BY i)
      FROM jsonb_array_elements(a.animaux_portee) WITH ORDINALITY t(x, i))
 WHERE jsonb_typeof(a.animaux_portee) = 'array'
   AND EXISTS (SELECT 1 FROM jsonb_array_elements(a.animaux_portee) x JOIN animaux n ON n.id = x ->> 'animalId'
                WHERE x ->> 'statut' = 'disponible' AND n.destination <> 'vente');

-- ── Réservations ─────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.pm_reservation_animal_commercialisable()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.statut IS DISTINCT FROM 'active' THEN RETURN NEW; END IF;
  IF EXISTS (SELECT 1 FROM animaux a WHERE a.id = NEW.animal_id
              AND (coalesce(a.destination, 'vente') <> 'vente'
                   OR a.statut IN ('sorti', 'decede', 'adopte', 'transfere'))) THEN
    RAISE EXCEPTION 'NON_COMMERCIALISABLE: cet animal n''est pas disponible à la réservation (conservé par l''élevage, cédé ou décédé).'
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_reservation_animal_commercialisable ON public.reservations_animaux;
CREATE TRIGGER trg_reservation_animal_commercialisable
  BEFORE INSERT ON public.reservations_animaux
  FOR EACH ROW EXECUTE FUNCTION public.pm_reservation_animal_commercialisable();

-- ── Saillies : reproducteurs actifs seulement (reprend migration_saillies_reproducteurs_eligibles.sql) ──
CREATE OR REPLACE FUNCTION public.saillie_reproducteur_eligible(p_animal_id TEXT)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    (SELECT coalesce(a.destination, CASE WHEN a.reproducteur THEN 'reproducteur' END) = 'reproducteur'
        AND NOT COALESCE(a.sterilise, FALSE)
        AND COALESCE(a.statut, 'present') NOT IN
            ('sorti', 'decede', 'en_attente_cession', 'cession_en_cours', 'adopte', 'transfere')
       FROM animaux a WHERE a.id = p_animal_id),
    TRUE)  -- fiche introuvable : pas un animal interne → pas de blocage
$$;

-- ── Poids de naissance daté du jour de naissance ─────────────────────────
-- Reprend pm_poids_fiche_vers_courbe (migration_poids_fiche_courbe.sql) :
-- à la création d'un petit de portée, le poids saisi est son poids de
-- naissance. Daté du jour de la saisie, il passait pour la dernière pesée
-- quand la portée était enregistrée après coup.
CREATE OR REPLACE FUNCTION public.pm_poids_fiche_vers_courbe()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id text;
  v_jour date := current_date;
  v_note text := 'Poids de la fiche';
BEGIN
  IF pg_trigger_depth() > 1 THEN RETURN NEW; END IF;  -- mise à jour venue de la courbe
  IF current_setting('pm.sync_poids', true) = 'off' THEN RETURN NEW; END IF;  -- rattrapage
  IF NEW.poids IS NULL THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND NEW.poids IS NOT DISTINCT FROM OLD.poids THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' AND nullif(NEW.portee_id, '') IS NOT NULL
     AND NEW.date_naissance IS NOT NULL AND NEW.date_naissance::date <= current_date THEN
    v_jour := NEW.date_naissance::date;
    v_note := 'Poids de naissance';
  END IF;
  SELECT id INTO v_id FROM poids
   WHERE animal_id = NEW.id AND date = v_jour
   ORDER BY created_at DESC LIMIT 1;
  IF v_id IS NOT NULL THEN
    UPDATE poids SET valeur = NEW.poids WHERE id = v_id AND valeur IS DISTINCT FROM NEW.poids;
  ELSE
    INSERT INTO poids (id, animal_id, valeur, date, notes)
    VALUES (gen_random_uuid()::text, NEW.id, NEW.poids, v_jour, v_note);
  END IF;
  RETURN NEW;
END;
$$;

-- Reprise sans ambiguïté : point « Poids de la fiche » d'un petit de portée,
-- daté du jour de création de sa fiche, alors qu'une pesée PLUS ANCIENNE est
-- plus LOURDE → c'était le poids de naissance : daté du jour de naissance.
CREATE TEMP TABLE _poids_naissance_redates ON COMMIT PRESERVE ROWS AS
SELECT p.id, p.animal_id, a.nom, a.uid_eleveur, p.date AS ancienne_date, a.date_naissance::date AS nouvelle_date
  FROM poids p JOIN animaux a ON a.id = p.animal_id
 WHERE p.notes = 'Poids de la fiche'
   AND nullif(a.portee_id, '') IS NOT NULL AND a.date_naissance IS NOT NULL
   AND p.date = a.created_at::date AND p.date > a.date_naissance::date
   AND EXISTS (SELECT 1 FROM poids q WHERE q.animal_id = p.animal_id AND q.id <> p.id
                AND q.date < p.date AND q.valeur > p.valeur);
UPDATE poids p SET date = r.nouvelle_date, notes = 'Poids de naissance'
  FROM _poids_naissance_redates r WHERE r.id = p.id;
-- La fiche reprend le dernier point de la courbe (pm_poids_courbe_vers_fiche).

NOTIFY pgrst, 'reload schema';
COMMIT;

-- ══ Compte rendu (à lire après exécution) ═════════════════════════════════
SELECT destination, count(*) FROM animaux GROUP BY 1 ORDER BY 1;
SELECT 'Corrigé' AS etat, * FROM _destination_corrigee
UNION ALL
SELECT 'À vérifier par l''éleveur', * FROM _destination_a_verifier
ORDER BY 1, 4, 3;
SELECT 'Poids de naissance redaté' AS etat, animal_id, nom, ancienne_date, nouvelle_date FROM _poids_naissance_redates;

-- Retour arrière (les données reprises ne sont pas restaurées) :
-- DROP TRIGGER IF EXISTS trg_animal_destination ON public.animaux;
-- DROP TRIGGER IF EXISTS trg_animal_destination_annonces ON public.animaux;
-- DROP TRIGGER IF EXISTS trg_reservation_animal_commercialisable ON public.reservations_animaux;
-- DROP FUNCTION IF EXISTS public.pm_animal_destination(), public.pm_animal_destination_annonces(),
--   public.pm_reservation_animal_commercialisable(), public.pm_a_historique_repro(text);
-- puis réexécuter migration_annonces_modif_payante.sql (pm_sync_fiche_vers_chiots),
-- migration_saillies_reproducteurs_eligibles.sql et migration_poids_fiche_courbe.sql (fonctions seules) ;
-- ALTER TABLE public.animaux DROP COLUMN destination;
