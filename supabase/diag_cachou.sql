-- Diagnostic (lecture seule) : Cachou, fiche créée par un pro pour un client
-- sans appli, qui apparaît dans l'élevage.
SELECT a.id, a.nom, a.uid_eleveur, a.profile_id,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id = a.profile_id) AS profil_fiche,
       a.cree_par_pro_profile_id,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id = a.cree_par_pro_profile_id) AS cree_par,
       a.uid_proprietaire, a.uid_acquereur, a.is_association, a.statut
FROM animaux a
WHERE a.nom ILIKE 'cachou%';

SELECT p.animal_id, p.uid_proprio, p.profile_id_proprio, p.role_proprio, p.statut, p.date_debut, p.date_fin,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id = p.profile_id_proprio) AS profil
FROM animaux_proprietes p JOIN animaux a ON a.id = p.animal_id
WHERE a.nom ILIKE 'cachou%';

SELECT m.animal_id, m.type, m.date_mouvement, m.eleveur_profile_id,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id = m.eleveur_profile_id) AS profil
FROM registre_mouvements m JOIN animaux a ON a.id = m.animal_id
WHERE a.nom ILIKE 'cachou%';
