// Présence, destination et statut commercial d'un animal : trois notions
// distinctes, une seule saisie (animaux.destination). La base garde
// reproducteur / is_retraite alignés et applique les règles (réservation,
// annonces, saillies) : supabase/migration_destination_animaux.sql.
// Miroir site : website/src/lib/statut-animal.ts.

const kDestinations = ['vente', 'futur_reproducteur', 'reproducteur', 'retraite', 'conserve'];

bool _f(Map<String, dynamic> a) => (a['sexe'] ?? '').toString().toLowerCase().startsWith('f');

/// Âge minimal d'une femelle pour être reproductrice active (condition
/// d'éligibilité, jamais une mise à la reproduction automatique). Contrôle
/// serveur : migration_age_reproductrice.sql.
const kAgeMinReproductriceMois = 12;

/// Âge en mois révolus d'après la date de naissance (null si inconnue).
int? ageEnMois(Object? naissance, [DateTime? ref]) {
  final n = DateTime.tryParse((naissance ?? '').toString());
  if (n == null) return null;
  final r = ref ?? DateTime.now();
  var mois = (r.year - n.year) * 12 + (r.month - n.month);
  if (r.day < n.day) mois--;
  return mois;
}

/// Femelle de moins de 12 mois : future reproductrice au plus, jamais active.
bool reproductriceTropJeune(Map<String, dynamic> a, [DateTime? ref]) {
  if (!_f(a)) return false;
  final age = ageEnMois(a['date_naissance'], ref);
  return age != null && age < kAgeMinReproductriceMois;
}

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
    case 'conserve': return 'Animal de compagnie';
    default: return (a['portee_id'] ?? '').toString().isNotEmpty ? 'Destiné à la vente' : 'Non affecté à la reproduction';
  }
}

// ── Statut reproducteur et stérilisation ────────────────────────────────
// Présence, statut reproducteur et stérilisation sont indépendants. Un animal
// stérilisé ne peut être ni reproducteur actif ni futur reproducteur : la base
// le bascule (retraité / animal de compagnie), migration_sterilisation_reproduction.sql.

/// 'actif' | 'futur' | 'retraite' | 'compagnie' | 'non_affecte'
String statutReproducteurDe(Map<String, dynamic> a) {
  final d = destinationDe(a);
  final steril = a['sterilise'] == true;
  if (d == 'retraite') return 'retraite';
  if (d == 'reproducteur') return steril ? 'retraite' : reproductriceTropJeune(a) ? 'futur' : 'actif';
  if (d == 'futur_reproducteur') return steril ? 'compagnie' : 'futur';
  if (d == 'conserve') return 'compagnie';
  return 'non_affecte';
}

/// Reproducteur actif présent dans l'élevage (ni futur, ni retraité, ni stérilisé).
bool estReproducteurActif(Map<String, dynamic> a) =>
    presenceDe(a) == 'present' && statutReproducteurDe(a) == 'actif';

String libelleStatutReproducteur(Map<String, dynamic> a) {
  final f = _f(a);
  switch (statutReproducteurDe(a)) {
    case 'actif': return f ? 'Reproductrice active' : 'Reproducteur actif';
    case 'futur': return f ? 'Future reproductrice' : 'Futur reproducteur';
    case 'retraite': return f ? 'Retraitée' : 'Retraité';
    case 'compagnie': return 'Animal de compagnie';
    default: return 'Non affecté à la reproduction';
  }
}

/// 'sterilise' | 'non_sterilise' | 'non_renseigne'
String statutSterilisationDe(Map<String, dynamic> a) {
  if (a['sterilise'] == true) return 'sterilise';
  if (a['sterilise'] == false) return 'non_sterilise';
  return 'non_renseigne';
}

String libelleSterilisation(Map<String, dynamic> a) {
  final f = _f(a);
  switch (statutSterilisationDe(a)) {
    case 'sterilise': return f ? 'Stérilisée' : 'Stérilisé';
    case 'non_sterilise': return f ? 'Non stérilisée' : 'Non stérilisé';
    default: return 'Non renseigné';
  }
}

/// Stérilisation enregistrée : nouveaux statuts possibles (vers, libellé) ;
/// vide = rien à confirmer.
List<(String, String)> destinationsApresSterilisation(Map<String, dynamic> a) {
  final f = _f(a);
  switch (destinationDe(a)) {
    case 'reproducteur': return [('retraite', f ? 'Retraitée' : 'Retraité'), ('conserve', 'Animal de compagnie')];
    case 'futur_reproducteur': return const [('conserve', 'Animal de compagnie')];
  }
  return const [];
}

// ── Catégories de l'onglet « Présents » et compteurs d'effectifs ────────
const kCategoriesPresents = [
  ('tous', 'Tous les animaux présents'),
  ('actifs', 'Reproducteurs actifs'),
  ('futurs', 'Futurs reproducteurs'),
  ('retraites', 'Retraités'),
  ('compagnie', 'Animaux de compagnie'),
  ('jeunes', 'Chiots / Jeunes animaux'),
];

/// Petit d'une portée à placer (vue « Chiots / Jeunes animaux »).
bool estJeuneAPlacer(Map<String, dynamic> a) =>
    (a['portee_id'] ?? '').toString().isNotEmpty && estAPlacer(a);

bool dansCategorie(Map<String, dynamic> a, String c) {
  switch (c) {
    case 'actifs': return statutReproducteurDe(a) == 'actif';
    case 'futurs': return statutReproducteurDe(a) == 'futur';
    case 'retraites': return statutReproducteurDe(a) == 'retraite';
    case 'compagnie': return statutReproducteurDe(a) == 'compagnie';
    case 'jeunes': return estJeuneAPlacer(a);
  }
  return true;
}

/// Effectifs des animaux présents : sous-ensembles distincts, jamais additionnés au total.
Map<String, int> compteursEffectifs(Iterable<Map<String, dynamic>> animaux) {
  final out = {for (final c in kCategoriesPresents) c.$1: 0};
  for (final a in animaux) {
    if (presenceDe(a) != 'present') continue;
    for (final c in kCategoriesPresents) {
      if (dansCategorie(a, c.$1)) out[c.$1] = out[c.$1]! + 1;
    }
  }
  return out;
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
  // Stérilisé : plus de retour vers la reproduction.
  if (a['sterilise'] == true) {
    return _changementsBruts(a).where((c) => c.$1 != 'reproducteur' && c.$1 != 'futur_reproducteur').toList();
  }
  // Femelle de moins de 12 mois : pas encore reproductrice active.
  if (reproductriceTropJeune(a)) return _changementsBruts(a).where((c) => c.$1 != 'reproducteur').toList();
  return _changementsBruts(a);
}

List<(String, String)> _changementsBruts(Map<String, dynamic> a) {
  final f = _f(a);
  switch (destinationDe(a)) {
    case 'vente':
      return const [('futur_reproducteur', 'Conserver pour la reproduction'), ('conserve', 'Garder comme animal de compagnie')];
    case 'conserve':
      return [
        ('futur_reproducteur', 'Conserver pour la reproduction'),
        ('reproducteur', f ? 'Déclarer reproductrice active' : 'Déclarer reproducteur actif'),
        ('vente', 'Remettre en vente'),
      ];
    case 'futur_reproducteur':
      return [
        ('reproducteur', f ? 'Valider comme reproductrice active' : 'Valider comme reproducteur actif'),
        ('conserve', 'Garder comme animal de compagnie'),
        ('vente', 'Ne plus conserver : remettre en vente'),
      ];
    case 'reproducteur':
      return const [('retraite', 'Mettre à la retraite'), ('conserve', 'Retirer des reproducteurs (animal de compagnie)')];
    // Retraité : animal de compagnie sur décision de l'éleveur (historique et
    // date de retraite conservés), ou retour en reproduction.
    case 'retraite':
      return const [('conserve', 'Passer en animal de compagnie'), ('reproducteur', 'Annuler la retraite')];
  }
  return const [];
}

/// Message lisible pour un refus de la base (règles de destination).
String messageRefusDestination(Object e) {
  final m = e.toString();
  if (m.contains('NON_COMMERCIALISABLE')) return "Cet animal est réservé : annulez d'abord la réservation, ou gardez-le en vente.";
  if (m.contains('RETRAITE_NON_REPRODUCTEUR')) return 'Seul un reproducteur peut être mis à la retraite.';
  if (m.contains('STERILISE_NON_REPRODUCTEUR')) return 'Un animal stérilisé ne peut plus être reproducteur.';
  return m;
}
