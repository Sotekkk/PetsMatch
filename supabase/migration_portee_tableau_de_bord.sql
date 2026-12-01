-- ══════════════════════════════════════════════════════════════════════════
-- Tableau de bord d'une portée (01/12/2026)
-- ══════════════════════════════════════════════════════════════════════════
-- Une portée reste un regroupement d'animaux (animaux.portee_id). Ce qui est
-- propre à la portée, et n'appartient à aucun chiot en particulier :
--   • portees              : photo de la portée, seuils d'alerte des pesées ;
--   • portee_observations  : journal (catégorie, commentaire, chiots, photos) ;
--   • portee_alimentation  : alimentation et sevrage — une ligne par
--                            changement (historique conservé, la plus
--                            récente fait foi), jamais modifiée.
-- Pesées et soins restent dans le carnet de chaque chiot (poids, vermifuges,
-- vaccinations…) : source unique, sans doublon.
-- Droits : ceux du carnet de santé d'au moins un chiot de la portée
-- (éleveur, cogérant, employé ; écriture : « Carnet de santé » ou
-- « Animaux ») — public.can_access_animal_health.
-- Site : website/src/app/mes-animaux/portee/[pid] · appli : portee_dashboard_page.dart
-- ══════════════════════════════════════════════════════════════════════════

BEGIN;

CREATE OR REPLACE FUNCTION public.pm_portee_acces(p_portee_id text, p_write boolean DEFAULT false)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM animaux a
     WHERE a.portee_id = p_portee_id
       AND public.can_access_animal_health(a.id, (auth.jwt() ->> 'sub'), p_write)
  );
$function$;
GRANT EXECUTE ON FUNCTION public.pm_portee_acces(text, boolean) TO anon, authenticated;

-- Suppression : titulaire de l'élevage ou cogérant (comme le carnet).
CREATE OR REPLACE FUNCTION public.pm_portee_titulaire(p_portee_id text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM animaux a
     WHERE a.portee_id = p_portee_id
       AND (a.uid_eleveur = (auth.jwt() ->> 'sub')
         OR EXISTS (SELECT 1 FROM elevage_cogerants c
                     WHERE c.uid_gerant = a.uid_eleveur AND c.uid_cogerant = (auth.jwt() ->> 'sub')
                       AND c.statut = 'actif' AND c.date_fin IS NULL))
  );
$function$;
GRANT EXECUTE ON FUNCTION public.pm_portee_titulaire(text) TO anon, authenticated;

-- Auteur : toujours la personne connectée (jamais choisi par l'écran).
CREATE OR REPLACE FUNCTION public.pm_portee_auteur()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.auteur_uid := coalesce(auth.jwt() ->> 'sub', NEW.auteur_uid);
    NEW.created_at := now();
  ELSE
    NEW.auteur_uid := OLD.auteur_uid;
    NEW.created_at := OLD.created_at;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$function$;

-- ── portees ───────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.portees (
  portee_id              text PRIMARY KEY,
  photo_url              text,
  -- Pesées : gain journalier (% du poids) sous ce seuil = stagnation ;
  -- perte au-delà de ce % = perte ; pas de pesée depuis N jours = manquante.
  seuil_stagnation_pct   numeric NOT NULL DEFAULT 1,
  seuil_perte_pct        numeric NOT NULL DEFAULT 0,
  delai_pesee_jours      integer NOT NULL DEFAULT 3,
  auteur_uid             text,
  created_at             timestamptz NOT NULL DEFAULT now(),
  updated_at             timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.portees ENABLE ROW LEVEL SECURITY;
DROP TRIGGER IF EXISTS trg_portees_auteur ON public.portees;
CREATE TRIGGER trg_portees_auteur BEFORE INSERT OR UPDATE ON public.portees
  FOR EACH ROW EXECUTE FUNCTION public.pm_portee_auteur();

-- ── portee_observations ───────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.portee_observations (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  portee_id    text NOT NULL,
  date         date NOT NULL DEFAULT current_date,
  categorie    text NOT NULL DEFAULT 'generale',
  commentaire  text NOT NULL,
  animaux_ids  text[] NOT NULL DEFAULT '{}',
  photos       text[] NOT NULL DEFAULT '{}',
  auteur_uid   text,
  auteur_nom   text,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_portee_observations_portee ON public.portee_observations (portee_id, date DESC);
ALTER TABLE public.portee_observations ENABLE ROW LEVEL SECURITY;
DROP TRIGGER IF EXISTS trg_portee_observations_auteur ON public.portee_observations;
CREATE TRIGGER trg_portee_observations_auteur BEFORE INSERT OR UPDATE ON public.portee_observations
  FOR EACH ROW EXECUTE FUNCTION public.pm_portee_auteur();

-- ── portee_alimentation ───────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.portee_alimentation (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  portee_id               text NOT NULL,
  date_effet              date NOT NULL DEFAULT current_date,
  -- maternel | complementaire | artificiel | sevrage | solide
  mode                    text NOT NULL,
  date_debut_sevrage      date,
  aliment                 text,
  frequence               text,
  quantites               text,
  complements             text,
  observations_digestives text,
  auteur_uid              text,
  auteur_nom              text,
  created_at              timestamptz NOT NULL DEFAULT now(),
  updated_at              timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_portee_alimentation_portee ON public.portee_alimentation (portee_id, date_effet DESC, created_at DESC);
ALTER TABLE public.portee_alimentation ENABLE ROW LEVEL SECURITY;
DROP TRIGGER IF EXISTS trg_portee_alimentation_auteur ON public.portee_alimentation;
CREATE TRIGGER trg_portee_alimentation_auteur BEFORE INSERT OR UPDATE ON public.portee_alimentation
  FOR EACH ROW EXECUTE FUNCTION public.pm_portee_auteur();

-- ── Politiques ────────────────────────────────────────────────────────────
DO $$
DECLARE
  t text;
  pol record;
BEGIN
  FOREACH t IN ARRAY ARRAY['portees', 'portee_observations', 'portee_alimentation']
  LOOP
    FOR pol IN EXECUTE format('SELECT policyname FROM pg_policies WHERE schemaname = ''public'' AND tablename = %L', t)
    LOOP
      EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', pol.policyname, t);
    END LOOP;
    EXECUTE format($f$CREATE POLICY "%1$s_select" ON public.%1$I FOR SELECT
      USING (public.pm_portee_acces(portee_id, false))$f$, t);
    EXECUTE format($f$CREATE POLICY "%1$s_insert" ON public.%1$I FOR INSERT
      WITH CHECK (public.pm_portee_acces(portee_id, true))$f$, t);
  END LOOP;
END $$;

-- Réglages de la portée : toute personne autorisée en écriture.
CREATE POLICY portees_update ON public.portees FOR UPDATE
  USING (public.pm_portee_acces(portee_id, true)) WITH CHECK (public.pm_portee_acces(portee_id, true));
-- Observation : corrigée par son auteur ; supprimée par son auteur ou le titulaire.
CREATE POLICY portee_observations_update ON public.portee_observations FOR UPDATE
  USING (auteur_uid = (auth.jwt() ->> 'sub') AND public.pm_portee_acces(portee_id, true))
  WITH CHECK (auteur_uid = (auth.jwt() ->> 'sub') AND public.pm_portee_acces(portee_id, true));
CREATE POLICY portee_observations_delete ON public.portee_observations FOR DELETE
  USING ((auteur_uid = (auth.jwt() ->> 'sub') AND public.pm_portee_acces(portee_id, true))
         OR public.pm_portee_titulaire(portee_id));
-- Alimentation : historique — pas de modification ; ligne saisie par erreur
-- supprimée par son auteur ou le titulaire.
CREATE POLICY portee_alimentation_delete ON public.portee_alimentation FOR DELETE
  USING ((auteur_uid = (auth.jwt() ->> 'sub') AND public.pm_portee_acces(portee_id, true))
         OR public.pm_portee_titulaire(portee_id));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.portees, public.portee_observations, public.portee_alimentation TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;

-- Vérification
SELECT tablename, policyname FROM pg_policies
 WHERE tablename IN ('portees', 'portee_observations', 'portee_alimentation') ORDER BY 1, 2;

-- Retour arrière :
-- DROP TABLE IF EXISTS public.portee_alimentation, public.portee_observations, public.portees;
-- DROP FUNCTION IF EXISTS public.pm_portee_auteur(), public.pm_portee_titulaire(text), public.pm_portee_acces(text, boolean);
