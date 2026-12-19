-- Agenda & RDV : plusieurs intervenants sur une même tâche / un même RDV
-- (taches_elevage : tâches, RDV vétérinaire / ostéopathe, autres événements)
-- — élevage, pension, association et tout profil avec une équipe.
--
-- Une seule ligne par tâche ; la liste des intervenants est assignes_a
-- (uids, colonne existante). assigne_a / assigne_profile_id restent remplis
-- avec le PREMIER intervenant : anciens écrans, Cloud Functions (sante.js,
-- chaleurs.js, rdv_reminders.js) et requêtes existantes continuent de
-- fonctionner. Le déclencheur garde les deux formes cohérentes, quel que
-- soit l'écran qui écrit (les écrans n'écrivent que des colonnes existantes :
-- rien ne casse si cette migration est installée après la mise en ligne).
-- Chaque intervenant voit la tâche dans son agenda, peut la mettre à jour et
-- la commenter (règles ajoutées ; les règles existantes restent en place).
-- Miroir écrans : website/src/lib/intervenants.ts / lib/utils/intervenants.dart.
BEGIN;

ALTER TABLE public.taches_elevage ALTER COLUMN assignes_a SET DEFAULT '{}';

CREATE OR REPLACE FUNCTION public.pm_tache_intervenants()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_uids text[];
BEGIN
  -- Écran récent : la liste fait foi. Ancien écran / fonction : seul
  -- assigne_a a changé → la liste suit.
  IF TG_OP = 'UPDATE'
     AND NEW.assignes_a IS NOT DISTINCT FROM OLD.assignes_a
     AND NEW.assigne_a IS DISTINCT FROM OLD.assigne_a THEN
    v_uids := CASE WHEN NEW.assigne_a IS NULL THEN '{}'::text[] ELSE ARRAY[NEW.assigne_a] END;
  ELSIF coalesce(cardinality(NEW.assignes_a), 0) > 0 THEN
    v_uids := NEW.assignes_a;
  ELSE
    v_uids := CASE WHEN NEW.assigne_a IS NULL THEN '{}'::text[] ELSE ARRAY[NEW.assigne_a] END;
  END IF;

  -- Sans doublon ni vide, ordre de sélection conservé.
  SELECT coalesce(array_agg(u ORDER BY o), '{}') INTO v_uids
    FROM (SELECT u, min(o) AS o FROM unnest(v_uids) WITH ORDINALITY AS x(u, o)
           WHERE u IS NOT NULL AND u <> '' GROUP BY u) s;

  -- Premier intervenant changé sans profil fourni : l'ancien profil ne vaut plus.
  IF NEW.assigne_a IS DISTINCT FROM v_uids[1] AND NEW.assigne_profile_id IS NOT DISTINCT FROM
     (CASE WHEN TG_OP = 'UPDATE' THEN OLD.assigne_profile_id END) THEN
    NEW.assigne_profile_id := NULL;
  END IF;
  NEW.assignes_a := v_uids;
  NEW.assigne_a := v_uids[1];
  IF NEW.assigne_a IS NULL THEN NEW.assigne_profile_id := NULL; END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_tache_intervenants ON public.taches_elevage;
CREATE TRIGGER trg_tache_intervenants
  BEFORE INSERT OR UPDATE OF assigne_a, assignes_a ON public.taches_elevage
  FOR EACH ROW EXECUTE FUNCTION public.pm_tache_intervenants();

-- Données existantes : listes alignées sur l'intervenant unique.
UPDATE public.taches_elevage
   SET assignes_a = ARRAY[assigne_a]
 WHERE assigne_a IS NOT NULL AND coalesce(cardinality(assignes_a), 0) = 0;

CREATE INDEX IF NOT EXISTS idx_taches_assignes_a ON public.taches_elevage USING gin (assignes_a);

-- ── Droits : chaque intervenant (pas seulement le premier) ───────────────
DROP POLICY IF EXISTS taches_elevage_intervenants_select ON public.taches_elevage;
CREATE POLICY taches_elevage_intervenants_select ON public.taches_elevage
  FOR SELECT USING ((auth.jwt() ->> 'sub') = ANY (assignes_a));

DROP POLICY IF EXISTS taches_elevage_intervenants_update ON public.taches_elevage;
CREATE POLICY taches_elevage_intervenants_update ON public.taches_elevage
  FOR UPDATE USING ((auth.jwt() ->> 'sub') = ANY (assignes_a));

DROP POLICY IF EXISTS tache_commentaires_intervenants_select ON public.tache_commentaires;
CREATE POLICY tache_commentaires_intervenants_select ON public.tache_commentaires
  FOR SELECT USING (EXISTS (
    SELECT 1 FROM taches_elevage t
     WHERE t.id = tache_commentaires.tache_id AND (auth.jwt() ->> 'sub') = ANY (t.assignes_a)));

DROP POLICY IF EXISTS tache_commentaires_intervenants_insert ON public.tache_commentaires;
CREATE POLICY tache_commentaires_intervenants_insert ON public.tache_commentaires
  FOR INSERT WITH CHECK (
    (auth.jwt() ->> 'sub') = uid_auteur
    AND EXISTS (SELECT 1 FROM taches_elevage t
                 WHERE t.id = tache_commentaires.tache_id AND (auth.jwt() ->> 'sub') = ANY (t.assignes_a)));

COMMIT;
