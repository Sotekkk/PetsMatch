-- Réparation : articles d'inventaire créés par un employé dont la fiche n'avait
-- pas le profil de l'employeur → rattachés au profil de l'employé (ou à aucun),
-- invisibles pour l'élevage (cas du Domaine de Négan, 14/12/2026).
-- Seulement pour un compte qui n'a QU'UN profil pro (élevage ou association) :
-- aucun doute sur le profil à rattacher.

-- 0) Aperçu : articles à rattacher et fiches d'employés à compléter
WITH pro AS (
  SELECT uid, min(id::text)::uuid AS pid FROM user_profiles
   WHERE profile_type IN ('eleveur', 'association') GROUP BY uid HAVING count(*) = 1
)
SELECT 'article' AS quoi, i.nom AS libelle, i.uid_eleveur, i.eleveur_profile_id AS actuel, pro.pid AS nouveau
  FROM inventaire_items i JOIN pro ON pro.uid = i.uid_eleveur
 WHERE i.eleveur_profile_id IS NULL
    OR NOT EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = i.eleveur_profile_id AND up.uid = i.uid_eleveur)
UNION ALL
SELECT 'fiche employé', coalesce(e.prenom || ' ' || e.nom, e.uid_employe), e.uid_eleveur, e.eleveur_profile_id, pro.pid
  FROM employes e JOIN pro ON pro.uid = e.uid_eleveur
 WHERE e.eleveur_profile_id IS NULL AND e.actif;

-- 1) Réparation
BEGIN;
WITH pro AS (
  SELECT uid, min(id::text)::uuid AS pid FROM user_profiles
   WHERE profile_type IN ('eleveur', 'association') GROUP BY uid HAVING count(*) = 1
)
UPDATE inventaire_items i SET eleveur_profile_id = pro.pid
  FROM pro WHERE pro.uid = i.uid_eleveur
   AND (i.eleveur_profile_id IS NULL
        OR NOT EXISTS (SELECT 1 FROM user_profiles up WHERE up.id = i.eleveur_profile_id AND up.uid = i.uid_eleveur));
WITH pro AS (
  SELECT uid, min(id::text)::uuid AS pid FROM user_profiles
   WHERE profile_type IN ('eleveur', 'association') GROUP BY uid HAVING count(*) = 1
)
UPDATE employes e SET eleveur_profile_id = pro.pid
  FROM pro WHERE pro.uid = e.uid_eleveur AND e.eleveur_profile_id IS NULL AND e.actif;
COMMIT;
