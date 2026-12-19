/**
 * Collectes & solidarité (profil association) — règles communes au site et à
 * l'appli (lib/utils/collectes.dart : garder les deux identiques).
 * Base : supabase/migration_collectes_solidaires.sql.
 *
 * - Financière : objectif en euros + lien HelloAsso. Aucun paiement ne passe
 *   par PetsMatch. Jauge affichée seulement si le montant vient d'une
 *   synchronisation HelloAsso récente (jamais d'un chiffre saisi à la main).
 * - Matérielle : besoins (désignation, quantité, unité) ; quantités promises
 *   et reçues calculées par la base à partir des participations.
 */

export type TypeCollecte = 'financiere' | 'materielle';
export type StatutCollecte = 'brouillon' | 'publiee' | 'suspendue' | 'cloturee';
export type ModaliteCollecte = 'depot' | 'livraison' | 'envoi';

export interface BesoinCollecte {
  id?: string;
  designation: string;
  quantite_recherchee: number;
  unite?: string | null;
  quantite_promise?: number;
  quantite_recue?: number;
  ordre?: number;
}

export interface Collecte {
  id: string;
  uid: string;
  profile_id: string;
  nom_association?: string | null;
  ville?: string | null;
  type_collecte: TypeCollecte;
  titre: string;
  description?: string | null;
  photos?: string[] | null;
  videos?: string[] | null;
  objectif_montant?: number | null;
  helloasso_url?: string | null;
  montant_collecte?: number | null;
  montant_synchro_at?: string | null;
  modalites?: string[] | null;
  modalites_details?: string | null;
  date_fin?: string | null;
  statut: StatutCollecte;
  masquee_moderation?: boolean;
  vues?: number;
  publiee_at?: string | null;
  cloturee_at?: string | null;
  created_at?: string;
  collecte_besoins?: BesoinCollecte[];
}

export const SELECT_COLLECTE = '*, collecte_besoins(*)';

export const TYPES_COLLECTE: Record<TypeCollecte, { libelle: string; detail: string }> = {
  financiere: {
    libelle: 'Don financier',
    detail: 'Collecte de fonds pour un soin, une intervention, un sauvetage, la prise en charge d’animaux…',
  },
  materielle: {
    libelle: 'Don matériel',
    detail: 'Collecte de matériel (nourriture, couvertures, caisses de transport, équipements…)',
  },
};

export const LIBELLES_STATUT: Record<StatutCollecte, string> = {
  brouillon: 'Brouillon',
  publiee: 'En cours',
  suspendue: 'Suspendue',
  cloturee: 'Clôturée',
};

export const MODALITES: { k: ModaliteCollecte; libelle: string }[] = [
  { k: 'depot', libelle: 'Dépôt sur place' },
  { k: 'livraison', libelle: 'Livraison' },
  { k: 'envoi', libelle: 'Envoi postal' },
];

export const UNITES_SUGGEREES = ['unités', 'kg', 'sacs', 'paquets', 'boîtes', 'litres'];

export const MAX_PHOTOS_COLLECTE = 5;
export const MAX_VIDEOS_COLLECTE = 2;

/** Jour local au format AAAA-MM-JJ. */
export function aujourdhui(d = new Date()): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

/** Date de fin passée (la collecte est alors terminée, même publiée). */
export const dateFinPassee = (c: Pick<Collecte, 'date_fin'>, jour = aujourdhui()) =>
  !!c.date_fin && c.date_fin < jour;

/** Collecte terminée : clôturée, ou date de fin passée. */
export const estTerminee = (c: Pick<Collecte, 'statut' | 'date_fin'>, jour = aujourdhui()) =>
  c.statut === 'cloturee' || (c.statut !== 'brouillon' && dateFinPassee(c, jour));

/** En cours : publiée et pas terminée (participation et dons ouverts). */
export const estEnCours = (c: Pick<Collecte, 'statut' | 'date_fin'>, jour = aujourdhui()) =>
  c.statut === 'publiee' && !dateFinPassee(c, jour);

/** Statut affiché (une collecte publiée dont la date de fin est passée est « Terminée »). */
export function libelleStatut(c: Pick<Collecte, 'statut' | 'date_fin'>, jour = aujourdhui()): string {
  if (c.statut === 'publiee' && dateFinPassee(c, jour)) return 'Terminée';
  return LIBELLES_STATUT[c.statut] ?? c.statut;
}

/** Teinte de la puce de statut (TEINTES_STATUT du kit de gestion). */
export function teinteStatut(c: Pick<Collecte, 'statut' | 'date_fin'>, jour = aujourdhui()): string {
  if (c.statut === 'brouillon') return 'ambre';
  if (c.statut === 'suspendue') return 'gris';
  if (estTerminee(c, jour)) return 'teal';
  return 'vert';
}

// ── HelloAsso ────────────────────────────────────────────────────────────

/** Rubrique de l'adresse HelloAsso → type de formulaire de l'API v5. */
export const FORMULAIRES_HELLOASSO: Record<string, string> = {
  collectes: 'CrowdFunding',
  formulaires: 'Donation',
  dons: 'Donation',
  adhesions: 'Membership',
  evenements: 'Event',
  boutiques: 'Shop',
  paiements: 'PaymentForm',
};

export interface LienHelloAsso {
  organisation: string;
  rubrique: string;
  formulaire: string;
  typeApi: string;
  /** Adresse nettoyée (https, sans paramètres de suivi). */
  url: string;
}

/**
 * Lien de campagne HelloAsso valide :
 * https://www.helloasso.com/associations/<association>/<rubrique>/<campagne>.
 * Tout autre domaine (y compris un domaine ressemblant) est refusé.
 */
export function analyserLienHelloAsso(brut: string | null | undefined): LienHelloAsso | null {
  const s = (brut ?? '').trim();
  if (!s) return null;
  let u: URL;
  try { u = new URL(s); } catch { return null; }
  if (u.protocol !== 'https:') return null;
  if (u.hostname !== 'www.helloasso.com' && u.hostname !== 'helloasso.com') return null;
  const m = u.pathname.match(/^\/associations\/([a-z0-9-]+)\/([a-z-]+)\/([a-z0-9-]+)\/?/i);
  if (!m) return null;
  const rubrique = m[2].toLowerCase();
  const typeApi = FORMULAIRES_HELLOASSO[rubrique];
  if (!typeApi) return null;
  const organisation = m[1].toLowerCase();
  const formulaire = m[3].toLowerCase();
  return {
    organisation, rubrique, formulaire, typeApi,
    url: `https://www.helloasso.com/associations/${organisation}/${rubrique}/${formulaire}`,
  };
}

/** Synchronisation jugée fiable pendant 7 jours. */
export const SYNCHRO_VALIDE_MS = 7 * 24 * 3600 * 1000;

export interface JaugeFinanciere { collecte: number; objectif: number; pourcentage: number; synchroAt: string }

/**
 * Jauge financière : uniquement avec un montant synchronisé depuis HelloAsso
 * dans les 7 derniers jours et un objectif. Sinon null (aucune jauge).
 */
export function jaugeFinanciere(c: Pick<Collecte, 'type_collecte' | 'objectif_montant' | 'montant_collecte' | 'montant_synchro_at'>, maintenant = Date.now()): JaugeFinanciere | null {
  if (c.type_collecte !== 'financiere') return null;
  const objectif = Number(c.objectif_montant ?? 0);
  if (!(objectif > 0) || c.montant_collecte == null || !c.montant_synchro_at) return null;
  const t = new Date(c.montant_synchro_at).getTime();
  if (!Number.isFinite(t) || maintenant - t > SYNCHRO_VALIDE_MS) return null;
  const collecte = Math.max(0, Number(c.montant_collecte));
  return { collecte, objectif, pourcentage: Math.round((collecte / objectif) * 100), synchroAt: c.montant_synchro_at };
}

// ── Besoins matériels ────────────────────────────────────────────────────

/** Quantité encore à promettre (jamais négative). */
export const resteAPromettre = (b: BesoinCollecte) =>
  Math.max(0, Number(b.quantite_recherchee) - Number(b.quantite_promise ?? 0));

/** Parts reçue et promise (non encore reçue) du besoin, en % (0–100). */
export function progressionBesoin(b: BesoinCollecte): { recu: number; promis: number } {
  const total = Number(b.quantite_recherchee) || 0;
  if (total <= 0) return { recu: 0, promis: 0 };
  const recu = Math.min(100, (Number(b.quantite_recue ?? 0) / total) * 100);
  const promis = Math.min(100 - recu, Math.max(0, (Number(b.quantite_promise ?? 0) - Number(b.quantite_recue ?? 0)) / total) * 100);
  return { recu, promis };
}

/** « 12 » / « 2,5 » : nombre sans décimales inutiles. */
export function nombre(n: number | null | undefined): string {
  return Number(n ?? 0).toLocaleString('fr-FR', { maximumFractionDigits: 2 });
}

export const quantiteAvecUnite = (n: number | null | undefined, unite?: string | null) =>
  `${nombre(n)}${unite?.trim() ? ` ${unite.trim()}` : ''}`;

export const euros = (n: number | null | undefined) =>
  `${Number(n ?? 0).toLocaleString('fr-FR', { maximumFractionDigits: 0 })} €`;

/** Besoins triés dans l'ordre de saisie. */
export const besoinsTries = (c: Pick<Collecte, 'collecte_besoins'>) =>
  [...(c.collecte_besoins ?? [])].sort((a, b) => (a.ordre ?? 0) - (b.ordre ?? 0));

// ── Formulaire ───────────────────────────────────────────────────────────

export interface FormulaireCollecte {
  type: TypeCollecte;
  titre: string;
  description: string;
  objectif: string;
  helloasso: string;
  dateFin: string;
  besoins: { designation: string; quantite: string; unite: string }[];
  modalites: ModaliteCollecte[];
  modalitesDetails: string;
  nbPhotos: number;
}

const nombreSaisi = (s: string) => Number(s.replace(/\s/g, '').replace(',', '.'));

/** Premier champ manquant ou invalide (null si tout est bon). `brouillon` : seul le titre est exigé. */
export function erreurFormulaire(f: FormulaireCollecte, { brouillon = false, jour = aujourdhui() } = {}): string | null {
  if (!f.titre.trim()) return 'Titre de la collecte : champ obligatoire.';
  if (f.dateFin && f.dateFin < jour) return 'La date de fin ne peut pas être passée.';
  if (f.type === 'financiere' && f.helloasso.trim() && !analyserLienHelloAsso(f.helloasso)) {
    return 'Lien HelloAsso invalide : collez l’adresse de la campagne (https://www.helloasso.com/associations/…).';
  }
  if (f.type === 'financiere' && f.objectif.trim()) {
    const o = nombreSaisi(f.objectif);
    if (!Number.isFinite(o) || o <= 0) return 'L’objectif de collecte doit être un montant positif.';
  }
  for (const b of f.besoins) {
    if (!b.designation.trim() && !b.quantite.trim()) continue;
    if (!b.designation.trim()) return 'Chaque besoin doit avoir une désignation.';
    const q = nombreSaisi(b.quantite);
    if (!Number.isFinite(q) || q <= 0) return `Quantité recherchée invalide pour « ${b.designation.trim()} ».`;
  }
  if (brouillon) return null;
  if (!f.description.trim()) return 'Description : champ obligatoire.';
  if (f.type === 'financiere') {
    if (!f.objectif.trim()) return 'Objectif de collecte : champ obligatoire.';
    if (!f.helloasso.trim()) return 'Lien de la collecte (HelloAsso) : champ obligatoire.';
  } else {
    if (!f.besoins.some(b => b.designation.trim())) return 'Ajoutez au moins un besoin.';
    if (f.modalites.length === 0) return 'Indiquez au moins une modalité : dépôt, livraison ou envoi.';
  }
  return null;
}

export const montantSaisi = (s: string): number | null => {
  const n = nombreSaisi(s);
  return s.trim() && Number.isFinite(n) && n > 0 ? n : null;
};

export const quantiteSaisie = (s: string): number | null => montantSaisi(s);

/** Message lisible pour une erreur renvoyée par la base. */
export function messageErreurCollecte(msg: string | undefined | null): string {
  const m = msg ?? '';
  if (m.includes('COLLECTE_ASSOCIATION_NON_VERIFIEE')) return 'La publication est réservée aux associations vérifiées. Votre dossier est en cours de vérification : enregistrez la collecte en brouillon.';
  if (m.includes('COLLECTE_LIEN_HELLOASSO')) return 'Lien HelloAsso invalide.';
  if (m.includes('COLLECTE_OBJECTIF')) return 'Objectif de collecte requis.';
  if (m.includes('COLLECTE_CLOTUREE')) return 'Une collecte clôturée ne peut pas être rouverte.';
  if (m.includes('COLLECTE_FERMEE')) return 'Cette collecte n’accepte plus de participations.';
  if (m.includes('COLLECTE_QUANTITE_DEPASSEE')) return 'La quantité dépasse ce qu’il reste à trouver. Actualisez la page.';
  if (m.includes('COLLECTE_PARTICIPATION_VERROUILLEE')) return 'Ce don a déjà été reçu par l’association.';
  return m || 'Une erreur est survenue.';
}

export const RAISONS_SIGNALEMENT = [
  { key: 'contenu_inapproprie', label: 'Contenu inapproprié' },
  { key: 'spam', label: 'Spam ou arnaque' },
  { key: 'maltraitance', label: 'Maltraitance animale' },
  { key: 'autre', label: 'Autre' },
];
