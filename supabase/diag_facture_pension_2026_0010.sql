-- Diagnostic (lecture seule) : facture 2026-0010, profil émetteur et lignes.
SELECT f.numero_affichage, f.profile_id AS emetteur_profile_id,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id = f.profile_id) AS emetteur,
       f.source_pension_entree_id, f.email_client
FROM factures f WHERE f.numero_affichage = '2026-0010';

SELECT l.ord, l.v ->> 'description' AS description, l.v ->> 'animalNom' AS animal, l.v ->> 'animalId' AS animal_id,
       l.v ->> 'animalIdentification' AS identification, l.v ->> 'pensionEntreeId' AS sejour, l.v -> 'animaux' AS animaux
FROM factures f, jsonb_array_elements(f.lignes) WITH ORDINALITY AS l(v, ord)
WHERE f.numero_affichage = '2026-0010'
ORDER BY l.ord;
