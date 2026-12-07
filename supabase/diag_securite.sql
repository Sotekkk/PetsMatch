-- Contrôle de sécurité (lecture seule) — à lancer en prod.
-- 1) Tables sans règles d'accès activées (doit être vide)
SELECT 'TABLE SANS RLS' AS alerte, c.relname AS objet
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname = 'public' AND c.relkind = 'r' AND NOT c.relrowsecurity
UNION ALL
-- 2) Coordonnées lisibles par un visiteur non connecté (doit être vide)
SELECT 'COLONNE PRIVEE LISIBLE', table_name || '.' || column_name
  FROM information_schema.columns
 WHERE table_schema = 'public' AND table_name IN ('users', 'user_profiles')
   AND column_name IN ('email', 'phone_number', 'phone', 'telephone', 'rue', 'code_postal', 'email_contact', 'adress', 'fcm_token')
   AND has_column_privilege('anon', 'public.' || table_name, column_name, 'SELECT')
UNION ALL
-- 3) Fonctions d'administration appelables par un compte ordinaire (doit être vide)
SELECT 'FONCTION ADMIN OUVERTE', p.proname
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND p.proname IN ('pm_admin_doublons_animaux', 'pm_admin_refs_animal', 'pm_admin_fusionner_animaux',
                     'pm_creneaux_recurrences_etendre_tout', 'pm_creneaux_recurrence_generer')
   AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR has_function_privilege('authenticated', p.oid, 'EXECUTE'))
UNION ALL
-- 4) Règles d'accès présentes sur les tables récentes (doit être vide)
SELECT 'TABLE RECENTE SANS REGLE', t
  FROM unnest(ARRAY['creneaux_recurrence', 'pension_demandes']) t
 WHERE NOT EXISTS (SELECT 1 FROM pg_policies WHERE tablename = t);
