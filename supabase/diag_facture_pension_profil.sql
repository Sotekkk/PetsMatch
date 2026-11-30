-- Diagnostic (lecture seule) : facture de pension Aiko / Clementine rangée sur
-- le mauvais profil client, identifications manquantes.

-- 1) Les séjours facturés ensemble, leur fiche et la demande de séjour
SELECT e.id AS sejour, e.animal_nom, e.animal_id, e.puce AS puce_sejour, e.proprietaire_nom,
       a.identification AS identification_fiche, a.profile_id AS fiche_profile_id,
       d.client_uid AS demande_uid, d.client_profile_id AS demande_profile,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id = d.client_profile_id) AS demande_profil
FROM pension_entrees e
LEFT JOIN animaux a ON a.id = e.animal_id
LEFT JOIN pension_demandes d ON d.entree_id = e.id OR d.essai_entree_id = e.id
WHERE e.animal_nom ILIKE ANY (ARRAY['%aiko%', '%clementine%', '%clémentine%'])
ORDER BY e.date_entree DESC
LIMIT 10;

-- 2) Propriétaires actifs de ces animaux (profil exact)
SELECT p.animal_id, an.nom, p.uid_proprio, p.profile_id_proprio, p.role_proprio,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id = p.profile_id_proprio) AS profil
FROM animaux_proprietes p
JOIN animaux an ON an.id = p.animal_id
WHERE p.date_fin IS NULL AND an.nom ILIKE ANY (ARRAY['%aiko%', '%clementine%', '%clémentine%']);

-- 3) La facture émise : client et lignes
SELECT f.numero_affichage, f.created_at, f.nom_client, f.client_uid, f.client_profile_id,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id = f.client_profile_id) AS profil_client,
       jsonb_path_query_array(f.lignes, '$[*].animalIdentification') AS identifications
FROM factures f
WHERE f.source_pension_entree_id IN (
  SELECT id FROM pension_entrees WHERE animal_nom ILIKE ANY (ARRAY['%aiko%', '%clementine%', '%clémentine%']))
ORDER BY f.created_at DESC
LIMIT 5;
