// Tableau de bord d'une portée : vue d'ensemble, pesées, soins, alimentation,
// planning et observations, depuis un seul écran. Les pesées et les soins
// sont ceux du carnet de chaque chiot (aucune copie), les échéances celles
// des protocoles, tâches et agenda de l'élevage.
// Miroir site : website/src/app/mes-animaux/portee/[pid]/page.tsx.
import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:PetsMatch/main.dart';
import 'package:PetsMatch/pages/agenda/agenda_page.dart';
import 'package:PetsMatch/pages/eleveur/animaux/acquereur_contact.dart' show ContactAcquereurButton;
import 'package:PetsMatch/pages/eleveur/admin/registre_sanitaire.dart' show moiIntervenant;
import 'package:PetsMatch/pages/eleveur/animaux/animal_fiche.dart';
import 'package:PetsMatch/pages/eleveur/animaux/mes_animaux.dart' show EmployeurAnimauxContexte, ouvrirAnnonceDepuisPortee;
import 'package:PetsMatch/pages/eleveur/animaux/portee_edit_sheet.dart';
import 'package:PetsMatch/pages/eleveur/animaux/portee_soin_sheet.dart';
import 'package:PetsMatch/utils/portee_donnees.dart';
import 'package:PetsMatch/utils/portee_suivi.dart';
import 'package:PetsMatch/utils/storage_helper.dart';
import 'package:PetsMatch/widgets/rattachement_picker.dart';

const _teal = Color(0xFF0C5C6C);
const _dark = Color(0xFF1F2A2E);
const _bord = Color(0xFFE3E7E8);
const _fond = Color(0xFFF6F8F8);
const _gris = Color(0xFF6F767B);
const _ts = TextStyle(fontFamily: 'Galey', color: _dark);

const _onglets = <(String, IconData)>[
  ('Tableau de bord', Icons.dashboard_outlined),
  ('Chiots', Icons.pets_outlined),
  ('Courbes de poids', Icons.show_chart),
  ('Soins et santé', Icons.medical_services_outlined),
  ('Alimentation', Icons.restaurant_outlined),
  ('Planning', Icons.calendar_month_outlined),
  ('Observations', Icons.edit_note_outlined),
];

class PorteeDashboardPage extends StatefulWidget {
  final String porteeId;
  /// Vue employé : élevage de l'employeur et autorisations.
  final EmployeurAnimauxContexte? employeur;
  final int ongletInitial;
  const PorteeDashboardPage({super.key, required this.porteeId, this.employeur, this.ongletInitial = 0});

  @override
  State<PorteeDashboardPage> createState() => _PorteeDashboardPageState();
}

class _PorteeDashboardPageState extends State<PorteeDashboardPage> with SingleTickerProviderStateMixin {
  final _supa = Supabase.instance.client;
  late final TabController _tabs = TabController(length: _onglets.length, vsync: this,
      initialIndex: widget.ongletInitial.clamp(0, _onglets.length - 1));
  DonneesPortee? _d;
  bool _chargement = true;
  bool _cogerant = false;
  String _filtreObs = '';

  String get _moi => FirebaseAuth.instance.currentUser?.uid ?? '';
  bool get _estEmploye => widget.employeur != null;
  String? get _uidElevage => _d == null || _d!.chiots.isEmpty ? null : _d!.chiots.first['uid_eleveur']?.toString();
  bool get _titulaire => _uidElevage != null && (_uidElevage == _moi || _cogerant);
  Set<String> get _perms => widget.employeur?.perms ?? const {};
  bool get _peutSante => _titulaire || (_estEmploye && (_perms.contains('write_sante') || _perms.contains('write_animaux')));
  bool get _peutRepro => _titulaire || (_estEmploye && _perms.contains('write_repro'));
  String? get _profilElevage => _d?.chiots.first['profile_id']?.toString() ?? widget.employeur?.profileId ?? User_Info.activeProfileId;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() { if (!_tabs.indexIsChanging) setState(() {}); });
    _charger();
  }

  @override
  void dispose() { _tabs.dispose(); super.dispose(); }

  Future<void> _charger() async {
    final d = await chargerPortee(widget.porteeId);
    var cog = _cogerant;
    final uid = d != null && d.chiots.isNotEmpty ? d.chiots.first['uid_eleveur']?.toString() : null;
    if (uid != null && uid != _moi && !_estEmploye) {
      try {
        final l = await _supa.from('elevage_cogerants').select('id').eq('uid_gerant', uid).eq('uid_cogerant', _moi)
            .eq('statut', 'actif').isFilter('date_fin', null).limit(1);
        cog = l.isNotEmpty;
      } catch (_) {}
    }
    if (mounted) setState(() { _d = d; _chargement = false; _cogerant = cog; });
  }

  // ── Calculs ────────────────────────────────────────────────────────────────
  List<Map<String, dynamic>> get _chiots => _d?.chiots ?? const [];
  List<Map<String, dynamic>> get _presents => _chiots.where(estPresent).toList();
  DateTime? get _naissance => naissancePortee(_chiots);
  Map<String, Color> get _couleurs => couleursChiots(_chiots);
  Map<String, SuiviPoids> get _suivis => {
        for (final c in _chiots)
          c['id'].toString(): suiviPoids(_d!.pesees.where((p) => p.animalId == c['id'].toString()), _d!.reglages),
      };
  List<SoinGroupe> get _soins => grouperSoins(_d?.soins ?? const []);
  List<Echeance> get _echeances => construireEcheances(_d?.echeances ?? const []);
  Map<String, dynamic>? get _alim => (_d?.alimentation ?? const []).isEmpty ? null : _d!.alimentation.first;
  String _nom(Map<String, dynamic> c) => (c['nom'] ?? '').toString().trim().isEmpty ? 'Sans nom' : c['nom'].toString().trim();
  String _nomId(String id) => _nom(_chiots.firstWhere((c) => c['id'].toString() == id, orElse: () => const {}));

  // ── Navigation & fenêtres ──────────────────────────────────────────────────
  void _ouvrirFiche(String id, {int? onglet}) {
    final data = _chiots.firstWhere((c) => c['id'].toString() == id, orElse: () => const {});
    Navigator.push(context, MaterialPageRoute(builder: (_) => AnimalFichePage(
      animalId: id,
      initialData: data.isEmpty ? null : Map<String, dynamic>.from(data),
      initialTabIndex: onglet,
      eleveurUidOverride: _uidElevage,
      employePerms: widget.employeur?.perms,
      proprioProfileIdOverride: widget.employeur?.profileId,
      showReproTab: _estEmploye,
    ))).then((_) => _charger());
  }

  Future<void> _peseeCollective() async {
    final ok = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _PeseeCollectiveSheet(chiots: _presents, pesees: _d!.pesees),
    );
    if (ok == true) _charger();
  }

  Future<void> _soin({bool rdv = false}) async {
    final ok = await PorteeSoinSheet.show(context, _presents, eleveurUid: _uidElevage,
        titre: rdv ? 'Rendez-vous vétérinaire' : 'Soin collectif', acteInitial: rdv ? 'rdv_veto' : null);
    if (ok) _charger();
  }

  Future<void> _observation([Map<String, dynamic>? initial]) async {
    final ok = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ObservationSheet(pid: widget.porteeId, chiots: _presents.isEmpty ? _chiots : _presents, initial: initial),
    );
    if (ok == true) _charger();
  }

  Future<void> _alimentation() async {
    final ok = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _AlimentationSheet(pid: widget.porteeId, actuelle: _alim),
    );
    if (ok == true) _charger();
  }

  Future<void> _reglages() async {
    final ok = await showModalBottomSheet<bool>(
      context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ReglagesSheet(pid: widget.porteeId, photoUrl: _d!.photoUrl, reglages: _d!.reglages),
    );
    if (ok == true) _charger();
  }

  Future<void> _tache() async {
    final uid = _uidElevage;
    if (uid == null) return;
    var employes = <Map<String, dynamic>>[];
    try {
      final rows = await _supa.from('employes').select('uid_employe, prenom, nom')
          .eq('uid_eleveur', uid).eq('actif', true).eq('profil_source', 'eleveur');
      employes = [
        for (final e in rows)
          if ((e['uid_employe'] ?? '').toString().isNotEmpty)
            {'uid': e['uid_employe'], 'nom': '${e['prenom'] ?? ''} ${e['nom'] ?? ''}'.trim()},
      ];
    } catch (_) {}
    if (!mounted) return;
    final mere = _d?.mere?.nom;
    await showModalBottomSheet(
      context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => AddTacheSheet(
        day: DateTime.now(), uid: uid, myUid: _moi, profilSource: 'eleveur', profileId: _profilElevage,
        employes: employes, onSaved: () {},
        porteeInitiale: PorteeRattachement(widget.porteeId, mere != null ? 'Portée de $mere' : 'Portée',
            [for (final c in _presents) {...c, 'portee_id': widget.porteeId}]),
      ),
    );
    _charger();
  }

  Future<void> _modifier() async {
    final rows = List<Map<String, dynamic>>.from(await _supa.from('animaux').select().eq('portee_id', widget.porteeId).order('nom'));
    if (!mounted || rows.isEmpty) return;
    final ok = await PorteeEditSheet.show(context, rows, eleveurUidOverride: _uidElevage);
    if (ok) _charger();
  }

  /// Même parcours que la carte de portée de Mes animaux (CreateAnnoncePage préremplie).
  Future<void> _annonce() async {
    final ids = [_d?.pere?.id, _d?.mere?.id].whereType<String>().toList();
    var parents = <Map<String, dynamic>>[];
    if (ids.isNotEmpty) {
      try {
        parents = List<Map<String, dynamic>>.from(await _supa.from('animaux').select().inFilter('id', ids));
      } catch (_) {}
    }
    if (!mounted) return;
    ouvrirAnnonceDepuisPortee(context, _chiots, parents);
  }

  Future<void> _supprimer(String table, String id, String question) async {
    final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      content: Text(question, style: _ts),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Supprimer', style: TextStyle(color: Color(0xFFB3261E)))),
      ],
    ));
    if (ok != true) return;
    try {
      await _supa.from(table).delete().eq('id', id);
      _charger();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Suppression impossible : $e')));
    }
  }

  List<(String, IconData, VoidCallback)> get _actionsRapides => _peutSante
      ? [
          ('Pesée collective', Icons.scale_outlined, _peseeCollective),
          ('Soin collectif', Icons.medical_services_outlined, () => _soin()),
          ('Observation de portée', Icons.edit_note_outlined, () => _observation()),
        ]
      : const [];

  // ── Rendu ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    if (_chargement) return const Scaffold(body: Center(child: CircularProgressIndicator(color: _teal)));
    final d = _d;
    if (d == null) {
      return Scaffold(
        appBar: AppBar(backgroundColor: Colors.white, foregroundColor: _dark, elevation: 0),
        body: const Center(child: Padding(padding: EdgeInsets.all(24), child: Text(
            "Portée introuvable : elle a peut-être été supprimée, ou vous n'y avez pas accès.",
            textAlign: TextAlign.center, style: _ts))),
      );
    }
    final mere = d.mere;
    final titre = mere != null ? 'Portée de ${mere.nom}' : 'Portée';
    final race = _chiots.map((c) => (c['race'] ?? '').toString()).firstWhere((r) => r.isNotEmpty, orElse: () => '');
    final age = ageJours(_naissance);
    final cpt = compteurs(_chiots);
    final photo = d.photoUrl ?? _chiots.map((c) => c['photo_url']?.toString()).firstWhere((p) => (p ?? '').isNotEmpty, orElse: () => null) ?? mere?.photoUrl;

    return Scaffold(
      backgroundColor: _fond,
      appBar: AppBar(
        backgroundColor: Colors.white, foregroundColor: _dark, elevation: 0, scrolledUnderElevation: 0,
        title: Text(titre, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 17, color: _dark)),
        actions: [
          if (_peutSante || _peutRepro || (_titulaire && !_estEmploye)) PopupMenuButton<String>(
            tooltip: 'Actions rapides',
            icon: const Icon(Icons.bolt_outlined),
            onSelected: (v) {
              switch (v) {
                case 'pesee': _peseeCollective();
                case 'soin': _soin();
                case 'obs': _observation();
                case 'alim': _alimentation();
                case 'modif': _modifier();
                case 'reglages': _reglages();
                case 'annonce': _annonce();
              }
            },
            itemBuilder: (_) => [
              if (_peutSante) ..._menuItem('pesee', 'Pesée collective', Icons.scale_outlined),
              if (_peutSante) ..._menuItem('soin', 'Soin collectif', Icons.medical_services_outlined),
              if (_peutSante) ..._menuItem('obs', 'Observation de portée', Icons.edit_note_outlined),
              if (_peutSante && !d.tablesAbsentes) ..._menuItem('alim', "Modifier l'alimentation", Icons.restaurant_outlined),
              if (_peutRepro) ..._menuItem('modif', 'Modifier les informations', Icons.edit_outlined),
              if (_peutSante && !d.tablesAbsentes) ..._menuItem('reglages', 'Photo et seuils de vigilance', Icons.tune),
              if (_titulaire && !_estEmploye) ..._menuItem('annonce', 'Créer une annonce', Icons.campaign_outlined),
            ],
          ),
          if (_peutSante) PopupMenuButton<String>(
            tooltip: 'Ajouter',
            icon: const Icon(Icons.add_circle_outline),
            onSelected: (v) {
              switch (v) {
                case 'pesee': _peseeCollective();
                case 'soin': _soin();
                case 'rdv': _soin(rdv: true);
                case 'obs': _observation();
                case 'tache': _tache();
              }
            },
            itemBuilder: (_) => [
              ..._menuItem('pesee', 'Pesée', Icons.scale_outlined),
              ..._menuItem('soin', 'Soin', Icons.medical_services_outlined),
              ..._menuItem('rdv', 'Rendez-vous vétérinaire', Icons.event_outlined),
              if (!d.tablesAbsentes) ..._menuItem('obs', 'Observation', Icons.edit_note_outlined),
              ..._menuItem('tache', 'Tâche au planning', Icons.calendar_month_outlined),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(130),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(width: 64, height: 56, child: _Photo(url: photo)),
                ),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text([if (race.isNotEmpty) race, '${cpt.nes} chiot${cpt.nes > 1 ? 's' : ''}', if (cpt.presents != cpt.nes) "${cpt.presents} à l'élevage"].join(' · '),
                      style: _ts.copyWith(fontSize: 13.5, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(_naissance == null ? 'Date de naissance non renseignée'
                      : 'Nés le ${fmtDate(_naissance)}${age != null && age >= 0 ? ' · ${libelleJ(age)} (${age ~/ 7} sem.)' : ''}',
                      style: _ts.copyWith(fontSize: 12.5, color: _gris)),
                ])),
              ]),
            ),
            TabBar(
              controller: _tabs, isScrollable: true, tabAlignment: TabAlignment.start,
              labelColor: _teal, unselectedLabelColor: _gris, indicatorColor: _teal,
              labelStyle: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13.5),
              tabs: [
                for (var i = 0; i < _onglets.length; i++)
                  Tab(height: 44, child: Row(children: [
                    Icon(_onglets[i].$2, size: 18), const SizedBox(width: 6),
                    Text(i == 1 ? '${_onglets[i].$1} (${cpt.nes})' : _onglets[i].$1),
                  ])),
              ],
            ),
          ]),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _charger,
        color: _teal,
        child: TabBarView(controller: _tabs, children: [
          _ongletTableau(),
          _ongletChiots(),
          _ongletPoids(),
          _ongletSante(),
          _ongletAlimentation(),
          _ongletPlanning(),
          _ongletObservations(),
        ]),
      ),
    );
  }

  List<PopupMenuEntry<String>> _menuItem(String v, String label, IconData icone) => [
        PopupMenuItem(value: v, child: Row(children: [
          Icon(icone, size: 20, color: _teal), const SizedBox(width: 10),
          Text(label, style: _ts.copyWith(fontSize: 14)),
        ])),
      ];

  Widget _liste(List<Widget> enfants) => ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          if (_d!.tablesAbsentes) _bandeau(),
          ...enfants,
        ],
      );

  Widget _bandeau() => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: const Color(0xFFFDF3E4), borderRadius: BorderRadius.circular(8)),
        child: Text("Observations, alimentation et réglages de la portée indisponibles : la mise à jour de la base de données n'est pas encore installée.",
            style: _ts.copyWith(fontSize: 12.5, color: const Color(0xFFA3610B))),
      );

  // ── Onglet Tableau de bord ─────────────────────────────────────────────────
  Widget _ongletTableau() {
    final suivis = _suivis;
    final echeances = _echeances;
    final vigil = pointsVigilance(chiots: _chiots, suivis: suivis, echeances: echeances, reglages: _d!.reglages,
        naissance: _naissance, aDesSoins: _soins.isNotEmpty, aAlimentation: _alim != null);
    final aFaire = [
      ...echeances.where((e) => e.statut == StatutEcheance.enRetard),
      ...echeances.where((e) => e.statut == StatutEcheance.aVenir || e.statut == StatutEcheance.aujourdhui),
    ];

    final actions = _actionsRapides.isEmpty ? null : _Bloc(titre: 'Actions rapides', icone: Icons.bolt_outlined, child: Row(children: [
      for (final a in _actionsRapides) Expanded(child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Material(
          color: const Color(0xFFF4F9FA),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: const BorderSide(color: Color(0xFFCFE0E3))),
          child: InkWell(
            borderRadius: BorderRadius.circular(10), onTap: a.$3,
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4), child: Column(children: [
              Icon(a.$2, color: _teal, size: 26), const SizedBox(height: 6),
              Text(a.$1, textAlign: TextAlign.center, style: _ts.copyWith(fontSize: 12.5, fontWeight: FontWeight.w700, height: 1.15)),
            ])),
          ),
        ),
      )),
    ]));
    final synthese = _blocSynthese(vigil);
    final pesees = _Bloc(titre: 'Dernières pesées', icone: Icons.scale_outlined,
        action: _peutSante && _presents.isNotEmpty ? _lien('Peser', _peseeCollective) : null,
        child: _tableauPesees(_presents.take(8).toList(), suivis));
    final ensemble = _blocEnsemble();
    final courbes = _Bloc(titre: 'Courbes de poids', icone: Icons.show_chart, action: _lien('Voir le détail', () => _tabs.animateTo(2)),
        child: _Courbes(chiots: _chiots, pesees: _d!.pesees, couleurs: _couleurs, naissance: _naissance, reglages: _d!.reglages, hauteur: 190, compact: true));
    final planning = _Bloc(titre: 'Prochaines échéances', icone: Icons.calendar_month_outlined, action: _lien('Planning', () => _tabs.animateTo(5)),
        child: aFaire.isEmpty ? _vide('Aucune échéance programmée.') : _listeEcheances(aFaire.take(5).toList()));
    final sante = _Bloc(titre: 'Suivi sanitaire', icone: Icons.medical_services_outlined, action: _lien('Historique', () => _tabs.animateTo(3)),
        child: _listeSoins(_soins.take(4).toList()));
    final alim = _Bloc(titre: 'Alimentation et sevrage', icone: Icons.restaurant_outlined,
        action: _peutSante && !_d!.tablesAbsentes ? _lien('Modifier', _alimentation) : null, child: _ficheAlim());
    final obs = _Bloc(titre: 'Observations', icone: Icons.edit_note_outlined, action: _lien('Journal', () => _tabs.animateTo(6)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _journal(_d!.observations.take(4).toList(), complet: false),
          if (_peutSante && !_d!.tablesAbsentes) Padding(padding: const EdgeInsets.only(top: 6), child: OutlinedButton.icon(
            onPressed: () => _observation(),
            icon: const Icon(Icons.add, size: 18), label: const Text('Ajouter une observation'),
            style: OutlinedButton.styleFrom(foregroundColor: _teal, textStyle: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
          )),
        ]));

    return LayoutBuilder(builder: (context, c) {
      // Tablette / grand écran : deux colonnes, comme le site.
      if (c.maxWidth >= 900) {
        Widget ligne(List<(Widget?, int)> l) => Padding(padding: const EdgeInsets.only(bottom: 12), child: IntrinsicHeight(child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (w, f) in l)
              if (w != null) Expanded(flex: f, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: w)),
          ],
        )));
        return _liste([
          ligne([(ensemble, 8), (actions, 4)]),
          ligne([(courbes, 5), (pesees, 4), (planning, 3)]),
          ligne([(sante, 7), (alim, 5)]),
          ligne([(obs, 7), (synthese, 5)]),
        ]);
      }
      // Téléphone : actions, vigilance et dernières pesées d'abord.
      return _liste([
        if (actions != null) actions,
        synthese, pesees, ensemble, courbes, planning, sante, alim, obs,
      ].map((w) => Padding(padding: const EdgeInsets.only(bottom: 12), child: w)).toList());
    });
  }

  Widget _lien(String label, VoidCallback onTap) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(foregroundColor: _teal, padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 12.5)),
          const SizedBox(width: 2), const Icon(Icons.chevron_right, size: 18),
        ]),
      );

  Widget _vide(String t) => Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(t, style: _ts.copyWith(fontSize: 13, color: _gris)));

  Widget _blocEnsemble() {
    final cpt = compteurs(_chiots);
    final inconnus = cpt.nes - cpt.males - cpt.femelles;
    Widget parent(ParentPortee? p, String role) {
      final w = Column(children: [
        ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 84, height: 60, child: _Photo(url: p?.photoUrl))),
        const SizedBox(height: 4),
        SizedBox(width: 90, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(child: Text(p?.nom ?? 'Non renseigné', overflow: TextOverflow.ellipsis, style: _ts.copyWith(fontSize: 12.5, fontWeight: FontWeight.w700))),
          if (p != null) _IconeSexe(male: p.male, femelle: !p.male),
        ])),
        SizedBox(width: 90, child: Text('$role${p?.race != null ? ' · ${p!.race}' : ''}', textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis, style: _ts.copyWith(fontSize: 11, color: _gris))),
      ]);
      return p?.id == null ? w : InkWell(borderRadius: BorderRadius.circular(8), onTap: () => _ouvrirFiche(p!.id!), child: w);
    }
    Widget info(IconData i, String t) => Padding(padding: const EdgeInsets.only(bottom: 4), child: Row(children: [
      Icon(i, size: 16, color: _gris), const SizedBox(width: 6), Expanded(child: Text(t, style: _ts.copyWith(fontSize: 13))),
    ]));
    return _Bloc(titre: "Vue d'ensemble", icone: Icons.event_note_outlined, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        parent(_d!.pere, 'Père'), const SizedBox(width: 8), parent(_d!.mere, 'Mère'), const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          info(Icons.cake_outlined, 'Naissance : ${fmtDate(_naissance)}'),
          info(Icons.hourglass_empty, 'Âge : ${libelleAge(ageJours(_naissance))}'),
          info(Icons.groups_outlined, '${cpt.nes} né${cpt.nes > 1 ? 's' : ''} · ${cpt.males} M · ${cpt.femelles} F${inconnus > 0 ? ' · $inconnus ?' : ''}'),
        ])),
      ]),
      const SizedBox(height: 10),
      // Présents = disponibles + réservés + conservés ; nés = présents + cédés + décédés.
      InkWell(
        onTap: () => _tabs.animateTo(1),
        borderRadius: BorderRadius.circular(8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            for (final (n, l, fort) in [(cpt.nes, 'Nés', true), (cpt.presents, 'Présents', true), (cpt.cedes, 'Cédés', false), (cpt.decedes, 'Décédés', false)])
              _tuile(n, l, fort),
          ]),
          Padding(padding: const EdgeInsets.fromLTRB(2, 8, 0, 4), child: Text('Dont présents :', style: _ts.copyWith(fontSize: 11, color: _gris))),
          Row(children: [
            for (final (n, l) in [(cpt.disponibles, 'Disponibles'), (cpt.reserves, 'Réservés'), (cpt.conserves, 'Conservés')])
              _tuile(n, l, false),
          ]),
        ]),
      ),
    ]));
  }

  Widget _tuile(int n, String l, bool fort) => Expanded(child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(color: fort ? const Color(0xFFE8F4F6) : const Color(0xFFF4F7F7), borderRadius: BorderRadius.circular(8)),
          child: Column(children: [
            Text('$n', style: _ts.copyWith(fontSize: 18, fontWeight: FontWeight.w800)),
            Text(l, maxLines: 1, overflow: TextOverflow.fade, softWrap: false, style: _ts.copyWith(fontSize: 10, color: _gris)),
          ]),
        ),
      ));

  Widget _blocSynthese(List<PointVigilance> vigil) {
    final alerte = vigil.any((v) => v.niveau == NiveauVigilance.alerte);
    return _Bloc(
      titre: 'Synthèse et points de vigilance',
      icone: alerte ? Icons.warning_amber_rounded : Icons.check_circle_outline,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (vigil.isEmpty)
          _presents.isEmpty
              ? _vide("Plus aucun chiot à l'élevage : rien à surveiller.")
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.check_circle_outline, size: 18, color: Color(0xFF3F7A2E)), const SizedBox(width: 6),
                  Expanded(child: Text("Aucun point de vigilance d'après les pesées, soins et échéances enregistrés.",
                      style: _ts.copyWith(fontSize: 13, color: const Color(0xFF3F7A2E)))),
                ])
        else
          for (final v in vigil)
            InkWell(
              onTap: v.onglet == null ? null : () => _tabs.animateTo(v.onglet!),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(v.niveau == NiveauVigilance.info ? Icons.info_outline : Icons.warning_amber_rounded, size: 18,
                    color: v.niveau == NiveauVigilance.alerte ? const Color(0xFFB3261E) : v.niveau == NiveauVigilance.attention ? const Color(0xFFA3610B) : _teal),
                const SizedBox(width: 6),
                Expanded(child: Text(v.texte, style: _ts.copyWith(fontSize: 13))),
                if (v.onglet != null) const Icon(Icons.chevron_right, size: 18, color: _gris),
              ])),
            ),
        const SizedBox(height: 6),
        Text('Indications calculées à partir des données saisies, sans valeur de diagnostic.', style: _ts.copyWith(fontSize: 11, color: _gris)),
      ]),
    );
  }

  Widget _tableauPesees(List<Map<String, dynamic>> lignes, Map<String, SuiviPoids> suivis) {
    if (lignes.isEmpty) return _vide("Aucun chiot à l'élevage.");
    return Column(children: [
      for (final c in lignes)
        () {
          final id = c['id'].toString();
          final s = suivis[id]!;
          final present = estPresent(c);
          return InkWell(
            onTap: () => _ouvrirFiche(id, onglet: 1),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [
              _Pastille(_couleurs[id]), const SizedBox(width: 6),
              Expanded(child: Row(children: [
                Flexible(child: Text(_nom(c), overflow: TextOverflow.ellipsis, style: _ts.copyWith(fontSize: 13.5, fontWeight: FontWeight.w700))),
                _IconeSexe(male: estMale(c['sexe']), femelle: estFemelle(c['sexe'])),
              ])),
              SizedBox(width: 74, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(s.derniere == null ? 'Jamais pesé' : poidsLabel(s.derniere!.kg),
                    style: _ts.copyWith(fontSize: s.derniere == null ? 11.5 : 13.5, fontWeight: FontWeight.w700, color: s.derniere == null ? _gris : _dark)),
                if (s.derniere != null) Text(fmtDate(s.derniere!.date), style: _ts.copyWith(fontSize: 10.5, color: _gris)),
              ])),
              const SizedBox(width: 8),
              SizedBox(width: 108, child: Align(alignment: Alignment.centerRight, child: present
                  ? _Evolution(s)
                  : Text(situationChiot(c).$1, style: _ts.copyWith(fontSize: 11.5, color: _gris)))),
            ])),
          );
        }(),
    ]);
  }

  Widget _listeEcheances(List<Echeance> liste) {
    const styles = {
      StatutEcheance.enRetard: (Color(0xFFB3261E), Color(0xFFFBEAEA)),
      StatutEcheance.aujourdhui: (Color(0xFFA3610B), Color(0xFFFDF3E4)),
      StatutEcheance.aVenir: (_teal, Color(0xFFE8F4F6)),
      StatutEcheance.fait: (Color(0xFF3F7A2E), Color(0xFFEEF5EA)),
    };
    return Column(children: [
      for (var i = 0; i < liste.length; i++)
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Column(children: [
            const SizedBox(height: 4),
            Container(width: 10, height: 10, decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle,
                border: Border.all(width: 2, color: liste[i].statut == StatutEcheance.enRetard ? const Color(0xFFB3261E) : _teal))),
            if (i < liste.length - 1) Expanded(child: Container(width: 1, color: _bord)),
          ]),
          const SizedBox(width: 10),
          Expanded(child: Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('${libelleJ(ageJours(_naissance, liste[i].date))} (${fmtDate(liste[i].date)})', style: _ts.copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: styles[liste[i].statut]!.$2, borderRadius: BorderRadius.circular(4)),
                child: Text(libelleStatut[liste[i].statut]!, style: _ts.copyWith(fontSize: 11, fontWeight: FontWeight.w700, color: styles[liste[i].statut]!.$1)),
              ),
            ]),
            Text('${libelleCategorie[liste[i].categorie]} · ${liste[i].titre}', maxLines: 2, overflow: TextOverflow.ellipsis, style: _ts.copyWith(fontSize: 13)),
            Text(libelleConcernes(liste[i].animalIds, _chiots.where((c) => estPresent(c) || liste[i].animalIds.contains(c['id'].toString())).toList()),
                style: _ts.copyWith(fontSize: 11.5, color: _gris)),
          ]))),
        ])),
    ]);
  }

  Widget _listeSoins(List<SoinGroupe> liste) {
    if (liste.isEmpty) return _vide('Aucun soin enregistré dans le carnet des chiots.');
    return Column(children: [
      for (final s in liste)
        Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 86, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(fmtDate(s.date), style: _ts.copyWith(fontSize: 12.5)),
            Text(libelleJ(ageJours(_naissance, s.date)), style: _ts.copyWith(fontSize: 11, color: _gris)),
          ])),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.type, style: _ts.copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
            Text([s.produit.isEmpty ? '—' : s.produit, if ((s.dosage ?? '').isNotEmpty) s.dosage!].join(' · '), style: _ts.copyWith(fontSize: 13)),
            Text([
              libelleConcernes(s.animalIds, _chiots.where((c) => estPresent(c) || s.animalIds.contains(c['id'].toString())).toList()),
              if ((s.intervenant ?? '').isNotEmpty) 'par ${s.intervenant}',
            ].join(' · '), style: _ts.copyWith(fontSize: 11.5, color: _gris)),
          ])),
        ])),
    ]);
  }

  Widget _ficheAlim() {
    final a = _alim;
    if (a == null) return _vide('Alimentation non renseignée.');
    final sevrage = dateJour(a['date_debut_sevrage']?.toString());
    final lignes = <(String, String?)>[
      ('Mode actuel', libelleModeAlim(a['mode']?.toString() ?? '')),
      ('Début du sevrage', sevrage == null ? null : '${fmtDate(sevrage)} (${libelleJ(ageJours(_naissance, sevrage))})'),
      ('Aliment', a['aliment']?.toString()),
      ('Repas', a['frequence']?.toString()),
      ('Quantités', a['quantites']?.toString()),
      ('Compléments', a['complements']?.toString()),
      ('Observations digestives', a['observations_digestives']?.toString()),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (k, v) in lignes)
        Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 130, child: Text(k, style: _ts.copyWith(fontSize: 12, color: _gris))),
          Expanded(child: Text((v ?? '').isEmpty ? '—' : v!, style: _ts.copyWith(fontSize: 13))),
        ])),
      Text('Depuis le ${fmtDate(dateJour(a['date_effet']?.toString()))}${(a['auteur_nom'] ?? '').toString().isNotEmpty ? ' · ${a['auteur_nom']}' : ''}',
          style: _ts.copyWith(fontSize: 11, color: _gris)),
    ]);
  }

  Widget _journal(List<Map<String, dynamic>> liste, {required bool complet}) {
    if (liste.isEmpty) return _vide("Aucune observation pour l'instant.");
    return Column(children: [
      for (final o in liste)
        () {
          final date = dateJour(o['date']?.toString());
          final ids = List<String>.from((o['animaux_ids'] as List?) ?? const []);
          final photos = List<String>.from((o['photos'] as List?) ?? const []);
          final auteur = o['auteur_uid'] == _moi;
          return Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFF0F2F3)))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 78, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(libelleJ(ageJours(_naissance, date)), style: _ts.copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
                Text(fmtDate(date), style: _ts.copyWith(fontSize: 11, color: _gris)),
              ])),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${libelleCategorieObs(o['categorie']?.toString() ?? '').toUpperCase()}${ids.isNotEmpty ? ' · ${ids.map(_nomId).join(', ')}' : ''}',
                    style: _ts.copyWith(fontSize: 10.5, color: _gris, fontWeight: FontWeight.w700, letterSpacing: 0.3)),
                Text(o['commentaire']?.toString() ?? '', maxLines: complet ? null : 2, overflow: complet ? null : TextOverflow.ellipsis,
                    style: _ts.copyWith(fontSize: 13.5)),
                if (complet && photos.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final u in photos)
                    GestureDetector(
                      onTap: () => showDialog(context: context, builder: (_) => Dialog(child: InteractiveViewer(child: CachedNetworkImage(imageUrl: u)))),
                      child: ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 64, height: 64, child: _Photo(url: u))),
                    ),
                ])),
                Text('${(o['auteur_nom'] ?? '').toString().isEmpty ? 'Auteur inconnu' : o['auteur_nom']}'
                    '${!complet && photos.isNotEmpty ? ' · ${photos.length} photo${photos.length > 1 ? 's' : ''}' : ''}',
                    style: _ts.copyWith(fontSize: 11, color: _gris)),
              ])),
              if (complet && _peutSante && (auteur || _titulaire))
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, size: 18, color: _gris),
                  onSelected: (v) => v == 'modif'
                      ? _observation(o)
                      : _supprimer('portee_observations', o['id'].toString(), 'Supprimer cette observation ?'),
                  itemBuilder: (_) => [
                    if (auteur) const PopupMenuItem(value: 'modif', child: Text('Modifier', style: _ts)),
                    const PopupMenuItem(value: 'suppr', child: Text('Supprimer', style: _ts)),
                  ],
                ),
            ]),
          );
        }(),
    ]);
  }

  // ── Autres onglets ─────────────────────────────────────────────────────────
  Widget _ongletChiots() {
    final suivis = _suivis;
    if (_chiots.isEmpty) return _liste([_vide('Aucun chiot.')]);
    // Présents d'abord, puis cédés et décédés (gardés pour l'historique de la portée).
    final ordre = [..._presents, ..._chiots.where((c) => !estPresent(c))];
    return LayoutBuilder(builder: (context, box) {
      final colonnes = box.maxWidth >= 900 ? 4 : box.maxWidth >= 600 ? 3 : 2;
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
        physics: const AlwaysScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: colonnes, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 0.6),
        itemCount: ordre.length,
        itemBuilder: (_, i) => _CarteChiot(c: ordre[i], s: suivis[ordre[i]['id'].toString()]!, couleur: _couleurs[ordre[i]['id'].toString()],
            onTap: () => _ouvrirFiche(ordre[i]['id'].toString())),
      );
    });
  }

  Widget _ongletPoids() {
    final suivis = _suivis;
    final jours = {for (final p in _d!.pesees) jourIso(p.date)}.toList()..sort((a, b) => b.compareTo(a));
    final avec = _chiots.where((c) => _d!.pesees.any((p) => p.animalId == c['id'].toString())).toList();
    return _liste([
      _Bloc(titre: 'Courbes de poids', icone: Icons.show_chart,
          action: _peutSante && _presents.isNotEmpty ? _lien('Pesée collective', _peseeCollective) : null,
          child: _Courbes(chiots: _chiots, pesees: _d!.pesees, couleurs: _couleurs, naissance: _naissance, reglages: _d!.reglages,
              hauteur: 240, onFiche: (id) => _ouvrirFiche(id, onglet: 1))),
      const SizedBox(height: 12),
      _Bloc(titre: 'Dernières pesées', icone: Icons.scale_outlined, child: _tableauPesees(_chiots, suivis)),
      if (jours.isNotEmpty) ...[
        const SizedBox(height: 12),
        _Bloc(titre: 'Historique des pesées', icone: Icons.table_rows_outlined, child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            headingRowHeight: 36, dataRowMinHeight: 32, dataRowMaxHeight: 36, columnSpacing: 18, horizontalMargin: 4,
            headingTextStyle: _ts.copyWith(fontSize: 12, fontWeight: FontWeight.w700, color: _gris),
            columns: [
              const DataColumn(label: Text('Date')),
              for (final c in avec) DataColumn(numeric: true, label: Row(children: [_Pastille(_couleurs[c['id'].toString()]), const SizedBox(width: 4), Text(_nom(c))])),
            ],
            rows: [
              for (final j in jours)
                DataRow(cells: [
                  DataCell(Text('${fmtDate(dateJour(j))} ${libelleJ(ageJours(_naissance, dateJour(j)))}', style: _ts.copyWith(fontSize: 12.5))),
                  for (final c in avec)
                    DataCell(() {
                      final l = _d!.pesees.where((p) => p.animalId == c['id'].toString() && jourIso(p.date) == j).toList()
                        ..sort((a, b) => a.date.compareTo(b.date));
                      return Text(l.isEmpty ? '—' : poidsLabel(l.last.kg), style: _ts.copyWith(fontSize: 12.5, color: l.isEmpty ? _bord : _dark));
                    }()),
                ]),
            ],
          ),
        )),
      ],
    ]);
  }

  Widget _ongletSante() => _liste([
        _Bloc(titre: 'Suivi sanitaire de la portée', icone: Icons.medical_services_outlined,
            action: _peutSante && _presents.isNotEmpty ? _lien('Soin collectif', () => _soin()) : null,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text("Soins inscrits au carnet de chaque chiot. Un soin donné à plusieurs chiots le même jour n'apparaît qu'une fois.",
                  style: _ts.copyWith(fontSize: 12, color: _gris)),
              const SizedBox(height: 6),
              _listeSoins(_soins),
            ])),
      ]);

  Widget _ongletAlimentation() {
    final hist = _d!.alimentation.skip(1).toList();
    return _liste([
      _Bloc(titre: 'Alimentation actuelle', icone: Icons.restaurant_outlined,
          action: _peutSante && !_d!.tablesAbsentes ? _lien('Modifier', _alimentation) : null, child: _ficheAlim()),
      const SizedBox(height: 12),
      _Bloc(titre: 'Historique des changements', icone: Icons.history, child: hist.isEmpty ? _vide('Aucun changement antérieur.') : Column(children: [
        for (final a in hist)
          Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 86, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(fmtDate(dateJour(a['date_effet']?.toString())), style: _ts.copyWith(fontSize: 12.5, fontWeight: FontWeight.w700)),
              Text(libelleJ(ageJours(_naissance, dateJour(a['date_effet']?.toString()))), style: _ts.copyWith(fontSize: 11, color: _gris)),
            ])),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(libelleModeAlim(a['mode']?.toString() ?? ''), style: _ts.copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
              Text([a['aliment'], a['frequence'], a['quantites'], if ((a['complements'] ?? '').toString().isNotEmpty) 'Compléments : ${a['complements']}']
                  .where((x) => (x ?? '').toString().isNotEmpty).join(' · '), style: _ts.copyWith(fontSize: 12.5)),
              if ((a['observations_digestives'] ?? '').toString().isNotEmpty)
                Text('Digestion : ${a['observations_digestives']}', style: _ts.copyWith(fontSize: 12.5)),
              Text((a['auteur_nom'] ?? '').toString().isEmpty ? 'Auteur inconnu' : a['auteur_nom'].toString(), style: _ts.copyWith(fontSize: 11, color: _gris)),
            ])),
            if (_peutSante && (a['auteur_uid'] == _moi || _titulaire))
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20, color: _gris), tooltip: 'Supprimer',
                onPressed: () => _supprimer('portee_alimentation', a['id'].toString(), "Supprimer cette ligne de l'historique ?"),
              ),
          ])),
      ])),
    ]);
  }

  Widget _ongletPlanning() {
    final e = _echeances;
    final aFaire = [
      ...e.where((x) => x.statut == StatutEcheance.enRetard),
      ...e.where((x) => x.statut == StatutEcheance.aVenir || x.statut == StatutEcheance.aujourdhui),
    ];
    final faits = e.where((x) => x.statut == StatutEcheance.fait).toList().reversed.toList();
    return _liste([
      _Bloc(titre: 'Planning de la portée', icone: Icons.calendar_month_outlined,
          action: _peutSante ? _lien('Tâche', _tache) : null,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text("Protocoles, tâches et rendez-vous de l'agenda de l'élevage qui concernent les chiots. Les tâches se valident depuis l'agenda.",
                style: _ts.copyWith(fontSize: 12, color: _gris)),
            const SizedBox(height: 10),
            Text('À FAIRE', style: _ts.copyWith(fontSize: 11, color: _gris, fontWeight: FontWeight.w700, letterSpacing: 0.4)),
            const SizedBox(height: 6),
            aFaire.isEmpty ? _vide('Aucune échéance programmée.') : _listeEcheances(aFaire),
            const SizedBox(height: 10),
            Text('RÉALISÉ', style: _ts.copyWith(fontSize: 11, color: _gris, fontWeight: FontWeight.w700, letterSpacing: 0.4)),
            const SizedBox(height: 6),
            faits.isEmpty ? _vide("Rien pour l'instant.") : _listeEcheances(faits),
          ])),
    ]);
  }

  Widget _ongletObservations() {
    final liste = _filtreObs.isEmpty ? _d!.observations : _d!.observations.where((o) => o['categorie'] == _filtreObs).toList();
    return _liste([
      _Bloc(titre: 'Journal des observations', icone: Icons.edit_note_outlined,
          action: _peutSante && !_d!.tablesAbsentes ? _lien('Observation', () => _observation()) : null,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
              for (final (v, l) in [('', 'Toutes'), ...categoriesObservation])
                Padding(padding: const EdgeInsets.only(right: 6), child: ChoiceChip(
                  label: Text(l, style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: _filtreObs == v ? Colors.white : _dark)),
                  selected: _filtreObs == v, selectedColor: _teal, showCheckmark: false,
                  onSelected: (_) => setState(() => _filtreObs = v),
                )),
            ])),
            const SizedBox(height: 6),
            _journal(liste, complet: true),
          ])),
    ]);
  }
}

// ── Éléments ─────────────────────────────────────────────────────────────────

class _Bloc extends StatelessWidget {
  final String titre;
  final IconData icone;
  final Widget? action;
  final Widget child;
  const _Bloc({required this.titre, required this.icone, this.action, required this.child});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 14),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: _bord)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icone, size: 19, color: _teal), const SizedBox(width: 8),
            Expanded(child: Text(titre, style: _ts.copyWith(fontSize: 15, fontWeight: FontWeight.w800))),
            if (action != null) action! else const SizedBox(height: 32),
          ]),
          const SizedBox(height: 6),
          child,
        ]),
      );
}

class _CarteChiot extends StatelessWidget {
  final Map<String, dynamic> c;
  final SuiviPoids s;
  final Color? couleur;
  final VoidCallback onTap;
  const _CarteChiot({required this.c, required this.s, this.couleur, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final (label, ton) = situationChiot(c);
    final decede = ton == TonSituation.decede;
    final sorti = ton == TonSituation.sorti || decede;
    final tonCouleur = switch (ton) {
      TonSituation.decede => _gris,
      TonSituation.sorti => const Color(0xFF4B5A60),
      TonSituation.reserve => const Color(0xFFA3610B),
      TonSituation.conserve => _teal,
      TonSituation.actif => const Color(0xFF3F7A2E),
    };
    final nom = (c['nom'] ?? '').toString().trim().isEmpty ? 'Sans nom' : c['nom'].toString().trim();
    Widget carte = Material(
      color: sorti ? const Color(0xFFF7F8F8) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: sorti ? const Color(0xFFD5DADB) : _bord)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: Stack(fit: StackFit.expand, children: [
            _Photo(url: c['photo_url']?.toString()),
            // Couleur de la courbe du chiot (identification), distincte des couleurs de statut.
            Positioned(left: 0, top: 0, bottom: 0, child: Container(width: 5, color: couleur ?? _bord)),
          ])),
          Padding(padding: const EdgeInsets.fromLTRB(10, 8, 10, 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              _Pastille(couleur), const SizedBox(width: 6),
              Flexible(child: Text(nom, overflow: TextOverflow.ellipsis, style: _ts.copyWith(fontSize: 14.5, fontWeight: FontWeight.w700))),
              _IconeSexe(male: estMale(c['sexe']), femelle: estFemelle(c['sexe'])),
            ]),
            Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts.copyWith(fontSize: 12, fontWeight: FontWeight.w700, color: tonCouleur)),
            const Divider(height: 12),
            if (s.derniere == null)
              Text('Aucune pesée enregistrée', style: _ts.copyWith(fontSize: 11.5, color: _gris))
            else ...[
              Text(poidsLabel(s.derniere!.kg), style: _ts.copyWith(fontSize: 14, fontWeight: FontWeight.w800)),
              Text('Pesé le ${fmtDate(s.derniere!.date)}', style: _ts.copyWith(fontSize: 11, color: _gris)),
            ],
            // Évolution : chiots présents seulement (jamais d'indicateur de prise de poids sur un chiot sorti).
            if (!sorti && s.variationPct != null) Padding(padding: const EdgeInsets.only(top: 4), child: _Evolution(s)),
            // Coordonnées du client : futur propriétaire (réservé) ou propriétaire (cédé).
            if (c['statut'] == 'reserve' || c['statut'] == 'sorti')
              Align(alignment: Alignment.centerLeft, child: ContactAcquereurButton(animal: c, size: 16, avecLibelle: true)),
          ])),
        ]),
      ),
    );
    if (decede) {
      carte = Opacity(opacity: 0.7, child: ColorFiltered(
        colorFilter: const ColorFilter.matrix([0.33, 0.59, 0.11, 0, 0, 0.33, 0.59, 0.11, 0, 0, 0.33, 0.59, 0.11, 0, 0, 0, 0, 0, 1, 0]),
        child: carte,
      ));
    }
    return carte;
  }
}

class _Photo extends StatelessWidget {
  final String? url;
  const _Photo({this.url});
  @override
  Widget build(BuildContext context) => (url ?? '').isEmpty
      ? Container(color: const Color(0xFFEDF2F2), child: const Icon(Icons.pets_outlined, color: Color(0xFF8B9FA1)))
      : CachedNetworkImage(imageUrl: url!, fit: BoxFit.cover,
          errorWidget: (_, __, ___) => Container(color: const Color(0xFFEDF2F2), child: const Icon(Icons.pets_outlined, color: Color(0xFF8B9FA1))));
}

class _Pastille extends StatelessWidget {
  final Color? c;
  const _Pastille(this.c);
  @override
  Widget build(BuildContext context) => Container(width: 10, height: 10, decoration: BoxDecoration(color: c ?? _bord, shape: BoxShape.circle));
}

class _IconeSexe extends StatelessWidget {
  final bool male, femelle;
  const _IconeSexe({this.male = false, this.femelle = false});
  @override
  Widget build(BuildContext context) => male
      ? const Padding(padding: EdgeInsets.only(left: 3), child: Icon(Icons.male, size: 15, color: Color(0xFF2F7F8F)))
      : femelle
          ? const Padding(padding: EdgeInsets.only(left: 3), child: Icon(Icons.female, size: 15, color: Color(0xFFC0567A)))
          : const SizedBox.shrink();
}

class _Evolution extends StatelessWidget {
  final SuiviPoids s;
  const _Evolution(this.s);
  @override
  Widget build(BuildContext context) {
    if (s.variationPct == null) return Text('—', style: _ts.copyWith(color: _gris, fontSize: 12));
    final c = couleurNiveau[s.niveau]!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(4)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(s.niveau == NiveauPoids.perte ? Icons.trending_down : s.niveau == NiveauPoids.stagnation ? Icons.trending_flat : Icons.trending_up,
            size: 13, color: c.fg),
        const SizedBox(width: 3),
        Text('${signe(s.variationG ?? 0)} g · ${signe(s.variationPct!, 1)} %',
            style: TextStyle(fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w700, color: c.fg)),
      ]),
    );
  }
}

// ── Courbes ──────────────────────────────────────────────────────────────────

class _Courbes extends StatefulWidget {
  final List<Map<String, dynamic>> chiots;
  final List<PeseePortee> pesees;
  final Map<String, Color> couleurs;
  final DateTime? naissance;
  final ReglagesPortee reglages;
  final double hauteur;
  final bool compact;
  final void Function(String id)? onFiche;
  const _Courbes({required this.chiots, required this.pesees, required this.couleurs, required this.naissance,
      required this.reglages, this.hauteur = 220, this.compact = false, this.onFiche});
  @override
  State<_Courbes> createState() => _CourbesState();
}

class _PointCourbe {
  final String id;
  final PeseePortee p;
  final double x, y;
  final NiveauPoids niveau;
  const _PointCourbe(this.id, this.p, this.x, this.y, this.niveau);
}

class _CourbesState extends State<_Courbes> {
  final _masques = <String>{};
  int _periode = 0;
  _PointCourbe? _sel;

  @override
  Widget build(BuildContext context) {
    final parChiot = <String, List<PeseePortee>>{};
    for (final p in widget.pesees) {
      (parChiot[p.animalId] ??= []).add(p);
    }
    for (final k in parChiot.keys) {
      parChiot[k] = peseesTriees(parChiot[k]!);
    }
    final avec = widget.chiots.where((c) => (parChiot[c['id'].toString()] ?? const []).isNotEmpty).toList();
    if (avec.isEmpty) {
      return Padding(padding: const EdgeInsets.symmetric(vertical: 24),
          child: Center(child: Text("Aucune pesée enregistrée pour l'instant.", style: _ts.copyWith(fontSize: 13, color: _gris))));
    }

    final derniere = widget.pesees.map((p) => p.date).reduce((a, b) => a.isAfter(b) ? a : b);
    final debut = _periode == 0 ? null : derniere.subtract(Duration(days: _periode));
    final premiere = widget.pesees.map((p) => p.date).reduce((a, b) => a.isBefore(b) ? a : b);
    final origine = widget.naissance ?? DateTime(premiere.year, premiere.month, premiere.day);
    double x(DateTime d) => d.difference(origine).inMinutes / 1440;

    final series = <String, List<_PointCourbe>>{};
    for (final c in avec) {
      final id = c['id'].toString();
      if (_masques.contains(id)) continue;
      final l = parChiot[id]!;
      final pts = <_PointCourbe>[];
      for (var i = 0; i < l.length; i++) {
        if (debut != null && l[i].date.isBefore(debut)) continue;
        final niv = i > 0 ? suiviPoids([l[i - 1], l[i]], widget.reglages).niveau : NiveauPoids.insuffisant;
        pts.add(_PointCourbe(id, l[i], x(l[i].date), l[i].kg, niv));
      }
      if (pts.isNotEmpty) series[id] = pts;
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
        for (final (v, l) in const [(0, 'Tout'), (7, '7 j'), (14, '14 j'), (30, '30 j')])
          Padding(padding: const EdgeInsets.only(right: 6), child: ChoiceChip(
            label: Text(l, style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: _periode == v ? Colors.white : _dark)),
            selected: _periode == v, selectedColor: _teal, showCheckmark: false, visualDensity: VisualDensity.compact,
            onSelected: (_) => setState(() { _periode = v; _sel = null; }),
          )),
      ])),
      const SizedBox(height: 6),
      LayoutBuilder(builder: (context, c) {
        final taille = Size(c.maxWidth, widget.hauteur);
        final peintre = _PeintreCourbes(series: series, couleurs: widget.couleurs, sel: _sel, naissanceConnue: widget.naissance != null,
            delai: widget.reglages.delaiPeseeJours);
        return GestureDetector(
          onTapDown: (e) => setState(() => _sel = peintre.pointProche(e.localPosition, taille)),
          child: Stack(clipBehavior: Clip.none, children: [
            CustomPaint(size: taille, painter: peintre),
            if (_sel != null) () {
              final pos = peintre.position(_sel!, taille);
              final chiot = widget.chiots.firstWhere((k) => k['id'].toString() == _sel!.id, orElse: () => const {});
              final age = ageJours(dateJour(chiot['date_naissance']?.toString()) ?? widget.naissance, _sel!.p.date);
              final heure = '${_sel!.p.date.hour.toString().padLeft(2, '0')}:${_sel!.p.date.minute.toString().padLeft(2, '0')}';
              return Positioned(
                left: (pos.dx - 70).clamp(0, math.max(0, taille.width - 140)).toDouble(),
                top: pos.dy - 70 < 0 ? pos.dy + 10 : pos.dy - 70,
                child: IgnorePointer(child: Container(
                  width: 140,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8), border: Border.all(color: _bord),
                      boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 6, offset: Offset(0, 2))]),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Row(children: [_Pastille(widget.couleurs[_sel!.id]), const SizedBox(width: 4),
                      Flexible(child: Text((chiot['nom'] ?? 'Sans nom').toString(), overflow: TextOverflow.ellipsis, style: _ts.copyWith(fontSize: 12, fontWeight: FontWeight.w700)))]),
                    Text(poidsLabel(_sel!.p.kg), style: _ts.copyWith(fontSize: 13, fontWeight: FontWeight.w800)),
                    Text('${fmtDate(_sel!.p.date)}${heure != '12:00' ? ' à $heure' : ''}${age != null ? ' · ${libelleJ(age)}' : ''}',
                        style: _ts.copyWith(fontSize: 10.5, color: _gris)),
                  ]),
                )),
              );
            }(),
          ]),
        );
      }),
      const SizedBox(height: 6),
      Wrap(spacing: 10, runSpacing: 2, children: [
        for (final c in avec)
          () {
            final id = c['id'].toString();
            final off = _masques.contains(id);
            final s = suiviPoids(parChiot[id]!, widget.reglages);
            return InkWell(
              onTap: () => setState(() { off ? _masques.remove(id) : _masques.add(id); _sel = null; }),
              onLongPress: widget.onFiche == null ? null : () => widget.onFiche!(id),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(shape: BoxShape.circle,
                    color: off ? Colors.transparent : widget.couleurs[id], border: Border.all(color: widget.couleurs[id] ?? _bord, width: 2))),
                const SizedBox(width: 4),
                Text((c['nom'] ?? 'Sans nom').toString(), style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700,
                    color: off ? _gris : _dark, decoration: off ? TextDecoration.lineThrough : null)),
                if (!widget.compact && s.derniere != null)
                  Text(' ${poidsLabel(s.derniere!.kg)}', style: _ts.copyWith(fontSize: 12, color: _gris)),
              ])),
            );
          }(),
      ]),
      if (!widget.compact) Padding(padding: const EdgeInsets.only(top: 4), child: Text(
          'Touchez un nom pour masquer sa courbe, appui long pour ouvrir sa fiche. Cercle rouge : perte ; orange : stagnation ; pointillés : pesée manquante.',
          style: _ts.copyWith(fontSize: 11, color: _gris))),
    ]);
  }
}

class _PeintreCourbes extends CustomPainter {
  final Map<String, List<_PointCourbe>> series;
  final Map<String, Color> couleurs;
  final _PointCourbe? sel;
  final bool naissanceConnue;
  final int delai;
  _PeintreCourbes({required this.series, required this.couleurs, this.sel, required this.naissanceConnue, required this.delai});

  static const _l = 44.0, _r = 8.0, _t = 8.0, _b = 22.0;

  (double, double, double, double) get _bornes {
    final pts = series.values.expand((l) => l).toList();
    if (pts.isEmpty) return (0, 1, 0, 1);
    var minX = pts.map((p) => p.x).reduce(math.min), maxX = pts.map((p) => p.x).reduce(math.max);
    var minY = pts.map((p) => p.y).reduce(math.min), maxY = pts.map((p) => p.y).reduce(math.max);
    if (maxX - minX < 1) maxX = minX + 1;
    final pad = math.max(math.max((maxY - minY) * 0.12, maxY * 0.05), 0.01);
    minY = math.max(0, minY - pad); maxY = maxY + pad;
    return (minX, maxX, minY, maxY);
  }

  Offset position(_PointCourbe p, Size s) {
    final (minX, maxX, minY, maxY) = _bornes;
    final w = s.width - _l - _r, h = s.height - _t - _b;
    return Offset(_l + (p.x - minX) / (maxX - minX) * w, _t + h - (p.y - minY) / (maxY - minY) * h);
  }

  _PointCourbe? pointProche(Offset o, Size s) {
    _PointCourbe? best;
    var dist = 22.0;
    for (final p in series.values.expand((l) => l)) {
      final d = (position(p, s) - o).distance;
      if (d < dist) { dist = d; best = p; }
    }
    return best;
  }

  @override
  void paint(Canvas canvas, Size s) {
    final (minX, maxX, minY, maxY) = _bornes;
    final w = s.width - _l - _r, h = s.height - _t - _b;
    final grille = Paint()..color = const Color(0xFFEEF0F1)..strokeWidth = 1;
    final enG = maxY < 1.2;
    void texte(String t, Offset o, {TextAlign a = TextAlign.right}) {
      final tp = TextPainter(text: TextSpan(text: t, style: const TextStyle(fontFamily: 'Galey', fontSize: 10, color: Color(0xFF8B9599))),
          textDirection: TextDirection.ltr, textAlign: a)..layout(minWidth: 40, maxWidth: 40);
      tp.paint(canvas, o);
    }
    for (var i = 0; i <= 4; i++) {
      final v = minY + (maxY - minY) * i / 4;
      final y = _t + h - h * i / 4;
      canvas.drawLine(Offset(_l, y), Offset(s.width - _r, y), grille);
      texte(enG ? '${(v * 1000).round()} g' : '${v.toStringAsFixed(1).replaceAll('.', ',')} kg', Offset(0, y - 6));
    }
    for (var i = 0; i <= 4; i++) {
      final v = minX + (maxX - minX) * i / 4;
      texte(naissanceConnue ? libelleJ(v.round()) : '${v.round()} j', Offset(_l + w * i / 4 - 20, s.height - 14), a: TextAlign.center);
    }
    for (final e in series.entries) {
      final col = couleurs[e.key] ?? const Color(0xFF2F7F8F);
      final attenue = sel != null && sel!.id != e.key;
      final trait = Paint()..color = col.withValues(alpha: attenue ? 0.35 : 1)..strokeWidth = 2..strokeCap = StrokeCap.round;
      final pts = e.value;
      for (var i = 1; i < pts.length; i++) {
        final a = position(pts[i - 1], s), b = position(pts[i], s);
        if (pts[i].x - pts[i - 1].x > delai) {
          // Intervalle sans pesée : pointillés, aucun point inventé.
          const pas = 5.0;
          final n = ((b - a).distance / pas).floor();
          for (var k = 0; k < n; k += 2) {
            canvas.drawLine(Offset.lerp(a, b, k / n)!, Offset.lerp(a, b, math.min(1, (k + 1) / n))!, trait);
          }
        } else {
          canvas.drawLine(a, b, trait);
        }
      }
      for (final p in pts) {
        final o = position(p, s);
        if (p.niveau == NiveauPoids.perte || p.niveau == NiveauPoids.stagnation) {
          canvas.drawCircle(o, 6.5, Paint()..color = Colors.white);
          canvas.drawCircle(o, 6.5, Paint()
            ..color = p.niveau == NiveauPoids.perte ? const Color(0xFFB3261E) : const Color(0xFFD98A2B)
            ..style = PaintingStyle.stroke..strokeWidth = 2);
        }
        canvas.drawCircle(o, identical(p, sel) ? 4.5 : 3.2, Paint()..color = col);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PeintreCourbes old) => true;
}

// ── Pesée collective ─────────────────────────────────────────────────────────

/// Un poids par chiot, une seule validation. Chaque pesée rejoint la courbe
/// du chiot (table poids) ; la fiche suit (trigger pm_poids_courbe_vers_fiche).
/// Champ vide = chiot non pesé, jamais 0 g. Miroir site : PeseeCollectiveModal.tsx.
class _PeseeCollectiveSheet extends StatefulWidget {
  final List<Map<String, dynamic>> chiots;
  final List<PeseePortee> pesees;
  const _PeseeCollectiveSheet({required this.chiots, required this.pesees});
  @override
  State<_PeseeCollectiveSheet> createState() => _PeseeCollectiveSheetState();
}

class _PeseeCollectiveSheetState extends State<_PeseeCollectiveSheet> {
  late DateTime _jour = DateTime.now();
  late TimeOfDay _heure = TimeOfDay.now();
  late final Map<String, PeseePortee?> _derniers = {
    for (final c in widget.chiots) c['id'].toString(): suiviPoids(widget.pesees.where((p) => p.animalId == c['id'].toString())).derniere,
  };
  late String _unite = _derniers.values.any((p) => p != null && p.kg >= 1.5) ? 'kg' : 'g';
  final _ctrl = <String, TextEditingController>{};
  final _notes = <String, TextEditingController>{};
  final _focus = <String, FocusNode>{};
  bool _saving = false;
  String _erreur = '';

  @override
  void initState() {
    super.initState();
    for (final c in widget.chiots) {
      final id = c['id'].toString();
      _ctrl[id] = TextEditingController()..addListener(() => setState(() {}));
      _notes[id] = TextEditingController();
      _focus[id] = FocusNode();
    }
  }

  @override
  void dispose() {
    for (final c in [..._ctrl.values, ..._notes.values]) { c.dispose(); }
    for (final f in _focus.values) { f.dispose(); }
    super.dispose();
  }

  double? _kg(String id) {
    final n = double.tryParse(_ctrl[id]!.text.replaceAll(',', '.').trim());
    if (n == null || n <= 0) return null;
    return _unite == 'g' ? n / 1000 : n;
  }

  Future<void> _valider() async {
    final invalides = widget.chiots.where((c) => _ctrl[c['id'].toString()]!.text.trim().isNotEmpty && _kg(c['id'].toString()) == null).toList();
    final saisis = widget.chiots.where((c) => _kg(c['id'].toString()) != null).toList();
    if (invalides.isNotEmpty) { setState(() => _erreur = 'Poids illisible pour ${invalides.map((c) => c['nom'] ?? 'un chiot').join(', ')}.'); return; }
    if (saisis.isEmpty) { setState(() => _erreur = 'Renseignez au moins un poids.'); return; }
    setState(() { _saving = true; _erreur = ''; });
    final h = '${_heure.hour.toString().padLeft(2, '0')}:${_heure.minute.toString().padLeft(2, '0')}';
    try {
      await Supabase.instance.client.from('poids').insert([
        for (final c in saisis)
          {
            'animal_id': c['id'].toString(),
            'valeur': (_kg(c['id'].toString())! * 1000).round() / 1000,
            'date': jourIso(_jour),
            'notes': _notes[c['id'].toString()]!.text.trim().isEmpty ? null : _notes[c['id'].toString()]!.text.trim(),
            'extra_data': {'heure': h, 'pesee_collective': true},
          },
      ]);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _saving = false; _erreur = 'Enregistrement impossible : $e'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final nb = widget.chiots.where((c) => _kg(c['id'].toString()) != null).length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        expand: false, initialChildSize: 0.9, maxChildSize: 0.95, minChildSize: 0.5,
        builder: (context, scroll) => Column(children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 14, 8, 6), child: Row(children: [
            const Icon(Icons.scale_outlined, color: _teal), const SizedBox(width: 8),
            Expanded(child: Text('Pesée collective', style: _ts.copyWith(fontSize: 17, fontWeight: FontWeight.w800))),
            IconButton(onPressed: () => Navigator.pop(context, false), icon: const Icon(Icons.close)),
          ])),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(children: [
            Expanded(child: OutlinedButton.icon(
              icon: const Icon(Icons.event, size: 18), label: Text(fmtDate(_jour)),
              onPressed: () async {
                final d = await showDatePicker(context: context, initialDate: _jour, firstDate: DateTime(2000), lastDate: DateTime.now(), locale: const Locale('fr'));
                if (d != null) setState(() => _jour = d);
              },
            )),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(
              icon: const Icon(Icons.schedule, size: 18), label: Text(_heure.format(context)),
              onPressed: () async {
                final t = await showTimePicker(context: context, initialTime: _heure);
                if (t != null) setState(() => _heure = t);
              },
            )),
            const SizedBox(width: 8),
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'g', label: Text('g')), ButtonSegment(value: 'kg', label: Text('kg'))],
              selected: {_unite}, showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _unite = s.first),
            ),
          ])),
          Padding(padding: const EdgeInsets.fromLTRB(16, 6, 16, 4), child: Text("Suivant sur le clavier pour passer au chiot suivant. Un champ vide n'est pas enregistré.",
              style: _ts.copyWith(fontSize: 11.5, color: _gris))),
          const Divider(height: 1),
          Expanded(child: ListView.separated(
            controller: scroll,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            itemCount: widget.chiots.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final c = widget.chiots[i];
              final id = c['id'].toString();
              final der = _derniers[id];
              final kg = _kg(id);
              final diff = der != null && kg != null ? ((kg - der.kg) * 1000).round() : null;
              final pct = der != null && kg != null && der.kg > 0 ? (kg - der.kg) / der.kg * 100 : null;
              final coul = diff == null ? _gris : diff < 0 ? const Color(0xFFB3261E) : diff == 0 ? const Color(0xFFA3610B) : const Color(0xFF3F7A2E);
              final dernier = i == widget.chiots.length - 1;
              return Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(children: [
                Row(children: [
                  ClipOval(child: SizedBox(width: 38, height: 38, child: _Photo(url: c['photo_url']?.toString()))),
                  const SizedBox(width: 10),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Flexible(child: Text((c['nom'] ?? '').toString().trim().isEmpty ? 'Sans nom' : c['nom'].toString(),
                          overflow: TextOverflow.ellipsis, style: _ts.copyWith(fontSize: 14, fontWeight: FontWeight.w700))),
                      _IconeSexe(male: estMale(c['sexe']), femelle: estFemelle(c['sexe'])),
                    ]),
                    Text(der == null ? 'Jamais pesé' : 'Dernier : ${poidsLabel(der.kg)} le ${fmtDate(der.date)}', style: _ts.copyWith(fontSize: 11.5, color: _gris)),
                  ])),
                  SizedBox(width: 92, child: TextField(
                    controller: _ctrl[id], focusNode: _focus[id], autofocus: i == 0,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    textInputAction: dernier ? TextInputAction.done : TextInputAction.next,
                    onSubmitted: (_) { if (!dernier) _focus[widget.chiots[i + 1]['id'].toString()]!.requestFocus(); },
                    textAlign: TextAlign.right,
                    style: _ts.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                    decoration: InputDecoration(
                      isDense: true, suffixText: _unite, hintText: '—',
                      errorText: _ctrl[id]!.text.trim().isNotEmpty && kg == null ? '' : null,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  )),
                  SizedBox(width: 70, child: diff == null
                      ? Text('—', textAlign: TextAlign.right, style: _ts.copyWith(color: _gris))
                      : Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          Text('${signe(diff)} g', style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w700, color: coul)),
                          Text('${signe(pct ?? 0, 1)} %', style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: coul)),
                        ])),
                ]),
                Padding(padding: const EdgeInsets.only(left: 48, top: 4), child: TextField(
                  controller: _notes[id],
                  style: _ts.copyWith(fontSize: 13),
                  decoration: const InputDecoration(isDense: true, hintText: 'Commentaire (facultatif)', border: InputBorder.none),
                )),
              ]));
            },
          )),
          SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: Column(children: [
            if (_erreur.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8),
                child: Text(_erreur, style: _ts.copyWith(color: const Color(0xFFB3261E), fontSize: 13))),
            SizedBox(width: double.infinity, height: 48, child: FilledButton(
              onPressed: _saving || nb == 0 ? null : _valider,
              style: FilledButton.styleFrom(backgroundColor: _teal),
              child: Text(_saving ? 'Enregistrement…' : 'Enregistrer $nb pesée${nb > 1 ? 's' : ''} sur ${widget.chiots.length}',
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            )),
          ]))),
        ]),
      ),
    );
  }
}

// ── Formulaires ──────────────────────────────────────────────────────────────

class _Formulaire extends StatelessWidget {
  final String titre;
  final IconData icone;
  final List<Widget> champs;
  final String erreur;
  final bool saving;
  final VoidCallback onValider;
  const _Formulaire({required this.titre, required this.icone, required this.champs, required this.erreur, required this.saving, required this.onValider});

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Icon(icone, color: _teal), const SizedBox(width: 8),
              Expanded(child: Text(titre, style: _ts.copyWith(fontSize: 17, fontWeight: FontWeight.w800))),
              IconButton(onPressed: () => Navigator.pop(context, false), icon: const Icon(Icons.close)),
            ]),
            const SizedBox(height: 6),
            for (final c in champs) Padding(padding: const EdgeInsets.only(bottom: 12), child: c),
            if (erreur.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8),
                child: Text(erreur, style: _ts.copyWith(color: const Color(0xFFB3261E), fontSize: 13))),
            SafeArea(top: false, child: SizedBox(height: 48, child: FilledButton(
              onPressed: saving ? null : onValider,
              style: FilledButton.styleFrom(backgroundColor: _teal),
              child: Text(saving ? 'Enregistrement…' : 'Enregistrer', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            ))),
          ],
        )),
      );
}

InputDecoration _deco(String label, {String? hint}) => InputDecoration(
      labelText: label, hintText: hint, isDense: true,
      labelStyle: const TextStyle(fontFamily: 'Galey'),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    );

Widget _champDate(BuildContext context, String label, DateTime? valeur, ValueChanged<DateTime?> onChanged,
    {bool futurAutorise = false, bool effacable = false}) =>
    InkWell(
      onTap: () async {
        final d = await showDatePicker(context: context, initialDate: valeur ?? DateTime.now(), firstDate: DateTime(2000),
            lastDate: futurAutorise ? DateTime.now().add(const Duration(days: 365)) : DateTime.now(), locale: const Locale('fr'));
        if (d != null) onChanged(d);
      },
      child: InputDecorator(
        decoration: _deco(label).copyWith(suffixIcon: effacable && valeur != null
            ? IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => onChanged(null))
            : const Icon(Icons.event, size: 18)),
        child: Text(valeur == null ? '—' : fmtDate(valeur), style: _ts.copyWith(fontSize: 14)),
      ),
    );

class _ObservationSheet extends StatefulWidget {
  final String pid;
  final List<Map<String, dynamic>> chiots;
  final Map<String, dynamic>? initial;
  const _ObservationSheet({required this.pid, required this.chiots, this.initial});
  @override
  State<_ObservationSheet> createState() => _ObservationSheetState();
}

class _ObservationSheetState extends State<_ObservationSheet> {
  late DateTime _date = dateJour(widget.initial?['date']?.toString()) ?? DateTime.now();
  late String _cat = widget.initial?['categorie']?.toString() ?? 'generale';
  late final _comm = TextEditingController(text: widget.initial?['commentaire']?.toString() ?? '');
  late final Set<String> _ids = {...List<String>.from((widget.initial?['animaux_ids'] as List?) ?? const [])};
  late final List<String> _photos = List<String>.from((widget.initial?['photos'] as List?) ?? const []);
  final _fichiers = <File>[];
  bool _saving = false;
  String _erreur = '';

  @override
  void dispose() { _comm.dispose(); super.dispose(); }

  Future<void> _valider() async {
    if (_comm.text.trim().isEmpty) { setState(() => _erreur = 'Le commentaire est obligatoire.'); return; }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    setState(() { _saving = true; _erreur = ''; });
    try {
      final pidFichier = widget.pid.replaceAll(RegExp(r'[^\w-]'), '');
      final nouvelles = <String>[];
      for (var i = 0; i < _fichiers.length; i++) {
        nouvelles.add(await uploadPhoto(_fichiers[i], 'animaux/$uid/portee_${pidFichier}_${DateTime.now().millisecondsSinceEpoch}_$i.jpg'));
      }
      final ligne = {
        'portee_id': widget.pid, 'date': jourIso(_date), 'categorie': _cat, 'commentaire': _comm.text.trim(),
        'animaux_ids': _ids.length == widget.chiots.length ? <String>[] : _ids.toList(),
        'photos': [..._photos, ...nouvelles],
      };
      final t = Supabase.instance.client.from('portee_observations');
      if (widget.initial != null) {
        await t.update(ligne).eq('id', widget.initial!['id']);
      } else {
        final moi = moiIntervenant();
        await t.insert({...ligne, 'auteur_nom': moi.isEmpty ? null : moi});
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _saving = false; _erreur = 'Enregistrement impossible : $e'; });
    }
  }

  @override
  Widget build(BuildContext context) => _Formulaire(
        titre: widget.initial != null ? "Modifier l'observation" : 'Observation de portée',
        icone: Icons.edit_note_outlined, erreur: _erreur, saving: _saving, onValider: _valider,
        champs: [
          Row(children: [
            Expanded(child: _champDate(context, 'Date', _date, (d) => setState(() => _date = d ?? _date))),
            const SizedBox(width: 10),
            Expanded(child: DropdownButtonFormField<String>(
              initialValue: _cat, isExpanded: true, decoration: _deco('Catégorie'),
              items: [for (final (v, l) in categoriesObservation) DropdownMenuItem(value: v, child: Text(l, style: _ts.copyWith(fontSize: 14)))],
              onChanged: (v) => setState(() => _cat = v ?? _cat),
            )),
          ]),
          TextField(controller: _comm, maxLines: 3, style: _ts, decoration: _deco('Commentaire *', hint: "Ex : début d'ouverture des yeux pour deux chiots")),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Chiots concernés', style: _ts.copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in widget.chiots)
                FilterChip(
                  label: Text((c['nom'] ?? 'Sans nom').toString(), style: TextStyle(fontFamily: 'Galey', fontSize: 12.5,
                      color: _ids.contains(c['id'].toString()) ? Colors.white : _dark)),
                  selected: _ids.contains(c['id'].toString()), selectedColor: _teal, showCheckmark: false,
                  onSelected: (s) => setState(() => s ? _ids.add(c['id'].toString()) : _ids.remove(c['id'].toString())),
                ),
            ]),
            Text("Aucun sélectionné : l'observation concerne toute la portée.", style: _ts.copyWith(fontSize: 11.5, color: _gris)),
          ]),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Photos', style: _ts.copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final u in _photos)
                _Vignette(image: CachedNetworkImage(imageUrl: u, fit: BoxFit.cover), onRetirer: () => setState(() => _photos.remove(u))),
              for (final f in _fichiers)
                _Vignette(image: Image.file(f, fit: BoxFit.cover), onRetirer: () => setState(() => _fichiers.remove(f))),
              if (_photos.length + _fichiers.length < 6)
                InkWell(
                  onTap: () async {
                    final l = await ImagePicker().pickMultiImage(maxWidth: 1600, imageQuality: 85);
                    if (l.isNotEmpty) setState(() => _fichiers.addAll(l.map((x) => File(x.path)).take(6 - _photos.length - _fichiers.length)));
                  },
                  child: Container(width: 64, height: 64,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: _bord)),
                      child: const Icon(Icons.add_a_photo_outlined, color: _gris)),
                ),
            ]),
          ]),
        ],
      );
}

class _Vignette extends StatelessWidget {
  final Widget image;
  final VoidCallback onRetirer;
  const _Vignette({required this.image, required this.onRetirer});
  @override
  Widget build(BuildContext context) => SizedBox(width: 64, height: 64, child: Stack(fit: StackFit.expand, children: [
        ClipRRect(borderRadius: BorderRadius.circular(8), child: image),
        Positioned(top: 2, right: 2, child: InkWell(onTap: onRetirer, child: Container(
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(4)),
          child: const Icon(Icons.close, size: 14, color: _gris),
        ))),
      ]));
}

class _AlimentationSheet extends StatefulWidget {
  final String pid;
  final Map<String, dynamic>? actuelle;
  const _AlimentationSheet({required this.pid, this.actuelle});
  @override
  State<_AlimentationSheet> createState() => _AlimentationSheetState();
}

class _AlimentationSheetState extends State<_AlimentationSheet> {
  DateTime _effet = DateTime.now();
  late String _mode = widget.actuelle?['mode']?.toString() ?? 'maternel';
  late DateTime? _sevrage = dateJour(widget.actuelle?['date_debut_sevrage']?.toString());
  late final _aliment = TextEditingController(text: widget.actuelle?['aliment']?.toString() ?? '');
  late final _freq = TextEditingController(text: widget.actuelle?['frequence']?.toString() ?? '');
  late final _qte = TextEditingController(text: widget.actuelle?['quantites']?.toString() ?? '');
  late final _compl = TextEditingController(text: widget.actuelle?['complements']?.toString() ?? '');
  late final _dig = TextEditingController(text: widget.actuelle?['observations_digestives']?.toString() ?? '');
  bool _saving = false;
  String _erreur = '';

  @override
  void dispose() { for (final c in [_aliment, _freq, _qte, _compl, _dig]) { c.dispose(); } super.dispose(); }

  Future<void> _valider() async {
    setState(() { _saving = true; _erreur = ''; });
    String? v(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final moi = moiIntervenant();
    try {
      // Nouvelle ligne à chaque modification : l'historique reste intact.
      await Supabase.instance.client.from('portee_alimentation').insert({
        'portee_id': widget.pid, 'date_effet': jourIso(_effet), 'mode': _mode,
        'date_debut_sevrage': _sevrage == null ? null : jourIso(_sevrage!),
        'aliment': v(_aliment), 'frequence': v(_freq), 'quantites': v(_qte), 'complements': v(_compl),
        'observations_digestives': v(_dig), 'auteur_nom': moi.isEmpty ? null : moi,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _saving = false; _erreur = 'Enregistrement impossible : $e'; });
    }
  }

  @override
  Widget build(BuildContext context) => _Formulaire(
        titre: 'Alimentation et sevrage', icone: Icons.restaurant_outlined, erreur: _erreur, saving: _saving, onValider: _valider,
        champs: [
          Row(children: [
            Expanded(child: _champDate(context, 'En vigueur depuis le', _effet, (d) => setState(() => _effet = d ?? _effet))),
            const SizedBox(width: 10),
            Expanded(child: _champDate(context, 'Début du sevrage', _sevrage, (d) => setState(() => _sevrage = d), futurAutorise: true, effacable: true)),
          ]),
          DropdownButtonFormField<String>(
            initialValue: _mode, isExpanded: true, decoration: _deco("Mode d'alimentation"),
            items: [for (final (v, l) in modesAlimentation) DropdownMenuItem(value: v, child: Text(l, style: _ts.copyWith(fontSize: 14)))],
            onChanged: (v) => setState(() => _mode = v ?? _mode),
          ),
          TextField(controller: _aliment, style: _ts, decoration: _deco('Aliment utilisé', hint: 'Marque, gamme, lait maternisé…')),
          Row(children: [
            Expanded(child: TextField(controller: _freq, style: _ts, decoration: _deco('Fréquence des repas', hint: '4 repas / jour'))),
            const SizedBox(width: 10),
            Expanded(child: TextField(controller: _qte, style: _ts, decoration: _deco('Quantités', hint: '40 g / chiot / repas'))),
          ]),
          TextField(controller: _compl, style: _ts, decoration: _deco('Compléments alimentaires')),
          TextField(controller: _dig, maxLines: 2, style: _ts, decoration: _deco('Observations digestives')),
          Text("L'ancienne alimentation reste consultable dans l'historique.", style: _ts.copyWith(fontSize: 11.5, color: _gris)),
        ],
      );
}

class _ReglagesSheet extends StatefulWidget {
  final String pid;
  final String? photoUrl;
  final ReglagesPortee reglages;
  const _ReglagesSheet({required this.pid, this.photoUrl, required this.reglages});
  @override
  State<_ReglagesSheet> createState() => _ReglagesSheetState();
}

class _ReglagesSheetState extends State<_ReglagesSheet> {
  late final _stag = TextEditingController(text: '${widget.reglages.seuilStagnationPct}'.replaceAll('.0', '').replaceAll('.', ','));
  late final _perte = TextEditingController(text: '${widget.reglages.seuilPertePct}'.replaceAll('.0', '').replaceAll('.', ','));
  late final _delai = TextEditingController(text: '${widget.reglages.delaiPeseeJours}');
  File? _fichier;
  bool _saving = false;
  String _erreur = '';

  @override
  void dispose() { _stag.dispose(); _perte.dispose(); _delai.dispose(); super.dispose(); }

  Future<void> _valider() async {
    final s = double.tryParse(_stag.text.replaceAll(',', '.')), p = double.tryParse(_perte.text.replaceAll(',', '.')), d = int.tryParse(_delai.text);
    if (s == null || s < 0 || p == null || p < 0 || d == null || d < 1) {
      setState(() => _erreur = 'Valeurs invalides : nombres positifs attendus (délai : 1 jour minimum).');
      return;
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    setState(() { _saving = true; _erreur = ''; });
    try {
      final photo = _fichier == null ? widget.photoUrl
          : await uploadPhoto(_fichier!, 'animaux/$uid/portee_${widget.pid.replaceAll(RegExp(r'[^\w-]'), '')}_couverture.jpg');
      await enregistrerReglagesPortee(widget.pid, {'photo_url': photo, 'seuil_stagnation_pct': s, 'seuil_perte_pct': p, 'delai_pesee_jours': d});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _saving = false; _erreur = 'Enregistrement impossible : $e'; });
    }
  }

  @override
  Widget build(BuildContext context) => _Formulaire(
        titre: 'Réglages de la portée', icone: Icons.tune, erreur: _erreur, saving: _saving, onValider: _valider,
        champs: [
          Row(children: [
            ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 80, height: 64,
                child: _fichier != null ? Image.file(_fichier!, fit: BoxFit.cover) : _Photo(url: widget.photoUrl))),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.photo_camera_outlined, size: 18), label: const Text('Choisir une photo'),
              style: OutlinedButton.styleFrom(foregroundColor: _teal),
              onPressed: () async {
                final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
                if (x != null) setState(() => _fichier = File(x.path));
              },
            ),
          ]),
          Text('Seuils de vigilance des pesées', style: _ts.copyWith(fontSize: 14, fontWeight: FontWeight.w800)),
          Text("Ils servent à signaler un chiot à surveiller. Ce n'est pas un diagnostic : en cas de doute, demandez l'avis de votre vétérinaire.",
              style: _ts.copyWith(fontSize: 12, color: _gris)),
          TextField(controller: _stag, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: _ts,
              decoration: _deco('Stagnation sous (% de gain par jour)')),
          TextField(controller: _perte, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: _ts,
              decoration: _deco('Perte signalée au-delà de (%)')),
          TextField(controller: _delai, keyboardType: TextInputType.number, style: _ts,
              decoration: _deco('Pesée manquante après (jours)')),
        ],
      );
}
