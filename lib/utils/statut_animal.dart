// Présence, destination et statut commercial d'un animal : trois notions
// distinctes, une seule saisie (animaux.destination). La base garde
// reproducteur / is_retraite alignés et applique les règles (réservation,
// annonces, saillies) : supabase/migration_destination_animaux.sql.
// Miroir site : website/src/lib/statut-animal.ts.

const kDestinations = ['vente', 'futur_reproducteur', 'reproducteur', 'retraite', 'conserve'];

bool _f(Map<String, dynamic> a) => (a['sexe'] ?? '').toString().toLowerCase().startsWith('f');

/// Destination enregistrée, ou déduite des anciens champs (base pas encore à jour).
/// Par défaut « vente » : « conserve » est toujours un choix de l'éleveur.
String destinationDe(Map<String, dynamic> a) {
  final d = a['destination']?.toString();
  if (kDestinations.contains(d)) return d!;
  if (a['reproducteur'] == true) return a['is_retraite'] == true ? 'retraite' : 'reproducteur';
  return 'vente';
}

/// 'present' | 'cede' | 'decede'
String presenceDe(Map<String, dynamic> a) {
  switch (a['statut']) {
    case 'decede': return 'decede';
    case 'sorti':
    case 'adopte':
    case 'transfere': return 'cede';
    default: return 'present';
  }
}

/// 'disponible' | 'reserve' | 'non_commercialisable' | 'cede' — déduit, jamais saisi.
String commercialDe(Map<String, dynamic> a) {
  final p = presenceDe(a);
  if (p == 'cede') return 'cede';
  if (p == 'decede' || destinationDe(a) != 'vente') return 'non_commercialisable';
  if (const ['reserve', 'en_attente_cession', 'cession_en_cours'].contains(a['statut'])) return 'reserve';
  return 'disponible';
}

/// Dans les effectifs reproducteurs (futurs, actifs, retraités).
bool estDansReproducteurs(Map<String, dynamic> a) =>
    const ['futur_reproducteur', 'reproducteur', 'retraite'].contains(destinationDe(a));

/// Géré comme un petit à placer (vue « Bébés », annonces de portée, réservations).
bool estAPlacer(Map<String, dynamic> a) => destinationDe(a) == 'vente';

String libelleDestination(Map<String, dynamic> a) {
  final f = _f(a);
  switch (destinationDe(a)) {
    case 'futur_reproducteur': return f ? 'Future reproductrice' : 'Futur reproducteur';
    case 'reproducteur': return f ? 'Reproductrice' : 'Reproducteur';
    case 'retraite': return f ? 'Retraitée' : 'Retraité';
    case 'conserve': return f ? 'Conservée hors reproduction' : 'Conservé hors reproduction';
    default: return 'Destiné à la vente';
  }
}

String libellePresence(Map<String, dynamic> a) {
  final f = _f(a);
  switch (presenceDe(a)) {
    case 'cede': return f ? 'Cédée' : 'Cédé';
    case 'decede': return f ? 'Décédée' : 'Décédé';
    default: return f ? 'Présente' : 'Présent';
  }
}

String libelleCommercial(Map<String, dynamic> a) {
  final f = _f(a);
  switch (commercialDe(a)) {
    case 'disponible': return 'Disponible';
    case 'reserve': return a['statut'] == 'reserve' ? (f ? 'Réservée' : 'Réservé') : 'Cession en cours';
    case 'cede': return f ? 'Cédée' : 'Cédé';
    default: return 'Non commercialisable';
  }
}

/// Changements de destination proposés depuis la destination actuelle : (vers, libellé).
List<(String, String)> changementsDestination(Map<String, dynamic> a) {
  if (presenceDe(a) != 'present') return const [];
  final f = _f(a);
  switch (destinationDe(a)) {
    case 'vente':
      return const [('futur_reproducteur', 'Conserver pour la reproduction'), ('conserve', 'Conserver hors reproduction')];
    case 'conserve':
      return [
        ('futur_reproducteur', 'Conserver pour la reproduction'),
        ('reproducteur', f ? 'Déclarer reproductrice active' : 'Déclarer reproducteur actif'),
        ('vente', 'Remettre en vente'),
      ];
    case 'futur_reproducteur':
      return [
        ('reproducteur', f ? 'Valider comme reproductrice active' : 'Valider comme reproducteur actif'),
        ('conserve', 'Conserver hors reproduction'),
        ('vente', 'Ne plus conserver : remettre en vente'),
      ];
    case 'reproducteur':
      return const [('retraite', 'Mettre à la retraite'), ('conserve', 'Retirer des reproducteurs (conservé)')];
    case 'retraite':
      return const [('reproducteur', 'Annuler la retraite')];
  }
  return const [];
}

/// Message lisible pour un refus de la base (règles de destination).
String messageRefusDestination(Object e) {
  final m = e.toString();
  if (m.contains('NON_COMMERCIALISABLE')) return "Cet animal est réservé : annulez d'abord la réservation, ou gardez-le en vente.";
  if (m.contains('RETRAITE_NON_REPRODUCTEUR')) return 'Seul un reproducteur peut être mis à la retraite.';
  return m;
}
