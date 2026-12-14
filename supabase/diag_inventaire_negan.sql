-- Diagnostic (lecture seule) : inventaire du Domaine de Négan — Natacha ne voit
-- que les croquettes, son employé voit aussi copeaux, désodorisant, lessive…
-- 1) Profils du compte de Natacha
SELECT id, profile_type, nom, is_main FROM user_profiles
 WHERE uid = (SELECT uid FROM user_profiles WHERE nom ILIKE '%Négan%' OR nom ILIKE '%Negan%' LIMIT 1)
 ORDER BY is_main DESC;

-- 2) Articles d'inventaire du compte, par profil de rattachement
SELECT i.nom, i.categorie, i.quantite, i.eleveur_profile_id,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id = i.eleveur_profile_id) AS profil,
       i.created_at
  FROM inventaire_items i
 WHERE i.uid_eleveur = (SELECT uid FROM user_profiles WHERE nom ILIKE '%Négan%' OR nom ILIKE '%Negan%' LIMIT 1)
 ORDER BY i.eleveur_profile_id NULLS FIRST, i.nom;

-- 3) Ce que voit l'employé : profil d'employeur enregistré sur sa fiche
SELECT e.prenom, e.nom, e.eleveur_profile_id,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id = e.eleveur_profile_id) AS employeur
  FROM employes e
 WHERE e.uid_eleveur = (SELECT uid FROM user_profiles WHERE nom ILIKE '%Négan%' OR nom ILIKE '%Negan%' LIMIT 1) AND e.actif;
