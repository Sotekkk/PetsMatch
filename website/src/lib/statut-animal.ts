// Présence, destination et statut commercial d'un animal : trois notions
// distinctes, une seule saisie (animaux.destination). La base garde
// reproducteur / is_retraite alignés et applique les règles (réservation,
// annonces, saillies) : supabase/migration_destination_animaux.sql.
// Miroir appli : lib/utils/statut_animal.dart.

export type Destination = 'vente' | 'futur_reproducteur' | 'reproducteur' | 'retraite' | 'conserve';
export type Presence = 'present' | 'cede' | 'decede';
export type Commercial = 'disponible' | 'reserve' | 'non_commercialisable' | 'cede';

export interface AnimalStatut {
  statut?: string | null;
  destination?: string | null;
  reproducteur?: boolean | null;
  is_retraite?: boolean | null;
  portee_id?: string | null;
  sexe?: string | null;
  sterilise?: boolean | null;
  date_naissance?: string | null;
}

/** Âge minimal d'une femelle pour être reproductrice active (condition
 *  d'éligibilité, jamais une mise à la reproduction automatique). Contrôle
 *  serveur : migration_age_reproductrice.sql. */
export const AGE_MIN_REPRODUCTRICE_MOIS = 12;

/** Âge en mois révolus d'après la date de naissance (null si inconnue). */
export function ageEnMois(naissance?: string | null, ref: Date = new Date()): number | null {
  const n = (naissance ?? '').slice(0, 10);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(n)) return null;
  const [y, m, d] = n.split('-').map(Number);
  let mois = (ref.getFullYear() - y) * 12 + (ref.getMonth() + 1 - m);
  if (ref.getDate() < d) mois--;
  return mois;
}

/** Femelle de moins de 12 mois : future reproductrice au plus, jamais active. */
export function reproductriceTropJeune(a: AnimalStatut, ref?: Date): boolean {
  if (!(a.sexe ?? '').toLowerCase().startsWith('f')) return false;
  const age = ageEnMois(a.date_naissance, ref);
  return age !== null && age < AGE_MIN_REPRODUCTRICE_MOIS;
}

const DESTINATIONS: Destination[] = ['vente', 'futur_reproducteur', 'reproducteur', 'retraite', 'conserve'];

/** Destination enregistrée, ou déduite des anciens champs (base pas encore à jour).
 *  Par défaut « vente » : « conserve » est toujours un choix de l'éleveur. */
export function destinationDe(a: AnimalStatut): Destination {
  if (DESTINATIONS.includes(a.destination as Destination)) return a.destination as Destination;
  if (a.reproducteur) return a.is_retraite ? 'retraite' : 'reproducteur';
  return 'vente';
}

export function presenceDe(a: AnimalStatut): Presence {
  if (a.statut === 'decede') return 'decede';
  if (a.statut === 'sorti' || a.statut === 'adopte' || a.statut === 'transfere') return 'cede';
  return 'present';
}

/** Statut commercial déduit (aucun champ à saisir). Décédé : non commercialisable. */
export function commercialDe(a: AnimalStatut): Commercial {
  const p = presenceDe(a);
  if (p === 'cede') return 'cede';
  if (p === 'decede' || destinationDe(a) !== 'vente') return 'non_commercialisable';
  if (a.statut === 'reserve' || a.statut === 'en_attente_cession' || a.statut === 'cession_en_cours') return 'reserve';
  return 'disponible';
}

/** Dans les effectifs reproducteurs (futurs, actifs, retraités). */
export const estDansReproducteurs = (a: AnimalStatut) => ['futur_reproducteur', 'reproducteur', 'retraite'].includes(destinationDe(a));
/** Géré comme un petit à placer (vue « Bébés », annonces de portée, réservations). */
export const estAPlacer = (a: AnimalStatut) => destinationDe(a) === 'vente';

const fem = (a: AnimalStatut) => (a.sexe ?? '').toLowerCase().startsWith('f');

/** « Reproductrice », « Futur reproducteur »… accordé au sexe. */
export function libelleDestination(a: AnimalStatut): string {
  const f = fem(a);
  switch (destinationDe(a)) {
    case 'futur_reproducteur': return f ? 'Future reproductrice' : 'Futur reproducteur';
    case 'reproducteur': return f ? 'Reproductrice' : 'Reproducteur';
    case 'retraite': return f ? 'Retraitée' : 'Retraité';
    case 'conserve': return 'Animal de compagnie';
    default: return a.portee_id ? 'Destiné à la vente' : 'Non affecté à la reproduction';
  }
}

// ── Statut reproducteur et stérilisation ────────────────────────────────
// Présence, statut reproducteur et stérilisation sont indépendants. Un animal
// stérilisé ne peut être ni reproducteur actif ni futur reproducteur : la base
// le bascule (retraité / animal de compagnie), migration_sterilisation_reproduction.sql.

export type StatutReproducteur = 'actif' | 'futur' | 'retraite' | 'compagnie' | 'non_affecte';

export function statutReproducteurDe(a: AnimalStatut): StatutReproducteur {
  const d = destinationDe(a);
  if (d === 'retraite') return 'retraite';
  if (d === 'reproducteur') return a.sterilise === true ? 'retraite' : reproductriceTropJeune(a) ? 'futur' : 'actif';
  if (d === 'futur_reproducteur') return a.sterilise === true ? 'compagnie' : 'futur';
  if (d === 'conserve') return 'compagnie';
  return 'non_affecte';
}

/** Reproducteur actif présent dans l'élevage (ni futur, ni retraité, ni stérilisé). */
export const estReproducteurActif = (a: AnimalStatut) => presenceDe(a) === 'present' && statutReproducteurDe(a) === 'actif';

export function libelleStatutReproducteur(a: AnimalStatut): string {
  const f = fem(a);
  switch (statutReproducteurDe(a)) {
    case 'actif': return f ? 'Reproductrice active' : 'Reproducteur actif';
    case 'futur': return f ? 'Future reproductrice' : 'Futur reproducteur';
    case 'retraite': return f ? 'Retraitée' : 'Retraité';
    case 'compagnie': return 'Animal de compagnie';
    default: return 'Non affecté à la reproduction';
  }
}

export type StatutSterilisation = 'sterilise' | 'non_sterilise' | 'non_renseigne';

export function statutSterilisationDe(a: AnimalStatut): StatutSterilisation {
  if (a.sterilise === true) return 'sterilise';
  if (a.sterilise === false) return 'non_sterilise';
  return 'non_renseigne';
}

export function libelleSterilisation(a: AnimalStatut): string {
  const f = fem(a);
  switch (statutSterilisationDe(a)) {
    case 'sterilise': return f ? 'Stérilisée' : 'Stérilisé';
    case 'non_sterilise': return f ? 'Non stérilisée' : 'Non stérilisé';
    default: return 'Non renseigné';
  }
}

/** Stérilisation enregistrée : nouveaux statuts possibles (vide = rien à confirmer). */
export function destinationsApresSterilisation(a: AnimalStatut): { vers: Destination; label: string }[] {
  const f = fem(a);
  switch (destinationDe(a)) {
    case 'reproducteur': return [
      { vers: 'retraite', label: f ? 'Retraitée' : 'Retraité' },
      { vers: 'conserve', label: 'Animal de compagnie' },
    ];
    case 'futur_reproducteur': return [{ vers: 'conserve', label: 'Animal de compagnie' }];
    default: return [];
  }
}

// ── Catégories de l'onglet « Présents » et compteurs d'effectifs ────────
export type CategoriePresents = 'tous' | 'actifs' | 'futurs' | 'retraites' | 'compagnie' | 'jeunes';

export const CATEGORIES_PRESENTS: { value: CategoriePresents; label: string }[] = [
  { value: 'tous', label: 'Tous les animaux présents' },
  { value: 'actifs', label: 'Reproducteurs actifs' },
  { value: 'futurs', label: 'Futurs reproducteurs' },
  { value: 'retraites', label: 'Retraités' },
  { value: 'compagnie', label: 'Animaux de compagnie' },
  { value: 'jeunes', label: 'Chiots / Jeunes animaux' },
];

/** Petit d'une portée à placer (vue « Chiots / Jeunes animaux »). */
export const estJeuneAPlacer = (a: AnimalStatut) => !!a.portee_id && estAPlacer(a);

export function dansCategorie(a: AnimalStatut, c: CategoriePresents): boolean {
  switch (c) {
    case 'actifs': return statutReproducteurDe(a) === 'actif';
    case 'futurs': return statutReproducteurDe(a) === 'futur';
    case 'retraites': return statutReproducteurDe(a) === 'retraite';
    case 'compagnie': return statutReproducteurDe(a) === 'compagnie';
    case 'jeunes': return estJeuneAPlacer(a);
    default: return true;
  }
}

export type Effectifs = Record<CategoriePresents, number>;

/** Effectifs des animaux présents : sous-ensembles distincts, jamais additionnés au total. */
export function compteursEffectifs(animaux: AnimalStatut[]): Effectifs {
  const out: Effectifs = { tous: 0, actifs: 0, futurs: 0, retraites: 0, compagnie: 0, jeunes: 0 };
  for (const a of animaux) {
    if (presenceDe(a) !== 'present') continue;
    for (const c of CATEGORIES_PRESENTS) if (dansCategorie(a, c.value)) out[c.value]++;
  }
  return out;
}

export function libellePresence(a: AnimalStatut): string {
  const f = fem(a);
  switch (presenceDe(a)) {
    case 'cede': return f ? 'Cédée' : 'Cédé';
    case 'decede': return f ? 'Décédée' : 'Décédé';
    default: return f ? 'Présente' : 'Présent';
  }
}

export function libelleCommercial(a: AnimalStatut): string {
  const f = fem(a);
  switch (commercialDe(a)) {
    case 'disponible': return 'Disponible';
    case 'reserve': return a.statut === 'reserve' ? (f ? 'Réservée' : 'Réservé') : 'Cession en cours';
    case 'cede': return f ? 'Cédée' : 'Cédé';
    default: return 'Non commercialisable';
  }
}

/** Changements de destination proposés à l'éleveur depuis la destination actuelle. */
export function changementsDestination(a: AnimalStatut): { vers: Destination; label: string }[] {
  if (presenceDe(a) !== 'present') return [];
  // Stérilisé : plus de retour vers la reproduction.
  if (a.sterilise === true) return changementsDestinationBruts(a).filter(c => c.vers !== 'reproducteur' && c.vers !== 'futur_reproducteur');
  // Femelle de moins de 12 mois : pas encore reproductrice active.
  if (reproductriceTropJeune(a)) return changementsDestinationBruts(a).filter(c => c.vers !== 'reproducteur');
  return changementsDestinationBruts(a);
}

function changementsDestinationBruts(a: AnimalStatut): { vers: Destination; label: string }[] {
  const f = fem(a);
  switch (destinationDe(a)) {
    case 'vente': return [
      { vers: 'futur_reproducteur', label: 'Conserver pour la reproduction' },
      { vers: 'conserve', label: 'Garder comme animal de compagnie' },
    ];
    case 'conserve': return [
      { vers: 'futur_reproducteur', label: 'Conserver pour la reproduction' },
      { vers: 'reproducteur', label: f ? 'Déclarer reproductrice active' : 'Déclarer reproducteur actif' },
      { vers: 'vente', label: 'Remettre en vente' },
    ];
    case 'futur_reproducteur': return [
      { vers: 'reproducteur', label: f ? 'Valider comme reproductrice active' : 'Valider comme reproducteur actif' },
      { vers: 'conserve', label: 'Garder comme animal de compagnie' },
      { vers: 'vente', label: 'Ne plus conserver : remettre en vente' },
    ];
    case 'reproducteur': return [
      { vers: 'retraite', label: 'Mettre à la retraite' },
      { vers: 'conserve', label: 'Retirer des reproducteurs (animal de compagnie)' },
    ];
    // Retraité : animal de compagnie sur décision de l'éleveur (historique et
    // date de retraite conservés), ou retour en reproduction.
    case 'retraite': return [
      { vers: 'conserve', label: 'Passer en animal de compagnie' },
      { vers: 'reproducteur', label: 'Annuler la retraite' },
    ];
  }
}

/** Message lisible pour un refus de la base (règles de destination). */
export function messageRefusDestination(message: string): string {
  if (message.includes('NON_COMMERCIALISABLE')) return "Cet animal est réservé : annulez d'abord la réservation, ou gardez-le en vente.";
  if (message.includes('RETRAITE_NON_REPRODUCTEUR')) return 'Seul un reproducteur peut être mis à la retraite.';
  if (message.includes('STERILISE_NON_REPRODUCTEUR')) return 'Un animal stérilisé ne peut plus être reproducteur.';
  return message;
}
