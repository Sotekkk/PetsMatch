# Collectes & solidarité (profil association) — spécification en attente

**Statut (19/12/2026)** : en attente du retour de HelloAsso sur l'accès partenaire à leur API.
Rien n'est développé ni passé en base. Ne pas lancer cette migration avant d'avoir :
1. la réponse de HelloAsso (accès partenaire, mire d'autorisation) ;
2. relu la partie connexion HelloAsso (voir « Points à revoir » ci-dessous).

## Ce que dit la documentation HelloAsso (lue le 19/12/2026, dev.helloasso.com)

- **Connexion des associations** : la méthode recommandée pour un partenaire est la **mire d'autorisation**
  (OAuth2 + PKCE, `auth.helloasso.com/authorize`, puis `POST /oauth2/token`) : chaque association lie son compte
  elle-même, le partenaire reçoit `access_token` (30 min) + `refresh_token` (30 jours, rotation ; sans
  rafraîchissement sur 30 jours la liaison est rompue). La clé API propre à l'association (client_id / secret)
  est déconseillée pour un partenaire ; la connexion par slug est dépréciée.
- **Montant collecté** : pas de champ « total » ; à calculer en sommant `amount` (centimes) des paiements
  `Authorized` (`GET /v5/organizations/{slug}/forms/{type}/{formSlug}/payments` ou `/payments`).
  `.../stats` donne `totalParticipant`.
- **Objectif financier** : non disponible dans l'API (`/public` n'a pas de montant cible) → saisi par
  l'association dans PetsMatch (`objectif_montant`), ce que prévoit la spécification.
- **Synchronisation** : webhooks partenaires (`PUT /v5/partners/me/api-notifications[/organizations/{slug}]`,
  types Order / Payment / Form / Organization), signature HMAC `x-ha-signature`, IP 51.138.206.200 (prod).
  Relances jusqu'à ~27 h. Compléter par une relecture périodique.
- **Sandbox** : helloasso-sandbox.com, `api.helloasso-sandbox.com`, association de test via
  auth.helloasso-sandbox.com/inscription, toolbox de vérification.
- **Données donateurs** : les paiements contiennent les coordonnées des payeurs → ne stocker que les montants.
- **Gratuit** ; conditions de l'API partenaire non documentées (demande de partenariat faite par le formulaire HelloAsso).

## Points à revoir avant de développer

1. **Connexion** : la table `helloasso_connexions` prévoit `client_id` + `client_secret_chiffre` de l'association.
   Si HelloAsso accorde l'accès partenaire, remplacer par la mire : stocker `refresh_token` (chiffré),
   `organization_slug`, date d'expiration, et rafraîchir avant 30 jours (Cloud Function).
2. **Synchronisation** : route serveur `/api/collectes/helloasso` (clé service) + réception des webhooks
   (vérifier signature et IP) + relecture quotidienne.
3. **Lien HelloAsso** : l'expression régulière du trigger impose `https://(www.)helloasso.com/associations/<asso>/<type>/<slug>` ;
   prévoir aussi le domaine sandbox pour les tests.
4. Revue de sécurité (diag_securite.sql) après passage : `helloasso_connexions` sans règle = fermée, voulu.

## Migration proposée par l'équipe (telle que transmise, non modifiée)

```sql
-- Collectes & solidarité (profil association) — site + appli.
--
-- Une association VÉRIFIÉE (profil association, statut_pro actif / validated)
-- publie gratuitement des campagnes de dons :
--   - financière : objectif en euros, lien HelloAsso de la campagne. Aucun
--     paiement ne transite par PetsMatch (bouton vers HelloAsso). Le montant
--     collecté n'est renseigné QUE par la synchronisation HelloAsso côté
--     serveur (/api/collectes/helloasso, clé service) : jamais saisi à la main,
--     sinon pas de jauge.
--   - matérielle : plusieurs besoins (désignation, quantité, unité), quantités
--     promises et reçues CALCULÉES à partir des participations (« Je
--     participe » du donateur, réception confirmée par l'association).
-- Statuts : brouillon → publiee ⇄ suspendue → cloturee. Une collecte dont la
-- date de fin est passée est affichée avec les collectes terminées.
-- Miroir écrans : website/src/lib/collectes.ts / lib/utils/collectes.dart.

BEGIN;

-- ── Association vérifiée ─────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.pm_association_verifiee(p_profile_id uuid, p_uid text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM user_profiles p
     WHERE p.id = p_profile_id AND p.uid = p_uid
       AND p.profile_type = 'association'
       AND p.statut_pro IN ('actif', 'validated'));
$$;
GRANT EXECUTE ON FUNCTION public.pm_association_verifiee(uuid, text) TO anon, authenticated;

-- ── Collectes ────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.collectes (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  uid                 text NOT NULL,              -- Firebase uid de l'association
  profile_id          uuid NOT NULL,              -- profil association
  nom_association     text,
  ville               text,
  type_collecte       text NOT NULL CHECK (type_collecte IN ('financiere', 'materielle')),
  titre               text NOT NULL,
  description         text,
  photos              text[] NOT NULL DEFAULT '{}',
  videos              text[] NOT NULL DEFAULT '{}',
  objectif_montant    numeric CHECK (objectif_montant IS NULL OR objectif_montant > 0),
  helloasso_url       text,
  -- Montant synchronisé depuis HelloAsso (serveur seulement), en euros.
  montant_collecte    numeric,
  montant_synchro_at  timestamptz,
  modalites           text[] NOT NULL DEFAULT '{}', -- depot | livraison | envoi
  modalites_details   text,
  date_fin            date,
  statut              text NOT NULL DEFAULT 'brouillon'
                        CHECK (statut IN ('brouillon', 'publiee', 'suspendue', 'cloturee')),
  masquee_moderation  boolean NOT NULL DEFAULT false,
  vues                integer NOT NULL DEFAULT 0,
  publiee_at          timestamptz,
  cloturee_at         timestamptz,
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_collectes_statut ON public.collectes (statut, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_collectes_profil ON public.collectes (profile_id);
CREATE INDEX IF NOT EXISTS idx_collectes_uid ON public.collectes (uid);

CREATE TABLE IF NOT EXISTS public.collecte_besoins (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  collecte_id          uuid NOT NULL REFERENCES public.collectes(id) ON DELETE CASCADE,
  designation          text NOT NULL,
  quantite_recherchee  numeric NOT NULL CHECK (quantite_recherchee > 0),
  unite                text,
  quantite_promise     numeric NOT NULL DEFAULT 0,  -- calculée
  quantite_recue       numeric NOT NULL DEFAULT 0,  -- calculée
  ordre                integer NOT NULL DEFAULT 0,
  created_at           timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_collecte_besoins_collecte ON public.collecte_besoins (collecte_id, ordre);

CREATE TABLE IF NOT EXISTS public.collecte_participations (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  collecte_id          uuid NOT NULL REFERENCES public.collectes(id) ON DELETE CASCADE,
  besoin_id            uuid NOT NULL REFERENCES public.collecte_besoins(id) ON DELETE CASCADE,
  donateur_uid         text NOT NULL,
  donateur_profile_id  uuid,
  donateur_nom         text,
  donateur_contact     text,
  quantite             numeric NOT NULL CHECK (quantite > 0),
  quantite_recue       numeric NOT NULL DEFAULT 0 CHECK (quantite_recue >= 0),
  message              text,
  -- promise | recue | annulee
  statut               text NOT NULL DEFAULT 'promise' CHECK (statut IN ('promise', 'recue', 'annulee')),
  created_at           timestamptz NOT NULL DEFAULT now(),
  recue_at             timestamptz
);
CREATE INDEX IF NOT EXISTS idx_collecte_participations_collecte ON public.collecte_participations (collecte_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_collecte_participations_besoin ON public.collecte_participations (besoin_id);
CREATE INDEX IF NOT EXISTS idx_collecte_participations_donateur ON public.collecte_participations (donateur_uid);

CREATE TABLE IF NOT EXISTS public.collectes_favoris (
  user_uid     text NOT NULL,
  collecte_id  uuid NOT NULL REFERENCES public.collectes(id) ON DELETE CASCADE,
  profile_id   uuid,
  created_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_uid, collecte_id)
);

-- Identifiants de l'API HelloAsso de l'association (chiffrés par le serveur).
-- RLS SANS aucune règle : illisible depuis l'appli et le site, seule la clé
-- service (routes /api) y accède.
CREATE TABLE IF NOT EXISTS public.helloasso_connexions (
  profile_id         uuid PRIMARY KEY,
  uid                text NOT NULL,
  client_id          text NOT NULL,
  client_secret_chiffre text NOT NULL,
  organisations      text[] NOT NULL DEFAULT '{}',  -- slugs autorisés
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.helloasso_connexions ENABLE ROW LEVEL SECURITY;

-- ── Garde-fous des collectes ─────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.pm_collecte_avant_ecriture()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  -- Clé service, ou mise à jour interne (vue comptée, masquage après signalements).
  v_serveur boolean := coalesce(auth.role(), '') = 'service_role'
                       OR coalesce(current_setting('pm.collecte_systeme', true), '') = '1';
BEGIN
  NEW.updated_at := now();
  -- Montant collecté : synchronisation HelloAsso (serveur) uniquement.
  IF NOT v_serveur THEN
    IF TG_OP = 'INSERT' THEN
      NEW.montant_collecte := NULL; NEW.montant_synchro_at := NULL;
      NEW.vues := 0; NEW.masquee_moderation := false;
    ELSE
      NEW.montant_collecte := OLD.montant_collecte;
      NEW.montant_synchro_at := OLD.montant_synchro_at;
      NEW.vues := OLD.vues;
      -- Lien HelloAsso changé : l'ancien montant ne vaut plus rien.
      IF NEW.helloasso_url IS DISTINCT FROM OLD.helloasso_url THEN
        NEW.montant_collecte := NULL; NEW.montant_synchro_at := NULL;
      END IF;
      -- Masquage par la modération : seul un admin le lève.
      IF NOT public.is_admin_uid(auth.jwt() ->> 'sub') THEN
        NEW.masquee_moderation := OLD.masquee_moderation;
      END IF;
    END IF;
  END IF;

  IF NEW.type_collecte = 'financiere' AND NEW.statut <> 'brouillon' THEN
    IF NEW.objectif_montant IS NULL THEN
      RAISE EXCEPTION 'COLLECTE_OBJECTIF: objectif financier requis.' USING ERRCODE = 'P0001';
    END IF;
    IF NEW.helloasso_url IS NULL OR NEW.helloasso_url !~* '^https://(www\.)?helloasso\.com/associations/[a-z0-9-]+/[a-z-]+/[a-z0-9-]+' THEN
      RAISE EXCEPTION 'COLLECTE_LIEN_HELLOASSO: lien HelloAsso de la campagne invalide.' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  IF NEW.statut = 'publiee' AND (TG_OP = 'INSERT' OR OLD.statut IS DISTINCT FROM 'publiee') THEN
    IF NOT v_serveur AND NOT public.pm_association_verifiee(NEW.profile_id, NEW.uid) THEN
      RAISE EXCEPTION 'COLLECTE_ASSOCIATION_NON_VERIFIEE: publication réservée aux associations vérifiées.'
        USING ERRCODE = 'P0001';
    END IF;
    NEW.publiee_at := coalesce(NEW.publiee_at, now());
  END IF;
  -- Une collecte clôturée ne repart pas (on en crée une nouvelle).
  IF TG_OP = 'UPDATE' AND OLD.statut = 'cloturee' AND NEW.statut <> 'cloturee' AND NOT v_serveur THEN
    RAISE EXCEPTION 'COLLECTE_CLOTUREE: une collecte clôturée ne peut pas être rouverte.' USING ERRCODE = 'P0001';
  END IF;
  IF NEW.statut = 'cloturee' THEN
    NEW.cloturee_at := coalesce(NEW.cloturee_at, now());
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_collecte_avant_ecriture ON public.collectes;
CREATE TRIGGER trg_collecte_avant_ecriture
  BEFORE INSERT OR UPDATE ON public.collectes
  FOR EACH ROW EXECUTE FUNCTION public.pm_collecte_avant_ecriture();

-- ── Progression des besoins : calculée depuis les participations ─────────
CREATE OR REPLACE FUNCTION public.pm_collecte_besoin_recalculer(p_besoin_id uuid)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  UPDATE collecte_besoins b SET
    quantite_promise = coalesce((SELECT sum(p.quantite) FROM collecte_participations p
                                  WHERE p.besoin_id = b.id AND p.statut <> 'annulee'), 0),
    quantite_recue   = coalesce((SELECT sum(p.quantite_recue) FROM collecte_participations p
                                  WHERE p.besoin_id = b.id AND p.statut = 'recue'), 0)
   WHERE b.id = p_besoin_id;
$$;

-- Les quantités promises / reçues ne se saisissent pas à la main.
CREATE OR REPLACE FUNCTION public.pm_collecte_besoin_avant_ecriture()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF pg_trigger_depth() > 1 THEN RETURN NEW; END IF;  -- recalcul
  IF TG_OP = 'INSERT' THEN
    NEW.quantite_promise := 0; NEW.quantite_recue := 0;
  ELSE
    NEW.quantite_promise := OLD.quantite_promise; NEW.quantite_recue := OLD.quantite_recue;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_collecte_besoin_avant_ecriture ON public.collecte_besoins;
CREATE TRIGGER trg_collecte_besoin_avant_ecriture
  BEFORE INSERT OR UPDATE ON public.collecte_besoins
  FOR EACH ROW EXECUTE FUNCTION public.pm_collecte_besoin_avant_ecriture();

-- Participation : contrôles (collecte en cours, besoin de la collecte,
-- quantité restante, droits du donateur / de l'association).
CREATE OR REPLACE FUNCTION public.pm_collecte_participation_avant()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_sub text := auth.jwt() ->> 'sub';
  v_serveur boolean := coalesce(auth.role(), '') = 'service_role';
  c collectes%ROWTYPE;
  b collecte_besoins%ROWTYPE;
  v_proprio boolean;
  v_deja numeric;
BEGIN
  SELECT * INTO c FROM collectes WHERE id = NEW.collecte_id;
  SELECT * INTO b FROM collecte_besoins WHERE id = NEW.besoin_id;
  IF c.id IS NULL OR b.id IS NULL OR b.collecte_id <> c.id OR c.type_collecte <> 'materielle' THEN
    RAISE EXCEPTION 'COLLECTE_BESOIN_INVALIDE: besoin introuvable pour cette collecte.' USING ERRCODE = 'P0001';
  END IF;
  v_proprio := v_serveur OR c.uid = v_sub;

  IF TG_OP = 'INSERT' THEN
    IF NOT v_proprio THEN
      -- Donateur : collecte en cours uniquement, promesse seulement.
      IF c.statut <> 'publiee' OR c.masquee_moderation OR (c.date_fin IS NOT NULL AND c.date_fin < current_date) THEN
        RAISE EXCEPTION 'COLLECTE_FERMEE: cette collecte n''accepte plus de participations.' USING ERRCODE = 'P0001';
      END IF;
      NEW.statut := 'promise'; NEW.quantite_recue := 0; NEW.recue_at := NULL;
    END IF;
  ELSE
    -- Les champs d'origine ne changent pas.
    NEW.collecte_id := OLD.collecte_id; NEW.besoin_id := OLD.besoin_id;
    NEW.donateur_uid := OLD.donateur_uid; NEW.donateur_profile_id := OLD.donateur_profile_id;
    IF NOT v_proprio THEN
      -- Donateur : il peut seulement annuler une promesse non reçue.
      IF OLD.statut <> 'promise' OR NEW.statut NOT IN ('promise', 'annulee') THEN
        RAISE EXCEPTION 'COLLECTE_PARTICIPATION_VERROUILLEE: participation déjà reçue.' USING ERRCODE = 'P0001';
      END IF;
      NEW.quantite_recue := 0; NEW.recue_at := NULL;
    END IF;
  END IF;

  IF NEW.statut = 'recue' THEN
    IF NEW.quantite_recue <= 0 THEN NEW.quantite_recue := NEW.quantite; END IF;
    NEW.recue_at := coalesce(NEW.recue_at, now());
  ELSIF NEW.statut <> 'recue' THEN
    NEW.quantite_recue := 0; NEW.recue_at := NULL;
  END IF;

  -- Promesse d'un donateur : jamais au-delà de ce qui reste à trouver.
  IF NOT v_proprio AND NEW.statut = 'promise' THEN
    SELECT coalesce(sum(quantite), 0) INTO v_deja FROM collecte_participations
     WHERE besoin_id = NEW.besoin_id AND statut <> 'annulee'
       AND id IS DISTINCT FROM NEW.id;
    IF NEW.quantite > b.quantite_recherchee - v_deja THEN
      RAISE EXCEPTION 'COLLECTE_QUANTITE_DEPASSEE: quantité supérieure au besoin restant.' USING ERRCODE = 'P0001';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_collecte_participation_avant ON public.collecte_participations;
CREATE TRIGGER trg_collecte_participation_avant
  BEFORE INSERT OR UPDATE ON public.collecte_participations
  FOR EACH ROW EXECUTE FUNCTION public.pm_collecte_participation_avant();

-- Après : progression recalculée + notifications.
CREATE OR REPLACE FUNCTION public.pm_collecte_participation_apres()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  r collecte_participations%ROWTYPE;
  c collectes%ROWTYPE;
  b collecte_besoins%ROWTYPE;
  v_qte text;
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM public.pm_collecte_besoin_recalculer(OLD.besoin_id);
    RETURN OLD;
  END IF;
  r := NEW;
  PERFORM public.pm_collecte_besoin_recalculer(r.besoin_id);

  SELECT * INTO c FROM collectes WHERE id = r.collecte_id;
  SELECT * INTO b FROM collecte_besoins WHERE id = r.besoin_id;
  v_qte := trim(to_char(r.quantite, 'FM999999990.##')) || coalesce(' ' || nullif(trim(b.unite), ''), '');

  -- Nouvelle promesse d'un donateur → l'association.
  IF TG_OP = 'INSERT' AND r.donateur_uid <> c.uid THEN
    INSERT INTO notifications (uid, type, title, body, profile_type, profile_id, data, read)
    VALUES (c.uid, 'collecte_participation', 'Nouvelle participation — ' || c.titre,
            coalesce(nullif(trim(r.donateur_nom), ''), 'Un donateur') || ' apporte ' || v_qte || ' · ' || b.designation,
            'association', c.profile_id::text,
            jsonb_build_object('collecte_id', c.id, 'url', '/annonces/collectes/' || c.id), false);
  END IF;
  -- Promesse annulée par le donateur → l'association.
  IF TG_OP = 'UPDATE' AND OLD.statut = 'promise' AND r.statut = 'annulee' AND r.donateur_uid <> c.uid THEN
    INSERT INTO notifications (uid, type, title, body, profile_type, profile_id, data, read)
    VALUES (c.uid, 'collecte_participation', 'Participation annulée — ' || c.titre,
            coalesce(nullif(trim(r.donateur_nom), ''), 'Un donateur') || ' n''apportera pas ' || v_qte || ' · ' || b.designation,
            'association', c.profile_id::text,
            jsonb_build_object('collecte_id', c.id, 'url', '/annonces/collectes/' || c.id), false);
  END IF;
  -- Réception confirmée → le donateur.
  IF TG_OP = 'UPDATE' AND OLD.statut <> 'recue' AND r.statut = 'recue' AND r.donateur_uid <> c.uid THEN
    INSERT INTO notifications (uid, type, title, body, profile_id, data, read)
    VALUES (r.donateur_uid, 'collecte_reception', 'Don reçu — merci !',
            coalesce(nullif(trim(c.nom_association), ''), 'L''association') || ' a bien reçu votre don : ' || v_qte || ' · ' || b.designation,
            r.donateur_profile_id::text,
            jsonb_build_object('collecte_id', c.id, 'url', '/annonces/collectes/' || c.id), false);
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_collecte_participation_apres ON public.collecte_participations;
CREATE TRIGGER trg_collecte_participation_apres
  AFTER INSERT OR UPDATE OR DELETE ON public.collecte_participations
  FOR EACH ROW EXECUTE FUNCTION public.pm_collecte_participation_apres();

-- Vue comptée (visiteur autre que l'association).
CREATE OR REPLACE FUNCTION public.pm_collecte_vue(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM set_config('pm.collecte_systeme', '1', true);
  UPDATE collectes SET vues = vues + 1, updated_at = updated_at
   WHERE id = p_id AND statut = 'publiee' AND uid IS DISTINCT FROM (auth.jwt() ->> 'sub');
  PERFORM set_config('pm.collecte_systeme', '', true);
END $$;
GRANT EXECUTE ON FUNCTION public.pm_collecte_vue(uuid) TO anon, authenticated;

-- ── Droits (RLS) ─────────────────────────────────────────────────────────
ALTER TABLE public.collectes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.collecte_besoins ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.collecte_participations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.collectes_favoris ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS collectes_select ON public.collectes;
DROP POLICY IF EXISTS collectes_insert ON public.collectes;
DROP POLICY IF EXISTS collectes_update ON public.collectes;
DROP POLICY IF EXISTS collectes_delete ON public.collectes;
-- Lecture : collectes publiées, suspendues masquées au public ; l'association
-- voit tout (brouillons compris), l'admin aussi.
CREATE POLICY collectes_select ON public.collectes FOR SELECT USING (
  (statut IN ('publiee', 'cloturee') AND NOT masquee_moderation)
  OR uid = (auth.jwt() ->> 'sub')
  OR public.is_admin_uid(auth.jwt() ->> 'sub'));
CREATE POLICY collectes_insert ON public.collectes FOR INSERT WITH CHECK (
  uid = (auth.jwt() ->> 'sub')
  AND EXISTS (SELECT 1 FROM user_profiles p WHERE p.id = profile_id AND p.uid = (auth.jwt() ->> 'sub')
                AND p.profile_type = 'association'));
CREATE POLICY collectes_update ON public.collectes FOR UPDATE
  USING (uid = (auth.jwt() ->> 'sub') OR public.is_admin_uid(auth.jwt() ->> 'sub'))
  WITH CHECK (uid = (auth.jwt() ->> 'sub') OR public.is_admin_uid(auth.jwt() ->> 'sub'));
-- Suppression : brouillons seulement (une collecte publiée se clôture).
CREATE POLICY collectes_delete ON public.collectes FOR DELETE USING (
  (uid = (auth.jwt() ->> 'sub') AND statut = 'brouillon')
  OR public.is_admin_uid(auth.jwt() ->> 'sub'));

DROP POLICY IF EXISTS collecte_besoins_select ON public.collecte_besoins;
DROP POLICY IF EXISTS collecte_besoins_write ON public.collecte_besoins;
CREATE POLICY collecte_besoins_select ON public.collecte_besoins FOR SELECT USING (
  EXISTS (SELECT 1 FROM collectes c WHERE c.id = collecte_id));  -- règle de lecture des collectes
CREATE POLICY collecte_besoins_write ON public.collecte_besoins FOR ALL
  USING (EXISTS (SELECT 1 FROM collectes c WHERE c.id = collecte_id AND c.uid = (auth.jwt() ->> 'sub')))
  WITH CHECK (EXISTS (SELECT 1 FROM collectes c WHERE c.id = collecte_id AND c.uid = (auth.jwt() ->> 'sub')));

DROP POLICY IF EXISTS collecte_participations_select ON public.collecte_participations;
DROP POLICY IF EXISTS collecte_participations_insert ON public.collecte_participations;
DROP POLICY IF EXISTS collecte_participations_update ON public.collecte_participations;
DROP POLICY IF EXISTS collecte_participations_delete ON public.collecte_participations;
-- Le donateur voit les siennes, l'association celles de ses collectes.
CREATE POLICY collecte_participations_select ON public.collecte_participations FOR SELECT USING (
  donateur_uid = (auth.jwt() ->> 'sub')
  OR EXISTS (SELECT 1 FROM collectes c WHERE c.id = collecte_id AND c.uid = (auth.jwt() ->> 'sub'))
  OR public.is_admin_uid(auth.jwt() ->> 'sub'));
CREATE POLICY collecte_participations_insert ON public.collecte_participations FOR INSERT WITH CHECK (
  donateur_uid = (auth.jwt() ->> 'sub'));
CREATE POLICY collecte_participations_update ON public.collecte_participations FOR UPDATE
  USING (donateur_uid = (auth.jwt() ->> 'sub')
         OR EXISTS (SELECT 1 FROM collectes c WHERE c.id = collecte_id AND c.uid = (auth.jwt() ->> 'sub')))
  WITH CHECK (donateur_uid = (auth.jwt() ->> 'sub')
         OR EXISTS (SELECT 1 FROM collectes c WHERE c.id = collecte_id AND c.uid = (auth.jwt() ->> 'sub')));
-- Suppression : l'association (réception hors PetsMatch saisie par erreur).
CREATE POLICY collecte_participations_delete ON public.collecte_participations FOR DELETE USING (
  EXISTS (SELECT 1 FROM collectes c WHERE c.id = collecte_id AND c.uid = (auth.jwt() ->> 'sub')));

DROP POLICY IF EXISTS collectes_favoris_all ON public.collectes_favoris;
CREATE POLICY collectes_favoris_all ON public.collectes_favoris FOR ALL
  USING (user_uid = (auth.jwt() ->> 'sub')) WITH CHECK (user_uid = (auth.jwt() ->> 'sub'));

-- ── Signalement d'une collecte ───────────────────────────────────────────
ALTER TABLE signalements DROP CONSTRAINT IF EXISTS signalements_target_type_check;
ALTER TABLE signalements ADD CONSTRAINT signalements_target_type_check
  CHECK (target_type IN ('user', 'annonce', 'profil_pro', 'balade_ludique',
                         'groupe_post', 'groupe_commentaire', 'lieu', 'lieu_avis', 'collecte'));

-- 3 signalements → collecte masquée en attendant la modération (comme les annonces).
CREATE OR REPLACE FUNCTION public.pm_collecte_signalement()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NEW.target_type = 'collecte' AND
     (SELECT count(*) FROM signalements s WHERE s.target_type = 'collecte' AND s.target_id = NEW.target_id) >= 3 THEN
    PERFORM set_config('pm.collecte_systeme', '1', true);
    UPDATE collectes SET masquee_moderation = true WHERE id::text = NEW.target_id;
    PERFORM set_config('pm.collecte_systeme', '', true);
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_collecte_signalement ON signalements;
CREATE TRIGGER trg_collecte_signalement
  AFTER INSERT ON signalements
  FOR EACH ROW EXECUTE FUNCTION public.pm_collecte_signalement();

COMMIT;
```
