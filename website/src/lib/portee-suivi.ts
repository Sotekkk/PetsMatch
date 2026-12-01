// Tableau de bord d'une portée — calculs purs (âge, compteurs, pesées,
// échéances, points de vigilance), sans accès aux données.
// Miroir appli : lib/utils/portee_suivi.dart.

import { commercialDe, destinationDe, libelleCommercial, libelleDestination, libellePresence, presenceDe } from '@/lib/statut-animal';

export interface ChiotPortee {
  id: string;
  nom?: string | null;
  sexe?: string | null;
  statut?: string | null;
  destination?: string | null;
  reproducteur?: boolean | null;
  is_retraite?: boolean | null;
  portee_id?: string | null;
  date_sortie?: string | null;
  photo_url?: string | null;
  date_naissance?: string | null;
}

export interface PeseePortee { id: string; animal_id: string; date: string; kg: number; notes?: string | null }

export interface ReglagesPortee {
  /** Gain journalier (% du poids) en dessous duquel la prise est jugée stagnante. */
  seuil_stagnation_pct: number;
  /** Perte (% du poids) au-delà de laquelle elle est signalée. */
  seuil_perte_pct: number;
  /** Nombre de jours sans pesée au-delà duquel une pesée est « manquante ». */
  delai_pesee_jours: number;
}

export const REGLAGES_DEFAUT: ReglagesPortee = { seuil_stagnation_pct: 1, seuil_perte_pct: 0, delai_pesee_jours: 3 };

const JOUR = 86400000;

/** Date locale AAAA-MM-JJ. */
export function jourLocal(d: Date = new Date()): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

/** Jour (minuit local) d'une date ISO ou AAAA-MM-JJ. */
function minuit(iso: string): number {
  const [a, m, j] = iso.slice(0, 10).split('-').map(Number);
  return new Date(a, (m || 1) - 1, j || 1).getTime();
}

/** Âge en jours à une date donnée (aujourd'hui par défaut), null si inconnu. */
export function ageJours(naissance: string | null | undefined, a?: string | null): number | null {
  if (!naissance) return null;
  const n = minuit(naissance);
  if (Number.isNaN(n)) return null;
  return Math.round(((a ? minuit(a) : minuit(jourLocal())) - n) / JOUR);
}

/** « J+14 » */
export const libelleJ = (j: number | null) => (j == null ? '' : j < 0 ? `J${j}` : `J+${j}`);

/** « 14 jours (2 semaines) » */
export function libelleAge(j: number | null): string {
  if (j == null) return 'Date de naissance non renseignée';
  if (j < 0) return 'Naissance à venir';
  const s = Math.floor(j / 7);
  const jours = `${j} jour${j > 1 ? 's' : ''}`;
  return s >= 1 ? `${jours} (${s} semaine${s > 1 ? 's' : ''}${j % 7 ? ` et ${j % 7} j` : ''})` : jours;
}

export function fmtDate(iso?: string | null): string {
  if (!iso) return '—';
  const [a, m, j] = iso.slice(0, 10).split('-');
  return a && m && j ? `${j}/${m}/${a}` : '—';
}

export function poidsLabel(kg: number): string {
  if (kg < 1) return `${Math.round(kg * 1000)} g`;
  return `${kg.toFixed(2).replace(/0$/, '').replace('.', ',')} kg`;
}

export const estMale = (s?: string | null) => (s ?? '').toLowerCase().startsWith('m');
export const estFemelle = (s?: string | null) => (s ?? '').toLowerCase().startsWith('f');

// ── Compteurs ────────────────────────────────────────────────────────────────
// Règles communes à tout PetsMatch : lib/statut-animal.ts.

/** Encore à l'élevage (pesées, soins collectifs, effectif présent). */
export const estPresent = (c: ChiotPortee) => presenceDe(c) === 'present';

/** Situation affichée : sortie (cédé, décédé), sinon destination conservée,
 *  sinon statut commercial (disponible, réservé, cession en cours). */
export function situationChiot(c: ChiotPortee): { label: string; ton: 'actif' | 'conserve' | 'reserve' | 'sorti' | 'decede' } {
  const p = presenceDe(c);
  if (p === 'decede') return { label: libellePresence(c), ton: 'decede' };
  if (p === 'cede') return { label: `${libellePresence(c)}${c.date_sortie ? ` le ${fmtDate(c.date_sortie)}` : ''}`, ton: 'sorti' };
  if (destinationDe(c) !== 'vente') return { label: libelleDestination(c), ton: 'conserve' };
  const com = commercialDe(c);
  return { label: libelleCommercial(c), ton: com === 'reserve' ? 'reserve' : 'actif' };
}

/** Effectifs de la portée. Présents = disponibles + réservés + conservés ;
 *  nés = présents + cédés + décédés (les sous-ensembles ne s'additionnent pas au total). */
export function compteurs(chiots: ChiotPortee[]) {
  const presents = chiots.filter(estPresent);
  return {
    nes: chiots.length,
    males: chiots.filter(c => estMale(c.sexe)).length,
    femelles: chiots.filter(c => estFemelle(c.sexe)).length,
    presents: presents.length,
    disponibles: presents.filter(c => commercialDe(c) === 'disponible').length,
    reserves: presents.filter(c => commercialDe(c) === 'reserve').length,
    conserves: presents.filter(c => destinationDe(c) !== 'vente').length,
    futursReproducteurs: presents.filter(c => destinationDe(c) === 'futur_reproducteur' || destinationDe(c) === 'reproducteur').length,
    cedes: chiots.filter(c => presenceDe(c) === 'cede').length,
    decedes: chiots.filter(c => presenceDe(c) === 'decede').length,
  };
}

// ── Couleurs des courbes ─────────────────────────────────────────────────────

const PALETTE = ['#2F7F8F', '#C0567A', '#6E9E57', '#D98A2B', '#7A62B8', '#3E9C8F', '#B5523B', '#5B6FB5', '#8C7A3E', '#A04E9C', '#4F8A3A', '#C9743B'];

/** Couleur stable par chiot : ordre des identifiants (inchangé si on renomme). */
export function couleursChiots(chiots: ChiotPortee[]): Record<string, string> {
  const m: Record<string, string> = {};
  [...chiots].sort((a, b) => a.id.localeCompare(b.id)).forEach((c, i) => { m[c.id] = PALETTE[i % PALETTE.length]; });
  return m;
}

// ── Pesées ───────────────────────────────────────────────────────────────────

export type NiveauPoids = 'hausse' | 'stagnation' | 'perte' | 'insuffisant';

export interface SuiviPoids {
  derniere: PeseePortee | null;
  precedente: PeseePortee | null;
  /** Variation depuis la pesée précédente (grammes, %). */
  variationG: number | null;
  variationPct: number | null;
  /** Gain journalier moyen (% / jour) entre les deux dernières pesées. */
  gainJourPct: number | null;
  /** Tendance sur 7 jours (%), si une pesée existe entre J-10 et J-5 de la dernière. */
  tendance7jPct: number | null;
  niveau: NiveauPoids;
  /** Jours écoulés depuis la dernière pesée. */
  joursDepuis: number | null;
}

export function peseesTriees(pesees: PeseePortee[]): PeseePortee[] {
  return [...pesees].sort((a, b) => a.date.localeCompare(b.date));
}

export function suiviPoids(pesees: PeseePortee[], r: ReglagesPortee = REGLAGES_DEFAUT): SuiviPoids {
  const p = peseesTriees(pesees);
  const derniere = p[p.length - 1] ?? null;
  const precedente = p[p.length - 2] ?? null;
  const joursDepuis = derniere ? Math.floor((Date.now() - new Date(derniere.date).getTime()) / JOUR) : null;
  if (!derniere || !precedente || precedente.kg <= 0) {
    return { derniere, precedente, variationG: null, variationPct: null, gainJourPct: null, tendance7jPct: null, niveau: 'insuffisant', joursDepuis };
  }
  const variationG = Math.round((derniere.kg - precedente.kg) * 1000);
  const variationPct = ((derniere.kg - precedente.kg) / precedente.kg) * 100;
  // Écart réel entre les pesées (au moins une demi-journée) : une pesée le
  // matin et une le soir ne se comparent pas à deux pesées à 3 jours.
  const ecartJ = Math.max(0.5, (new Date(derniere.date).getTime() - new Date(precedente.date).getTime()) / JOUR);
  const gainJourPct = variationPct / ecartJ;
  const tDer = new Date(derniere.date).getTime();
  const ref = [...p].reverse().find(x => {
    const d = (tDer - new Date(x.date).getTime()) / JOUR;
    return d >= 5 && d <= 10;
  });
  const tendance7jPct = ref && ref.kg > 0
    ? ((derniere.kg - ref.kg) / ref.kg) * 100 * (7 / ((tDer - new Date(ref.date).getTime()) / JOUR))
    : null;
  const niveau: NiveauPoids = variationPct < -r.seuil_perte_pct
    ? 'perte'
    : gainJourPct < r.seuil_stagnation_pct ? 'stagnation' : 'hausse';
  return { derniere, precedente, variationG, variationPct, gainJourPct, tendance7jPct, niveau, joursDepuis };
}

export const COULEUR_NIVEAU: Record<NiveauPoids, { fg: string; bg: string; label: string }> = {
  hausse:      { fg: '#3F7A2E', bg: '#EEF5EA', label: 'Prise de poids' },
  stagnation:  { fg: '#A3610B', bg: '#FDF3E4', label: 'Stagnation' },
  perte:       { fg: '#B3261E', bg: '#FBEAEA', label: 'Perte de poids' },
  insuffisant: { fg: '#6F767B', bg: '#F1F3F4', label: 'Données insuffisantes' },
};

export const signe = (n: number, d = 0) => `${n > 0 ? '+' : n < 0 ? '−' : ''}${Math.abs(n).toFixed(d).replace('.', ',')}`;

// ── Soins ────────────────────────────────────────────────────────────────────

export interface SoinLigne {
  table: string;
  id: string;
  animal_id: string;
  date: string;
  type: string;
  produit: string;
  dosage?: string | null;
  intervenant?: string | null;
}

export interface SoinGroupe {
  cle: string;
  date: string;
  type: string;
  produit: string;
  dosage: string | null;
  intervenant: string | null;
  animalIds: string[];
}

/** Un soin collectif = une ligne par chiot dans le carnet : regroupées ici
 *  (même jour, même type, même produit) pour n'apparaître qu'une fois. */
export function grouperSoins(lignes: SoinLigne[]): SoinGroupe[] {
  const m = new Map<string, SoinGroupe>();
  for (const l of lignes) {
    const cle = `${l.date.slice(0, 10)}|${l.type}|${l.produit.trim().toLowerCase()}`;
    const g = m.get(cle);
    if (g) {
      if (!g.animalIds.includes(l.animal_id)) g.animalIds.push(l.animal_id);
      if (!g.dosage && l.dosage) g.dosage = l.dosage;
      if (!g.intervenant && l.intervenant) g.intervenant = l.intervenant;
    } else {
      m.set(cle, { cle, date: l.date, type: l.type, produit: l.produit, dosage: l.dosage ?? null, intervenant: l.intervenant ?? null, animalIds: [l.animal_id] });
    }
  }
  return [...m.values()].sort((a, b) => b.date.localeCompare(a.date));
}

/** « Portée » si tous les chiots présents à cette date sont concernés, sinon leurs noms. */
export function libelleConcernes(ids: string[], chiots: ChiotPortee[]): string {
  if (chiots.length > 1 && chiots.every(c => ids.includes(c.id))) return 'Toute la portée';
  const noms = chiots.filter(c => ids.includes(c.id)).map(c => c.nom?.trim() || 'Sans nom');
  return noms.length > 3 ? `${noms.slice(0, 3).join(', ')} +${noms.length - 3}` : noms.join(', ') || '—';
}

// ── Échéances ────────────────────────────────────────────────────────────────

export type CategorieEcheance = 'vermifuge' | 'vaccin' | 'identification' | 'sevrage' | 'veto' | 'soin' | 'depart' | 'tache';
export type StatutEcheance = 'a_venir' | 'aujourdhui' | 'en_retard' | 'fait';

export interface EcheanceSource {
  source: 'protocole' | 'tache' | 'agenda' | 'cession';
  id: string;
  date: string;
  titre: string;
  typeActe?: string | null;
  animalIds: string[];
  fait: boolean;
}

export interface Echeance {
  cle: string;
  date: string;
  titre: string;
  categorie: CategorieEcheance;
  statut: StatutEcheance;
  animalIds: string[];
  sources: EcheanceSource[];
}

export const LIBELLE_CATEGORIE: Record<CategorieEcheance, string> = {
  vermifuge: 'Vermifuge', vaccin: 'Vaccin', identification: 'Identification', sevrage: 'Sevrage',
  veto: 'Vétérinaire', soin: 'Soin', depart: 'Départ', tache: 'Tâche',
};

export function categorieEcheance(titre: string, typeActe?: string | null, source?: EcheanceSource['source']): CategorieEcheance {
  if (source === 'cession') return 'depart';
  const t = `${typeActe ?? ''} ${titre}`.toLowerCase();
  if (/vermif/.test(t)) return 'vermifuge';
  if (/vaccin/.test(t)) return 'vaccin';
  if (/identif|puce|tatou|i-cad|icad/.test(t)) return 'identification';
  if (/sevrage/.test(t)) return 'sevrage';
  if (/rdv_veto|v[ée]t[ée]rin|visite/.test(t)) return 'veto';
  if (/d[ée]part|cession/.test(t)) return 'depart';
  if (/soin|traitement|antiparasit|m[ée]dic|medication/.test(t)) return 'soin';
  return 'tache';
}

/** Regroupe les tâches identiques posées chiot par chiot (même jour, même libellé). */
export function construireEcheances(sources: EcheanceSource[]): Echeance[] {
  const auj = jourLocal();
  const m = new Map<string, Echeance>();
  for (const s of sources) {
    const jour = s.date.slice(0, 10);
    const titre = s.titre.trim() || 'Tâche';
    const cle = `${jour}|${titre.toLowerCase()}`;
    const e = m.get(cle);
    if (e) {
      for (const id of s.animalIds) if (!e.animalIds.includes(id)) e.animalIds.push(id);
      e.sources.push(s);
    } else {
      m.set(cle, { cle, date: jour, titre, categorie: categorieEcheance(titre, s.typeActe, s.source), statut: 'a_venir', animalIds: [...s.animalIds], sources: [s] });
    }
  }
  for (const e of m.values()) {
    e.statut = e.sources.every(s => s.fait) ? 'fait' : e.date < auj ? 'en_retard' : e.date === auj ? 'aujourdhui' : 'a_venir';
  }
  return [...m.values()].sort((a, b) => a.date.localeCompare(b.date));
}

export const LIBELLE_STATUT: Record<StatutEcheance, string> = {
  a_venir: 'À venir', aujourdhui: "Aujourd'hui", en_retard: 'En retard', fait: 'Fait',
};

// ── Points de vigilance ──────────────────────────────────────────────────────

export interface PointVigilance { niveau: 'alerte' | 'attention' | 'info'; texte: string; onglet?: string }

export function pointsVigilance(p: {
  chiots: ChiotPortee[];
  suivis: Record<string, SuiviPoids>;
  echeances: Echeance[];
  reglages: ReglagesPortee;
  naissance: string | null;
  aDesSoins: boolean;
  aAlimentation: boolean;
}): PointVigilance[] {
  const out: PointVigilance[] = [];
  const presents = p.chiots.filter(estPresent);
  const nom = (c: ChiotPortee) => c.nom?.trim() || 'Un chiot sans nom';
  for (const c of presents) {
    const s = p.suivis[c.id];
    if (!s?.derniere) continue;
    if (s.niveau === 'perte') out.push({ niveau: 'alerte', texte: `${nom(c)} : perte de ${Math.abs(s.variationG ?? 0)} g depuis la pesée du ${fmtDate(s.precedente?.date)}.`, onglet: 'poids' });
    else if (s.niveau === 'stagnation') out.push({ niveau: 'attention', texte: `${nom(c)} : prise de poids faible depuis la pesée du ${fmtDate(s.precedente?.date)}.`, onglet: 'poids' });
  }
  const sansPesee = presents.filter(c => !p.suivis[c.id]?.derniere);
  if (sansPesee.length) out.push({ niveau: 'attention', texte: `${sansPesee.length === presents.length ? 'Aucun chiot n’a' : `${sansPesee.map(nom).join(', ')} : aucune pesée`} ${sansPesee.length === presents.length ? 'encore été pesé.' : 'enregistrée.'}`, onglet: 'poids' });
  const enRetardPesee = presents.filter(c => {
    const j = p.suivis[c.id]?.joursDepuis;
    return j != null && j > p.reglages.delai_pesee_jours;
  });
  if (enRetardPesee.length) {
    const j = Math.max(...enRetardPesee.map(c => p.suivis[c.id].joursDepuis ?? 0));
    out.push({ niveau: 'attention', texte: `Pesée manquante : ${enRetardPesee.length === presents.length ? 'toute la portée' : enRetardPesee.map(nom).join(', ')} (dernière il y a ${j} jours).`, onglet: 'poids' });
  }
  const retard = p.echeances.filter(e => e.statut === 'en_retard');
  for (const e of retard.slice(0, 3)) out.push({ niveau: 'alerte', texte: `En retard : ${e.titre} (prévu le ${fmtDate(e.date)}).`, onglet: 'planning' });
  if (retard.length > 3) out.push({ niveau: 'alerte', texte: `${retard.length - 3} autre${retard.length - 3 > 1 ? 's' : ''} échéance${retard.length - 3 > 1 ? 's' : ''} en retard.`, onglet: 'planning' });
  const dans7 = jourLocal(new Date(Date.now() + 7 * JOUR));
  const proches = p.echeances.filter(e => (e.statut === 'a_venir' || e.statut === 'aujourdhui') && e.date <= dans7);
  for (const e of proches.slice(0, 3)) {
    out.push({ niveau: 'info', texte: `${e.categorie === 'veto' ? 'Rendez-vous' : 'Échéance'} ${e.statut === 'aujourdhui' ? "aujourd'hui" : `le ${fmtDate(e.date)}`} : ${e.titre}.`, onglet: 'planning' });
  }
  if (!p.naissance) out.push({ niveau: 'attention', texte: 'Date de naissance de la portée non renseignée : âges et échéances ne peuvent pas être calculés.' });
  const sansNom = presents.filter(c => !c.nom?.trim()).length;
  if (sansNom) out.push({ niveau: 'info', texte: `${sansNom} chiot${sansNom > 1 ? 's' : ''} sans nom.`, onglet: 'chiots' });
  const sansSexe = presents.filter(c => !estMale(c.sexe) && !estFemelle(c.sexe)).length;
  if (sansSexe) out.push({ niveau: 'info', texte: `Sexe non renseigné pour ${sansSexe} chiot${sansSexe > 1 ? 's' : ''}.`, onglet: 'chiots' });
  if (!p.aAlimentation && presents.length) out.push({ niveau: 'info', texte: 'Alimentation de la portée non renseignée.', onglet: 'alimentation' });
  if (!p.aDesSoins && presents.length && (ageJours(p.naissance) ?? 0) >= 14) out.push({ niveau: 'info', texte: 'Aucun soin enregistré pour cette portée.', onglet: 'sante' });
  return out;
}

// ── Observations & alimentation ──────────────────────────────────────────────

export const CATEGORIES_OBSERVATION: { value: string; label: string }[] = [
  { value: 'yeux', label: 'Ouverture des yeux' },
  { value: 'marche', label: 'Début de la marche' },
  { value: 'comportement', label: 'Comportement' },
  { value: 'allaitement', label: 'Allaitement' },
  { value: 'socialisation', label: 'Socialisation' },
  { value: 'sevrage', label: 'Sevrage' },
  { value: 'digestif', label: 'Troubles digestifs' },
  { value: 'generale', label: 'Observation générale' },
];
export const libelleCategorieObs = (v: string) => CATEGORIES_OBSERVATION.find(c => c.value === v)?.label ?? v;

export const MODES_ALIMENTATION: { value: string; label: string }[] = [
  { value: 'maternel', label: 'Allaitement maternel' },
  { value: 'complementaire', label: 'Allaitement maternel + complément' },
  { value: 'artificiel', label: 'Allaitement artificiel (biberon)' },
  { value: 'sevrage', label: 'Sevrage en cours' },
  { value: 'solide', label: 'Alimentation solide' },
];
export const libelleModeAlim = (v: string) => MODES_ALIMENTATION.find(c => c.value === v)?.label ?? v;
