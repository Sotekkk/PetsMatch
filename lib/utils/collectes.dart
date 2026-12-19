/// Collectes & solidarité (profil association) — miroir de
/// `website/src/lib/collectes.ts` (garder les deux identiques).
/// Base : supabase/migration_collectes_solidaires.sql.
///
/// - Financière : objectif en euros + lien HelloAsso. Aucun paiement ne passe
///   par PetsMatch. Jauge affichée seulement si le montant vient d'une
///   synchronisation HelloAsso récente (jamais d'un chiffre saisi à la main).
/// - Matérielle : besoins (désignation, quantité, unité) ; quantités promises
///   et reçues calculées par la base à partir des participations.
library;

import 'dart:math' as math;

import 'package:intl/intl.dart';

const kSelectCollecte = '*, collecte_besoins(*)';

const kTypesCollecte = <String, (String, String)>{
  'financiere': ('Don financier',
      'Collecte de fonds pour un soin, une intervention, un sauvetage, la prise en charge d\'animaux…'),
  'materielle': ('Don matériel',
      'Collecte de matériel (nourriture, couvertures, caisses de transport, équipements…)'),
};

String libelleTypeCollecte(String? t) => kTypesCollecte[t]?.$1 ?? 'Collecte';

const kLibellesStatutCollecte = <String, String>{
  'brouillon': 'Brouillon',
  'publiee': 'En cours',
  'suspendue': 'Suspendue',
  'cloturee': 'Clôturée',
};

const kModalitesCollecte = <(String, String)>[
  ('depot', 'Dépôt sur place'),
  ('livraison', 'Livraison'),
  ('envoi', 'Envoi postal'),
];

const kUnitesSuggerees = ['unités', 'kg', 'sacs', 'paquets', 'boîtes', 'litres'];
const kMaxPhotosCollecte = 5;
const kMaxVideosCollecte = 2;

/// Jour local au format AAAA-MM-JJ.
String aujourdhuiIso([DateTime? d]) => DateFormat('yyyy-MM-dd').format(d ?? DateTime.now());

String _s(Map<String, dynamic> c, String k) => (c[k] ?? '').toString();
double _n(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

/// Date de fin passée (la collecte est alors terminée, même publiée).
bool dateFinPassee(Map<String, dynamic> c, [String? jour]) {
  final f = _s(c, 'date_fin');
  return f.isNotEmpty && f.compareTo(jour ?? aujourdhuiIso()) < 0;
}

/// Collecte terminée : clôturée, ou date de fin passée.
bool estTerminee(Map<String, dynamic> c, [String? jour]) =>
    _s(c, 'statut') == 'cloturee' || (_s(c, 'statut') != 'brouillon' && dateFinPassee(c, jour));

/// En cours : publiée et pas terminée (participation et dons ouverts).
bool estEnCours(Map<String, dynamic> c, [String? jour]) =>
    _s(c, 'statut') == 'publiee' && !dateFinPassee(c, jour);

/// Statut affiché (une collecte publiée dont la date de fin est passée est « Terminée »).
String libelleStatutCollecte(Map<String, dynamic> c, [String? jour]) {
  if (_s(c, 'statut') == 'publiee' && dateFinPassee(c, jour)) return 'Terminée';
  return kLibellesStatutCollecte[_s(c, 'statut')] ?? _s(c, 'statut');
}

/// Teinte de la puce de statut (kTeintesStatut du kit de gestion).
String teinteStatutCollecte(Map<String, dynamic> c, [String? jour]) {
  final s = _s(c, 'statut');
  if (s == 'brouillon') return 'ambre';
  if (s == 'suspendue') return 'gris';
  if (estTerminee(c, jour)) return 'teal';
  return 'vert';
}

// ── HelloAsso ────────────────────────────────────────────────────────────

/// Rubrique de l'adresse HelloAsso → type de formulaire de l'API v5.
const kFormulairesHelloAsso = <String, String>{
  'collectes': 'CrowdFunding',
  'formulaires': 'Donation',
  'dons': 'Donation',
  'adhesions': 'Membership',
  'evenements': 'Event',
  'boutiques': 'Shop',
  'paiements': 'PaymentForm',
};

class LienHelloAsso {
  final String organisation, rubrique, formulaire, typeApi, url;
  const LienHelloAsso(this.organisation, this.rubrique, this.formulaire, this.typeApi, this.url);
}

/// Lien de campagne HelloAsso valide :
/// `https://www.helloasso.com/associations/<association>/<rubrique>/<campagne>`.
/// Tout autre domaine (y compris un domaine ressemblant) est refusé.
LienHelloAsso? analyserLienHelloAsso(String? brut) {
  final s = (brut ?? '').trim();
  if (s.isEmpty) return null;
  final u = Uri.tryParse(s);
  if (u == null || u.scheme != 'https') return null;
  if (u.host != 'www.helloasso.com' && u.host != 'helloasso.com') return null;
  final m = RegExp(r'^/associations/([a-z0-9-]+)/([a-z-]+)/([a-z0-9-]+)/?', caseSensitive: false).firstMatch(u.path);
  if (m == null) return null;
  final rubrique = m.group(2)!.toLowerCase();
  final typeApi = kFormulairesHelloAsso[rubrique];
  if (typeApi == null) return null;
  final org = m.group(1)!.toLowerCase();
  final form = m.group(3)!.toLowerCase();
  return LienHelloAsso(org, rubrique, form, typeApi, 'https://www.helloasso.com/associations/$org/$rubrique/$form');
}

/// Synchronisation jugée fiable pendant 7 jours.
const kSynchroValide = Duration(days: 7);

class JaugeFinanciere {
  final double collecte, objectif;
  final int pourcentage;
  final DateTime synchroAt;
  const JaugeFinanciere(this.collecte, this.objectif, this.pourcentage, this.synchroAt);
}

/// Jauge financière : uniquement avec un montant synchronisé depuis HelloAsso
/// dans les 7 derniers jours et un objectif. Sinon null (aucune jauge).
JaugeFinanciere? jaugeFinanciere(Map<String, dynamic> c, [DateTime? maintenant]) {
  if (_s(c, 'type_collecte') != 'financiere') return null;
  final objectif = _n(c['objectif_montant']);
  if (objectif <= 0 || c['montant_collecte'] == null) return null;
  final t = DateTime.tryParse(_s(c, 'montant_synchro_at'));
  if (t == null || (maintenant ?? DateTime.now()).difference(t) > kSynchroValide) return null;
  final collecte = math.max(0.0, _n(c['montant_collecte']));
  return JaugeFinanciere(collecte, objectif, (collecte / objectif * 100).round(), t.toLocal());
}

// ── Besoins matériels ────────────────────────────────────────────────────

/// Quantité encore à promettre (jamais négative).
double resteAPromettre(Map<String, dynamic> b) =>
    math.max(0, _n(b['quantite_recherchee']) - _n(b['quantite_promise']));

/// Parts reçue et promise (non encore reçue) du besoin, entre 0 et 1.
(double, double) progressionBesoin(Map<String, dynamic> b) {
  final total = _n(b['quantite_recherchee']);
  if (total <= 0) return (0, 0);
  final recu = math.min(1.0, _n(b['quantite_recue']) / total);
  final promis = math.min(1.0 - recu, math.max(0.0, (_n(b['quantite_promise']) - _n(b['quantite_recue'])) / total));
  return (recu, promis);
}

final _fmtNombre = NumberFormat.decimalPattern('fr_FR')..maximumFractionDigits = 2;
final _fmtEuros = NumberFormat.decimalPattern('fr_FR')..maximumFractionDigits = 0;

/// « 12 » / « 2,5 » : nombre sans décimales inutiles.
String nombreCollecte(dynamic n) => _fmtNombre.format(_n(n));

String quantiteAvecUnite(dynamic n, String? unite) =>
    '${nombreCollecte(n)}${(unite ?? '').trim().isNotEmpty ? ' ${unite!.trim()}' : ''}';

String euros(dynamic n) => '${_fmtEuros.format(_n(n))} €';

/// Besoins triés dans l'ordre de saisie.
List<Map<String, dynamic>> besoinsTries(Map<String, dynamic> c) {
  final l = [for (final b in (c['collecte_besoins'] as List?) ?? const []) Map<String, dynamic>.from(b as Map)];
  l.sort((a, b) => _n(a['ordre']).compareTo(_n(b['ordre'])));
  return l;
}

// ── Formulaire ───────────────────────────────────────────────────────────

class BesoinSaisi {
  String? id;
  String designation, quantite, unite;
  BesoinSaisi({this.id, this.designation = '', this.quantite = '', this.unite = ''});
}

double? _nombreSaisi(String s) => double.tryParse(s.replaceAll(RegExp(r'\s'), '').replaceAll(',', '.'));

/// Montant ou quantité saisi : positif, sinon null.
double? montantSaisi(String s) {
  final n = _nombreSaisi(s);
  return s.trim().isNotEmpty && n != null && n > 0 ? n : null;
}

/// Premier champ manquant ou invalide (null si tout est bon). [brouillon] : seul le titre est exigé.
String? erreurFormulaireCollecte({
  required String type,
  required String titre,
  required String description,
  required String objectif,
  required String helloasso,
  required String dateFin,
  required List<BesoinSaisi> besoins,
  required List<String> modalites,
  bool brouillon = false,
  String? jour,
}) {
  if (titre.trim().isEmpty) return 'Titre de la collecte : champ obligatoire.';
  if (dateFin.isNotEmpty && dateFin.compareTo(jour ?? aujourdhuiIso()) < 0) return 'La date de fin ne peut pas être passée.';
  if (type == 'financiere' && helloasso.trim().isNotEmpty && analyserLienHelloAsso(helloasso) == null) {
    return 'Lien HelloAsso invalide : collez l\'adresse de la campagne (https://www.helloasso.com/associations/…).';
  }
  if (type == 'financiere' && objectif.trim().isNotEmpty) {
    final o = _nombreSaisi(objectif);
    if (o == null || o <= 0) return 'L\'objectif de collecte doit être un montant positif.';
  }
  for (final b in besoins) {
    if (b.designation.trim().isEmpty && b.quantite.trim().isEmpty) continue;
    if (b.designation.trim().isEmpty) return 'Chaque besoin doit avoir une désignation.';
    final q = _nombreSaisi(b.quantite);
    if (q == null || q <= 0) return 'Quantité recherchée invalide pour « ${b.designation.trim()} ».';
  }
  if (brouillon) return null;
  if (description.trim().isEmpty) return 'Description : champ obligatoire.';
  if (type == 'financiere') {
    if (objectif.trim().isEmpty) return 'Objectif de collecte : champ obligatoire.';
    if (helloasso.trim().isEmpty) return 'Lien de la collecte (HelloAsso) : champ obligatoire.';
  } else {
    if (!besoins.any((b) => b.designation.trim().isNotEmpty)) return 'Ajoutez au moins un besoin.';
    if (modalites.isEmpty) return 'Indiquez au moins une modalité : dépôt, livraison ou envoi.';
  }
  return null;
}

/// Message lisible pour une erreur renvoyée par la base.
String messageErreurCollecte(Object? e) {
  final m = e?.toString() ?? '';
  if (m.contains('COLLECTE_ASSOCIATION_NON_VERIFIEE')) {
    return 'La publication est réservée aux associations vérifiées. Votre dossier est en cours de vérification : enregistrez la collecte en brouillon.';
  }
  if (m.contains('COLLECTE_LIEN_HELLOASSO')) return 'Lien HelloAsso invalide.';
  if (m.contains('COLLECTE_OBJECTIF')) return 'Objectif de collecte requis.';
  if (m.contains('COLLECTE_CLOTUREE')) return 'Une collecte clôturée ne peut pas être rouverte.';
  if (m.contains('COLLECTE_FERMEE')) return 'Cette collecte n\'accepte plus de participations.';
  if (m.contains('COLLECTE_QUANTITE_DEPASSEE')) return 'La quantité dépasse ce qu\'il reste à trouver. Actualisez la page.';
  if (m.contains('COLLECTE_PARTICIPATION_VERROUILLEE')) return 'Ce don a déjà été reçu par l\'association.';
  return m.isEmpty ? 'Une erreur est survenue.' : m;
}

const kRaisonsSignalementCollecte = <(String, String)>[
  ('contenu_inapproprie', 'Contenu inapproprié'),
  ('spam', 'Spam ou arnaque'),
  ('maltraitance', 'Maltraitance animale'),
  ('autre', 'Autre'),
];
