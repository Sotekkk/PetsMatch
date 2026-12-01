// Tableau de bord d'une portée — calculs purs (âge, compteurs, pesées,
// échéances, points de vigilance), sans accès aux données.
// Miroir site : website/src/lib/portee-suivi.ts.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'statut_animal.dart';

class PeseePortee {
  final String id;
  final String animalId;
  /// Jour et heure locale de la pesée.
  final DateTime date;
  final double kg;
  final String? notes;
  const PeseePortee({required this.id, required this.animalId, required this.date, required this.kg, this.notes});
}

class ReglagesPortee {
  /// Gain journalier (% du poids) en dessous duquel la prise est jugée stagnante.
  final double seuilStagnationPct;
  /// Perte (% du poids) au-delà de laquelle elle est signalée.
  final double seuilPertePct;
  /// Nombre de jours sans pesée au-delà duquel une pesée est « manquante ».
  final int delaiPeseeJours;
  const ReglagesPortee({this.seuilStagnationPct = 1, this.seuilPertePct = 0, this.delaiPeseeJours = 3});
}

DateTime _jour(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime? dateJour(String? iso) {
  if (iso == null || iso.length < 10) return null;
  final d = DateTime.tryParse(iso.substring(0, 10));
  return d == null ? null : _jour(d);
}

String jourIso(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Âge en jours à une date donnée (aujourd'hui par défaut), null si inconnu.
int? ageJours(DateTime? naissance, [DateTime? a]) {
  if (naissance == null) return null;
  // Arrondi : un changement d'heure donne des journées de 23 ou 25 h.
  return (_jour(a ?? DateTime.now()).difference(_jour(naissance)).inHours / 24).round();
}

String libelleJ(int? j) => j == null ? '' : j < 0 ? 'J$j' : 'J+$j';

String libelleAge(int? j) {
  if (j == null) return 'Date de naissance non renseignée';
  if (j < 0) return 'Naissance à venir';
  final s = j ~/ 7;
  final jours = '$j jour${j > 1 ? 's' : ''}';
  return s >= 1 ? '$jours ($s semaine${s > 1 ? 's' : ''}${j % 7 != 0 ? ' et ${j % 7} j' : ''})' : jours;
}

String fmtDate(DateTime? d) => d == null
    ? '—'
    : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

String poidsLabel(double kg) {
  if (kg < 1) return '${(kg * 1000).round()} g';
  var s = kg.toStringAsFixed(2);
  if (s.endsWith('0')) s = s.substring(0, s.length - 1);
  return '${s.replaceAll('.', ',')} kg';
}

String signe(num n, [int d = 0]) =>
    '${n > 0 ? '+' : n < 0 ? '−' : ''}${n.abs().toStringAsFixed(d).replaceAll('.', ',')}';

bool estMale(Object? s) => (s ?? '').toString().toLowerCase().startsWith('m');
bool estFemelle(Object? s) => (s ?? '').toString().toLowerCase().startsWith('f');

// ── Compteurs ────────────────────────────────────────────────────────────────
// Règles communes à tout PetsMatch : utils/statut_animal.dart.

/// Encore à l'élevage (pesées, soins collectifs, effectif présent).
bool estPresent(Map<String, dynamic> c) => presenceDe(c) == 'present';

enum TonSituation { actif, conserve, reserve, sorti, decede }

/// Situation affichée : sortie (cédé, décédé), sinon destination conservée,
/// sinon statut commercial (disponible, réservé, cession en cours).
(String, TonSituation) situationChiot(Map<String, dynamic> c) {
  final p = presenceDe(c);
  if (p == 'decede') return (libellePresence(c), TonSituation.decede);
  if (p == 'cede') {
    final d = dateJour(c['date_sortie']?.toString());
    return ('${libellePresence(c)}${d != null ? ' le ${fmtDate(d)}' : ''}', TonSituation.sorti);
  }
  if (destinationDe(c) != 'vente') return (libelleDestination(c), TonSituation.conserve);
  return (libelleCommercial(c), commercialDe(c) == 'reserve' ? TonSituation.reserve : TonSituation.actif);
}

/// Effectifs de la portée. Présents = disponibles + réservés + conservés ;
/// nés = présents + cédés + décédés (les sous-ensembles ne s'additionnent pas au total).
class CompteursPortee {
  final int nes, males, femelles, presents, disponibles, reserves, conserves, cedes, decedes;
  const CompteursPortee({required this.nes, required this.males, required this.femelles, required this.presents,
      required this.disponibles, required this.reserves, required this.conserves, required this.cedes, required this.decedes});
}

CompteursPortee compteurs(List<Map<String, dynamic>> chiots) {
  final presents = chiots.where(estPresent).toList();
  return CompteursPortee(
    nes: chiots.length,
    males: chiots.where((c) => estMale(c['sexe'])).length,
    femelles: chiots.where((c) => estFemelle(c['sexe'])).length,
    presents: presents.length,
    disponibles: presents.where((c) => commercialDe(c) == 'disponible').length,
    reserves: presents.where((c) => commercialDe(c) == 'reserve').length,
    conserves: presents.where((c) => destinationDe(c) != 'vente').length,
    cedes: chiots.where((c) => presenceDe(c) == 'cede').length,
    decedes: chiots.where((c) => presenceDe(c) == 'decede').length,
  );
}

// ── Couleurs des courbes ─────────────────────────────────────────────────────

const _palette = [
  Color(0xFF2F7F8F), Color(0xFFC0567A), Color(0xFF6E9E57), Color(0xFFD98A2B), Color(0xFF7A62B8), Color(0xFF3E9C8F),
  Color(0xFFB5523B), Color(0xFF5B6FB5), Color(0xFF8C7A3E), Color(0xFFA04E9C), Color(0xFF4F8A3A), Color(0xFFC9743B),
];

/// Couleur stable par chiot : ordre des identifiants (inchangé si on renomme).
Map<String, Color> couleursChiots(List<Map<String, dynamic>> chiots) {
  final ids = chiots.map((c) => c['id'].toString()).toList()..sort();
  return {for (var i = 0; i < ids.length; i++) ids[i]: _palette[i % _palette.length]};
}

// ── Pesées ───────────────────────────────────────────────────────────────────

enum NiveauPoids { hausse, stagnation, perte, insuffisant }

class SuiviPoids {
  final PeseePortee? derniere, precedente;
  final int? variationG;
  final double? variationPct, gainJourPct, tendance7jPct;
  final NiveauPoids niveau;
  final int? joursDepuis;
  const SuiviPoids({this.derniere, this.precedente, this.variationG, this.variationPct, this.gainJourPct,
      this.tendance7jPct, this.niveau = NiveauPoids.insuffisant, this.joursDepuis});
}

List<PeseePortee> peseesTriees(Iterable<PeseePortee> p) => [...p]..sort((a, b) => a.date.compareTo(b.date));

SuiviPoids suiviPoids(Iterable<PeseePortee> pesees, [ReglagesPortee r = const ReglagesPortee()]) {
  final p = peseesTriees(pesees);
  final derniere = p.isNotEmpty ? p.last : null;
  final precedente = p.length > 1 ? p[p.length - 2] : null;
  final joursDepuis = derniere == null ? null : DateTime.now().difference(derniere.date).inHours ~/ 24;
  if (derniere == null || precedente == null || precedente.kg <= 0) {
    return SuiviPoids(derniere: derniere, precedente: precedente, joursDepuis: joursDepuis);
  }
  final variationG = ((derniere.kg - precedente.kg) * 1000).round();
  final variationPct = (derniere.kg - precedente.kg) / precedente.kg * 100;
  // Écart réel entre les pesées (au moins une demi-journée).
  final ecartJ = math.max(0.5, derniere.date.difference(precedente.date).inMinutes / 1440);
  final gainJourPct = variationPct / ecartJ;
  PeseePortee? ref;
  for (final x in p.reversed) {
    final d = derniere.date.difference(x.date).inMinutes / 1440;
    if (d >= 5 && d <= 10) { ref = x; break; }
  }
  final tendance = ref != null && ref.kg > 0
      ? (derniere.kg - ref.kg) / ref.kg * 100 * (7 / (derniere.date.difference(ref.date).inMinutes / 1440))
      : null;
  final niveau = variationPct < -r.seuilPertePct
      ? NiveauPoids.perte
      : gainJourPct < r.seuilStagnationPct ? NiveauPoids.stagnation : NiveauPoids.hausse;
  return SuiviPoids(derniere: derniere, precedente: precedente, variationG: variationG, variationPct: variationPct,
      gainJourPct: gainJourPct, tendance7jPct: tendance, niveau: niveau, joursDepuis: joursDepuis);
}

class CouleurNiveau {
  final Color fg, bg;
  final String label;
  const CouleurNiveau(this.fg, this.bg, this.label);
}

const couleurNiveau = {
  NiveauPoids.hausse: CouleurNiveau(Color(0xFF3F7A2E), Color(0xFFEEF5EA), 'Prise de poids'),
  NiveauPoids.stagnation: CouleurNiveau(Color(0xFFA3610B), Color(0xFFFDF3E4), 'Stagnation'),
  NiveauPoids.perte: CouleurNiveau(Color(0xFFB3261E), Color(0xFFFBEAEA), 'Perte de poids'),
  NiveauPoids.insuffisant: CouleurNiveau(Color(0xFF6F767B), Color(0xFFF1F3F4), 'Données insuffisantes'),
};

// ── Soins ────────────────────────────────────────────────────────────────────

class SoinLigne {
  final String table, id, animalId, type, produit;
  final DateTime date;
  final String? dosage;
  String? intervenant;
  SoinLigne({required this.table, required this.id, required this.animalId, required this.date, required this.type,
      required this.produit, this.dosage, this.intervenant});
}

class SoinGroupe {
  final String cle, type, produit;
  final DateTime date;
  String? dosage, intervenant;
  final List<String> animalIds;
  SoinGroupe(this.cle, this.date, this.type, this.produit, this.dosage, this.intervenant, this.animalIds);
}

/// Un soin collectif = une ligne par chiot dans le carnet : regroupées ici
/// (même jour, même type, même produit) pour n'apparaître qu'une fois.
List<SoinGroupe> grouperSoins(List<SoinLigne> lignes) {
  final m = <String, SoinGroupe>{};
  for (final l in lignes) {
    final cle = '${jourIso(l.date)}|${l.type}|${l.produit.trim().toLowerCase()}';
    final g = m[cle];
    if (g != null) {
      if (!g.animalIds.contains(l.animalId)) g.animalIds.add(l.animalId);
      g.dosage ??= l.dosage;
      g.intervenant ??= l.intervenant;
    } else {
      m[cle] = SoinGroupe(cle, l.date, l.type, l.produit, l.dosage, l.intervenant, [l.animalId]);
    }
  }
  return m.values.toList()..sort((a, b) => b.date.compareTo(a.date));
}

/// « Toute la portée » si tous les chiots sont concernés, sinon leurs noms.
String libelleConcernes(List<String> ids, List<Map<String, dynamic>> chiots) {
  if (chiots.length > 1 && chiots.every((c) => ids.contains(c['id'].toString()))) return 'Toute la portée';
  final noms = [
    for (final c in chiots)
      if (ids.contains(c['id'].toString())) ((c['nom'] ?? '').toString().trim().isEmpty ? 'Sans nom' : c['nom'].toString().trim()),
  ];
  if (noms.isEmpty) return '—';
  return noms.length > 3 ? '${noms.take(3).join(', ')} +${noms.length - 3}' : noms.join(', ');
}

// ── Échéances ────────────────────────────────────────────────────────────────

enum CategorieEcheance { vermifuge, vaccin, identification, sevrage, veto, soin, depart, tache }
enum StatutEcheance { aVenir, aujourdhui, enRetard, fait }

class EcheanceSource {
  final String source; // protocole | tache | agenda | cession
  final String id, titre;
  final DateTime date;
  final String? typeActe;
  final List<String> animalIds;
  final bool fait;
  const EcheanceSource({required this.source, required this.id, required this.date, required this.titre,
      this.typeActe, required this.animalIds, required this.fait});
}

class Echeance {
  final String cle, titre;
  final DateTime date;
  final CategorieEcheance categorie;
  StatutEcheance statut = StatutEcheance.aVenir;
  final List<String> animalIds;
  final List<EcheanceSource> sources;
  Echeance(this.cle, this.date, this.titre, this.categorie, this.animalIds, this.sources);
}

const libelleCategorie = {
  CategorieEcheance.vermifuge: 'Vermifuge', CategorieEcheance.vaccin: 'Vaccin',
  CategorieEcheance.identification: 'Identification', CategorieEcheance.sevrage: 'Sevrage',
  CategorieEcheance.veto: 'Vétérinaire', CategorieEcheance.soin: 'Soin', CategorieEcheance.depart: 'Départ',
  CategorieEcheance.tache: 'Tâche',
};

const libelleStatut = {
  StatutEcheance.aVenir: 'À venir', StatutEcheance.aujourdhui: "Aujourd'hui",
  StatutEcheance.enRetard: 'En retard', StatutEcheance.fait: 'Fait',
};

CategorieEcheance categorieEcheance(String titre, String? typeActe, String source) {
  if (source == 'cession') return CategorieEcheance.depart;
  final t = '${typeActe ?? ''} $titre'.toLowerCase();
  if (RegExp('vermif').hasMatch(t)) return CategorieEcheance.vermifuge;
  if (RegExp('vaccin').hasMatch(t)) return CategorieEcheance.vaccin;
  if (RegExp('identif|puce|tatou|i-cad|icad').hasMatch(t)) return CategorieEcheance.identification;
  if (RegExp('sevrage').hasMatch(t)) return CategorieEcheance.sevrage;
  if (RegExp('rdv_veto|v[ée]t[ée]rin|visite').hasMatch(t)) return CategorieEcheance.veto;
  if (RegExp('d[ée]part|cession').hasMatch(t)) return CategorieEcheance.depart;
  if (RegExp('soin|traitement|antiparasit|m[ée]dic|medication').hasMatch(t)) return CategorieEcheance.soin;
  return CategorieEcheance.tache;
}

/// Regroupe les tâches identiques posées chiot par chiot (même jour, même libellé).
List<Echeance> construireEcheances(List<EcheanceSource> sources) {
  final auj = _jour(DateTime.now());
  final m = <String, Echeance>{};
  for (final s in sources) {
    final jour = _jour(s.date);
    final titre = s.titre.trim().isEmpty ? 'Tâche' : s.titre.trim();
    final cle = '${jourIso(jour)}|${titre.toLowerCase()}';
    final e = m[cle];
    if (e != null) {
      for (final id in s.animalIds) { if (!e.animalIds.contains(id)) e.animalIds.add(id); }
      e.sources.add(s);
    } else {
      m[cle] = Echeance(cle, jour, titre, categorieEcheance(titre, s.typeActe, s.source), [...s.animalIds], [s]);
    }
  }
  for (final e in m.values) {
    e.statut = e.sources.every((s) => s.fait)
        ? StatutEcheance.fait
        : e.date.isBefore(auj) ? StatutEcheance.enRetard : e.date == auj ? StatutEcheance.aujourdhui : StatutEcheance.aVenir;
  }
  return m.values.toList()..sort((a, b) => a.date.compareTo(b.date));
}

// ── Points de vigilance ──────────────────────────────────────────────────────

enum NiveauVigilance { alerte, attention, info }

class PointVigilance {
  final NiveauVigilance niveau;
  final String texte;
  /// Onglet à ouvrir : 1 chiots, 2 poids, 3 santé, 4 alimentation, 5 planning.
  final int? onglet;
  const PointVigilance(this.niveau, this.texte, [this.onglet]);
}

List<PointVigilance> pointsVigilance({
  required List<Map<String, dynamic>> chiots,
  required Map<String, SuiviPoids> suivis,
  required List<Echeance> echeances,
  required ReglagesPortee reglages,
  required DateTime? naissance,
  required bool aDesSoins,
  required bool aAlimentation,
}) {
  final out = <PointVigilance>[];
  final presents = chiots.where(estPresent).toList();
  String nom(Map<String, dynamic> c) => (c['nom'] ?? '').toString().trim().isEmpty ? 'Un chiot sans nom' : c['nom'].toString().trim();
  for (final c in presents) {
    final s = suivis[c['id'].toString()];
    if (s?.derniere == null) continue;
    if (s!.niveau == NiveauPoids.perte) {
      out.add(PointVigilance(NiveauVigilance.alerte, '${nom(c)} : perte de ${(s.variationG ?? 0).abs()} g depuis la pesée du ${fmtDate(s.precedente?.date)}.', 2));
    } else if (s.niveau == NiveauPoids.stagnation) {
      out.add(PointVigilance(NiveauVigilance.attention, '${nom(c)} : prise de poids faible depuis la pesée du ${fmtDate(s.precedente?.date)}.', 2));
    }
  }
  final sansPesee = presents.where((c) => suivis[c['id'].toString()]?.derniere == null).toList();
  if (sansPesee.isNotEmpty) {
    out.add(PointVigilance(NiveauVigilance.attention, sansPesee.length == presents.length
        ? "Aucun chiot n'a encore été pesé."
        : '${sansPesee.map(nom).join(', ')} : aucune pesée enregistrée.', 2));
  }
  final enRetardPesee = presents.where((c) {
    final j = suivis[c['id'].toString()]?.joursDepuis;
    return j != null && j > reglages.delaiPeseeJours;
  }).toList();
  if (enRetardPesee.isNotEmpty) {
    final j = enRetardPesee.map((c) => suivis[c['id'].toString()]!.joursDepuis ?? 0).reduce(math.max);
    out.add(PointVigilance(NiveauVigilance.attention,
        'Pesée manquante : ${enRetardPesee.length == presents.length ? 'toute la portée' : enRetardPesee.map(nom).join(', ')} (dernière il y a $j jours).', 2));
  }
  final retard = echeances.where((e) => e.statut == StatutEcheance.enRetard).toList();
  for (final e in retard.take(3)) {
    out.add(PointVigilance(NiveauVigilance.alerte, 'En retard : ${e.titre} (prévu le ${fmtDate(e.date)}).', 5));
  }
  if (retard.length > 3) {
    final n = retard.length - 3;
    out.add(PointVigilance(NiveauVigilance.alerte, '$n autre${n > 1 ? 's' : ''} échéance${n > 1 ? 's' : ''} en retard.', 5));
  }
  final dans7 = _jour(DateTime.now()).add(const Duration(days: 7));
  final proches = echeances.where((e) =>
      (e.statut == StatutEcheance.aVenir || e.statut == StatutEcheance.aujourdhui) && !e.date.isAfter(dans7));
  for (final e in proches.take(3)) {
    out.add(PointVigilance(NiveauVigilance.info,
        '${e.categorie == CategorieEcheance.veto ? 'Rendez-vous' : 'Échéance'} ${e.statut == StatutEcheance.aujourdhui ? "aujourd'hui" : 'le ${fmtDate(e.date)}'} : ${e.titre}.', 5));
  }
  if (naissance == null) {
    out.add(const PointVigilance(NiveauVigilance.attention, 'Date de naissance de la portée non renseignée : âges et échéances ne peuvent pas être calculés.'));
  }
  final sansNom = presents.where((c) => (c['nom'] ?? '').toString().trim().isEmpty).length;
  if (sansNom > 0) out.add(PointVigilance(NiveauVigilance.info, '$sansNom chiot${sansNom > 1 ? 's' : ''} sans nom.', 1));
  final sansSexe = presents.where((c) => !estMale(c['sexe']) && !estFemelle(c['sexe'])).length;
  if (sansSexe > 0) out.add(PointVigilance(NiveauVigilance.info, 'Sexe non renseigné pour $sansSexe chiot${sansSexe > 1 ? 's' : ''}.', 1));
  if (!aAlimentation && presents.isNotEmpty) out.add(const PointVigilance(NiveauVigilance.info, 'Alimentation de la portée non renseignée.', 4));
  if (!aDesSoins && presents.isNotEmpty && (ageJours(naissance) ?? 0) >= 14) {
    out.add(const PointVigilance(NiveauVigilance.info, 'Aucun soin enregistré pour cette portée.', 3));
  }
  return out;
}

// ── Observations & alimentation ──────────────────────────────────────────────

const categoriesObservation = <(String, String)>[
  ('yeux', 'Ouverture des yeux'),
  ('marche', 'Début de la marche'),
  ('comportement', 'Comportement'),
  ('allaitement', 'Allaitement'),
  ('socialisation', 'Socialisation'),
  ('sevrage', 'Sevrage'),
  ('digestif', 'Troubles digestifs'),
  ('generale', 'Observation générale'),
];
String libelleCategorieObs(String v) =>
    categoriesObservation.firstWhere((c) => c.$1 == v, orElse: () => (v, v)).$2;

const modesAlimentation = <(String, String)>[
  ('maternel', 'Allaitement maternel'),
  ('complementaire', 'Allaitement maternel + complément'),
  ('artificiel', 'Allaitement artificiel (biberon)'),
  ('sevrage', 'Sevrage en cours'),
  ('solide', 'Alimentation solide'),
];
String libelleModeAlim(String v) => modesAlimentation.firstWhere((c) => c.$1 == v, orElse: () => (v, v)).$2;
