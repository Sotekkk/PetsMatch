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
    case 'conserve': return f ? 'Conservée hors reproduction' : 'Conservé hors reproduction';
    default: return 'Destiné à la vente';
  }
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
  const f = fem(a);
  switch (destinationDe(a)) {
    case 'vente': return [
      { vers: 'futur_reproducteur', label: 'Conserver pour la reproduction' },
      { vers: 'conserve', label: 'Conserver hors reproduction' },
    ];
    case 'conserve': return [
      { vers: 'futur_reproducteur', label: 'Conserver pour la reproduction' },
      { vers: 'reproducteur', label: f ? 'Déclarer reproductrice active' : 'Déclarer reproducteur actif' },
      { vers: 'vente', label: 'Remettre en vente' },
    ];
    case 'futur_reproducteur': return [
      { vers: 'reproducteur', label: f ? 'Valider comme reproductrice active' : 'Valider comme reproducteur actif' },
      { vers: 'conserve', label: 'Conserver hors reproduction' },
      { vers: 'vente', label: 'Ne plus conserver : remettre en vente' },
    ];
    case 'reproducteur': return [
      { vers: 'retraite', label: 'Mettre à la retraite' },
      { vers: 'conserve', label: 'Retirer des reproducteurs (conservé)' },
    ];
    case 'retraite': return [
      { vers: 'reproducteur', label: 'Annuler la retraite' },
    ];
  }
}

/** Message lisible pour un refus de la base (règles de destination). */
export function messageRefusDestination(message: string): string {
  if (message.includes('NON_COMMERCIALISABLE')) return "Cet animal est réservé : annulez d'abord la réservation, ou gardez-le en vente.";
  if (message.includes('RETRAITE_NON_REPRODUCTEUR')) return 'Seul un reproducteur peut être mis à la retraite.';
  return message;
}
