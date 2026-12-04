-- Rappels des tâches de l'agenda à heure fixe (taches_elevage avec « heure »,
-- dont les RDV vétérinaires saisis dans l'agenda) : la veille (24 h avant) et
-- 1 h avant, envoyés par la Cloud Function sendTachesRappels
-- (functions/rdv_reminders.js) au propriétaire et aux personnes attribuées.
-- Ces deux indicateurs évitent tout envoi en double.
BEGIN;

ALTER TABLE public.taches_elevage ADD COLUMN IF NOT EXISTS rappel_veille_envoye boolean NOT NULL DEFAULT false;
ALTER TABLE public.taches_elevage ADD COLUMN IF NOT EXISTS rappel_1h_envoye boolean NOT NULL DEFAULT false;

-- Tâche déplacée (autre jour ou autre heure) : les rappels repartent.
CREATE OR REPLACE FUNCTION public.pm_tache_rappels_reset()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.date IS DISTINCT FROM OLD.date OR NEW.heure IS DISTINCT FROM OLD.heure THEN
    NEW.rappel_veille_envoye := false;
    NEW.rappel_1h_envoye := false;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_tache_rappels_reset ON public.taches_elevage;
CREATE TRIGGER trg_tache_rappels_reset
  BEFORE UPDATE OF date, heure ON public.taches_elevage
  FOR EACH ROW EXECUTE FUNCTION public.pm_tache_rappels_reset();

CREATE INDEX IF NOT EXISTS idx_taches_elevage_rappels ON public.taches_elevage (date)
  WHERE heure IS NOT NULL AND (NOT rappel_veille_envoye OR NOT rappel_1h_envoye);

COMMIT;
