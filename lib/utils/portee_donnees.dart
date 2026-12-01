// Tableau de bord d'une portée — chargement des données. Aucune copie : les
// pesées et les soins sont lus dans le carnet de chaque chiot, les échéances
// dans les protocoles, les tâches et l'agenda de l'élevage.
// Miroir site : website/src/lib/portee-donnees.ts.
import 'package:supabase_flutter/supabase_flutter.dart';
import 'portee_suivi.dart';

class ParentPortee {
  final String? id;
  final String nom;
  final String? race, photoUrl;
  final bool male;
  const ParentPortee({this.id, required this.nom, this.race, this.photoUrl, required this.male});
}

class DonneesPortee {
  final String pid;
  final List<Map<String, dynamic>> chiots;
  final ParentPortee? pere, mere;
  final String? photoUrl;
  final ReglagesPortee reglages;
  final List<PeseePortee> pesees;
  final List<SoinLigne> soins;
  final List<EcheanceSource> echeances;
  final List<Map<String, dynamic>> observations;
  final List<Map<String, dynamic>> alimentation;
  /// Tables propres à la portée absentes (migration non appliquée).
  final bool tablesAbsentes;
  const DonneesPortee({required this.pid, required this.chiots, this.pere, this.mere, this.photoUrl,
      required this.reglages, required this.pesees, required this.soins, required this.echeances,
      required this.observations, required this.alimentation, this.tablesAbsentes = false});
}

const _colsChiot = 'id, nom, sexe, statut, destination, is_retraite, portee_id, date_sortie, uid_acquereur, destinataire_nom, photo_url, date_naissance, race, espece, identification, reproducteur, '
    'uid_eleveur, profile_id, nom_pere, puce_pere, race_pere, nom_mere, puce_mere, race_mere';

String _t(Object? v) => (v ?? '').toString().trim();
String _listePg(List<String> ids) => '{${ids.map((i) => '"${i.replaceAll('"', '')}"').join(',')}}';
String _inPg(List<String> ids) => '(${ids.map((i) => '"${i.replaceAll('"', '')}"').join(',')})';

/// Date de la portée : la plus ancienne date de naissance des chiots.
DateTime? naissancePortee(List<Map<String, dynamic>> chiots) {
  final dates = chiots.map((c) => dateJour(c['date_naissance']?.toString())).whereType<DateTime>().toList()..sort();
  return dates.isEmpty ? null : dates.first;
}

final _supa = Supabase.instance.client;

Future<List<Map<String, dynamic>>> _liste(Future<dynamic> f) async {
  try {
    return List<Map<String, dynamic>>.from(await f as List);
  } catch (_) {
    return const [];
  }
}

Future<ParentPortee?> _trouverParent(Map<String, dynamic> chiot, bool male, String? idConnu) async {
  final nom = _t(male ? chiot['nom_pere'] : chiot['nom_mere']);
  final puce = _t(male ? chiot['puce_pere'] : chiot['puce_mere']);
  final race = _t(male ? chiot['race_pere'] : chiot['race_mere']);
  Map<String, dynamic>? row;
  try {
    if (idConnu != null) {
      row = await _supa.from('animaux').select('id, nom, race, photo_url').eq('id', idConnu).maybeSingle();
    }
    final eleveur = _t(chiot['uid_eleveur']);
    if (row == null && eleveur.isNotEmpty && (puce.isNotEmpty || nom.isNotEmpty)) {
      // Animaux de l'élevage : puce (sans espaces ni casse), sinon nom ou nom
      // de pedigree — une puce saisie autrement sur les petits ne doit pas
      // empêcher de retrouver le parent par son nom.
      final l = List<Map<String, dynamic>>.from(await _supa.from('animaux')
          .select('id, nom, nom_pedigree, sexe, identification, race, photo_url, profile_id')
          .eq('uid_eleveur', eleveur).neq('id', chiot['id'].toString()).limit(2000));
      // Même profil que les petits d'abord : un homonyme d'un autre profil du
      // compte (association…) ne prend pas la place du vrai parent.
      final profil = _t(chiot['profile_id']);
      if (profil.isNotEmpty) {
        l.sort((a, b) => (_t(a['profile_id']) == profil ? 0 : 1).compareTo(_t(b['profile_id']) == profil ? 0 : 1));
      }
      String norm(Object? v) => _t(v).replaceAll(RegExp(r'\s+'), '').toUpperCase();
      String bas(Object? v) => _t(v).toLowerCase();
      final candidats = l.where((a) {
        final sx = _t(a['sexe']).toLowerCase();
        return sx.isEmpty || sx.startsWith(male ? 'm' : 'f');
      }).toList();
      Map<String, dynamic>? trouve(bool Function(Map<String, dynamic>) f) {
        for (final a in candidats) {
          if (f(a)) return a;
        }
        return null;
      }
      row = (puce.isNotEmpty ? trouve((a) => norm(a['identification']) == norm(puce)) : null)
          ?? (nom.isNotEmpty ? trouve((a) => bas(a['nom']) == bas(nom) || bas(a['nom_pedigree']) == bas(nom)) : null);
    }
  } catch (_) {}
  if (row == null && nom.isEmpty) return null;
  return ParentPortee(
    id: row?['id']?.toString(),
    nom: _t(row?['nom']).isNotEmpty ? _t(row?['nom']) : nom,
    race: _t(row?['race']).isNotEmpty ? _t(row?['race']) : (race.isEmpty ? null : race),
    photoUrl: row?['photo_url']?.toString(),
    male: male,
  );
}

Future<DonneesPortee?> chargerPortee(String pid) async {
  // Base pas encore à jour (migration_destination_animaux.sql) : colonne
  // « destination » absente → relecture sans elle (règles déduites des
  // anciens champs, utils/statut_animal.dart) plutôt que « portée introuvable ».
  var colonneAbsente = false;
  List<Map<String, dynamic>> chiots;
  try {
    chiots = List<Map<String, dynamic>>.from(await _supa.from('animaux').select(_colsChiot).eq('portee_id', pid).order('nom'));
  } on PostgrestException catch (e) {
    if (!RegExp('destination|does not exist|42703').hasMatch('${e.code} ${e.message}')) return null;
    colonneAbsente = true;
    chiots = await _liste(_supa.from('animaux').select(_colsChiot.replaceFirst('destination, ', '')).eq('portee_id', pid).order('nom'));
  } catch (_) {
    return null;
  }
  if (chiots.isEmpty) return null;
  final ids = chiots.map((c) => c['id'].toString()).toList();
  final ref = chiots.first;

  var tablesAbsentes = colonneAbsente;
  Future<List<Map<String, dynamic>>> propre(Future<dynamic> f) async {
    try {
      return List<Map<String, dynamic>>.from(await f as List);
    } on PostgrestException catch (e) {
      if (RegExp('does not exist|schema cache|relation|Could not find', caseSensitive: false).hasMatch(e.message)) tablesAbsentes = true;
      return const [];
    } catch (_) {
      return const [];
    }
  }

  final r = await Future.wait([
    _liste(_supa.from('gestations').select('animal_id').eq('portee_id', pid).limit(1)),
    propre(_supa.from('portees').select('photo_url, seuil_stagnation_pct, seuil_perte_pct, delai_pesee_jours').eq('portee_id', pid)),
    propre(_supa.from('portee_observations').select().eq('portee_id', pid).order('date', ascending: false).order('created_at', ascending: false)),
    propre(_supa.from('portee_alimentation').select().eq('portee_id', pid).order('date_effet', ascending: false).order('created_at', ascending: false)),
    // Plus récentes d'abord : si le serveur plafonne le nombre de lignes,
    // ce sont les plus anciennes qui manquent, jamais les dernières pesées.
    _liste(_supa.from('poids').select('id, animal_id, date, valeur, notes, created_at, extra_data').inFilter('animal_id', ids)
        .order('date', ascending: false).order('created_at', ascending: false).range(0, 4999)),
    _liste(_supa.from('vermifuges').select('id, animal_id, date, produit, dosage').inFilter('animal_id', ids)),
    _liste(_supa.from('vaccinations').select('id, animal_id, date, vaccin, veterinaire').inFilter('animal_id', ids)),
    _liste(_supa.from('antiparasitaires').select('id, animal_id, date, produit').inFilter('animal_id', ids)),
    _liste(_supa.from('traitements').select('id, animal_id, date, nom, posologie, veterinaire, type').inFilter('animal_id', ids)),
    _liste(_supa.from('visites').select('id, animal_id, date, motif, diagnostic, veterinaire').inFilter('animal_id', ids)),
    _liste(_supa.from('plan_taches').select('id, animal_id, label, date_prevue, statut, type_acte')
        .or('portee_id.eq.$pid,animal_id.in.${_inPg(ids)}').neq('statut', 'annule')),
    _liste(_supa.from('taches_elevage').select('id, animal_id, animaux_ids, titre, date, statut')
        .or('animal_id.in.${_inPg(ids)},animaux_ids.ov.${_listePg(ids)}')),
    _liste(_supa.from('agenda_events').select('id, animal_id, animaux_ids, titre, date_debut, type')
        .or('animal_id.in.${_inPg(ids)},animaux_ids.ov.${_listePg(ids)}')),
    _liste(_supa.from('cessions').select('id, animal_id, date_cession, statut').inFilter('animal_id', ids)),
  ]);
  final gest = r[0], portee = r[1], obs = r[2], alim = r[3], poids = r[4];
  final verm = r[5], vacc = r[6], anti = r[7], trait = r[8], vis = r[9];
  final plan = r[10], taches = r[11], agenda = r[12], cessions = r[13];

  final mereId = gest.isNotEmpty ? _t(gest.first['animal_id']) : '';
  final parents = await Future.wait([
    _trouverParent(ref, true, null),
    _trouverParent(ref, false, mereId.isEmpty ? null : mereId),
  ]);

  // Pesées : jour + heure (saisie collective) ou heure d'enregistrement.
  final pesees = <PeseePortee>[];
  for (final p in poids) {
    final jour = dateJour(p['date']?.toString());
    final kg = double.tryParse('${p['valeur']}');
    if (jour == null || kg == null || kg <= 0) continue;
    final extra = p['extra_data'];
    final heure = extra is Map ? extra['heure']?.toString() : null;
    var h = 12, m = 0;
    if (heure != null && RegExp(r'^\d{2}:\d{2}$').hasMatch(heure)) {
      h = int.parse(heure.substring(0, 2));
      m = int.parse(heure.substring(3));
    } else {
      final cree = DateTime.tryParse(p['created_at']?.toString() ?? '')?.toLocal();
      if (cree != null && jourIso(cree) == jourIso(jour)) { h = cree.hour; m = cree.minute; }
    }
    pesees.add(PeseePortee(id: p['id'].toString(), animalId: p['animal_id'].toString(),
        date: DateTime(jour.year, jour.month, jour.day, h, m), kg: kg, notes: p['notes']?.toString()));
  }

  // Soins du carnet.
  final soins = <SoinLigne>[];
  void ajout(List<Map<String, dynamic>> l, String table, String type, String Function(Map<String, dynamic>) produit,
      {String? Function(Map<String, dynamic>)? dosage, String? Function(Map<String, dynamic>)? interv}) {
    for (final x in l) {
      final d = dateJour(x['date']?.toString());
      if (d == null) continue;
      soins.add(SoinLigne(table: table, id: x['id'].toString(), animalId: x['animal_id'].toString(), date: d, type: type,
          produit: produit(x), dosage: dosage?.call(x), intervenant: interv?.call(x)));
    }
  }
  String? nonVide(Object? v) => _t(v).isEmpty ? null : _t(v);
  ajout(verm, 'vermifuges', 'Vermifuge', (x) => _t(x['produit']), dosage: (x) => nonVide(x['dosage']));
  ajout(vacc, 'vaccinations', 'Vaccination', (x) => _t(x['vaccin']), interv: (x) => nonVide(x['veterinaire']));
  ajout(anti, 'antiparasitaires', 'Antiparasitaire', (x) => _t(x['produit']));
  ajout(trait, 'traitements', 'Traitement', (x) => _t(x['nom']), dosage: (x) => nonVide(x['posologie']), interv: (x) => nonVide(x['veterinaire']));
  ajout(vis, 'visites', 'Visite vétérinaire',
      (x) => _t(x['motif']) + (_t(x['diagnostic']).isNotEmpty ? ' — ${_t(x['diagnostic'])}' : ''), interv: (x) => nonVide(x['veterinaire']));
  // « Administré par » : inscrit au registre de l'élevage (lecture selon les droits).
  final sansInterv = soins.where((s) => (s.intervenant ?? '').isEmpty).map((s) => s.id).toList();
  if (sansInterv.isNotEmpty) {
    final reg = await _liste(_supa.from('registre_sanitaire').select('id, source_id, intervenant')
        .or('source_id.in.${_inPg(sansInterv)},id.in.${_inPg(sansInterv.map((i) => 'rs_$i').toList())}'));
    final par = <String, String>{};
    for (final x in reg) {
      final i = _t(x['intervenant']);
      if (i.isEmpty) continue;
      if (_t(x['source_id']).isNotEmpty) par[_t(x['source_id'])] = i;
      par[_t(x['id']).replaceFirst(RegExp('^rs_'), '')] = i;
    }
    for (final s in soins) {
      if ((s.intervenant ?? '').isEmpty && par[s.id] != null) s.intervenant = par[s.id];
    }
  }

  List<String> dansPortee(Object? v) => v is List ? [for (final i in v) if (ids.contains(i.toString())) i.toString()] : const [];
  final auj = DateTime.now();
  final echeances = <EcheanceSource>[
    for (final x in plan)
      if (dateJour(x['date_prevue']?.toString()) != null)
        EcheanceSource(source: 'protocole', id: x['id'].toString(), date: dateJour(x['date_prevue'].toString())!,
            titre: _t(x['label']), typeActe: x['type_acte']?.toString(),
            animalIds: _t(x['animal_id']).isNotEmpty ? [_t(x['animal_id'])] : [...ids], fait: x['statut'] == 'fait'),
    for (final x in taches)
      if (dateJour(x['date']?.toString()) != null && x['statut'] != 'annulee' && x['statut'] != 'annule')
        EcheanceSource(source: 'tache', id: x['id'].toString(), date: dateJour(x['date'].toString())!, titre: _t(x['titre']),
            animalIds: {if (ids.contains(_t(x['animal_id']))) _t(x['animal_id']), ...dansPortee(x['animaux_ids'])}.toList(),
            fait: x['statut'] == 'fait'),
    for (final x in agenda)
      if (DateTime.tryParse(x['date_debut']?.toString() ?? '') != null)
        () {
          final d = DateTime.parse(x['date_debut'].toString()).toLocal();
          final jour = DateTime(d.year, d.month, d.day);
          return EcheanceSource(source: 'agenda', id: x['id'].toString(), date: jour, titre: _t(x['titre']),
              typeActe: x['type']?.toString(),
              animalIds: {if (ids.contains(_t(x['animal_id']))) _t(x['animal_id']), ...dansPortee(x['animaux_ids'])}.toList(),
              // Événement d'agenda : passé = échu (aucun statut « fait » à valider).
              fait: jour.isBefore(DateTime(auj.year, auj.month, auj.day)));
        }(),
    for (final x in cessions)
      if (dateJour(x['date_cession']?.toString()) != null && x['statut'] != 'annulee')
        () {
          final chiot = chiots.firstWhere((c) => c['id'].toString() == x['animal_id'].toString(), orElse: () => const {});
          return EcheanceSource(source: 'cession', id: x['id'].toString(), date: dateJour(x['date_cession'].toString())!,
              titre: 'Départ de ${_t(chiot['nom']).isEmpty ? 'un chiot' : _t(chiot['nom'])}',
              animalIds: [x['animal_id'].toString()], fait: chiot['statut'] == 'sorti');
        }(),
  ];

  final reg = portee.isNotEmpty ? portee.first : const <String, dynamic>{};
  double num0(Object? v, double d) => double.tryParse('${v ?? ''}') ?? d;
  return DonneesPortee(
    pid: pid,
    chiots: chiots,
    pere: parents[0],
    mere: parents[1],
    photoUrl: reg['photo_url']?.toString(),
    reglages: ReglagesPortee(
      seuilStagnationPct: num0(reg['seuil_stagnation_pct'], 1),
      seuilPertePct: num0(reg['seuil_perte_pct'], 0),
      delaiPeseeJours: num0(reg['delai_pesee_jours'], 3).round(),
    ),
    pesees: pesees,
    soins: soins,
    echeances: echeances,
    observations: obs,
    alimentation: alim,
    tablesAbsentes: tablesAbsentes,
  );
}

/// Enregistre la photo ou les seuils de la portée (ligne créée au besoin).
Future<void> enregistrerReglagesPortee(String pid, Map<String, dynamic> champs) =>
    _supa.from('portees').upsert({'portee_id': pid, ...champs}, onConflict: 'portee_id');
