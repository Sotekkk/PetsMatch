import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/utils/contexte_pro.dart';
import 'package:PetsMatch/pages/pro/nouveau_patient_clinique_page.dart';
import 'package:PetsMatch/pages/pro/historique_patient_page.dart';
import 'package:PetsMatch/pages/eleveur/animaux/animal_fiche.dart';
import 'package:PetsMatch/pages/pro/compte_rendu_page.dart';
import 'package:PetsMatch/services/chip_scanner_service.dart';
import 'package:PetsMatch/widgets/pro_day_timeline.dart';

class VetPatientsPage extends StatefulWidget {
  const VetPatientsPage({super.key});

  @override
  State<VetPatientsPage> createState() => _VetPatientsPageState();
}

class _VetPatientsPageState extends State<VetPatientsPage>
    with SingleTickerProviderStateMixin {
  static const _teal = Color(0xFF26A69A);
  static const _bg = Color(0xFFF8F8F8);

  late TabController _tabCtrl;

  // Onglet Patients
  bool _loading = true;
  List<Map<String, dynamic>> _patients = [];
  String _search = '';
  String? _filterEspece;
  /// Vétérinaire employé d'une clinique : ses patients (RDV à son nom, comptes
  /// rendus rédigés / validés par lui) ; une recherche porte sur tout le
  /// fichier de la clinique. L'ASV et le titulaire voient tout.
  bool _praticienEmploye = false;
  Set<String> _mesAnimaux = {};
  bool _toutLeFichier = false;

  // Onglet Agenda
  bool _loadingAgenda = false;
  DateTime _agendaDate = DateTime.now();
  List<Map<String, dynamic>> _rdvsJour = []; // rdv + animal info

  static const _especes = ['chien','chat','cheval','lapin','oiseau','nac','ovin','caprin','porcin','ane','autre'];
  static const _especeEmoji = {'chien':'🐕','chat':'🐈','cheval':'🐴','lapin':'🐰',
      'oiseau':'🦜','nac':'🦎','ovin':'🐑','caprin':'🐐','porcin':'🐷','ane':'🐴','autre':'🐾'};

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _tabCtrl.addListener(() {
      // Recharger l'agenda à chaque fois qu'on ouvre l'onglet (pas pendant l'animation)
      if (!_tabCtrl.indexIsChanging && _tabCtrl.index == 1 && !_loadingAgenda) {
        setState(() => _rdvsJour = []);
        _loadAgenda();
      }
    });
    _loadPatients();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPatients() async {
    final vetUid = AgendaContexte.uid;
    if (vetUid == null) { setState(() => _loading = false); return; }
    try {
      // Profil principal actif : AgendaContexte.profileId est vide.
      final pid = AgendaContexte.profileId.isNotEmpty ? AgendaContexte.profileId
          : (User_Info.availableProfiles.firstWhere((p) => p['is_main'] == true, orElse: () => const {})['id']?.toString() ?? '');
      if (pid.isEmpty) { setState(() => _loading = false); return; }
      if (AgendaContexte.pourEmployeur && await AgendaContexte.praticienEmploye()) {
        final moi = await AgendaContexte.monProfil();
        final me = AgendaContexte.moi ?? '';
        final res = await Future.wait<dynamic>([
          Supabase.instance.client.from('rdv').select('animal_id')
              .eq('pro_profile_id', pid).eq('instructeur_profile_id', moi ?? '-'),
          Supabase.instance.client.from('comptes_rendus').select('animal_id')
              .eq('pro_profile_id', pid).or('redige_par_uid.eq.$me,valide_par_uid.eq.$me'),
        ].map((f) => (f as Future).catchError((_) => <dynamic>[])));
        _praticienEmploye = true;
        _mesAnimaux = {
          for (final l in res) for (final r in l as List) if (r['animal_id'] != null) r['animal_id'].toString(),
        };
      }
      await _rattraperAccesRdv(pid);
      final grants = await Supabase.instance.client
          .from('animal_access')
          .select('id, animal_id, granted_at, statut')
          .eq('pro_profile_id', pid)
          .neq('statut', 'revoked')
          .order('granted_at', ascending: false);

      final animalIds = (grants as List)
          .map((g) => g['animal_id']?.toString())
          .whereType<String>()
          .toList();

      if (animalIds.isEmpty) {
        if (mounted) setState(() { _patients = []; _loading = false; });
        return;
      }

      // client_clinique_id n'existe qu'après migration_patients_clinique.sql :
      // sans repli, toute la liste restait vide.
      List animals;
      try {
        animals = await Supabase.instance.client.from('animaux')
            .select('id, nom, espece, race, photo_url, date_naissance, identification, uid_eleveur, uid_proprietaire, client_clinique_id')
            .inFilter('id', animalIds);
      } catch (_) {
        animals = await Supabase.instance.client.from('animaux')
            .select('id, nom, espece, race, photo_url, date_naissance, identification, uid_eleveur, uid_proprietaire')
            .inFilter('id', animalIds);
      }
      // Client de CE pro pour l'animal : fiche rattachée (créée par un autre
      // pro, animaux_clients_pro), sinon client de la fiche qu'il a créée.
      final clientParAnimal = <String, String>{};
      try {
        final liens = await Supabase.instance.client.from('animaux_clients_pro')
            .select('animal_id, client_id').eq('pro_profile_id', pid).inFilter('animal_id', animalIds);
        for (final l in liens as List) {
          if (l['client_id'] != null) clientParAnimal[l['animal_id'].toString()] = l['client_id'].toString();
        }
      } catch (_) {}
      for (final a in animals as List) {
        final id = a['id']?.toString();
        if (id != null && !clientParAnimal.containsKey(id) && a['client_clinique_id'] != null) {
          clientParAnimal[id] = a['client_clinique_id'].toString();
        }
      }
      // Patients créés par un pro : nom du client (propriétaire hors appli).
      final clientIds = clientParAnimal.values.toSet();
      final nomsClients = <String, String>{};
      if (clientIds.isNotEmpty) {
        try {
          final cs = await Supabase.instance.client.from('clients_clinique')
              .select('id, nom, prenom').inFilter('id', clientIds.toList());
          for (final c in cs as List) {
            nomsClients[c['id'].toString()] = '${c['prenom'] ?? ''} ${c['nom'] ?? ''}'.trim();
          }
        } catch (_) {}
      }

      final grantsMap = <String, Map<String, String>>{
        for (final g in (grants as List))
          if (g['animal_id'] != null) g['animal_id'].toString(): {
            'granted_at': (g['granted_at'] ?? '').toString(),
            'status': (g['statut'] ?? 'pending').toString(),
            'grant_id': (g['id'] ?? '').toString(),
          }
      };

      final list = (animals as List).map((a) {
        final m = Map<String, dynamic>.from(a as Map);
        final info = grantsMap[a['id']?.toString()] ?? {};
        m['granted_at'] = info['granted_at'] ?? '';
        m['grant_status'] = info['status'] ?? 'pending';
        m['grant_id'] = info['grant_id'] ?? '';
        final clientId = clientParAnimal[a['id']?.toString()];
        if (clientId != null) {
          m['client_clinique_id'] ??= clientId;
          m['_client_nom'] = nomsClients[clientId] ?? '';
        }
        return m;
      }).toList();

      list.sort((a, b) => (b['granted_at'] as String).compareTo(a['granted_at'] as String));

      if (mounted) setState(() { _patients = list; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Animaux d'un RDV confirmé / terminé sans accès au carnet (RDV pris
  /// avant le partage à la réservation, ou accès automatique raté) : accès
  /// créé comme à la confirmation (A60). Le propriétaire peut le révoquer.
  Future<void> _rattraperAccesRdv(String pid) async {
    try {
      final supa = Supabase.instance.client;
      final rdvs = await supa.from('rdv').select('animal_id, client_profile_id')
          .eq('pro_profile_id', pid).inFilter('statut', ['confirme', 'termine'])
          .not('animal_id', 'is', null).not('client_profile_id', 'is', null);
      final parAnimal = <String, String>{
        for (final r in rdvs as List) r['animal_id'].toString(): r['client_profile_id'].toString(),
      };
      if (parAnimal.isEmpty) return;
      final existants = await supa.from('animal_access').select('animal_id')
          .eq('pro_profile_id', pid).inFilter('animal_id', parAnimal.keys.toList());
      final deja = {for (final e in existants as List) e['animal_id'].toString()};
      for (final e in parAnimal.entries.where((e) => !deja.contains(e.key))) {
        try {
          await supa.from('animal_access').insert({
            'animal_id': e.key, 'pro_profile_id': pid, 'granted_by_profile_id': e.value,
            'permissions': ['read_basic', 'read_health', 'write_health'],
            'statut': 'active', 'granted_at': DateTime.now().toUtc().toIso8601String(),
          });
        } catch (_) {}
      }
    } catch (_) {}
  }

  List<Map<String, dynamic>> get _filtered {
    return _patients.where((p) {
      if (_filterEspece != null && p['espece']?.toString() != _filterEspece) return false;
      if (_search.trim().isEmpty) {
        return !_praticienEmploye || _toutLeFichier || _mesAnimaux.contains(p['id']?.toString());
      }
      final q = _search.toLowerCase();
      return (p['nom'] ?? '').toString().toLowerCase().contains(q)
          || (p['espece'] ?? '').toString().toLowerCase().contains(q)
          || (p['race'] ?? '').toString().toLowerCase().contains(q)
          || (p['identification'] ?? '').toString().toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _revoquerPatient(Map<String, dynamic> patient) async {
    final grantId = patient['grant_id']?.toString() ?? '';
    if (grantId.isEmpty) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Retirer ce patient ?',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
        content: Text('${patient['nom'] ?? 'Cet animal'} sera retiré de votre liste de patients.',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 14, height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey'))),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Colors.redAccent,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Retirer', style: TextStyle(fontFamily: 'Galey')),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    await Supabase.instance.client.from('animal_access')
        .update({'statut': 'revoked', 'revoked_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', grantId);
    _loadPatients();
  }

  Future<void> _loadAgenda() async {
    final vetUid = AgendaContexte.uid;
    if (vetUid == null) return;
    setState(() => _loadingAgenda = true);
    try {
      final dayStart = DateTime(_agendaDate.year, _agendaDate.month, _agendaDate.day).toUtc().toIso8601String();
      final dayEnd   = DateTime(_agendaDate.year, _agendaDate.month, _agendaDate.day, 23, 59, 59).toUtc().toIso8601String();

      final pid = AgendaContexte.profileId;
      var rq = Supabase.instance.client
          .from('rdv')
          .select('id, date_heure, motif, statut, animal_id, client_uid, duree_minutes')
          .eq('pro_uid', vetUid)
          .gte('date_heure', dayStart)
          .lte('date_heure', dayEnd)
          .inFilter('statut', ['confirme', 'demande']);
      rq = rq.eq('pro_profile_id', pid);
      // Vétérinaire employé : ses RDV seulement.
      if (_praticienEmploye) rq = rq.eq('instructeur_profile_id', await AgendaContexte.monProfil() ?? '-');
      final rdvs = await rq.order('date_heure', ascending: true);

      // Charger les infos animaux
      final animalIds = (rdvs as List)
          .map((r) => r['animal_id']?.toString())
          .whereType<String>().toSet().toList();

      Map<String, Map<String, dynamic>> animauxMap = {};
      if (animalIds.isNotEmpty) {
        try {
          final animals = await Supabase.instance.client
              .from('animaux')
              .select('id, nom, espece, race, photo_url, identification, uid_eleveur, uid_proprietaire')
              .inFilter('id', animalIds);
          for (final a in animals as List) {
            animauxMap[a['id']?.toString() ?? ''] = Map<String, dynamic>.from(a as Map);
          }
        } catch (_) {}
      }

      // Charger les infos clients — select(*) évite les erreurs de casse colonnes
      final clientUids = (rdvs as List)
          .map((r) => r['client_uid']?.toString())
          .whereType<String>().toSet().toList();

      Map<String, Map<String, dynamic>> clientsMap = {};
      if (clientUids.isNotEmpty) {
        try {
          final clients = await Supabase.instance.client
              .from('user_profiles_complet')
              .select('uid, firstname, lastname, nom, profile_type')
              .inFilter('uid', clientUids)
              // Profil particulier du client — pas is_main (multi-profil :
              // un client éleveur verrait son nom d'élevage).
              .eq('profile_type', 'particulier');
          for (final c in clients as List) {
            clientsMap[c['uid']?.toString() ?? ''] = Map<String, dynamic>.from(c as Map);
          }
        } catch (_) {} // ne pas faire échouer le chargement des RDV si clients manquent
      }

      final list = (rdvs as List).map((r) {
        final m = Map<String, dynamic>.from(r as Map);
        m['animal'] = animauxMap[r['animal_id']?.toString() ?? ''];
        m['client'] = clientsMap[r['client_uid']?.toString() ?? ''];
        return m;
      }).toList();

      if (mounted) setState(() { _rdvsJour = list; _loadingAgenda = false; });
    } catch (_) {
      if (mounted) setState(() => _loadingAgenda = false);
    }
  }

  void _changeAgendaDay(int delta) {
    setState(() {
      _agendaDate = _agendaDate.add(Duration(days: delta));
      _rdvsJour = [];
    });
    _loadAgenda();
  }

  Future<void> _openPatient(Map<String, dynamic> animal) async {
    // 'identite' : fiche créée par un autre pro (identité + ses propres documents).
    if (!const ['active', 'active_write', 'write_requested', 'identite'].contains(animal['grant_status'])) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Accès en attente d\'approbation par le propriétaire',
            style: TextStyle(fontFamily: 'Galey')),
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => AnimalFichePage(
        animalId: animal['id']?.toString(),
        initialData: animal,
        readOnly: true,
        vetMode: true,
      ),
    ));
  }

  void _showRdvDetail(Map<String, dynamic> rdv) {
    final animal  = rdv['animal'] as Map<String, dynamic>?;
    final client  = rdv['client'] as Map<String, dynamic>?;
    final nom     = animal?['nom']?.toString() ?? 'Animal';
    final espece  = animal?['espece']?.toString() ?? '';
    final race    = animal?['race']?.toString() ?? '';
    final photo   = animal?['photo_url']?.toString() ?? '';
    final motif   = rdv['motif']?.toString() ?? '';
    final statut  = rdv['statut']?.toString() ?? '';
    final duree   = rdv['duree_minutes'];

    final isElevage   = client?['profile_type'] == 'eleveur';
    final nameElevage = client?['nom']?.toString() ?? '';
    final fn = client?['firstname']?.toString() ?? '';
    final ln = client?['lastname']?.toString() ?? '';
    final clientNom = isElevage && nameElevage.isNotEmpty
        ? nameElevage
        : '$fn $ln'.trim().isNotEmpty ? '$fn $ln'.trim() : 'Propriétaire';

    DateTime? dh;
    try { dh = DateTime.parse(rdv['date_heure'].toString()).toLocal(); } catch (_) {}
    final heure = dh != null
        ? '${dh.hour.toString().padLeft(2,'0')}:${dh.minute.toString().padLeft(2,'0')}'
        : '—';
    final isConfirme = statut == 'confirme';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 20, right: 20, top: 8,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 28,
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(child: Container(
              width: 40, height: 4,
              margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2)),
            )),
            // Header animal
            Row(children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: _teal.withValues(alpha: 0.10),
                backgroundImage: photo.isNotEmpty
                    ? CachedNetworkImageProvider(photo) as ImageProvider : null,
                child: photo.isEmpty ? Icon(Icons.pets, color: _teal, size: 26) : null,
              ),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(nom, style: const TextStyle(fontFamily: 'Galey',
                    fontWeight: FontWeight.w800, fontSize: 18, color: Color(0xFF1F2A2E))),
                if (espece.isNotEmpty || race.isNotEmpty)
                  Text([espece, race].where((s) => s.isNotEmpty).join(' · '),
                      style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                          color: _teal, fontWeight: FontWeight.w600)),
              ])),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isConfirme ? Colors.green.shade100 : Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(isConfirme ? 'Confirmé' : 'Demande',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                        fontSize: 11,
                        color: isConfirme ? Colors.green.shade800 : Colors.amber.shade800)),
              ),
            ]),
            const SizedBox(height: 14),
            const Divider(),
            const SizedBox(height: 10),
            // Heure + motif
            Row(children: [
              Icon(Icons.access_time_rounded, size: 16, color: Colors.grey.shade500),
              const SizedBox(width: 8),
              Text(heure, style: const TextStyle(fontFamily: 'Galey',
                  fontWeight: FontWeight.w700, fontSize: 15)),
              if (duree != null) ...[
                const SizedBox(width: 6),
                Text('($duree min)', style: TextStyle(fontFamily: 'Galey',
                    fontSize: 12, color: Colors.grey.shade500)),
              ],
              if (motif.isNotEmpty) ...[
                const SizedBox(width: 10),
                Expanded(child: Text('• $motif',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                        color: Colors.grey.shade600))),
              ],
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Icon(Icons.person_outline_rounded, size: 16, color: Colors.grey.shade500),
              const SizedBox(width: 8),
              Text(clientNom, style: TextStyle(fontFamily: 'Galey',
                  fontSize: 13, color: Colors.grey.shade600)),
            ]),
            const SizedBox(height: 20),
            // Bouton Voir la fiche
            SizedBox(width: double.infinity, child: FilledButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                if (animal != null) _openPatient({...animal, 'grant_status': 'active'});
              },
              icon: const Icon(Icons.pets_outlined),
              label: Text('Voir la fiche de $nom',
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
              style: FilledButton.styleFrom(
                backgroundColor: _teal,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            )),
            const SizedBox(height: 10),
            // Bouton CR & Ordonnances
            SizedBox(width: double.infinity, child: OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(
                  builder: (_) => CompteRenduPage(
                    rdv: rdv,
                    clientName: clientNom,
                    categoryColor: _teal,
                  ),
                ));
              },
              icon: const Icon(Icons.description_outlined),
              label: const Text('CR & Ordonnances',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
              style: OutlinedButton.styleFrom(
                foregroundColor: _teal,
                side: BorderSide(color: _teal),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            )),
            if (isConfirme) ...[
              const SizedBox(height: 10),
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await _terminerRdv(rdv['id']?.toString() ?? '');
                },
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Marquer terminé',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.grey.shade600,
                  side: BorderSide(color: Colors.grey.shade400),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              )),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _terminerRdv(String rdvId) async {
    if (rdvId.isEmpty) return;
    try {
      await Supabase.instance.client
          .from('rdv').update({'statut': 'termine'}).eq('id', rdvId);
      // Mise à jour en place : reste visible grisé sans recharger
      setState(() {
        final idx = _rdvsJour.indexWhere((r) => r['id']?.toString() == rdvId);
        if (idx != -1) {
          _rdvsJour[idx] = {..._rdvsJour[idx], 'statut': 'termine'};
        }
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      // Patient dont le propriétaire n'a pas PetsMatch (fiche de la clinique).
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _teal,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('Nouveau patient', style: TextStyle(fontFamily: 'Galey', color: Colors.white, fontWeight: FontWeight.w700)),
        onPressed: () async {
          final pid = AgendaContexte.profileId.isNotEmpty ? AgendaContexte.profileId
              : (User_Info.availableProfiles.firstWhere((p) => p['is_main'] == true, orElse: () => const {})['id']?.toString() ?? '');
          if (pid.isEmpty) return;
          final cree = await Navigator.push<String?>(context,
              MaterialPageRoute(builder: (_) => NouveauPatientCliniquePage(cliniqueProfileId: pid, titre: 'Nouveau patient')));
          if (cree != null && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text('Patient créé.', style: TextStyle(fontFamily: 'Galey')), behavior: SnackBarBehavior.floating));
            _loadPatients();
          }
        },
      ),
      appBar: AppBar(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text('Mes patients',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        actions: [
          IconButton(
            icon: const Icon(Icons.keyboard_outlined),
            tooltip: 'Saisir une puce manuellement',
            onPressed: () async {
              await ChipScannerService.enterPuceForVet(context);
              _loadPatients();
            },
          ),
          IconButton(
            icon: const Icon(Icons.sensors_rounded),
            tooltip: 'Scanner une puce',
            onPressed: () async {
              await ChipScannerService.scanFromVet(context);
              _loadPatients();
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabCtrl,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          labelStyle: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13),
          tabs: const [Tab(text: 'Patients'), Tab(text: 'Agenda')],
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          _buildPatientsTab(),
          _buildAgendaTab(),
        ],
      ),
    );
  }

  // ── Onglet patients ────────────────────────────────────────────────────────

  Widget _buildPatientsTab() {
    if (_loading) return const Center(child: CircularProgressIndicator(color: _teal));
    return RefreshIndicator(
              onRefresh: _loadPatients,
              color: _teal,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [_buildPatientsBody()],
              ),
            );
  }

  Widget _buildPatientsBody() {
    return SliverMainAxisGroup(slivers: [
      SliverToBoxAdapter(
                    child: Column(children: [
                      if (_praticienEmploye)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                          child: Row(children: [
                            for (final (tout, label) in const [(false, 'Mes patients'), (true, 'Tout le fichier de la clinique')])
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 12.5,
                                      color: _toutLeFichier == tout ? Colors.white : const Color(0xFF1E2025))),
                                  selected: _toutLeFichier == tout, showCheckmark: false,
                                  selectedColor: _teal, onSelected: (_) => setState(() => _toutLeFichier = tout),
                                ),
                              ),
                          ]),
                        ),
                      Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      child: TextField(
                        onChanged: (v) => setState(() => _search = v),
                        style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
                        decoration: InputDecoration(
                          hintText: 'Nom, espèce, race, puce…',
                          hintStyle: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey),
                          prefixIcon: const Icon(Icons.search, size: 20, color: Colors.grey),
                          filled: true,
                          fillColor: Colors.white,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: Color(0xFFE4E7E2))),
                          enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: Color(0xFFE4E7E2))),
                          focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(color: _teal, width: 1.5)),
                        ),
                      ),
                    ),
                    // Filtres espèce
                    SizedBox(
                      height: 40,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        children: [
                          _EspeceChip(label: 'Tous', selected: _filterEspece == null,
                              color: _teal, onTap: () => setState(() => _filterEspece = null)),
                          ..._especes.where((e) => _patients.any((p) => p['espece'] == e)).map((e) =>
                            _EspeceChip(
                              label: '${_especeEmoji[e] ?? ''} ${e[0].toUpperCase()}${e.substring(1)}',
                              selected: _filterEspece == e,
                              color: _teal,
                              onTap: () => setState(() => _filterEspece = e),
                            )),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ])),
      if (_filtered.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.pets_outlined, size: 72, color: Colors.grey.shade200),
                            const SizedBox(height: 16),
                            const Text('Aucun patient',
                                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                                    fontSize: 18, color: Color(0xFF1F2A2E))),
                            const SizedBox(height: 8),
                            Text(
                              'Scannez la puce d\'un animal pour\nl\'ajouter à vos patients.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                                  color: Colors.grey.shade500, height: 1.5)),
                            const SizedBox(height: 24),
                            ElevatedButton.icon(
                              onPressed: () async {
                                await ChipScannerService.scanFromVet(context);
                                _loadPatients();
                              },
                              icon: const Icon(Icons.sensors_rounded),
                              label: const Text('Scanner une puce',
                                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _teal,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                            ),
                          ]),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (_, i) => _PatientCard(
                            animal: _filtered[i],
                            teal: _teal,
                            onTap: () => _openPatient(_filtered[i]),
                            onLongPress: () => _revoquerPatient(_filtered[i]),
                            onHistorique: () => Navigator.push(context, MaterialPageRoute(builder: (_) => HistoriquePatientPage(
                                animalId: _filtered[i]['id'].toString(), animalNom: _filtered[i]['nom']?.toString() ?? 'Patient'))),
                          ),
                          childCount: _filtered.length,
                        ),
                      ),
                    ),
    ]);
  }

  // ── Onglet agenda ──────────────────────────────────────────────────────────

  Widget _buildAgendaTab() {
    return Column(children: [
      // Navigation jour
      Container(
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(children: [
          IconButton(
            icon: const Icon(Icons.chevron_left_rounded),
            onPressed: () => _changeAgendaDay(-1),
          ),
          Expanded(child: GestureDetector(
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _agendaDate,
                firstDate: DateTime.now().subtract(const Duration(days: 365)),
                lastDate: DateTime.now().add(const Duration(days: 365)),
                locale: const Locale('fr'),
              );
              if (picked != null && mounted) {
                setState(() { _agendaDate = picked; _rdvsJour = []; });
                _loadAgenda();
              }
            },
            child: Center(child: Text(
              _fmtAgendaDate(_agendaDate),
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                  fontSize: 16, color: Color(0xFF1F2A2E)),
            )),
          )),
          IconButton(
            icon: const Icon(Icons.chevron_right_rounded),
            onPressed: () => _changeAgendaDay(1),
          ),
          // Retour à aujourd'hui
          if (!_isToday(_agendaDate))
            TextButton(
              onPressed: () {
                setState(() { _agendaDate = DateTime.now(); _rdvsJour = []; });
                _loadAgenda();
              },
              child: const Text("Auj.", style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                  color: _teal, fontWeight: FontWeight.w600)),
            ),
        ]),
      ),
      const Divider(height: 1, color: Color(0xFFF0F0F0)),
      Expanded(
        child: _loadingAgenda
            ? const Center(child: CircularProgressIndicator(color: _teal))
            : RefreshIndicator(
                onRefresh: () async {
                  setState(() => _rdvsJour = []);
                  await _loadAgenda();
                },
                color: _teal,
                child: _rdvsJour.isEmpty
                ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 80),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.event_available_outlined, size: 64, color: Colors.grey.shade200),
                        const SizedBox(height: 12),
                        Text('Aucun RDV ce jour', style: TextStyle(
                            fontFamily: 'Galey', fontSize: 15,
                            color: Colors.grey.shade400, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text('Tirez vers le bas pour actualiser',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                                color: Colors.grey.shade300)),
                      ]),
                    ),
                  ])
                : ProDayTimeline(
                    rdvs: _rdvsJour,
                    date: _agendaDate,
                    onRdvTap: (rdv) => _showRdvDetail(rdv),
                    showCurrentTimeLine: true,
                  ),
              ),
      ),
    ]);
  }

  String _fmtAgendaDate(DateTime d) {
    const jours = ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'];
    const mois = ['janvier','février','mars','avril','mai','juin',
                  'juillet','août','septembre','octobre','novembre','décembre'];
    if (_isToday(d)) return 'Aujourd\'hui ${d.day} ${mois[d.month - 1]}';
    return '${jours[d.weekday - 1]} ${d.day} ${mois[d.month - 1]}';
  }

  bool _isToday(DateTime d) {
    final now = DateTime.now();
    return d.year == now.year && d.month == now.month && d.day == now.day;
  }

}

// ─── Carte patient ────────────────────────────────────────────────────────────

// ─── Chip filtre espèce ───────────────────────────────────────────────────────

class _EspeceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  const _EspeceChip({required this.label, required this.selected,
      required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: selected ? color : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: selected ? color : const Color(0xFFE4E7E2)),
      ),
      child: Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 12,
          fontWeight: FontWeight.w600,
          color: selected ? Colors.white : const Color(0xFF1F2A2E))),
    ),
  );
}

// ─── Carte patient ────────────────────────────────────────────────────────────

class _PatientCard extends StatelessWidget {
  final Map<String, dynamic> animal;
  final Color teal;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// Historique des consultations (vue vétérinaire).
  final VoidCallback? onHistorique;
  const _PatientCard({required this.animal, required this.teal,
      required this.onTap, required this.onLongPress, this.onHistorique});

  @override
  Widget build(BuildContext context) {
    final photo  = animal['photo_url']?.toString() ?? '';
    final nom    = animal['nom']?.toString() ?? 'Animal';
    final espece = animal['espece']?.toString() ?? '';
    final race   = animal['race']?.toString() ?? '';
    final puce   = animal['identification']?.toString() ?? '';
    final dob    = animal['date_naissance']?.toString();

    String age = '';
    if (dob != null) {
      final date = DateTime.tryParse(dob);
      if (date != null) {
        final diff = DateTime.now().difference(date);
        final years = (diff.inDays / 365).floor();
        final months = ((diff.inDays % 365) / 30).floor();
        age = years > 0 ? '$years an${years > 1 ? "s" : ""}' : '$months mois';
      }
    }

    final isPending = animal['grant_status']?.toString() == 'demande';
    final identiteSeule = animal['grant_status']?.toString() == 'identite';

    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 8, offset: const Offset(0, 2))],
        ),
        child: Row(children: [
          Container(
            width: 56, height: 56,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: teal.withValues(alpha: 0.10),
            ),
            child: photo.isNotEmpty
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: CachedNetworkImage(imageUrl: photo, fit: BoxFit.cover,
                        errorWidget: (_, __, ___) =>
                            Icon(Icons.pets, color: teal, size: 28)))
                : Icon(Icons.pets, color: teal, size: 28),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(nom,
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                      fontSize: 15, color: Color(0xFF1F2A2E))),
              if (espece.isNotEmpty || race.isNotEmpty)
                Text([espece, race].where((s) => s.isNotEmpty).join(' · '),
                    style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                        color: teal, fontWeight: FontWeight.w600)),
              if (age.isNotEmpty || puce.isNotEmpty)
                Text(
                  [if (age.isNotEmpty) age, if (puce.isNotEmpty) '🔖 $puce'].join('  '),
                  style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
              if (animal['client_clinique_id'] != null)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text('🏥 Fiche clinique${(animal['_client_nom'] ?? '').toString().isNotEmpty ? ' · ${animal['_client_nom']}' : ''}',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w600, color: teal)),
                ),
              if (identiteSeule)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text('Identité seule · carnet privé tant que le propriétaire ne l’a pas partagé',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade600)),
                ),
              if (isPending)
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade100,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('En attente d\'approbation',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 10,
                        fontWeight: FontWeight.w600, color: Colors.amber.shade800)),
                ),
            ]),
          ),
          if (onHistorique != null && !isPending)
            IconButton(onPressed: onHistorique, tooltip: 'Historique',
                icon: Icon(Icons.history, color: teal)),
          Icon(isPending ? Icons.schedule_rounded : Icons.chevron_right_rounded,
              color: isPending ? Colors.amber.shade400 : Colors.grey),
        ]),
      ),
    );
  }
}

// _RdvJourCard remplacée par ProDayTimeline — conservée temporairement
// ignore: unused_element
class _RdvJourCard extends StatelessWidget {
  final Map<String, dynamic> rdv;
  final Color teal;
  final VoidCallback onTap;

  const _RdvJourCard({required this.rdv, required this.teal, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final animal  = rdv['animal'] as Map<String, dynamic>?;
    final client  = rdv['client'] as Map<String, dynamic>?;
    final nom     = animal?['nom']?.toString() ?? 'Animal';
    final espece  = animal?['espece']?.toString() ?? '';
    final race    = animal?['race']?.toString() ?? '';
    final photo   = animal?['photo_url']?.toString() ?? '';
    final motif   = rdv['motif']?.toString() ?? '';
    final statut  = rdv['statut']?.toString() ?? '';

    // Nom du client (éleveur → nom élevage, particulier → prénom nom)
    final isElevage = client?['profile_type'] == 'eleveur';
    final nameElevage = client?['nom']?.toString() ?? '';
    final fn = client?['firstname']?.toString() ?? '';
    final ln = client?['lastname']?.toString() ?? '';
    final clientNom = isElevage && nameElevage.isNotEmpty
        ? nameElevage
        : '$fn $ln'.trim().isNotEmpty ? '$fn $ln'.trim() : 'Propriétaire';

    DateTime? dh;
    try { dh = DateTime.parse(rdv['date_heure'].toString()).toLocal(); } catch (_) {}
    final heure = dh != null
        ? '${dh.hour.toString().padLeft(2,'0')}:${dh.minute.toString().padLeft(2,'0')}'
        : '—';
    final isConfirme = statut == 'confirme';

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 8, offset: const Offset(0, 2))],
        ),
        child: Row(children: [
          // Heure + statut
          Container(
            width: 56,
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: teal.withValues(alpha: 0.10),
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(14)),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(heure, style: TextStyle(fontFamily: 'Galey',
                  fontWeight: FontWeight.w800, fontSize: 14, color: teal)),
              const SizedBox(height: 3),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                  color: isConfirme ? Colors.green.shade100 : Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(isConfirme ? 'Conf.' : 'Dem.',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 8,
                        fontWeight: FontWeight.w700,
                        color: isConfirme ? Colors.green.shade800 : Colors.amber.shade800)),
              ),
            ]),
          ),
          // Photo animal circulaire
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: CircleAvatar(
              radius: 26,
              backgroundColor: teal.withValues(alpha: 0.10),
              backgroundImage: photo.isNotEmpty
                  ? CachedNetworkImageProvider(photo) as ImageProvider
                  : null,
              child: photo.isEmpty ? Icon(Icons.pets, color: teal, size: 22) : null,
            ),
          ),
          // Infos animal + client
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // Nom animal + espèce/race
                Text(nom, style: const TextStyle(fontFamily: 'Galey',
                    fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF1F2A2E))),
                if (espece.isNotEmpty || race.isNotEmpty)
                  Text([espece, race].where((s) => s.isNotEmpty).join(' · '),
                      style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                          color: teal, fontWeight: FontWeight.w600)),
                // Séparateur
                const SizedBox(height: 4),
                // Client
                Row(children: [
                  Icon(Icons.person_outline_rounded, size: 12, color: Colors.grey.shade400),
                  const SizedBox(width: 4),
                  Text(clientNom, style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                      color: Colors.grey.shade600, fontWeight: FontWeight.w500)),
                ]),
                if (motif.isNotEmpty)
                  Text('Motif : $motif', style: TextStyle(fontFamily: 'Galey',
                      fontSize: 11, color: Colors.grey.shade400),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(right: 12),
            child: Icon(Icons.chevron_right_rounded, color: Colors.grey),
          ),
        ]),
      ),
    );
  }
}
