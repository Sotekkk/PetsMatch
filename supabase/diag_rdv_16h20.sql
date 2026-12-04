-- Diagnostic (lecture seule) : RDV vétérinaire du 04/12/2026 à 16 h 20, sans rappel.
-- 1) Dans la table des RDV (pris auprès d'un pro inscrit)
SELECT r.id, r.statut, r.date_heure AT TIME ZONE 'Europe/Paris' AS heure_paris, r.motif,
       r.client_uid, r.client_profile_id, r.pro_uid, r.pro_profile_id,
       (SELECT profile_type || ' : ' || coalesce(nom, firstname) FROM user_profiles WHERE id::text = r.pro_profile_id::text) AS pro,
       r.reminder_24h_sent, r.reminder_1h_sent, r.reminder_30min_sent
FROM rdv r
WHERE r.date_heure >= '2026-12-04 00:00+01' AND r.date_heure < '2026-12-05 00:00+01'
ORDER BY r.date_heure;

-- 2) Dans l'agenda (événements saisis à la main ou créés par un RDV)
SELECT e.id, e.titre, e.type, e.date_debut AT TIME ZONE 'Europe/Paris' AS heure_paris, e.uid, e.profile_id, e.rdv_id
FROM agenda_events e
WHERE e.date_debut >= '2026-12-04 00:00+01' AND e.date_debut < '2026-12-05 00:00+01'
ORDER BY e.date_debut;
