-- Administration — doublons de fiches animaux et fusion.
--  * pm_admin_doublons_animaux() : groupes de fiches suspectes — même n°
--    d'identification (sûr), ou même nom + même date de naissance sur le même
--    compte quand une fiche n'a pas de puce (à vérifier).
--  * pm_admin_refs_animal(id) : ce qui est rattaché à une fiche (table,
--    colonne, nombre) — aperçu avant fusion.
--  * pm_admin_fusionner_animaux(garder, supprimer) : tout ce qui pointe vers
--    la fiche supprimée passe sur la fiche gardée (colonnes *animal_id,
--    male_id, listes *animal_ids / animaux_ids, trouvées dans le schéma : rien
--    d'oublié si une table est ajoutée), les champs vides de la fiche gardée
--    sont complétés, puis le doublon est supprimé. Une ligne qui ferait
--    doublon sur la fiche gardée (même propriétaire, même accès…) est
--    supprimée. Tout ou rien (une erreur annule la fusion).
-- Réservé au serveur (service_role) : routes /api/admin/animaux/doublons.
-- À passer après migration_puce_unique.sql.
BEGIN;

CREATE OR REPLACE FUNCTION public.pm_admin_colonnes_animal()
RETURNS TABLE (tbl text, col text, typ text, tableau boolean)
LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT DISTINCT cl.relname::text, a.attname::text, format_type(a.atttypid, a.atttypmod), t.typcategory = 'A'
    FROM pg_attribute a
    JOIN pg_class cl ON cl.oid = a.attrelid AND cl.relkind IN ('r', 'p')
    JOIN pg_namespace n ON n.oid = cl.relnamespace AND n.nspname = 'public'
    JOIN pg_type t ON t.oid = a.atttypid
   WHERE a.attnum > 0 AND NOT a.attisdropped AND a.attgenerated = ''
     AND cl.relname <> 'animaux'
     AND (
       (t.typcategory <> 'A' AND format_type(a.atttypid, a.atttypmod) IN ('text', 'uuid', 'character varying')
         AND (a.attname LIKE '%animal\_id' OR a.attname = 'male_id'))
       OR (t.typcategory = 'A' AND (a.attname LIKE '%animal\_ids' OR a.attname = 'animaux_ids'))
     );
$$;

CREATE OR REPLACE FUNCTION public.pm_admin_doublons_animaux()
RETURNS TABLE (cle text, motif text, ids text[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT 'puce:' || k, 'identification', array_agg(id ORDER BY created_at)
    FROM (SELECT id, created_at, pm_puce_norm(identification) AS k FROM animaux
           WHERE length(coalesce(pm_puce_norm(identification), '')) >= 6) x
   GROUP BY k HAVING count(*) > 1
  UNION ALL
  SELECT 'nom:' || coalesce(uid_eleveur, '') || ':' || lower(trim(nom)) || ':' || date_naissance::date,
         'nom_naissance', array_agg(id ORDER BY created_at)
    FROM animaux
   WHERE date_naissance IS NOT NULL AND nullif(trim(coalesce(nom, '')), '') IS NOT NULL
   GROUP BY uid_eleveur, lower(trim(nom)), date_naissance::date
  HAVING count(*) > 1
     AND bool_or(length(coalesce(pm_puce_norm(identification), '')) < 6)
     AND count(DISTINCT pm_puce_norm(identification)) FILTER (WHERE length(coalesce(pm_puce_norm(identification), '')) >= 6) <= 1;
$$;

CREATE OR REPLACE FUNCTION public.pm_admin_refs_animal(p_id text)
RETURNS TABLE (tbl text, col text, nb bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE c record; v bigint;
BEGIN
  FOR c IN SELECT * FROM pm_admin_colonnes_animal() ORDER BY 1, 2 LOOP
    IF c.tableau THEN
      EXECUTE format('SELECT count(*) FROM %I WHERE $1 = ANY(%I::text[])', c.tbl, c.col) INTO v USING p_id;
    ELSE
      EXECUTE format('SELECT count(*) FROM %I WHERE %I::text = $1', c.tbl, c.col) INTO v USING p_id;
    END IF;
    IF v > 0 THEN tbl := c.tbl; col := c.col; nb := v; RETURN NEXT; END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.pm_admin_fusionner_animaux(p_garder text, p_supprimer text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  c record; r record;
  v_s jsonb;
  v_deplaces int := 0; v_doublons int := 0; v_champs int := 0; v_n int;
BEGIN
  IF p_garder IS NULL OR p_supprimer IS NULL OR p_garder = p_supprimer THEN
    RAISE EXCEPTION 'Deux fiches différentes sont nécessaires.' USING ERRCODE = 'P0001';
  END IF;
  SELECT to_jsonb(a) INTO v_s FROM animaux a WHERE a.id = p_supprimer;
  IF v_s IS NULL OR NOT EXISTS (SELECT 1 FROM animaux WHERE id = p_garder) THEN
    RAISE EXCEPTION 'Fiche introuvable.' USING ERRCODE = 'P0001';
  END IF;

  -- 1. Tout ce qui pointe vers le doublon passe sur la fiche gardée.
  FOR c IN SELECT * FROM pm_admin_colonnes_animal() LOOP
    IF c.tableau THEN
      EXECUTE format('UPDATE %I SET %I = array_replace(%I::text[], $1, $2)::%s WHERE $1 = ANY(%I::text[])',
                     c.tbl, c.col, c.col, c.typ, c.col) USING p_supprimer, p_garder;
      GET DIAGNOSTICS v_n = ROW_COUNT; v_deplaces := v_deplaces + v_n;
    ELSE
      FOR r IN EXECUTE format('SELECT ctid AS t FROM %I WHERE %I::text = $1', c.tbl, c.col) USING p_supprimer LOOP
        BEGIN
          EXECUTE format('UPDATE %I SET %I = $1::%s WHERE ctid = $2', c.tbl, c.col, c.typ) USING p_garder, r.t;
          v_deplaces := v_deplaces + 1;
        EXCEPTION WHEN unique_violation THEN
          -- Même ligne déjà présente sur la fiche gardée : celle du doublon disparaît.
          EXECUTE format('DELETE FROM %I WHERE ctid = $1', c.tbl) USING r.t;
          v_doublons := v_doublons + 1;
        END;
      END LOOP;
    END IF;
  END LOOP;

  -- 2. Champs vides de la fiche gardée complétés par ceux du doublon (la puce
  --    du doublon est d'abord libérée : une puce = une fiche).
  UPDATE animaux SET identification = NULL WHERE id = p_supprimer;
  FOR c IN
    SELECT a.attname::text AS col FROM pg_attribute a
     WHERE a.attrelid = 'public.animaux'::regclass AND a.attnum > 0 AND NOT a.attisdropped AND a.attgenerated = ''
       AND a.attname NOT IN ('id', 'created_at', 'updated_at')
  LOOP
    IF v_s ? c.col AND nullif(v_s ->> c.col, '') IS NOT NULL THEN
      EXECUTE format('UPDATE animaux SET %1$I = (jsonb_populate_record(NULL::animaux, $1)).%1$I
                       WHERE id = $2 AND (%1$I IS NULL OR %1$I::text = '''')', c.col) USING v_s, p_garder;
      GET DIAGNOSTICS v_n = ROW_COUNT; v_champs := v_champs + v_n;
    END IF;
  END LOOP;

  -- 3. Le doublon disparaît.
  DELETE FROM animaux WHERE id = p_supprimer;
  RETURN jsonb_build_object('deplaces', v_deplaces, 'lignes_en_double_supprimees', v_doublons, 'champs_completes', v_champs);
END $$;

REVOKE EXECUTE ON FUNCTION public.pm_admin_colonnes_animal() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.pm_admin_doublons_animaux() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.pm_admin_refs_animal(text) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.pm_admin_fusionner_animaux(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pm_admin_colonnes_animal() TO service_role;
GRANT EXECUTE ON FUNCTION public.pm_admin_doublons_animaux() TO service_role;
GRANT EXECUTE ON FUNCTION public.pm_admin_refs_animal(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.pm_admin_fusionner_animaux(text, text) TO service_role;

COMMIT;
