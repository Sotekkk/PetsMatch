-- Créneaux « sans fin » : contrôles ajoutés à pm_creneaux_recurrence_definir
-- (revue de sécurité du 07/12). Le praticien doit être soi-même ou un employé
-- actif de son profil ; la salle doit appartenir à sa clinique. Sinon refus.
-- Remplace la fonction de migration_creneaux_recurrence.sql (même signature).
BEGIN;

CREATE OR REPLACE FUNCTION public.pm_creneaux_recurrence_definir(
  p_pro_profile_id text, p_praticien uuid, p_salle uuid, p_semaine jsonb, p_depuis date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_uid text := auth.jwt() ->> 'sub'; v_id uuid; v_n int;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Connexion requise.' USING ERRCODE = '42501'; END IF;
  IF p_pro_profile_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM user_profiles WHERE id::text = p_pro_profile_id AND uid = v_uid) THEN
    RAISE EXCEPTION 'Profil inconnu.' USING ERRCODE = '42501';
  END IF;
  -- Praticien : soi-même, ou employé actif du profil.
  IF p_praticien IS NOT NULL AND NOT EXISTS (SELECT 1 FROM user_profiles WHERE id = p_praticien AND uid = v_uid)
     AND NOT EXISTS (SELECT 1 FROM employes e WHERE e.employe_profile_id = p_praticien AND e.actif
                       AND e.uid_eleveur = v_uid AND (p_pro_profile_id IS NULL OR e.eleveur_profile_id::text = p_pro_profile_id)) THEN
    RAISE EXCEPTION 'Praticien inconnu pour ce profil.' USING ERRCODE = '42501';
  END IF;
  -- Salle : de sa clinique.
  IF p_salle IS NOT NULL AND NOT EXISTS (SELECT 1 FROM salles_clinique s JOIN user_profiles up ON up.id = s.clinique_profile_id
                                          WHERE s.id = p_salle AND up.uid = v_uid) THEN
    RAISE EXCEPTION 'Salle inconnue pour ce profil.' USING ERRCODE = '42501';
  END IF;
  IF jsonb_typeof(p_semaine) <> 'array' OR jsonb_array_length(p_semaine) = 0 THEN
    RAISE EXCEPTION 'Semaine type vide.' USING ERRCODE = 'P0001';
  END IF;
  DELETE FROM creneaux_pro c USING creneaux_recurrence r
   WHERE c.recurrence_id = r.id AND r.actif AND r.pro_uid = v_uid
     AND r.pro_profile_id IS NOT DISTINCT FROM p_pro_profile_id AND r.praticien_profile_id IS NOT DISTINCT FROM p_praticien
     AND c.statut = 'disponible' AND c.date >= greatest(p_depuis, current_date);
  UPDATE creneaux_recurrence SET actif = false, updated_at = now()
   WHERE actif AND pro_uid = v_uid AND pro_profile_id IS NOT DISTINCT FROM p_pro_profile_id
     AND praticien_profile_id IS NOT DISTINCT FROM p_praticien;
  INSERT INTO creneaux_recurrence (pro_uid, pro_profile_id, praticien_profile_id, salle_id, semaine, depuis)
  VALUES (v_uid, p_pro_profile_id, p_praticien, p_salle, p_semaine, greatest(p_depuis, current_date))
  RETURNING id INTO v_id;
  v_n := pm_creneaux_recurrence_generer(v_id, current_date + 365);
  RETURN jsonb_build_object('id', v_id, 'crees', v_n);
END $$;

GRANT EXECUTE ON FUNCTION public.pm_creneaux_recurrence_definir(text, uuid, uuid, jsonb, date) TO anon, authenticated;

COMMIT;
