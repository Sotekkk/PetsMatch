-- Reproductrices : âge minimal de 12 mois, et retraité → animal de compagnie.
--
-- 1. Une femelle de moins de 12 mois (âge calculé d'après date_naissance) ne
--    peut pas être reproductrice active : elle est classée future
--    reproductrice. À 12 mois elle N'EST PAS basculée automatiquement : elle
--    reste future reproductrice jusqu'à la validation manuelle de l'éleveur
--    (l'âge est une condition d'éligibilité, pas une autorisation).
--    Exclue des reproducteurs actifs, des compteurs et des saillies.
-- 2. Un retraité peut devenir animal de compagnie (destination 'conserve') :
--    sa date de mise à la retraite est conservée (historique ; il reste
--    proposé comme parent des animaux nés avant sa retraite). Elle n'est
--    effacée que si la retraite est annulée (retour en reproduction).
--
-- Aucun mouvement de registre, aucune modification de présence ni de
-- stérilisation. Historique (saillies, portées, carnet) inchangé.
-- Miroir écrans : lib/statut-animal.ts / lib/utils/statut_animal.dart.
-- Dépend de migration_destination_animaux.sql, migration_date_retraite.sql
-- et migration_sterilisation_reproduction.sql.
-- trg_animal_jeune_reproductrice passe après trg_animal_destination et avant
-- trg_animal_sterilisation (ordre alphabétique des déclencheurs BEFORE).

-- ── 1. Âge minimal d'une reproductrice active ────────────────────────────
CREATE OR REPLACE FUNCTION public.pm_reproductrice_trop_jeune(p_sexe text, p_naissance date)
 RETURNS boolean
 LANGUAGE sql
 STABLE
AS $$
  SELECT lower(coalesce(p_sexe, '')) LIKE 'f%'
     AND p_naissance IS NOT NULL
     AND p_naissance > (current_date - interval '12 months')::date
$$;

CREATE OR REPLACE FUNCTION public.pm_animal_jeune_reproductrice()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF NEW.destination = 'reproducteur'
     AND public.pm_reproductrice_trop_jeune(NEW.sexe, NEW.date_naissance::date) THEN
    NEW.destination  := 'futur_reproducteur';
    NEW.reproducteur := true;
    NEW.is_retraite  := false;
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_animal_jeune_reproductrice ON public.animaux;
CREATE TRIGGER trg_animal_jeune_reproductrice
  BEFORE INSERT OR UPDATE OF destination, reproducteur, is_retraite, sexe, date_naissance ON public.animaux
  FOR EACH ROW EXECUTE FUNCTION public.pm_animal_jeune_reproductrice();

-- Saillies : contrôle serveur aligné (reproducteur actif, non stérilisé,
-- présent, et femelle de 12 mois au moins).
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
        AND NOT public.pm_reproductrice_trop_jeune(a.sexe, a.date_naissance::date)
        AND COALESCE(a.statut, 'present') NOT IN
            ('sorti', 'decede', 'en_attente_cession', 'cession_en_cours', 'adopte', 'transfere')
       FROM animaux a WHERE a.id = p_animal_id),
    TRUE)  -- fiche introuvable : pas un animal interne → pas de blocage
$$;

-- Données existantes : reproductrices actives de moins de 12 mois.
CREATE TEMP TABLE _reproductrices_trop_jeunes AS
SELECT a.id, a.nom, a.uid_eleveur, a.date_naissance
  FROM public.animaux a
 WHERE a.destination = 'reproducteur'
   AND public.pm_reproductrice_trop_jeune(a.sexe, a.date_naissance::date);

UPDATE public.animaux a
   SET destination = 'futur_reproducteur'
  FROM _reproductrices_trop_jeunes t
 WHERE a.id = t.id;

-- Rapport : femelles reclassées en futures reproductrices.
SELECT nom, date_naissance, uid_eleveur FROM _reproductrices_trop_jeunes ORDER BY uid_eleveur, nom;

-- ── 2. Retraité → animal de compagnie : date de retraite conservée ───────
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
  ELSIF NOT v_apres AND NEW.destination IN ('reproducteur', 'futur_reproducteur') THEN
    -- Retraite annulée : de nouveau en reproduction.
    NEW.date_retraite := NULL;
  END IF;
  RETURN NEW;
END $$;
