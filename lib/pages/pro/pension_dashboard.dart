// Accueil pension : poste de pilotage du jour. Données réelles et modules
// EXISTANTS uniquement : séjours (pension_entrees), hébergements
// (enclos_chenil), protocoles / tâches (taches_elevage, profil_source
// 'pension'), journal (pension_updates). Mêmes briques que les autres
// tableaux de bord (widgets/dashboard/dashboard_kit.dart).
// Miroir site : website/src/components/dashboard/PensionDashboard.tsx.

import 'package:PetsMatch/pages/pro/pro_agenda.dart' show ProAgendaPage;
import 'package:PetsMatch/pages/pro/pension_taches_jour_page.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/pages/pro/animal_fiche_pension_page.dart';
import 'package:PetsMatch/pages/pro/fiches_pension_page.dart';
import 'package:PetsMatch/pages/pro/pension_entree_sortie_page.dart';
import 'package:PetsMatch/pages/pro/pension_mes_taches_page.dart';
import 'package:PetsMatch/pages/pro/pension_planning_page.dart';
import 'package:PetsMatch/pages/pro/registre_pension_page.dart';
import 'package:PetsMatch/pages/pro/pension_arrivee_depart.dart';
import 'package:PetsMatch/pages/pro/pension_finalisation.dart' show finaliserSejourPension;
import 'package:PetsMatch/pages/pro/pension_demandes_page.dart';
import 'package:PetsMatch/widgets/dashboard/dashboard_kit.dart';

const _teal = kDashTeal;
const _ink = kDashInk;
const _muted = kDashMuted;
const _vert = Color(0xFF2E7D5E);
const _ambre = Color(0xFFD97706);
const _rouge = Color(0xFFB3261E);
const _violet = Color(0xFF7B5EA7);

class PensionDashboard extends StatefulWidget {
  const PensionDashboard({super.key});
  @override
  State<PensionDashboard> createState() => _PensionDashboardState();
}

class _PensionDashboardState extends State<PensionDashboard> {
  final _supa = Supabase.instance.client;
  bool _loading = true;
  List<Map<String, dynamic>> _sejours = [];
  List<Map<String, dynamic>> _logements = [];
  List<Map<String, dynamic>> _taches = [];
  int? _nbProtocoles;
  int _cleProtocoles = 0;
  List<Map<String, dynamic>> _incidents = [];
  // Demandes de séjour des clients (à accepter / refuser).
  List<Map<String, dynamic>> _demandes = [];
  /// Visites de la pension (rdv « Visite de la pension ») : à confirmer et à venir.
  List<Map<String, dynamic>> _visites = [];
  /// Onglet des demandes : 'sejours' | 'essais' | 'prolongations' | 'visites' (null = premier non vide).
  String? _ongletDemandes;
  /// Demande qui chevauche un autre séjour du même animal : id → texte (acceptation bloquée).
  Map<String, String> _conflits = {};
  final Map<String, Map<String, dynamic>> _animaux = {};

  @override
  void initState() {
    super.initState();
    _charger();
  }

  String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
  DateTime? _date(dynamic v) => DateTime.tryParse(v?.toString() ?? '');
  List<Map<String, dynamic>> _liste(dynamic r) =>
      List<Map<String, dynamic>>.from((r as List).map((e) => Map<String, dynamic>.from(e as Map)));

  Future<void> _charger() async {
    _cleProtocoles++; // carte « Protocoles du jour » relue avec le reste
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) { setState(() => _loading = false); return; }
    final now = DateTime.now();
    final jour = DateTime(now.year, now.month, now.day);
    // Requêtes indépendantes lancées en parallèle (une erreur = liste vide).
    Future<List<Map<String, dynamic>>> sur(Future<dynamic> f) async {
      try { return _liste(await f); } catch (_) { return []; }
    }
    final pid = User_Info.activeProfileId;
    var qd = _supa.from('pension_demandes').select().eq('pro_uid', uid).eq('statut', 'demande');
    if (pid.isNotEmpty) qd = qd.eq('pro_profile_id', pid);
    var qt = _supa.from('taches_elevage').select().eq('profil_source', 'pension').neq('statut', 'fait')
        .lte('date', _iso(jour));
    qt = pid.isNotEmpty ? qt.eq('eleveur_profile_id', pid) : qt.eq('uid_eleveur', uid);
    final r = await Future.wait([
      // En pension + séjours à venir (30 j) — terminés exclus.
      sur(_supa.from('pension_entrees').select()
          .eq('pro_uid', uid).eq('statut', 'en_pension')
          .lte('date_entree', _iso(jour.add(const Duration(days: 30)))).order('date_entree')),
      sur(qd.order('date_arrivee')),
      sur(_supa.from('enclos_chenil').select().eq('uid_eleveur', uid).order('nom')),
      sur(qt.order('date')),
      // colonne incident (migration_garde_compte_rendu_express.sql)
      sur(_supa.from('pension_updates').select()
          .eq('pro_uid', uid).eq('incident', true)
          .gte('created_at', jour.subtract(const Duration(days: 2)).toUtc().toIso8601String())),
    ]);
    _sejours = r[0].where(sejourDuProfil).toList();
    _demandes = r[1];
    // Chevauchements : séjours en cours / à venir et autres demandes du même animal.
    try {
      final aVoir = _demandes.where((d) => d['type_demande'] != 'prolongation').toList();
      final aids = {for (final d in aVoir) d['animal_id'].toString()}.toList();
      final entrees = aids.isEmpty ? <Map<String, dynamic>>[] : _liste(await _supa.from('pension_entrees')
          .select('animal_id, date_entree, date_sortie_prevue, essai').eq('pro_uid', uid).eq('statut', 'en_pension').inFilter('animal_id', aids))
          .where((e) => e['essai'] != true).toList();
      String j(Object? v) => (v?.toString() ?? '').length >= 10 ? v.toString().substring(0, 10) : (v?.toString() ?? '');
      final cf = <String, String>{};
      for (final d in aVoir) {
        final arr = j(d['date_arrivee']), dep = j(d['date_depart']);
        final autres = [
          for (final e in entrees)
            if (e['animal_id'].toString() == d['animal_id'].toString() && j(e['date_entree']).compareTo(dep) < 0
                && (j(e['date_sortie_prevue']).isEmpty || j(e['date_sortie_prevue']).compareTo(arr) > 0))
              (j(e['date_entree']), j(e['date_sortie_prevue'])),
          for (final x in _demandes)
            if (x['id'] != d['id'] && x['animal_id'].toString() == d['animal_id'].toString()
                && j(x['date_arrivee']).compareTo(dep) < 0 && j(x['date_depart']).compareTo(arr) > 0
                && !(x['client_uid'] == d['client_uid'] && j(x['date_arrivee']) == arr && j(x['date_depart']) == dep))
              (j(x['date_arrivee']), j(x['date_depart'])),
        ];
        if (autres.isNotEmpty) {
          cf[d['id'].toString()] = '${d['animal_nom'] ?? 'Cet animal'} : chevauche le séjour du ${_jm(autres.first.$1)}'
              '${autres.first.$2.isNotEmpty ? ' au ${_jm(autres.first.$2)}' : ''}';
        }
      }
      _conflits = cf;
    } catch (_) {
      _conflits = {};
    }
    // Visites de la pension : à confirmer, et confirmées à venir.
    try {
      var vq = _supa.from('rdv').select('id, date_heure, statut, client_profile_id, client_nom_manuel, animal_id, animal_nom_manuel, premiere_visite')
          .eq('pro_uid', uid).ilike('motif', 'Visite de la pension%').inFilter('statut', ['demande', 'confirme'])
          .gte('date_heure', now.subtract(const Duration(hours: 1)).toUtc().toIso8601String());
      if (pid.isNotEmpty) vq = vq.eq('pro_profile_id', pid);
      final vs = _liste(await vq.order('date_heure').limit(30));
      final pids = {for (final v in vs) if ((v['client_profile_id']?.toString() ?? '').isNotEmpty) v['client_profile_id'].toString()}.toList();
      final aids = {for (final v in vs) if ((v['animal_id']?.toString() ?? '').isNotEmpty) v['animal_id'].toString()}.toList();
      final noms = <String, String>{}, animaux = <String, String>{};
      if (pids.isNotEmpty) {
        for (final p in _liste(await _supa.from('user_profiles_complet').select('id, firstname, lastname, nom').inFilter('id', pids))) {
          final n = '${p['firstname'] ?? ''} ${p['lastname'] ?? ''}'.trim();
          noms[p['id'].toString()] = n.isNotEmpty ? n : (p['nom']?.toString() ?? 'Client');
        }
      }
      if (aids.isNotEmpty) {
        for (final a in _liste(await _supa.from('animaux').select('id, nom').inFilter('id', aids))) {
          animaux[a['id'].toString()] = a['nom']?.toString() ?? '';
        }
      }
      _visites = [
        for (final v in vs)
          {...v,
            '_client': noms[v['client_profile_id']?.toString()] ?? v['client_nom_manuel']?.toString() ?? 'Client',
            '_animal': animaux[v['animal_id']?.toString()] ?? v['animal_nom_manuel']?.toString()},
      ];
    } catch (_) {
      _visites = [];
    }
    _logements = r[2];
    _taches = r[3];
    _incidents = r[4];
    final ids = {for (final s in _sejours) if (s['animal_id'] != null) s['animal_id'].toString()};
    try {
      if (ids.isNotEmpty) {
        final rows = await _supa.from('animaux').select('id, nom, espece, photo_url').inFilter('id', ids.toList());
        for (final a in rows as List) { _animaux[a['id'].toString()] = Map<String, dynamic>.from(a as Map); }
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  // ── Sélections ──────────────────────────────────────────────────────────

  DateTime get _jour { final n = DateTime.now(); return DateTime(n.year, n.month, n.day); }
  bool _memeJour(DateTime? a, DateTime b) => a != null && a.year == b.year && a.month == b.month && a.day == b.day;

  // Présent = arrivée enregistrée (un séjour réservé n'est pas une présence).
  List<Map<String, dynamic>> get _presents =>
      _sejours.where((s) => !(_date(s['date_entree'])?.isAfter(_jour) ?? true) && s['arrivee_reelle_le'] != null).toList();
  List<Map<String, dynamic>> get _arriveesManquees =>
      _sejours.where((s) => (_date(s['date_entree'])?.isBefore(_jour) ?? false) && s['arrivee_reelle_le'] == null).toList();
  List<Map<String, dynamic>> get _arrivees => _sejours.where((s) => _memeJour(_date(s['date_entree']), _jour)).toList();
  List<Map<String, dynamic>> get _departs => _sejours.where((s) => _memeJour(_date(s['date_sortie_prevue']), _jour)).toList();
  List<Map<String, dynamic>> get _aConfirmer =>
      _arrivees.where((s) => s['arrivee_reelle_le'] == null).toList();
  List<Map<String, dynamic>> get _aCloturer => _sejours.where((s) {
        final d = _date(s['date_sortie_prevue']);
        return d != null && d.isBefore(_jour);
      }).toList();

  String _nom(Map<String, dynamic> s) =>
      (_animaux[s['animal_id']?.toString()]?['nom'] ?? s['animal_nom'] ?? 'Animal').toString();
  String _jm(dynamic v) { final d = _date(v); return d == null ? '' : DateFormat('dd/MM').format(d); }

  /// Capacité : somme des capacités des hébergements (1 par défaut).
  int get _capacite => _logements.fold(0, (t, l) => t + ((l['capacite'] as num?)?.toInt() ?? 1));
  Set<String> get _logementsOccupes =>
      {for (final s in _presents) if (s['logement_id'] != null) s['logement_id'].toString()};
  Set<String> get _logementsReserves => {
        for (final s in _sejours)
          if (s['logement_id'] != null && (_date(s['date_entree'])?.isAfter(_jour) ?? false)) s['logement_id'].toString(),
      }.difference(_logementsOccupes);

  // ── Actions ─────────────────────────────────────────────────────────────

  Future<void> _go(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) _charger();
  }

  Future<void> _depart(Map<String, dynamic> s) async {
    if (!await enregistrerDepartPension(context, s) || !mounted) return;
    await finaliserSejourPension(context, s, arrivee: false,
        autresIds: dernierGroupePension.where((i) => i != s['id'].toString()).toList());
    _charger();
  }

  Future<void> _arrivee(Map<String, dynamic> s) async {
    if (!await confirmerArriveePension(context, s) || !mounted) return;
    await finaliserSejourPension(context, s, arrivee: true,
        autresIds: dernierGroupePension.where((i) => i != s['id'].toString()).toList());
    _charger();
  }

  // ── UI ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(padding: EdgeInsets.symmetric(vertical: 48),
          child: Center(child: CircularProgressIndicator(color: _teal)));
    }
    final presents = _presents;
    final cap = _capacite;
    return LayoutBuilder(builder: (context, c) {
      final large = c.maxWidth >= 860;
      // Arrivées / départs et animaux présents : cartes du haut (pas de bloc en doublon).
      final gauche = _tachesSection();
      final droite = _occupationSection(presents);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        GridView.count(
          crossAxisCount: large ? 4 : 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 12, mainAxisSpacing: 12,
          childAspectRatio: large ? 2.1 : 1.65,
          children: [
            DashKpi(valeur: presents.length, label: 'Animaux présents', icon: Icons.pets_outlined,
                onTap: () => _go(const RegistrePensionPage(initialMouvement: 'presents'))),
            DashKpi(valeur: _arrivees.length, label: "Arrivées aujourd'hui", icon: Icons.login_rounded, teinte: _vert,
                actif: _aConfirmer.isNotEmpty, onTap: () => _go(const RegistrePensionPage(initialMouvement: 'arrivees'))),
            DashKpi(valeur: _departs.length, label: "Départs aujourd'hui", icon: Icons.logout_rounded, teinte: _violet,
                onTap: () => _go(const RegistrePensionPage(initialMouvement: 'departs'))),
            // Occupation : hébergements configurés, sinon animaux présents seuls (pension familiale).
            DashKpi(valeur: _logements.isEmpty ? presents.length : _logementsOccupes.length,
                label: _logements.isEmpty ? 'Occupation (sans box)' : 'Occupés / ${_logements.length} hébergements',
                icon: Icons.home_work_outlined, teinte: _ambre, onTap: () => _go(const PensionPlanningPage())),
          ],
        ),
        if (_logements.isNotEmpty && cap > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('${presents.length} ${presents.length > 1 ? 'animaux' : 'animal'} pour une capacité de $cap place${cap > 1 ? 's' : ''}',
                style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: _muted)),
          ),
        const SizedBox(height: 16),
        _demandesSection(),
        _alertesSection(),
        if (large)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: gauche),
            const SizedBox(width: 16),
            Expanded(child: droite),
          ])
        else ...[
          gauche,
          const SizedBox(height: 16),
          droite,
        ],
        const SizedBox(height: 16),
        _accesRapides(),
      ]);
    });
  }

  // Alertes ---------------------------------------------------------------

  // Demandes de séjour ------------------------------------------------------
  /// Demandes d'un même client aux mêmes dates (plusieurs animaux) : un bloc,
  /// acceptées ou refusées ensemble. Miroir site : PensionDashboard.
  List<List<Map<String, dynamic>>> get _groupesDemandes {
    final m = <String, List<Map<String, dynamic>>>{};
    for (final d in _demandes) {
      final cle = '${d['client_uid'] ?? d['id']}|${d['client_profile_id'] ?? ''}|${d['date_arrivee']}|${d['date_depart']}';
      m.putIfAbsent(cle, () => []).add(d);
    }
    return m.values.toList();
  }

  Widget _demandesSection() {
    if (_demandes.isEmpty && _visites.isEmpty) return const SizedBox.shrink();
    // Séjours, essais (séjour avec une date d'essai) et visites de la pension.
    bool estProlong(List<Map<String, dynamic>> g) => g.every((x) => x['type_demande'] == 'prolongation');
    final prolongations = _groupesDemandes.where(estProlong).toList();
    final essais = _groupesDemandes.where((g) => !estProlong(g) && g.any((x) => x['essai_date'] != null)).toList();
    final sejours = _groupesDemandes.where((g) => !estProlong(g) && !g.any((x) => x['essai_date'] != null)).toList();
    final onglets = [('sejours', 'Séjours', sejours.length), ('essais', 'Essais', essais.length),
      ('prolongations', 'Prolongations', prolongations.length), ('visites', 'Visites', _visites.length)];
    final actif = _ongletDemandes ?? onglets.firstWhere((o) => o.$3 > 0, orElse: () => onglets.first).$1;
    final groupes = actif == 'essais' ? essais : sejours;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DashCarte(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DashTitre('Demandes', icone: Icons.mark_email_unread_outlined, compteur: _demandes.length + _visites.length),
        Wrap(spacing: 6, children: [
          for (final o in onglets)
            ChoiceChip(
              label: Text('${o.$2}${o.$3 > 0 ? ' (${o.$3})' : ''}', style: TextStyle(fontFamily: 'Galey', fontSize: 12.5,
                  color: actif == o.$1 ? Colors.white : _ink, fontWeight: FontWeight.w600)),
              selected: actif == o.$1, selectedColor: _teal, showCheckmark: false,
              onSelected: (_) => setState(() => _ongletDemandes = o.$1),
            ),
        ]),
        if (actif == 'prolongations') ...[
          if (prolongations.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('Aucune demande de prolongation.', style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: _muted))),
          for (final g in prolongations)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(g.map((x) => x['animal_nom'] ?? 'Animal').join(', '),
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14)),
                Text('Prolongation : départ repoussé du ${_jm(g.first['date_arrivee'])} au ${_jm(g.first['date_depart'])}'
                    '${g.first['heure_depart'] != null ? ' (${g.first['heure_depart'].toString().replaceAll(':', 'h')})' : ''}',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: _muted)),
                if ((g.first['message']?.toString() ?? '').isNotEmpty)
                  Text('« ${g.first['message']} »', style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: _muted)),
                Row(children: [
                  FilledButton(
                    onPressed: () async { if (await deciderDemandesPension(context, g, true) && mounted) { setState(() => _loading = true); _charger(); } },
                    style: FilledButton.styleFrom(backgroundColor: _vert, visualDensity: VisualDensity.compact),
                    child: const Text('Accepter', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600))),
                  const SizedBox(width: 8),
                  TextButton(onPressed: () async { if (await deciderDemandesPension(context, g, false) && mounted) { setState(() => _loading = true); _charger(); } },
                      child: const Text('Refuser', style: TextStyle(fontFamily: 'Galey'))),
                ]),
              ]),
            ),
        ] else if (actif == 'visites') ...[
          Align(alignment: Alignment.centerLeft, child: TextButton(
            onPressed: () => _go(const ProAgendaPage(initialTabIndex: 0)),
            style: TextButton.styleFrom(foregroundColor: _teal, padding: EdgeInsets.zero),
            child: const Text('Répondre dans Mes RDV', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
          )),
          if (_visites.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('Aucune visite demandée ni prévue.', style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: _muted))),
          for (final v in _visites)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${v['_client']}${(v['_animal']?.toString() ?? '').isNotEmpty ? ' · ${v['_animal']}' : ''}'
                      '${v['premiere_visite'] == true ? ' · première visite' : ''}',
                      style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14)),
                  Text(DateFormat("EEE d MMM 'à' HH'h'mm", 'fr_FR').format(DateTime.parse(v['date_heure'].toString()).toLocal()),
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: _muted)),
                ])),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(20),
                      color: v['statut'] == 'demande' ? const Color(0xFFFEF3C7) : const Color(0xFFE7F2EC)),
                  child: Text(v['statut'] == 'demande' ? 'À confirmer' : 'Confirmée',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, fontWeight: FontWeight.w600,
                          color: v['statut'] == 'demande' ? const Color(0xFFB45309) : _vert)),
                ),
              ]),
            ),
        ] else ...[
        Align(alignment: Alignment.centerLeft, child: TextButton(
          onPressed: () => _go(const PensionDemandesPage()),
          style: TextButton.styleFrom(foregroundColor: _teal, padding: EdgeInsets.zero),
          child: const Text('Gérer toutes les demandes (arrhes, essais)', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
        )),
        if (groupes.isEmpty)
          Padding(padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(actif == 'essais' ? 'Aucune demande avec essai.' : 'Aucune demande de séjour.',
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: _muted))),
        for (final g in groupes)
          Builder(builder: (_) {
          final d = g.first;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final x in g)
                InkWell(
                  onTap: g.length > 1 ? () => _go(AnimalFichePensionPage(animalId: x['animal_id'].toString(), animalNom: x['animal_nom']?.toString() ?? 'Animal')) : null,
                  child: Text('${x['animal_nom'] ?? 'Animal'}${x['nouveau_pensionnaire'] == true ? ' · nouveau pensionnaire' : x['nouveau_pensionnaire'] == false ? ' · déjà venu (selon le client)' : ''}'
                      '${x['hebergement'] == 'box' ? ' · box souhaité' : x['hebergement'] == 'pre' ? ' · pré souhaité' : ''}',
                      style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14)),
                ),
              Text('${g.length > 1 ? '${g.length} animaux · ' : ''}Du ${_jm(d['date_arrivee'])}${d['heure_arrivee'] != null ? ' (${d['heure_arrivee'].toString().replaceAll(':', 'h')})' : ''}'
                  ' au ${_jm(d['date_depart'])}${d['heure_depart'] != null ? ' (${d['heure_depart'].toString().replaceAll(':', 'h')})' : ''}'
                  '${d['essai_date'] != null ? ' · essai le ${_jm(d['essai_date'])}' : ''}'
                  '',
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: _muted)),
              if ((d['message']?.toString() ?? '').isNotEmpty)
                Text('« ${d['message']} »', style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: _muted)),
              if (g.any((x) => _conflits.containsKey(x['id'].toString())))
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: const Color(0xFFFEF3C7), borderRadius: BorderRadius.circular(8)),
                  child: Text('${g.where((x) => _conflits.containsKey(x['id'].toString())).map((x) => _conflits[x['id'].toString()]).join(' · ')} — acceptation impossible.',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFB45309))),
                ),
              Row(children: [
                FilledButton(onPressed: g.any((x) => _conflits.containsKey(x['id'].toString())) ? null : () async { if (await accepterDemandesPension(context, g) && mounted) { setState(() => _loading = true); _charger(); } }, style: FilledButton.styleFrom(backgroundColor: _vert, visualDensity: VisualDensity.compact),
                    child: Text(g.length > 1 ? 'Accepter les ${g.length}' : 'Accepter', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600))),
                const SizedBox(width: 8),
                TextButton(onPressed: () async { if (await deciderDemandesPension(context, g, false,
                    motifDefaut: g.any((x) => _conflits.containsKey(x['id'].toString()))
                        ? 'Ces dates chevauchent un séjour déjà prévu : prolongez ou modifiez ce séjour depuis vos demandes.' : '') && mounted) { setState(() => _loading = true); _charger(); } }, child: const Text('Refuser', style: TextStyle(fontFamily: 'Galey'))),
                const Spacer(),
                if (g.length == 1)
                  TextButton(onPressed: () => _go(AnimalFichePensionPage(animalId: d['animal_id'].toString(), animalNom: d['animal_nom']?.toString() ?? 'Animal')),
                      child: const Text('Fiche', style: TextStyle(fontFamily: 'Galey'))),
              ]),
            ]),
          );
          }),
        ],
      ])),
    );
  }

  Widget _alertesSection() {
    final retard = _taches.where((t) => (_date(t['date'])?.isBefore(_jour) ?? false)).toList();
    final alertes = <(IconData, String, VoidCallback)>[
      for (final s in _arriveesManquees)
        (Icons.login_rounded, 'Arrivée prévue le ${_jm(s['date_entree'])} non enregistrée — ${_nom(s)}', () => _arrivee(s)),
      for (final s in _aCloturer)
        (Icons.logout_rounded, 'Départ prévu le ${_jm(s['date_sortie_prevue'])} non clôturé — ${_nom(s)}', () => _depart(s)),
      if (retard.isNotEmpty)
        (Icons.task_alt, '${retard.length} tâche${retard.length > 1 ? 's' : ''} en retard (soins, traitements…)',
            () => _go(const PensionMesTachesPage())),
      for (final u in _incidents)
        (Icons.report_outlined, 'Incident signalé${(u['note']?.toString() ?? '').isNotEmpty ? ' : ${u['note']}' : ''}',
            () => _go(const FichesPensionPage())),
    ];
    if (alertes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: DashCarte(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DashTitre('À traiter', icone: Icons.warning_amber_rounded, compteur: alertes.length),
        const SizedBox(height: 4),
        for (final a in alertes.take(5))
          InkWell(
            onTap: a.$3,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(children: [
                Icon(a.$1, size: 18, color: _rouge),
                const SizedBox(width: 10),
                Expanded(child: Text(a.$2, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: _ink))),
                const Icon(Icons.chevron_right, size: 18, color: _muted),
              ]),
            ),
          ),
      ])),
    );
  }

  // Tâches et soins -------------------------------------------------------

  Widget _tachesSection() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // Protocoles des pensionnaires présents : valider, attribuer à un employé.
      DashCarte(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DashTitre('Protocoles du jour', icone: Icons.fact_check_outlined, compteur: _nbProtocoles ?? 0,
            trailing: DashLien('Toutes', onTap: () => _go(const PensionTachesJourPage()))),
        const SizedBox(height: 6),
        PensionTachesJour(key: ValueKey(_cleProtocoles), compact: true,
            onChange: (n) { if (mounted && n != _nbProtocoles) setState(() => _nbProtocoles = n); }),
      ])),
      const SizedBox(height: 12),
      _tachesElevageSection(),
    ]);
  }

  Widget _tachesElevageSection() {
    return DashCarte(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DashTitre('Tâches et soins à faire', icone: Icons.checklist_rtl_outlined, compteur: _taches.length,
          trailing: DashLien('Mes tâches', onTap: () => _go(const PensionMesTachesPage()))),
      const SizedBox(height: 4),
      if (_taches.isEmpty)
        const Padding(padding: EdgeInsets.symmetric(vertical: 8),
            child: Text("Rien à faire pour l'instant.", style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: _muted))),
      for (final t in _taches.take(8))
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Icon(Icons.radio_button_unchecked, size: 18,
                color: (_date(t['date'])?.isBefore(_jour) ?? false) ? _rouge : _muted),
            const SizedBox(width: 10),
            Expanded(child: Text(
              [(t['titre'] ?? 'Tâche').toString(), if ((t['animal_nom']?.toString() ?? '').isNotEmpty) t['animal_nom'].toString()].join(' · '),
              maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: _ink))),
            if (_date(t['date'])?.isBefore(_jour) ?? false)
              Text('depuis le ${_jm(t['date'])}', style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: _rouge)),
          ]),
        ),
    ]));
  }

  // Occupation ------------------------------------------------------------

  Widget _occupationSection(List<Map<String, dynamic>> presents) {
    final occ = _logementsOccupes, res = _logementsReserves;
    final dispo = _logements.length - occ.length - res.length;
    Widget chiffre(String label, int v, Color c) => Expanded(child: Column(children: [
          Text('$v', style: TextStyle(fontFamily: 'Galey', fontSize: 22, fontWeight: FontWeight.w700, color: c)),
          Text(label, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: _muted)),
        ]));
    return DashCarte(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DashTitre('Occupation des hébergements', icone: Icons.home_work_outlined,
          trailing: DashLien('Planning', onTap: () => _go(const PensionPlanningPage()))),
      const SizedBox(height: 10),
      if (_logements.isEmpty)
        Text('Pension sans box individuel : ${presents.length} ${presents.length > 1 ? 'animaux' : 'animal'} présent${presents.length > 1 ? 's' : ''}.',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: _muted))
      else
        Row(children: [
          chiffre('Disponibles', dispo < 0 ? 0 : dispo, _vert),
          chiffre('Occupés', occ.length, _teal),
          chiffre('Réservés', res.length, _ambre),
        ]),
    ]));
  }

  // Accès rapides ---------------------------------------------------------

  Widget _accesRapides() {
    Widget tuile(IconData ic, String t, VoidCallback onTap) => Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: kDashBorder)),
              child: Row(children: [
                Icon(ic, size: 19, color: _teal),
                const SizedBox(width: 8),
                Expanded(child: Text(t, maxLines: 2, style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5,
                    fontWeight: FontWeight.w600, color: _ink))),
              ]),
            ),
          ),
        );
    return DashCarte(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const DashTitre('Accès rapides', icone: Icons.bolt_outlined),
      const SizedBox(height: 10),
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth >= 560 ? 4 : 2;
        return GridView.count(
          crossAxisCount: cols, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 8, mainAxisSpacing: 8, childAspectRatio: cols == 4 ? 3.0 : 2.9,
          children: [
            tuile(Icons.add_circle_outline, 'Nouvelle réservation', () => _go(const RegistrePensionPage())),
            tuile(Icons.calendar_view_week_outlined, 'Planning des hébergements', () => _go(const PensionPlanningPage())),
            tuile(Icons.swap_horiz_rounded, 'Entrées / sorties', () => _go(const PensionEntreeSortiePage())),
            tuile(Icons.mark_email_unread_outlined, 'Demandes de séjour', () => _go(const PensionDemandesPage())),
            tuile(Icons.login_rounded, 'Arrivées à enregistrer', () => _go(const RegistrePensionPage(initialMouvement: 'a_enregistrer'))),
            tuile(Icons.pets_outlined, 'Animaux présents', () => _go(const RegistrePensionPage(initialMouvement: 'presents'))),
          ],
        );
      }),
    ]));
  }
}
