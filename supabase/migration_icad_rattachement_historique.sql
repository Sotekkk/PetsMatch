-- Import I-CAD, historique complet : un animal cédé dont la fiche a déjà été
-- créée sur PetsMatch par son nouveau propriétaire (particulier) n'est pas
-- recréé — l'élevage / l'association qui importe est rattaché à SA fiche :
--  * propriété passée (entrée → date de cession) : l'animal figure dans les
--    cédés du profil qui importe ;
--  * accès « identité » (animal_access statut 'identite') : nom, puce, photo,
--    jamais le carnet de santé.
-- Contrôles : même n° d'identification (pm_puce_norm), un seul animal, le
-- propriétaire actuel est un particulier, et son nom figure dans le nom de
-- l'acquéreur déclaré à I-CAD. La fiche du particulier n'est pas modifiée.
-- À passer après migration_puce_unique.sql.
BEGIN;

CREATE OR REPLACE FUNCTION public.pm_nom_cmp(p text)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT regexp_replace(lower(translate(coalesce(p, ''),
    'àâäáãéèêëíìîïóòôöõúùûüçñÀÂÄÁÃÉÈÊËÍÌÎÏÓÒÔÖÕÚÙÛÜÇÑ', 'aaaaaeeeeiiiiooooouuuucnaaaaaeeeeiiiiooooouuuucn')), '[^a-z]+', ' ', 'g');
$$;

CREATE OR REPLACE FUNCTION public.pm_icad_rattacher_historique(
  p_identification text, p_profile uuid, p_date_entree date, p_date_cession date, p_acquereur text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_uid text := auth.jwt() ->> 'sub';
  v_type text;
  v_animal text;
  v_nb int;
  v_owner_uid text;
  v_owner_pid uuid;
  v_owner_type text;
  v_nom text;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Connexion requise.' USING ERRCODE = '42501'; END IF;
  SELECT profile_type INTO v_type FROM user_profiles WHERE id = p_profile AND uid = v_uid;
  IF v_type IS NULL OR v_type NOT IN ('eleveur', 'association') THEN
    RAISE EXCEPTION 'Profil élevage ou association requis.' USING ERRCODE = '42501';
  END IF;
  IF p_date_cession IS NULL THEN RAISE EXCEPTION 'Date de cession manquante.' USING ERRCODE = 'P0001'; END IF;
  IF length(coalesce(pm_puce_norm(p_identification), '')) < 6 THEN
    RAISE EXCEPTION 'Identification invalide.' USING ERRCODE = 'P0001';
  END IF;

  SELECT count(*), min(a.id) INTO v_nb, v_animal FROM animaux a
   WHERE pm_puce_norm(a.identification) = pm_puce_norm(p_identification);
  IF v_nb = 0 THEN RAISE EXCEPTION 'Aucune fiche avec ce numéro.' USING ERRCODE = 'P0001'; END IF;
  IF v_nb > 1 THEN RAISE EXCEPTION 'Plusieurs fiches portent ce numéro : rattachement impossible.' USING ERRCODE = 'P0001'; END IF;

  -- Déjà rattaché (import relancé) : rien de plus.
  IF EXISTS (SELECT 1 FROM animaux_proprietes WHERE animal_id = v_animal AND uid_proprio = v_uid) THEN
    RETURN v_animal;
  END IF;

  SELECT p.uid_proprio, p.profile_id_proprio INTO v_owner_uid, v_owner_pid
    FROM animaux_proprietes p
   WHERE p.animal_id = v_animal AND p.date_fin IS NULL AND p.statut = 'actif'
   ORDER BY (p.role_proprio = 'principal') DESC, p.date_debut DESC NULLS LAST LIMIT 1;
  IF v_owner_uid IS NULL THEN
    SELECT coalesce(a.uid_proprietaire, a.uid_eleveur), a.profile_id INTO v_owner_uid, v_owner_pid FROM animaux a WHERE a.id = v_animal;
  END IF;
  IF v_owner_uid IS NULL OR v_owner_uid = v_uid THEN
    RAISE EXCEPTION 'Propriétaire actuel introuvable.' USING ERRCODE = 'P0001';
  END IF;

  SELECT up.profile_type, coalesce(nullif(trim(up.lastname), ''), nullif(trim(u.lastname), ''))
    INTO v_owner_type, v_nom
    FROM users u
    LEFT JOIN user_profiles up ON up.id = coalesce(v_owner_pid,
      (SELECT x.id FROM user_profiles x WHERE x.uid = v_owner_uid AND x.is_main LIMIT 1))
   WHERE u.uid = v_owner_uid;
  IF coalesce(v_owner_type, 'particulier') <> 'particulier' THEN
    RAISE EXCEPTION 'La fiche appartient à un professionnel ou un élevage : rattachement impossible.' USING ERRCODE = 'P0001';
  END IF;
  IF v_nom IS NULL OR position(' ' || trim(pm_nom_cmp(v_nom)) || ' ' IN ' ' || pm_nom_cmp(p_acquereur) || ' ') = 0 THEN
    RAISE EXCEPTION 'Le propriétaire de la fiche ne correspond pas à l''acquéreur déclaré à I-CAD.' USING ERRCODE = 'P0001';
  END IF;

  INSERT INTO animaux_proprietes (animal_id, uid_proprio, profile_id_proprio, date_debut, date_fin, role_proprio, statut)
  VALUES (v_animal, v_uid, p_profile, coalesce(p_date_entree, p_date_cession), p_date_cession, 'principal', 'actif')
  ON CONFLICT (animal_id, uid_proprio) DO NOTHING;

  IF NOT EXISTS (SELECT 1 FROM animal_access WHERE animal_id = v_animal AND pro_profile_id = p_profile) THEN
    INSERT INTO animal_access (animal_id, pro_profile_id, granted_by_profile_id, permissions, statut, granted_at)
    VALUES (v_animal, p_profile, coalesce(v_owner_pid, p_profile), '{read_basic}', 'identite', now());
  END IF;
  RETURN v_animal;
END $$;

GRANT EXECUTE ON FUNCTION public.pm_icad_rattacher_historique(text, uuid, date, date, text) TO anon, authenticated;

COMMIT;
