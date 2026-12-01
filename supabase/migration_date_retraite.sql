-- Date de mise à la retraite d'un reproducteur (animaux.date_retraite).
-- Sert au choix de la mère / du père d'un animal saisi après coup : une
-- reproductrice retraitée reste proposée pour un animal né AVANT sa retraite.
--  * Posée toute seule quand l'animal passe en retraite (destination
--    'retraite' ou is_retraite), retirée s'il en sort.
--  * Retraités déjà en base : date estimée = dernière mise bas connue
--    (gestations), sinon dernière naissance d'un petit dont il est le parent
--    (puce), sinon date de dernière modification de la fiche.
-- À passer après migration_destination_animaux.sql.
BEGIN;

ALTER TABLE public.animaux ADD COLUMN IF NOT EXISTS date_retraite date;

CREATE OR REPLACE FUNCTION public.pm_date_retraite()
RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  v_avant boolean := false;
  v_apres boolean := coalesce(NEW.destination = 'retraite', false) OR coalesce(NEW.is_retraite, false);
BEGIN
  IF TG_OP = 'UPDATE' THEN
    v_avant := coalesce(OLD.destination = 'retraite', false) OR coalesce(OLD.is_retraite, false);
  END IF;
  IF v_apres AND NOT v_avant THEN
    NEW.date_retraite := coalesce(NEW.date_retraite, current_date);
  ELSIF NOT v_apres THEN
    NEW.date_retraite := NULL;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_date_retraite ON public.animaux;
CREATE TRIGGER trg_date_retraite
  BEFORE INSERT OR UPDATE OF destination, is_retraite, date_retraite ON public.animaux
  FOR EACH ROW EXECUTE FUNCTION public.pm_date_retraite();

-- Retraités existants : date estimée.
UPDATE public.animaux a
   SET date_retraite = coalesce(
     (SELECT max(coalesce(g.date_naissance, g.date_accouchement)) FROM public.gestations g WHERE g.animal_id = a.id),
     (SELECT max(p.date_naissance) FROM public.animaux p
       WHERE p.id <> a.id AND p.uid_eleveur = a.uid_eleveur
         AND nullif(regexp_replace(upper(coalesce(a.identification, '')), '\s', '', 'g'), '') IS NOT NULL
         AND regexp_replace(upper(coalesce(CASE WHEN lower(coalesce(a.sexe, '')) LIKE 'm%' THEN p.puce_pere ELSE p.puce_mere END, '')), '\s', '', 'g')
           = regexp_replace(upper(a.identification), '\s', '', 'g')),
     a.updated_at::date, current_date)
 WHERE (coalesce(a.destination = 'retraite', false) OR coalesce(a.is_retraite, false))
   AND a.date_retraite IS NULL;

COMMIT;
