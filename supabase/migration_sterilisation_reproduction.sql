-- Stérilisation et statut reproducteur (Mes animaux, effectifs reproducteurs).
--
-- Présence, statut reproducteur (animaux.destination) et stérilisation
-- (animaux.sterilise : true / false / NULL = non renseigné) sont trois
-- informations indépendantes, avec une règle : un animal stérilisé ne peut
-- être ni reproducteur actif ni futur reproducteur.
--   - reproducteur actif stérilisé  → retraité (date_retraite posée)
--   - futur reproducteur stérilisé  → animal de compagnie (destination 'conserve')
-- Les écrans demandent d'abord à l'éleveur de choisir (retraité ou animal de
-- compagnie) ; ce déclencheur est le filet de sécurité pour tout autre chemin
-- (ancien écran, import, cession). Remettre explicitement un animal
-- stérilisé en reproduction est refusé (STERILISE_NON_REPRODUCTEUR).
--
-- La retraite n'est pas une sortie : aucun mouvement n'est écrit au registre.
-- L'historique (saillies, portées, généalogie, carnet de santé) n'est pas touché.
--
-- Dépend de migration_destination_animaux.sql et migration_date_retraite.sql.
-- Le déclencheur s'appelle trg_animal_sterilisation pour passer APRÈS
-- trg_animal_destination (ordre alphabétique des déclencheurs BEFORE).

CREATE OR REPLACE FUNCTION public.pm_animal_sterilisation()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF NOT coalesce(NEW.sterilise, false)
     OR NEW.destination IS NULL
     OR NEW.destination NOT IN ('reproducteur', 'futur_reproducteur') THEN
    RETURN NEW;
  END IF;

  -- Choix explicite de remettre en reproduction un animal déjà stérilisé.
  IF TG_OP = 'UPDATE' AND coalesce(OLD.sterilise, false)
     AND NEW.destination IS DISTINCT FROM OLD.destination THEN
    RAISE EXCEPTION 'STERILISE_NON_REPRODUCTEUR: un animal stérilisé ne peut plus être reproducteur.'
      USING ERRCODE = 'P0001';
  END IF;

  NEW.destination := CASE WHEN NEW.destination = 'reproducteur' THEN 'retraite' ELSE 'conserve' END;
  NEW.reproducteur := NEW.destination IN ('futur_reproducteur', 'reproducteur', 'retraite');
  NEW.is_retraite  := NEW.destination = 'retraite';
  IF NEW.destination = 'retraite' THEN
    NEW.date_retraite := coalesce(NEW.date_retraite, current_date);
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_animal_sterilisation ON public.animaux;
CREATE TRIGGER trg_animal_sterilisation
  BEFORE INSERT OR UPDATE OF sterilise, destination, reproducteur, is_retraite ON public.animaux
  FOR EACH ROW EXECUTE FUNCTION public.pm_animal_sterilisation();

-- ── Données existantes : stérilisés encore comptés en reproduction ──────
CREATE TEMP TABLE _sterilisation_corrigee AS
SELECT a.id, a.nom, a.uid_eleveur, a.destination AS avant,
       CASE WHEN a.destination = 'reproducteur' THEN 'retraite' ELSE 'conserve' END AS apres
  FROM public.animaux a
 WHERE coalesce(a.sterilise, false)
   AND a.destination IN ('reproducteur', 'futur_reproducteur');

-- destination dans le SET : les déclencheurs existants alignent
-- reproducteur / is_retraite, date_retraite et les annonces.
UPDATE public.animaux a
   SET destination = c.apres
  FROM _sterilisation_corrigee c
 WHERE a.id = c.id;

-- Rapport : animaux basculés.
SELECT nom, avant, apres, uid_eleveur FROM _sterilisation_corrigee ORDER BY uid_eleveur, nom;

-- Vérification des fiches signalées (One-one, Ramy) : retraitées attendues
-- avec destination = 'retraite', is_retraite = true. Elles restent présentes
-- (statut inchangé) ; seul l'onglet « Reproducteurs actifs » les excluait mal.
SELECT nom, statut, destination, reproducteur, is_retraite, sterilise, date_retraite
  FROM public.animaux
 WHERE nom ILIKE 'one%one' OR nom ILIKE 'ramy'
 ORDER BY nom;
