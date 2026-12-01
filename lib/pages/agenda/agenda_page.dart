import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:PetsMatch/utils/moyens_paiement.dart';
import 'package:PetsMatch/utils/soin_depuis_tache.dart';
import 'package:PetsMatch/utils/protocoles.dart' show animauxPresents;
import 'package:PetsMatch/utils/exercice_tache.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:PetsMatch/main.dart';
import 'package:PetsMatch/widgets/pro_day_timeline.dart';
import 'package:PetsMatch/widgets/week_events_grid.dart';
import 'package:PetsMatch/widgets/animal_picker_sheet.dart';
import 'package:PetsMatch/pages/eleveur/employes/employes_page.dart' show AddEmployeManuelSheet;
import 'package:PetsMatch/pages/eleveur/animaux/animal_fiche.dart' show AnimalFichePage;
import 'package:PetsMatch/widgets/rdv/motif_annulation.dart';
import 'package:PetsMatch/widgets/rattachement_picker.dart';
import 'package:PetsMatch/widgets/agenda/rdv_veto_sheets.dart';
import 'package:PetsMatch/utils/rdv_veto.dart' show animauxPresentsElevage, animauxPourAgenda;
import 'package:PetsMatch/utils/cloisonnement_profils.dart';
import 'package:PetsMatch/pages/pro/visite_rapport_sheet.dart';

const _kTeal = Color(0xFF0C5C6C);

// Types de profil qui ne "possèdent" jamais de taches_elevage/plan_taches
// (concept réservé à éleveur/association/pension) — particulier ET tous les
// profils pro (véto, ostéo/santé, éducateur, pet-sitter/garde, toilettage,
// photographe, maréchal-ferrant, restauration, taxi animalier). Même liste
// que PRO_TYPES côté site (website/src/lib/auth-context.tsx) + particulier.
const _kNonElevageProfileTypes = {
  'particulier', 'veterinaire', 'sante', 'education', 'garde',
  'toilettage', 'photographe', 'marechal_ferrant', 'restauration', 'taxi_animalier',
};

// ── Types (catalogue complet — le sous-ensemble affiché dépend du profil) ─────

const _kTypeLabel = {
  'rdv':               'RDV',
  'mise_bas':          'Mise-bas',
  'medication':        'Médicament',
  'visite':            'Visite',
  'formation':         'Formation',
  'reunion':           'Réunion',
  'absence':           'Absence',
  'promenade':         'Promenade',
  'visite_domicile':   'Visite à domicile',
  'cours_individuel':  'Cours individuel',
  'cours_collectif':   'Cours collectif',
  'autre':             'Autre',
};

const _kTypeIcon = {
  'rdv':               '🐾',
  'mise_bas':          '🐣',
  'medication':        '💊',
  'visite':            '👀',
  'formation':         '📚',
  'reunion':           '🤝',
  'absence':           '🏖️',
  'promenade':         '🚶',
  'visite_domicile':   '🏠',
  'cours_individuel':  '🎓',
  'cours_collectif':   '👥',
  'autre':             '📅',
};

const _kTypeColor = {
  'rdv':               Color(0xFF2196F3),
  'mise_bas':          Color(0xFFE91E63),
  'medication':        Color(0xFFFF9800),
  'visite':            Color(0xFF4CAF50),
  'formation':         Color(0xFF7B1FA2),
  'reunion':           Color(0xFF0288D1),
  'absence':           Color(0xFF78909C),
  'promenade':         Color(0xFF2E7D5E),
  'visite_domicile':   Color(0xFF00ACC1),
  'cours_individuel':  Color(0xFF7B5EA7),
  'cours_collectif':   Color(0xFFAB47BC),
  'autre':             Color(0xFF9E9E9E),
};

// Palette façon Google Agenda — l'utilisateur choisit parmi ces teintes pour
// personnaliser la couleur de chaque type d'événement (voir _pickColorForType).
const _kColorPalette = [
  '#D50000', '#E67C73', '#F4511E', '#F6BF26', '#33B679', '#0B8043',
  '#039BE5', '#3F51B5', '#7986CB', '#8E24AA', '#616161',
];

// Couleurs personnalisées par type, chargées depuis users.agenda_couleurs_types
// (_AgendaPageState._loadColorPrefs). Top-level plutôt que champ d'état pour
// rester lisible par _colorFor et _EventTile (classe séparée) sans plomberie.
Map<String, String> _agendaCustomColors = {};

Color _hexToColor(String hex) {
  try { return Color(int.parse('FF${hex.replaceAll('#', '')}', radix: 16)); } catch (_) { return Colors.grey; }
}

/// Types disponibles selon le profil connecté — pour les profils pro, la
/// liste dépend du métier (catPro) pour proposer des catégories utiles à la
/// création d'un événement manuel (ex. pet sitter : promenade/visite à
/// domicile ; éducateur : cours individuel/collectif).
List<String> _typesForProfile() {
  if (User_Info.isPro) {
    switch (User_Info.catPro) {
      case 'garde':
        return ['rdv', 'promenade', 'visite_domicile', 'absence', 'autre'];
      case 'education':
        return ['rdv', 'cours_individuel', 'cours_collectif', 'formation', 'absence', 'autre'];
      case 'veterinaire':
      case 'sante':
        return ['rdv', 'visite', 'formation', 'absence', 'autre'];
      default:
        return ['rdv', 'formation', 'reunion', 'absence', 'autre'];
    }
  }
  if (User_Info.activeType == 'association') {
    return ['rdv', 'visite', 'reunion', 'formation', 'absence', 'autre'];
  }
  if (User_Info.isElevage) {
    return ['rdv', 'mise_bas', 'medication', 'visite', 'autre'];
  }
  // Particulier : pas de « Mise bas », réservée aux profils élevage/pro/
  // association (idem côté site web, cf. website/src/app/agenda/page.tsx).
  return ['rdv', 'medication', 'visite', 'autre'];
}

String _eventSubtitle(String time, String type, dynamic dureeMinutes) {
  final label = _kTypeLabel[type] ?? type;
  if (dureeMinutes == null) return '$time  ·  $label';
  final d = (dureeMinutes as num).toInt();
  final durLabel = d < 60 ? '$d min' : (d % 60 == 0 ? '${d ~/ 60} h' : '${d ~/ 60} h ${d % 60}');
  return '$time  ·  $durLabel  ·  $label';
}

DateTime _parseDate(String s) {
  try {
    final dt = DateTime.parse(s);
    return dt.isUtc ? dt.toLocal() : DateTime.parse('${s}Z').toLocal();
  } catch (_) {
    return DateTime.now();
  }
}

Color _colorFor(Map<String, dynamic> e) {
  if (e['couleur'] != null) {
    try { return Color(int.parse('FF${(e['couleur'] as String).replaceAll('#', '')}', radix: 16)); } catch (_) {}
  }
  final type = e['type']?.toString();
  final custom = _agendaCustomColors[type];
  if (custom != null) return _hexToColor(custom);
  return _kTypeColor[type] ?? const Color(0xFF9E9E9E);
}

// ── Page ─────────────────────────────────────────────────────────────────────


/// Résumé d'une assignation (plusieurs jours / plusieurs animaux) pour UNE
/// seule notification — sinon un push par jour et par animal.
/// Miroir site : components/agenda/AddTacheModal.tsx (resumeAssignation).
String resumeAssignation({List<Map<String, dynamic>?> animaux = const [], List<DateTime> jours = const []}) {
  final noms = <String>[];
  for (final a in animaux) {
    final n = a?['nom']?.toString();
    if (n != null && n.isNotEmpty && !noms.contains(n)) noms.add(n);
  }
  final parts = <String>[];
  if (noms.length == 1) {
    final a = animaux.firstWhere((x) => x?['nom']?.toString() == noms.first, orElse: () => null);
    final mere = a?['nom_mere']?.toString();
    parts.add(mere != null && mere.isNotEmpty ? '${noms.first} (Portée de $mere)' : noms.first);
  } else if (noms.length > 1) {
    parts.add('${noms.length} animaux (${noms.length > 4 ? '${noms.take(4).join(', ')}…' : noms.join(', ')})');
  }
  final js = {for (final j in jours) DateTime(j.year, j.month, j.day)}.toList()..sort();
  String f(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
  if (js.length > 1) parts.add('du ${f(js.first)} au ${f(js.last)} (${js.length} jours)');
  return parts.isEmpty ? '' : ' — ${parts.join(' · ')}';
}

class AgendaPage extends StatefulWidget {
  final VoidCallback? onBack;
  final bool isAssociation;
  final bool isParticulier;
  final int initialViewMode; // 0 = mois, 1 = jour, 2 = liste
  final bool autoOpenAddTache;
  /// Ouvre directement la fiche de ce RDV (notification : consignes, réveil, prêt…).
  final String? ouvrirRdvId;
  /// Jour ouvert à l'arrivée (lien depuis l'accueil éleveur) ; aujourd'hui sinon.
  final DateTime? jourInitial;
  const AgendaPage({super.key, this.onBack, this.isAssociation = false, this.isParticulier = false, this.initialViewMode = 0, this.autoOpenAddTache = false, this.ouvrirRdvId, this.jourInitial});
  @override
  State<AgendaPage> createState() => _AgendaPageState();
}

class _AgendaPageState extends State<AgendaPage> {
  final _supa = Supabase.instance.client;
  static String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  String? _effectiveUidCache;
  String? _effectiveUidForPid;

  // uid Firebase RÉEL du propriétaire du profil actif — jamais forcément
  // _uid (l'uid de la session connectée). Nécessaire pour les tables
  // legacy (taches_elevage/plan_taches) encore scopées par uid_eleveur pour
  // les lignes sans profile_id : un cogérant (elevage_cogerants) a un uid
  // différent du gérant, mais le profil élevage emprunté (activeProfileId)
  // reste la ligne user_profiles du gérant — sa colonne `uid` est donc
  // toujours la bonne clé à utiliser pour retrouver SES tâches legacy.
  Future<String> _effectiveUid() async {
    final pid = User_Info.activeProfileId;
    if (pid.isEmpty) return _uid;
    if (_effectiveUidCache != null && _effectiveUidForPid == pid) return _effectiveUidCache!;
    try {
      final row = await _supa.from('user_profiles_complet').select('uid').eq('id', pid).maybeSingle();
      final resolved = (row?['uid'] as String?) ?? _uid;
      _effectiveUidCache = resolved;
      _effectiveUidForPid = pid;
      return resolved;
    } catch (_) {
      return _uid;
    }
  }

  List<Map<String, dynamic>> _events   = [];
  List<Map<String, dynamic>> _tasks    = [];
  List<Map<String, dynamic>> _employes = [];
  bool _loading = true;
  // 0 = mois, 1 = jour, 2 = liste
  late int _viewMode = widget.initialViewMode;
  late DateTime _focusedMonth = DateTime((widget.jourInitial ?? DateTime.now()).year, (widget.jourInitial ?? DateTime.now()).month);
  DateTime? _selectedDay;
  // Mode sélection (suppression groupée), lié à un jour (yyyy-MM-dd) : se
  // désactive de lui-même en changeant de jour. Clés 'g:<etape>' / 't:<id>'.
  String? _selectModeDay;
  final Set<String> _selection = {};

  @override
  void initState() {
    super.initState();
    _selectedDay = widget.jourInitial ?? DateTime.now();
    _load();
    _loadTasks();
    _loadColorPrefs();
    _loadEmployes().then((_) {
      if (mounted && widget.autoOpenAddTache) _showAddTacheSheet(DateTime.now());
    });
    if (widget.ouvrirRdvId != null) WidgetsBinding.instance.addPostFrameCallback((_) => _ouvrirRdv(widget.ouvrirRdvId!));
    // Rechargement automatique quand le profil actif change (ex: switcher d'avatar)
    User_Info.profileNotifier.addListener(_onProfileChanged);
  }

  void _onProfileChanged() {
    if (!mounted) return;
    setState(() {}); // rebuild immédiat → _canShowTasks() filtre les tâches visibles
    _load();
    _loadTasks();
    _loadEmployes();
  }

  @override
  void dispose() {
    User_Info.profileNotifier.removeListener(_onProfileChanged);
    super.dispose();
  }

  // ── Couleurs personnalisées par type (façon Google Agenda) ─────────────────

  Future<void> _loadColorPrefs() async {
    try {
      final row = await _supa.from('users_complet').select('agenda_couleurs_types').eq('uid', _uid).maybeSingle();
      final raw = row?['agenda_couleurs_types'];
      if (raw is Map) {
        _agendaCustomColors = raw.map((k, v) => MapEntry(k.toString(), v.toString()));
        if (mounted) setState(() {});
      }
    } catch (_) {}
  }

  Future<void> _pickColorForType(String type) async {
    final current = _agendaCustomColors[type];
    final chosen = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Couleur — ${_kTypeLabel[type] ?? type}',
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
        content: Wrap(spacing: 10, runSpacing: 10, children: [
          for (final hex in _kColorPalette)
            GestureDetector(
              onTap: () => Navigator.pop(ctx, hex),
              child: Container(
                width: 32, height: 32,
                decoration: BoxDecoration(
                  color: _hexToColor(hex),
                  shape: BoxShape.circle,
                  border: current == hex ? Border.all(color: Colors.black87, width: 2.5) : null,
                ),
              ),
            ),
        ]),
        actions: [
          if (current != null)
            TextButton(onPressed: () => Navigator.pop(ctx, ''),
                child: const Text('Réinitialiser', style: TextStyle(color: Colors.grey))),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      if (chosen.isEmpty) { _agendaCustomColors.remove(type); } else { _agendaCustomColors[type] = chosen; }
    });
    try {
      await _supa.from('users').update({'agenda_couleurs_types': _agendaCustomColors}).eq('uid', _uid);
    } catch (_) {}
  }

  /// Particulier : animaux de ce profil (co-propriété comprise).
  Future<List<String>> _mesAnimauxParticulier() async {
    final pid = User_Info.activeProfileId;
    var q = _supa.from('animaux_proprietes').select('animal_id')
        .eq('uid_proprio', _uid).eq('statut', 'actif').isFilter('date_fin', null);
    if (pid.isNotEmpty) q = q.eq('profile_id_proprio', pid);
    final rows = await q;
    return (rows as List).map((r) => r['animal_id'].toString()).where((s) => s.isNotEmpty).toSet().toList();
  }

  /// Co-propriétaires (particuliers) de mes animaux : uid → nom affiché.
  Future<Map<String, String>> _coProprietaires(List<String> animalIds) async {
    if (animalIds.isEmpty) return {};
    final co = await _supa.from('animaux_proprietes').select('uid_proprio, profile_id_proprio')
        .inFilter('animal_id', animalIds).eq('statut', 'actif').isFilter('date_fin', null).neq('uid_proprio', _uid);
    final profils = (co as List).map((r) => r['profile_id_proprio']?.toString()).whereType<String>().toSet().toList();
    if (profils.isEmpty) return {};
    final ups = await _supa.from('user_profiles_complet')
        .select('uid, nom, firstname, lastname').inFilter('id', profils).eq('profile_type', 'particulier');
    final noms = <String, String>{};
    for (final u in ups as List) {
      final nom = '${u['firstname'] ?? ''} ${u['lastname'] ?? ''}'.trim();
      noms[u['uid'].toString()] = nom.isNotEmpty ? nom : (u['nom'] ?? 'Co-propriétaire').toString();
    }
    return noms;
  }

  Future<void> _loadEmployes() async {
    if (widget.isParticulier || User_Info.activeType == 'particulier') {
      // Particulier : pas d'employés — on peut attribuer une tâche à un
      // co-propriétaire de ses animaux (aucun choix s'il n'y en a pas).
      try {
        final co = await _coProprietaires(await _mesAnimauxParticulier());
        if (mounted) {
          setState(() => _employes = co.isEmpty ? [] : [
                {'uid': _uid, 'nom': 'Moi'},
                for (final e in co.entries) {'uid': e.key, 'nom': e.value},
              ]);
        }
      } catch (_) {}
      return;
    }
    try {
      // Profil actif (pid) prioritaire sur "mon profil principal" par uid :
      // pour un cogérant, pid EST déjà le profil élevage emprunté — repasser
      // par _uid le ferait résoudre son propre profil principal (le sien, pas
      // celui de l'élevage), donc aucun employé trouvé.
      final pid = User_Info.activeProfileId;
      String? eleveurProfileId = pid.isNotEmpty ? pid : null;
      Map<String, dynamic>? eleveurProfileData;
      if (eleveurProfileId != null) {
        eleveurProfileData = await _supa.from('user_profiles_complet')
            .select('id,firstname,lastname,nom,profile_type').eq('id', eleveurProfileId).maybeSingle();
      } else {
        eleveurProfileData = await _supa.from('user_profiles_complet')
            .select('id,firstname,lastname,nom,profile_type').eq('uid', _uid).eq('is_main', true).maybeSingle();
        eleveurProfileId = eleveurProfileData?['id'] as String?;
      }
      final nomMoi = eleveurProfileData != null
          ? (eleveurProfileData['profile_type'] == 'eleveur'
              ? (eleveurProfileData['nom'] ?? 'Moi')
              : '${eleveurProfileData['firstname'] ?? ''} ${eleveurProfileData['lastname'] ?? ''}'.trim())
          : 'Moi';
      final moiEntry = {'uid': _uid, 'nom': nomMoi.isEmpty ? 'Moi' : nomMoi};

      List emps;
      if (eleveurProfileId != null) {
        emps = await _supa.from('employes')
            .select('uid_employe, employe_profile_id').eq('eleveur_profile_id', eleveurProfileId).eq('actif', true);
      } else {
        emps = await _supa.from('employes')
            .select('uid_employe, employe_profile_id').eq('uid_eleveur', _uid).eq('actif', true);
      }
      if (emps.isEmpty) {
        if (mounted) setState(() => _employes = [moiEntry]);
        return;
      }

      // Résoudre les UIDs depuis profile_id ou uid_employe
      final uids = <String>[];
      for (final e in emps) {
        final profileId = e['employe_profile_id'] as String?;
        if (profileId != null) {
          final pd = await _supa.from('user_profiles_complet').select('uid').eq('id', profileId).maybeSingle();
          final uid = pd?['uid'] as String?;
          if (uid != null) uids.add(uid);
        } else {
          final uid = e['uid_employe'] as String? ?? '';
          if (uid.isNotEmpty) uids.add(uid);
        }
      }
      if (uids.isEmpty) {
        if (mounted) setState(() => _employes = [moiEntry]);
        return;
      }

      final users = await _supa.from('user_profiles_complet')
          .select('uid,firstname,lastname').inFilter('uid', uids).eq('is_main', true);
      if (mounted) {
        setState(() {
          _employes = [moiEntry, ...(users as List).map((u) => {
            'uid': u['uid'] as String,
            'nom': '${u['firstname'] ?? ''} ${u['lastname'] ?? ''}'.trim(),
          })];
        });
      }
    } catch (_) {}
  }

  Future<void> _load() async {
    if (_events.isEmpty) setState(() => _loading = true);
    final from = DateTime(_focusedMonth.year, _focusedMonth.month - 1, 1).toUtc();
    final to   = DateTime(_focusedMonth.year, _focusedMonth.month + 2, 0, 23, 59, 59).toUtc();

    final pid = User_Info.activeProfileId;
    final principalVide = pid.isNotEmpty ? '' : User_Info.availableProfiles
        .firstWhere((p) => p['is_main'] == true, orElse: () => const {})['id']?.toString() ?? '';
    print('[AGENDA _load] isParticulier=${widget.isParticulier} isAssociation=${widget.isAssociation} activeType=${User_Info.activeType} pid=$pid uid=$_uid');

    try {
      // Profil actif défini (secondaire pro, ou particulier) : filtre strict
      // par profile_id — inclure les events "legacy" sans profile_id
      // ferait fuiter les events créés depuis un AUTRE profil (ex : ceux de
      // l'éleveur, créés avec pro_profile_id vide, visibles depuis pension).
      // Le fallback "legacy sans profile_id" ne s'applique que quand on est
      // sur le profil primaire (pid vide, ex : éleveur lui-même).
      final dynamic data;
      if (pid.isNotEmpty) {
        // Filtre uniquement par profile_id, jamais par uid en plus : un
        // cogérant qui emprunte ce profil (elevage_cogerants) a un uid
        // Firebase différent du gérant, un AND sur 'uid' l'exclurait alors
        // même que le profile_id correspond bien à l'élevage cogéré.
        data = await _supa
            .from('agenda_events')
            .select()
            .eq('pro_profile_id', pid)
            .gte('date_debut', from.toIso8601String())
            .lte('date_debut', to.toIso8601String())
            .order('date_debut');
      } else {
        // Profil actif vide = profil principal : ses événements portent souvent son
        // identifiant (RDV client : pro_profile_id = client_profile_id), à ne pas masquer.
        final principal = principalVide;
        data = await _supa
            .from('agenda_events')
            .select()
            .eq('uid', _uid)
            .or('pro_profile_id.is.null,pro_profile_id.eq.${principal.isNotEmpty ? ',pro_profile_id.eq.$principal' : ''}')
            .gte('date_debut', from.toIso8601String())
            .lte('date_debut', to.toIso8601String())
            .order('date_debut');
      }
      // Filtrage client-side : exclure les événements d'un autre UUID de profil
      final filtered = (data as List).where((e) {
        final epid = (e['pro_profile_id'] as String?) ?? '';
        if (pid.isNotEmpty) return epid == pid;
        return epid.isEmpty || epid == principalVide;
      }).toList();

      // Dé-duplication par RDV : un même rendez-vous peut avoir 2 lignes
      // agenda_events (côté client = `rdv_id` ; côté pro = `couleur:'rdv:<id>'`).
      // Quand le client et le pro sont le MÊME uid (on réserve avec son propre
      // profil pro), les deux peuvent passer le filtre. On garde une seule
      // ligne par RDV : celle du profil actif, sinon la ligne « client »
      // (`rdv_id` renseigné).
      String? rdvKeyOf(Map e) {
        final rid = e['rdv_id']?.toString();
        if (rid != null && rid.isNotEmpty) return rid;
        final c = e['couleur']?.toString() ?? '';
        return c.startsWith('rdv:') ? c.substring(4) : null;
      }
      final byRdvKey = <String, Map<String, dynamic>>{};
      final deduped = <Map<String, dynamic>>[];
      for (final e in filtered.cast<Map<String, dynamic>>()) {
        final k = rdvKeyOf(e);
        if (k == null) { deduped.add(e); continue; }
        final existing = byRdvKey[k];
        if (existing == null) {
          byRdvKey[k] = e;
          deduped.add(e);
        } else {
          final eIsClientSide = (e['rdv_id']?.toString().isNotEmpty ?? false);
          final keepE = pid.isNotEmpty
              ? (e['pro_profile_id'] as String?) == pid
              : eIsClientSide;
          if (keepE) {
            deduped[deduped.indexOf(existing)] = e;
            byRdvKey[k] = e;
          }
        }
      }
      // Cloisonnement : les rappels d'un animal d'un autre profil du compte
      // (ex. vaccins de l'élevage enregistrés sous l'association) restent
      // dans l'agenda de ce profil-là.
      final propres = await sansAnimauxAutresProfils(deduped, pid);
      filtered
        ..clear()
        ..addAll(propres);

      // Co-propriété : les événements liés à un animal dont je suis
      // co-propriétaire actif (RDV véto/comportementaliste/ostéo, rappels
      // vaccins/traitements, mise-bas…) créés par un autre co-propriétaire
      // apparaissent aussi dans mon agenda.
      try {
        // Seulement les animaux du PROFIL ACTIF : sur le profil vétérinaire,
        // les RDV pris chez l'ostéo pour mon propre chien par un
        // co-propriétaire n'ont rien à faire dans l'agenda de la clinique.
        var pidProprio = pid;
        if (pidProprio.isEmpty) {
          pidProprio = User_Info.availableProfiles
              .firstWhere((p) => p['is_main'] == true, orElse: () => const {})['id']?.toString() ?? '';
        }
        var qMine = _supa
            .from('animaux_proprietes')
            .select('animal_id')
            .eq('uid_proprio', _uid)
            .eq('statut', 'actif')
            .isFilter('date_fin', null);
        if (pidProprio.isNotEmpty) qMine = qMine.eq('profile_id_proprio', pidProprio);
        final myAnimals = await qMine;
        final animalIds = (myAnimals as List)
            .map((r) => r['animal_id'].toString())
            .where((s) => s.isNotEmpty)
            .toSet()
            .toList();
        if (animalIds.isNotEmpty) {
          final coOwners = await _supa
              .from('animaux_proprietes')
              .select('uid_proprio')
              .inFilter('animal_id', animalIds)
              .eq('statut', 'actif')
              .isFilter('date_fin', null);
          // Exclut mon propre uid : mes événements sont déjà chargés
          // ci-dessus, correctement filtrés par profil (pro_profile_id).
          // Sans cette exclusion, un compte multi-profils (ex. particulier +
          // éleveur) se voit fuiter TOUS ses propres événements de l'autre
          // profil dès que le même uid possède un animal aussi suivi côté
          // élevage.
          final ownerUids = (coOwners as List)
              .map((r) => r['uid_proprio'] as String)
              .where((u) => u != _uid)
              .toSet()
              .toList();
          if (ownerUids.isNotEmpty) {
            final shared = await _supa
                .from('agenda_events')
                .select()
                .inFilter('animal_id', animalIds)
                .inFilter('uid', ownerUids)
                .gte('date_debut', from.toIso8601String())
                .lte('date_debut', to.toIso8601String());
            Map<String, String> noms = {};
            try { noms = await _coProprietaires(animalIds); } catch (_) {}
            final seen = filtered.map((e) => e['id']).toSet();
            // RDV déjà dans mon agenda (événement client, rdv_id) : pas de doublon.
            final rdvsVus = {for (final e in filtered) if ((e['rdv_id']?.toString() ?? '').isNotEmpty) e['rdv_id'].toString()};
            for (final e in (shared as List)) {
              if (!seen.add(e['id'])) continue;
              // Copie d'un RDV dans l'agenda du PRO (couleur rdv:<id>) d'un
              // co-propriétaire qui est aussi ce pro : ce n'est pas mon RDV
              // de client (double point, ni modification ni annulation).
              if ((e['couleur']?.toString() ?? '').startsWith('rdv:')) continue;
              final rid = e['rdv_id']?.toString() ?? '';
              if (rid.isNotEmpty && !rdvsVus.add(rid)) continue;
              // Qui l'a pris / ajouté : le co-propriétaire le sait d'un coup d'œil.
              final nom = noms[e['uid']?.toString()];
              final m = Map<String, dynamic>.from(e as Map);
              if (nom != null) {
                m['titre'] = '${m['titre'] ?? ''} — ${m['type'] == 'rdv' ? 'pris par' : 'ajouté par'} $nom';
              }
              m['_partage_copro'] = true;
              filtered.add(m);
            }
          }
        }
      } catch (_) {}

      // Limite d'annulation choisie par le pro : annotée sur chaque event RDV
      // (utilisée par _EventTile._canCancelRdv).
      try {
        final rdvIds = filtered
            .where((e) => e['type'] == 'rdv' && (e['rdv_id']?.toString().isNotEmpty ?? false))
            .map((e) => e['rdv_id'].toString()).toSet().toList();
        if (rdvIds.isNotEmpty) {
          final rdvRows = await _supa.from('rdv')
              .select('id, pro_uid, pro_profile_id').inFilter('id', rdvIds);
          final proProfileIds = <String>{};
          final proUids = <String>{};
          final byRdv = <String, Map<String, dynamic>>{};
          for (final r in rdvRows as List) {
            byRdv[r['id'].toString()] = Map<String, dynamic>.from(r);
            final ppid = r['pro_profile_id']?.toString();
            if (ppid != null && ppid.isNotEmpty) proProfileIds.add(ppid);
            else if ((r['pro_uid']?.toString() ?? '').isNotEmpty) proUids.add(r['pro_uid'].toString());
          }
          final limiteByProfileId = <String, int>{};
          final limiteByUid = <String, int>{};
          if (proProfileIds.isNotEmpty) {
            final rows = await _supa.from('user_profiles_complet')
                .select('id, annulation_limite_h').inFilter('id', proProfileIds.toList());
            for (final p in rows as List) {
              limiteByProfileId[p['id'].toString()] = (p['annulation_limite_h'] as num?)?.toInt() ?? 0;
            }
          }
          if (proUids.isNotEmpty) {
            final rows = await _supa.from('user_profiles_complet')
                .select('uid, annulation_limite_h').inFilter('uid', proUids.toList()).eq('is_main', true);
            for (final p in rows as List) {
              limiteByUid[p['uid'].toString()] = (p['annulation_limite_h'] as num?)?.toInt() ?? 0;
            }
          }
          for (final e in filtered) {
            if (e['type'] != 'rdv') continue;
            final r = byRdv[e['rdv_id']?.toString()];
            if (r == null) continue;
            final ppid = r['pro_profile_id']?.toString();
            e['_annulation_limite_h'] = (ppid != null && limiteByProfileId.containsKey(ppid))
                ? limiteByProfileId[ppid]
                : (limiteByUid[r['pro_uid']?.toString()] ?? 0);
          }
        }
      } catch (_) {}

      if (mounted) {
        setState(() {
          _events = List<Map<String, dynamic>>.from(filtered);
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Fiche d'un RDV précis (depuis une notification), même hors du mois affiché.
  Future<void> _ouvrirRdv(String rdvId) async {
    try {
      final r = await _supa.from('rdv').select('date_heure').eq('id', rdvId).maybeSingle();
      if (r == null || !mounted) return;
      await showModalBottomSheet(
        context: context, isScrollControlled: true, useSafeArea: true, backgroundColor: Colors.white,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        builder: (_) => _RdvDetailSheet(event: {'rdv_id': rdvId, 'type': 'rdv', 'date_debut': r['date_heure']}, onRefresh: _load),
      );
    } catch (_) {}
  }

  List<Map<String, dynamic>> _eventsForDay(DateTime day) => _events.where((e) {
    final d = _parseDate(e['date_debut'] as String);
    return d.year == day.year && d.month == day.month && d.day == day.day;
  }).toList();

  List<Map<String, dynamic>> get _upcoming => _events.where((e) {
    return _parseDate(e['date_debut'] as String).isAfter(DateTime.now().subtract(const Duration(days: 1)));
  }).toList();

  Future<void> _loadTasks() async {
    // Un profil particulier ou pro (véto, ostéo, pet-sitter, taxi...) ne
    // possède pas d'élevage donc ne "crée" jamais de tâche (d1 ci-dessous),
    // mais peut très bien être employé et se voir assigner des tâches par
    // son employeur (d2/p2 plus bas) — ne pas confondre les deux : seul d1
    // est une feature éleveur/association/pension.
    final isParticulierView = widget.isParticulier || _kNonElevageProfileTypes.contains(User_Info.activeType);
    final from = '${_focusedMonth.year}-${(_focusedMonth.month - 1).clamp(1, 12).toString().padLeft(2, '0')}-01';
    final toDate = DateTime(_focusedMonth.year, _focusedMonth.month + 2, 0);
    final to   = '${toDate.year}-${toDate.month.toString().padLeft(2, '0')}-${toDate.day.toString().padLeft(2, '0')}';
    try {
      final pid = User_Info.activeProfileId;
      dynamic d1 = <dynamic>[];
      if (isParticulierView) {
        // Particulier : ses tâches de soin (chaque prise d'un traitement, d'un
        // vermifuge sur plusieurs jours), créées par les rappels — à cocher,
        // elles restent affichées tant qu'elles ne sont pas faites.
        if (widget.isParticulier || User_Info.activeType == 'particulier') {
          var q = _supa.from('taches_elevage')
              .select('id,titre,date,statut,assigne_a,uid_eleveur,heure,notes,animal_nom,animal_id,animaux_ids,rdv_veto_cabinet,rdv_veto_motif,eleveur_profile_id')
              .eq('uid_eleveur', _uid).eq('profil_source', 'particulier')
              .gte('date', from).lte('date', to);
          if (pid.isNotEmpty) q = q.or('profile_id.eq.$pid,profile_id.is.null');
          d1 = await q;
          // Co-propriété : les tâches de soin des animaux partagés, créées
          // chez l'autre co-propriétaire (une seule tâche, cochée pour tous).
          try {
            final ids = await _mesAnimauxParticulier();
            if (ids.isNotEmpty) {
              final partagees = await _supa.from('taches_elevage')
                  .select('id,titre,date,statut,assigne_a,uid_eleveur,heure,notes,animal_nom,animal_id,animaux_ids,rdv_veto_cabinet,rdv_veto_motif,eleveur_profile_id')
                  .eq('profil_source', 'particulier').inFilter('animal_id', ids).neq('uid_eleveur', _uid)
                  .gte('date', from).lte('date', to);
              d1 = [...(d1 as List), ...(partagees as List)];
            }
          } catch (_) {}
        } else if (pid.isNotEmpty) {
          // Profil pro : ses tâches, de ce profil uniquement.
          d1 = await _supa.from('taches_elevage').select()
              .eq('profile_id', pid).gte('date', from).lte('date', to);
        }
      } else if (pid.isNotEmpty) {
        // Filtre uniquement par profile_id (jamais uid_eleveur en plus) — un
        // cogérant qui emprunte ce profil (elevage_cogerants) a un uid
        // Firebase différent du gérant, cf. commentaire sur agenda_events.
        d1 = await _supa.from('taches_elevage')
            .select('id,titre,date,statut,assigne_a,uid_eleveur,heure,notes,animal_nom,animal_id,animaux_ids,rdv_veto_cabinet,rdv_veto_motif,eleveur_profile_id')
            .gte('date', from).lte('date', to)
            .eq('profile_id', pid);
        // Cloisonnement : une tâche rattachée à un autre profil du compte
        // (eleveur_profile_id, ou animal de ce profil) n'est pas affichée ici.
        d1 = await sansAnimauxAutresProfils([
          for (final t in d1 as List)
            if ((t['eleveur_profile_id']?.toString() ?? '').isEmpty || t['eleveur_profile_id'].toString() == pid)
              Map<String, dynamic>.from(t)
        ], pid);
        if ((d1 as List).isEmpty) {
          // Repli sur les lignes legacy sans profile_id (avant l'ajout de
          // cette colonne) — scopées par l'uid RÉEL du gérant (pas la
          // session courante), sinon soit invisibles pour le cogérant, soit
          // trop larges (matcheraient les tâches de n'importe quel élevage
          // sans filtre du tout).
          final ownerUid = await _effectiveUid();
          d1 = _taskProfilSource == 'eleveur'
              ? await _supa.from('taches_elevage')
                  .select('id,titre,date,statut,assigne_a,uid_eleveur,heure,notes,animal_nom,animal_id,animaux_ids,rdv_veto_cabinet,rdv_veto_motif')
                  .eq('uid_eleveur', ownerUid).gte('date', from).lte('date', to)
                  .or('profil_source.is.null,profil_source.eq.eleveur')
              : await _supa.from('taches_elevage')
                  .select('id,titre,date,statut,assigne_a,uid_eleveur,heure,notes,animal_nom,animal_id,animaux_ids,rdv_veto_cabinet,rdv_veto_motif')
                  .eq('uid_eleveur', ownerUid).gte('date', from).lte('date', to)
                  .eq('profil_source', _taskProfilSource);
        }
      } else {
        d1 = _taskProfilSource == 'eleveur'
            ? await _supa.from('taches_elevage')
                .select('id,titre,date,statut,assigne_a,uid_eleveur,heure,notes,animal_nom,animal_id,animaux_ids,rdv_veto_cabinet,rdv_veto_motif')
                .eq('uid_eleveur', _uid).gte('date', from).lte('date', to)
                .or('profil_source.is.null,profil_source.eq.eleveur')
            : await _supa.from('taches_elevage')
                .select('id,titre,date,statut,assigne_a,uid_eleveur,heure,notes,animal_nom,animal_id,animaux_ids,rdv_veto_cabinet,rdv_veto_motif')
                .eq('uid_eleveur', _uid).gte('date', from).lte('date', to)
                .eq('profil_source', _taskProfilSource);
      }
      // Tâches assignées à cet utilisateur
      final myProfileId = pid.isNotEmpty ? pid : null;
      final d2 = myProfileId != null
          ? await _supa.from('taches_elevage')
              .select('id,titre,date,statut,assigne_a,uid_eleveur,heure,notes,animal_nom,animal_id,animaux_ids,rdv_veto_cabinet,rdv_veto_motif')
              .eq('assigne_profile_id', myProfileId).gte('date', from).lte('date', to)
          : await _supa.from('taches_elevage')
              .select('id,titre,date,statut,assigne_a,uid_eleveur,heure,notes,animal_nom,animal_id,animaux_ids,rdv_veto_cabinet,rdv_veto_motif')
              .eq('assigne_a', _uid).gte('date', from).lte('date', to);
      final seen = <dynamic>{};
      final all  = <Map<String, dynamic>>[];
      for (final t in [...(d1 as List), ...(d2 as List)]) {
        final m = Map<String, dynamic>.from(t);
        if (seen.add(m['id'])) all.add({...m, '_source': 'manuel'});
      }

      // ── Tâches protocole (plan_taches) ───────────────────────────────────
      try {
        dynamic p1 = <dynamic>[];
        if (isParticulierView) {
          // pas de tâches "possédées" pour un particulier/profil pro — p1 reste vide.
        } else if (pid.isNotEmpty) {
          // Filtre uniquement par profile_id (jamais uid_eleveur en plus) —
          // même raison que pour taches_elevage/agenda_events ci-dessus.
          p1 = await _supa.from('plan_taches')
              .select('id,label,date_prevue,statut,assigned_to,uid_eleveur,type_acte,animal_nom,animal_id,etape_id')
              .gte('date_prevue', from).lte('date_prevue', to)
              .eq('profile_id', pid);
          if ((p1 as List).isEmpty) {
            // Repli legacy — même raison que pour taches_elevage ci-dessus.
            final ownerUid = await _effectiveUid();
            p1 = _taskProfilSource == 'eleveur'
                ? await _supa.from('plan_taches')
                    .select('id,label,date_prevue,statut,assigned_to,uid_eleveur,type_acte,animal_nom,animal_id,etape_id')
                    .eq('uid_eleveur', ownerUid)
                    .gte('date_prevue', from).lte('date_prevue', to)
                    .or('profil_source.is.null,profil_source.eq.eleveur')
                : await _supa.from('plan_taches')
                    .select('id,label,date_prevue,statut,assigned_to,uid_eleveur,type_acte,animal_nom,animal_id,etape_id')
                    .eq('uid_eleveur', ownerUid)
                    .gte('date_prevue', from).lte('date_prevue', to)
                    .eq('profil_source', _taskProfilSource);
          }
        } else {
          p1 = _taskProfilSource == 'eleveur'
              ? await _supa.from('plan_taches')
                  .select('id,label,date_prevue,statut,assigned_to,uid_eleveur,type_acte,animal_nom,animal_id,etape_id')
                  .eq('uid_eleveur', _uid)
                  .gte('date_prevue', from).lte('date_prevue', to)
                  .or('profil_source.is.null,profil_source.eq.eleveur')
              : await _supa.from('plan_taches')
                  .select('id,label,date_prevue,statut,assigned_to,uid_eleveur,type_acte,animal_nom,animal_id,etape_id')
                  .eq('uid_eleveur', _uid)
                  .gte('date_prevue', from).lte('date_prevue', to)
                  .eq('profil_source', _taskProfilSource);
        }
        // plan_taches assignées à cet utilisateur — activeProfileId = UUID du profil actif
        dynamic p2;
        if (myProfileId != null) {
          p2 = await _supa.from('plan_taches')
              .select('id,label,date_prevue,statut,assigned_to,uid_eleveur,type_acte,animal_nom,animal_id,etape_id')
              .eq('assigned_profile_id', myProfileId)
              .gte('date_prevue', from).lte('date_prevue', to);
        } else {
          // mode particulier ou profil sans UUID : filtre par uid Firebase
          p2 = await _supa.from('plan_taches')
              .select('id,label,date_prevue,statut,assigned_to,uid_eleveur,type_acte,animal_nom,animal_id,etape_id')
              .eq('assigned_to', _uid)
              .gte('date_prevue', from).lte('date_prevue', to);
        }
        final seenPlan = <dynamic>{};
        for (final t in [...(p1 as List), ...(p2 as List)]) {
          final m = Map<String, dynamic>.from(t);
          if (seenPlan.add(m['id'])) {
            all.add({
              ...m,
              '_source': 'protocole',
              // Normalise les champs pour la vue agenda
              'titre': m['label'],
              'date': (m['date_prevue'] as String? ?? '').split('T').first,
            });
          }
        }
        // Portée de chaque petit : un groupe par portée dans l'agenda.
        final idsAnimaux = {for (final t in all) if (t['_source'] == 'protocole' && t['animal_id'] != null) t['animal_id'].toString()};
        if (idsAnimaux.isNotEmpty) {
          final anims = await _supa.from('animaux').select('id, portee_id, nom_mere').inFilter('id', idsAnimaux.toList());
          final parId = {for (final a in anims) a['id'].toString(): a};
          // Animal cédé, adopté, sorti : ses tâches de protocole ne s'affichent plus.
          final presents = await animauxPresents(idsAnimaux.toList(), await _effectiveUid());
          all.removeWhere((t) => t['_source'] == 'protocole' && t['animal_id'] != null
              && !presents.contains(t['animal_id'].toString()) && t['statut'] != 'fait');
          for (final t in all) {
            if (t['_source'] != 'protocole') continue;
            final a = parId[t['animal_id']?.toString()];
            if (a == null || (a['portee_id']?.toString() ?? '').isEmpty) continue;
            t['_portee_id'] = a['portee_id'].toString();
            final mere = a['nom_mere']?.toString() ?? '';
            t['_portee_label'] = mere.isNotEmpty ? 'Portée de $mere' : 'Portée';
          }
        }
      } catch (_) {}

      // ── Résoudre les noms ─────────────────────────────────────────────────
      final uids = <String>{};
      for (final t in all) {
        final assignee = (t['assigne_a'] ?? t['assigned_to']) as String?;
        if (assignee != null) uids.add(assignee);
        if (t['uid_eleveur'] != null) uids.add(t['uid_eleveur'] as String);
      }
      if (uids.isNotEmpty) {
        try {
          final users = await _supa.from('user_profiles_complet')
              .select('uid,firstname,lastname,nom,profile_type,is_main')
              .inFilter('uid', uids.toList());
          // Un compte peut avoir plusieurs profils pour le même uid (ex: éleveur
          // + particulier). On préfère toujours le profil particulier (identité
          // personnelle) pour l'affichage — sinon l'assigné d'une tâche se
          // retrouvait affiché avec la raison sociale de son propre élevage au
          // lieu de son nom, dès que le compte en avait un.
          final byUid = <String, List<Map<String, dynamic>>>{};
          for (final u in (users as List)) {
            byUid.putIfAbsent(u['uid'] as String, () => []).add(Map<String, dynamic>.from(u));
          }
          final nomMap = <String, String>{};
          byUid.forEach((uid, profiles) {
            Map<String, dynamic>? chosen;
            for (final p in profiles) { if (p['profile_type'] == 'particulier') { chosen = p; break; } }
            chosen ??= profiles.firstWhere((p) => p['is_main'] == true, orElse: () => profiles.first);
            final nom = (chosen['profile_type'] == 'eleveur' && chosen['nom'] != null)
                ? chosen['nom'] as String
                : '${chosen['firstname'] ?? ''} ${chosen['lastname'] ?? ''}'.trim();
            if (nom.isNotEmpty) nomMap[uid] = nom;
          });
          for (final t in all) {
            final assignee = (t['assigne_a'] ?? t['assigned_to']) as String?;
            final resp = assignee ?? (t['uid_eleveur'] as String?);
            t['responsable_nom'] = resp != null ? nomMap[resp] : null;
          }
        } catch (_) {}
      }

      // ── Résoudre "attribué par" pour les tâches reçues d'un employeur ──────
      // (assignées par quelqu'un d'autre que soi-même, ex. le bénévolat
      // associatif) : préfère le nom du profil précis (ex. "Refuge des
      // Hirondelles") à celui de la personne, plus utile quand l'employeur a
      // plusieurs profils (éleveur/association/pension...).
      final assignedByOthers = all.where((t) => (t['uid_eleveur'] as String?) != null && t['uid_eleveur'] != _uid).toList();
      if (assignedByOthers.isNotEmpty) {
        try {
          final profileIds = assignedByOthers.map((t) => t['eleveur_profile_id'] as String?).whereType<String>().toSet();
          final profileNomMap = <String, String>{};
          if (profileIds.isNotEmpty) {
            final profs = await _supa.from('user_profiles_complet').select('id,nom').inFilter('id', profileIds.toList());
            for (final p in (profs as List)) {
              final nom = p['nom'] as String?;
              if (nom != null && nom.isNotEmpty) profileNomMap[p['id'] as String] = nom;
            }
          }
          final uidNomMap = <String, String>{};
          final ownerUids = assignedByOthers.map((t) => t['uid_eleveur'] as String).toSet();
          if (ownerUids.isNotEmpty) {
            final users = await _supa.from('user_profiles_complet')
                .select('uid,firstname,lastname,nom,profile_type,is_main')
                .inFilter('uid', ownerUids.toList());
            final byUid = <String, List<Map<String, dynamic>>>{};
            for (final u in (users as List)) {
              byUid.putIfAbsent(u['uid'] as String, () => []).add(Map<String, dynamic>.from(u));
            }
            byUid.forEach((uid, profiles) {
              Map<String, dynamic>? chosen;
              for (final p in profiles) { if (p['profile_type'] == 'particulier') { chosen = p; break; } }
              chosen ??= profiles.firstWhere((p) => p['is_main'] == true, orElse: () => profiles.first);
              final nom = (chosen['profile_type'] == 'eleveur' && chosen['nom'] != null)
                  ? chosen['nom'] as String
                  : '${chosen['firstname'] ?? ''} ${chosen['lastname'] ?? ''}'.trim();
              if (nom.isNotEmpty) uidNomMap[uid] = nom;
            });
          }
          for (final t in assignedByOthers) {
            final epid = t['eleveur_profile_id'] as String?;
            t['employeur_nom'] = (epid != null ? profileNomMap[epid] : null) ?? uidNomMap[t['uid_eleveur']];
          }
        } catch (_) {}
      }
      print('[AGENDA _loadTasks] RESULT: ${all.length} tâches. Titres: ${all.map((t) => t['titre'] ?? t['label']).toList()}');
      if (mounted) setState(() => _tasks = all);
    } catch (e) {
      print('[AGENDA _loadTasks] ERREUR: $e');
    }
  }

  // Retourne true si le profil actif est un profil éleveur ou association qui peut voir les tâches.
  // Évite de dépendre de User_Info.activeType (peut être incorrect si profile_type est null en BDD).
  // Tous les profils ont leurs tâches : éleveur, association, pension, particulier, pros.
  bool _canShowTasks() => true;

  // Détermine le profil source pour les tâches/protocoles créés depuis l'agenda.
  String get _taskProfilSource {
    if (widget.isParticulier || User_Info.activeType == 'particulier') return 'particulier';
    if (User_Info.activeType == 'association') return 'association';
    if (User_Info.activeType == 'pension') return 'pension';
    // Profil pro : son métier (veterinaire, garde…).
    if (_kNonElevageProfileTypes.contains(User_Info.activeType)) return User_Info.activeType;
    return 'eleveur';
  }

  List<Map<String, dynamic>> _tasksForDay(DateTime day) {
    // _canShowTasks() ne gate que la capacité à GÉRER des tâches (éleveur/
    // association/pension) — un particulier employé n'en crée pas mais doit
    // quand même voir celles qui lui sont assignées (déjà scopées côté
    // _loadTasks, _tasks reste vide pour lui sinon).
    if (!_canShowTasks() && !widget.isParticulier && User_Info.activeType != 'particulier') return [];
    final key = '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
    final onDay = _tasks.where((t) => (t['date'] ?? '').toString().startsWith(key)).toList();
    final today = DateTime.now();
    final isToday = day.year == today.year && day.month == today.month && day.day == today.day;
    if (!isToday) return onDay;
    // Reporte sur "aujourd'hui" les tâches en retard non validées, pour ne
    // pas les perdre de vue tant qu'elles ne sont pas faites ou supprimées
    // (ex : "Commander Purina" créée le 5 août reste visible le 14 août).
    final overdue = _tasks.where((t) {
      final d = (t['date'] ?? '').toString();
      if (d.isEmpty || d.startsWith(key)) return false;
      if ((t['statut'] ?? '') == 'fait') return false;
      return d.compareTo(key) < 0;
    });
    return [...onDay, ...overdue];
  }

  // ── Section tâches du jour (agenda) — groupée par etape_id ─────────────────

  static String _protoEmoji(String? typeActe) => switch (typeActe ?? '') {
    'vermifuge'       => '💊',
    'vaccination'     => '💉',
    'antiparasitaire' => '🛡️',
    'traitement'      => '🩺',
    'visite'          => '🏥',
    'alimentaire'     => '🍽️',
    'toilettage'      => '✂️',
    'peignage'        => '🪮',
    'nettoyage'       => '🧴',
    'promenade'       => '🦮',
    'socialisation'   => '🦮',
    _                 => '📋',
  };

  /// Tâche liée à un animal (ex. rappel « Chaleurs probables ») : ouvre sa
  /// fiche, sur l'onglet Repro pour les chaleurs. Les anciens rappels n'ont
  /// que animal_nom → repli sur le nom parmi les animaux de l'éleveur.
  Future<void> _ouvrirAnimalDeTache(Map<String, dynamic> t) async {
    var animalId = t['animal_id']?.toString() ?? '';
    final nom = (t['animal_nom'] ?? '').toString();
    if (animalId.isEmpty && nom.isNotEmpty) {
      try {
        final uidEleveur = (t['uid_eleveur'] ?? FirebaseAuth.instance.currentUser?.uid ?? '').toString();
        final row = await _supa.from('animaux').select('id')
            .eq('nom', nom).eq('uid_eleveur', uidEleveur).limit(1).maybeSingle();
        animalId = row?['id']?.toString() ?? '';
      } catch (_) {}
    }
    if (animalId.isEmpty || !mounted) return;
    final chaleurs = RegExp('chaleur', caseSensitive: false).hasMatch((t['titre'] ?? '').toString());
    Navigator.push(context, MaterialPageRoute(builder: (_) => AnimalFichePage(
      animalId: animalId,
      // Onglet Repro (3e onglet de la fiche éleveur) → sous-onglet Chaleurs
      initialTabIndex: chaleurs ? 2 : null,
    )));
  }

  /// Clé de regroupement d'une tâche de protocole : étape + portée du petit.
  String _cleGroupe(Map<String, dynamic> t) {
    final e = t['etape_id'] as String?;
    return e == null ? 'solo_${t['id']}' : '$e|${t['_portee_id'] ?? ''}';
  }

  Widget _buildDayTasksSection(List<Map<String, dynamic>> tasks, {DateTime? day}) {
    final manuel = tasks.where((t) => t['_source'] != 'protocole').toList();
    final jourCle = DateFormat('yyyy-MM-dd').format(day ?? _selectedDay ?? DateTime.now());
    final selectMode = _selectModeDay == jourCle;
    void basculer(String k) => setState(() => _selection.contains(k) ? _selection.remove(k) : _selection.add(k));

    final protoMap = <String, List<Map<String, dynamic>>>{};
    for (final t in tasks.where((t) => t['_source'] == 'protocole')) {
      // Un groupe par portée (« Visite vétérinaire — Portée de Luna »).
      final key = _cleGroupe(t);
      protoMap.putIfAbsent(key, () => []).add(t);
    }
    final protoGroups = protoMap.values.toList();

    final protoEnCours    = protoGroups.where((g) => !g.every((t) => t['statut'] == 'fait')).toList();
    final protoEffectuees = protoGroups.where((g) =>  g.every((t) => t['statut'] == 'fait')).toList();
    final manuelEnCours    = manuel.where((t) => t['statut'] != 'fait').toList();
    final manuelEffectuees = manuel.where((t) => t['statut'] == 'fait').toList();

    final totalItems = manuel.length + protoGroups.length;
    final doneItems  = manuelEffectuees.length + protoEffectuees.length;

    // ── Carte d'un groupe protocole ─────────────────────────────────────────
    Widget protoCard(List<Map<String, dynamic>> groupe, {bool effectuee = false}) {
      final total   = groupe.length;
      final done    = groupe.where((t) => t['statut'] == 'fait').length;
      final pct     = total > 0 ? done / total : 0.0;
      final first   = groupe.first;
      final brut    = (first['titre'] ?? first['label'] ?? '') as String;
      final base    = groupe.length > 1 ? brut.split(' — ').first : brut;
      final portee  = first['_portee_label']?.toString();
      final label   = portee != null && groupe.length > 1 ? '$base — $portee' : base;
      final emoji   = _protoEmoji(first['type_acte']?.toString());
      final allDone = done == total;
      final selKey  = 'g:${_cleGroupe(first)}';

      return GestureDetector(
        key: ValueKey('proto_${_cleGroupe(first)}'),
        onTap: selectMode
            ? () => basculer(selKey)
            : effectuee
            ? null
            : () async {
                await showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => _AgendaProtoSheet(
                    groupe: groupe, label: label, emoji: emoji,
                    onDone: _loadTasks,
                    onDelete: (ids) async {
                      // Par id uniquement : le groupe contient aussi les
                      // tâches en retard reportées sur le jour (filtrer sur
                      // une date les laissait, le groupe ne disparaissait pas).
                      await _supa.from('plan_taches').delete().inFilter('id', ids);
                      _loadTasks();
                    },
                  ),
                );
              },
        onLongPress: selectMode ? null : () => _deleteProtoGroup(groupe),
        child: Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: allDone ? Colors.grey.shade50 : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _kTeal.withValues(alpha: allDone ? 0.1 : 0.25)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (selectMode) ...[
                SizedBox(width: 22, height: 22, child: Checkbox(
                  value: _selection.contains(selKey),
                  onChanged: (_) => basculer(selKey),
                  activeColor: _kTeal,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                )),
                const SizedBox(width: 6),
              ],
              Text(emoji, style: const TextStyle(fontSize: 14)),
              const SizedBox(width: 8),
              Expanded(child: Text(label,
                style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600,
                    color: allDone ? Colors.grey.shade400 : const Color(0xFF1E2025),
                    decoration: allDone ? TextDecoration.lineThrough : null),
                maxLines: 1, overflow: TextOverflow.ellipsis)),
              if (effectuee)
                GestureDetector(
                  onTap: () => _deleteProtoGroup(groupe),
                  child: Icon(Icons.delete_outline, size: 16, color: Colors.grey.shade400),
                )
              else ...[
                Text('$done/$total',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                      color: allDone ? Colors.grey : _kTeal, fontWeight: FontWeight.w700)),
                const SizedBox(width: 2),
                GestureDetector(
                  onTap: () => _showReporterDialog(groupe.first, isProtocole: true),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    child: Icon(Icons.schedule_outlined, size: 15, color: Colors.grey.shade400),
                  ),
                ),
                GestureDetector(
                  onTap: () => _showEditProtocoleSheet(groupe),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                    child: Icon(Icons.edit_outlined, size: 15, color: Colors.grey.shade400),
                  ),
                ),
                Icon(Icons.chevron_right, size: 16,
                    color: allDone ? Colors.grey.shade300 : Colors.grey.shade400),
              ],
            ]),
            if (total > 1 && !effectuee) ...[
              const SizedBox(height: 5),
              LinearProgressIndicator(
                value: pct,
                backgroundColor: _kTeal.withValues(alpha: 0.12),
                valueColor: AlwaysStoppedAnimation(allDone ? Colors.grey.shade300 : _kTeal),
                minHeight: 3,
              ),
            ],
          ]),
        ),
      );
    }

    // ── Ligne d'une tâche manuelle ──────────────────────────────────────────
    Widget manuelRow(Map<String, dynamic> t) {
      final isDone = t['statut'] == 'fait';
      const kGreen = Color(0xFF6E9E57);
      final borderColor = isDone ? kGreen : _kTeal;

      return Container(
        key: ValueKey('manuel_${t['id']}'),
        margin: const EdgeInsets.only(bottom: 5),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: isDone ? const Color(0xFFF4FAF1) : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: IntrinsicHeight(child: Row(children: [
          Container(width: 3, color: borderColor),
          Expanded(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(children: [
          if (selectMode)
            SizedBox(width: 22, height: 22, child: Checkbox(
              value: _selection.contains('t:${t['id']}'),
              onChanged: (_) => basculer('t:${t['id']}'),
              activeColor: _kTeal,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ))
          else
          GestureDetector(
            onTap: () async {
              // RDV vétérinaire : récapitulatif (date réelle, animaux vus) avant carnet et registre.
              if (t['rdv_veto_cabinet'] != null && !isDone) {
                if (await showValiderRdvVeto(context, t)) _loadTasks();
                return;
              }
              // Rappel du carnet (Antiparasitaire — 5 animaux…) : carnet vérifié,
              // puis formulaire de soin pour les animaux restants ou simple coche.
              if (!isDone && t['rdv_veto_cabinet'] == null &&
                  await traiterTacheSoin(context, t, apres: () { if (mounted) _loadTasks(); })) {
                return;
              }
              if (t['rdv_veto_cabinet'] != null) {
                final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
                  title: const Text('Annuler la validation ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                  content: const Text('Les visites ajoutées au carnet et au registre pour ce RDV seront retirées.', style: TextStyle(fontFamily: 'Galey')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Non')),
                    TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Oui, annuler')),
                  ],
                ));
                if (ok != true) return;
              }
              final newStatut = isDone ? 'a_faire' : 'fait';
              // Mise à jour optimiste immédiate
              setState(() => t['statut'] = newStatut);
              await _supa.from('taches_elevage').update({'statut': newStatut}).eq('id', t['id']);
              // Exercice d'éducation : la tâche du jour valide (ou annule) la réussite.
              final err = await validerExerciceDepuisTache(t['notes']?.toString(), newStatut == 'fait');
              if (err != null && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err, style: const TextStyle(fontFamily: 'Galey'))));
              }
              _loadTasks();
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut,
              width: 22, height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: borderColor, width: 2),
                color: isDone ? kGreen : Colors.transparent,
                boxShadow: isDone ? [BoxShadow(color: kGreen.withValues(alpha: 0.35), blurRadius: 6, spreadRadius: 1)] : [],
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: isDone
                    ? const Icon(Icons.check_rounded, size: 13, color: Colors.white, key: ValueKey('check'))
                    : const SizedBox.shrink(key: ValueKey('empty')),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => selectMode ? basculer('t:${t['id']}') : _ouvrirAnimalDeTache(t),
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(t['titre'] ?? '',
                style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFF1E2025)),
                maxLines: 1, overflow: TextOverflow.ellipsis),
              if ((t['animal_nom'] as String?)?.isNotEmpty == true)
                Text('🐾 ${t['animal_nom']}',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 10.5, color: Colors.grey.shade500),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
              if (isDone)
                Container(
                  margin: const EdgeInsets.only(top: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: kGreen.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    t['responsable_nom'] != null
                        ? '✓ Effectué par ${t['responsable_nom']}'
                        : '✓ Effectué',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 10,
                        fontWeight: FontWeight.w600, color: kGreen),
                  ),
                )
              else ...[
                if (t['employeur_nom'] != null) ...[
                  Text('🏢 Attribué par ${t['employeur_nom']}',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 10.5, color: Colors.grey.shade500)),
                  if ((t['date'] as String?)?.isNotEmpty == true)
                    Text('📅 Le ${DateFormat('d MMM yyyy', 'fr').format(DateTime.parse(t['date'] as String))}${t['heure'] != null ? ' à ${(t['heure'] as String).substring(0, 5)}' : ''}',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 10.5, color: Colors.grey.shade500)),
                ] else if (t['heure'] != null)
                  Text('🕐 ${(t['heure'] as String).substring(0, 5)}',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 10.5, color: Colors.grey.shade500)),
                if (t['responsable_nom'] != null && t['employeur_nom'] == null)
                  Text('👤 ${t['responsable_nom']}',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 10.5, color: Colors.grey.shade500)),
              ],
            ],
          ))),
          if (!isDone) ...[
            GestureDetector(
              onTap: () => _showReporterDialog(t, isProtocole: false),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.schedule_outlined, size: 16, color: Colors.grey.shade400),
              ),
            ),
          ],
          GestureDetector(
            onTap: () => _showEditTacheSheet(t),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Icon(Icons.edit_outlined, size: 16, color: Colors.grey.shade400),
            ),
          ),
          GestureDetector(
            onTap: () => _deleteManualTask(t),
            child: Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(Icons.delete_outline, size: 16, color: Colors.grey.shade400),
            ),
          ),
        ]),    // inner Row
          )), // Padding + Expanded
        ])),  // outer Row + IntrinsicHeight
      );
    }

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFEDF6F7),
        border: Border(bottom: BorderSide(color: Color(0xFFD0E8EB))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // ── En-tête ────────────────────────────────────────────────────
          Row(children: [
            const Text('✅', style: TextStyle(fontSize: 12)),
            const SizedBox(width: 6),
            const Text('Tâches du jour',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 12, color: _kTeal)),
            const Spacer(),
            Text('$doneItems/$totalItems',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey)),
            const SizedBox(width: 8),
            if (totalItems > 0 && !selectMode) ...[
              GestureDetector(
                onTap: () => setState(() { _selectModeDay = jourCle; _selection.clear(); }),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.checklist_rounded, size: 12, color: Colors.grey.shade700),
                    const SizedBox(width: 3),
                    Text('Sélectionner', style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                        fontWeight: FontWeight.w600, color: Colors.grey.shade700)),
                  ]),
                ),
              ),
              const SizedBox(width: 6),
            ],
            if (User_Info.activeType == 'eleveur' || User_Info.activeType == 'association') _boutonRdvVeto(day ?? _selectedDay ?? DateTime.now()),
            GestureDetector(
              onTap: () => _showAddTacheSheet(day ?? _selectedDay ?? DateTime.now()),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _kTeal.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _kTeal.withValues(alpha: 0.3)),
                ),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.add, size: 12, color: _kTeal),
                  SizedBox(width: 2),
                  Text('Tâche', style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                      fontWeight: FontWeight.w600, color: _kTeal)),
                ]),
              ),
            ),
          ]),
          if (selectMode) Builder(builder: (_) {
            final toutes = [
              ...protoGroups.map((g) => 'g:${_cleGroupe(g.first)}'),
              ...manuel.map((t) => 't:${t['id']}'),
            ];
            final toutCoche = toutes.isNotEmpty && toutes.every(_selection.contains);
            return Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: [
                TextButton(
                  onPressed: () => setState(() { toutCoche ? _selection.clear() : _selection.addAll(toutes); }),
                  style: TextButton.styleFrom(foregroundColor: _kTeal, padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  child: Text(toutCoche ? 'Tout désélectionner' : 'Tout sélectionner',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700)),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() { _selectModeDay = null; _selection.clear(); }),
                  style: TextButton.styleFrom(foregroundColor: Colors.grey.shade600, padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
                ),
                const SizedBox(width: 4),
                ElevatedButton.icon(
                  onPressed: _selection.isEmpty ? null : () => _supprimerSelection(protoGroups),
                  icon: const Icon(Icons.delete_outline, size: 15),
                  label: Text('Supprimer (${_selection.length})',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade500, foregroundColor: Colors.white, elevation: 0,
                    minimumSize: const Size(0, 30), padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ]),
            );
          }),
          const SizedBox(height: 8),

          // ── À faire : protocoles ──────────────────────────────────────
          ...protoEnCours.map((g) => protoCard(g)),

          // ── À faire : manuelles ──────────────────────────────────────
          ...manuelEnCours.map((t) => manuelRow(t)),

          // ── Effectuées ────────────────────────────────────────────────
          if (doneItems > 0) ...[
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Divider(color: Colors.grey.shade300, height: 1)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text('Effectuées ($doneItems)',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 10, color: Colors.grey.shade500)),
              ),
              Expanded(child: Divider(color: Colors.grey.shade300, height: 1)),
            ]),
            const SizedBox(height: 6),
            ...protoEffectuees.map((g) => protoCard(g, effectuee: true)),
            ...manuelEffectuees.map((t) => manuelRow(t)),
          ],
        ],
      ),
    );
  }

  /// Suppression groupée des éléments cochés (protocoles entiers + tâches).
  Future<void> _supprimerSelection(List<List<Map<String, dynamic>>> protoGroups) async {
    final n = _selection.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Supprimer $n élément${n > 1 ? 's' : ''} ?',
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        content: const Text('Les tâches sélectionnées seront définitivement supprimées.',
            style: TextStyle(fontFamily: 'Galey')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Supprimer', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    final routineIds = [
      for (final g in protoGroups)
        if (_selection.contains('g:${_cleGroupe(g.first)}'))
          ...g.map((t) => t['id']),
    ];
    final tacheIds = _selection.where((k) => k.startsWith('t:')).map((k) => k.substring(2)).toList();
    try {
      if (routineIds.isNotEmpty) await _supa.from('plan_taches').delete().inFilter('id', routineIds);
      if (tacheIds.isNotEmpty) await _supa.from('taches_elevage').delete().inFilter('id', tacheIds);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Suppression incomplète : $e'), backgroundColor: Colors.red));
      }
    }
    if (!mounted) return;
    setState(() { _selectModeDay = null; _selection.clear(); });
    _loadTasks();
  }

  Future<void> _deleteManualTask(Map<String, dynamic> t) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Supprimer la tâche ?',
          style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        content: Text(t['titre'] ?? '', style: const TextStyle(fontFamily: 'Galey')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(context, true),
            child: const Text('Supprimer', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (confirmed == true) {
      await _supa.from('taches_elevage').delete().eq('id', t['id']);
      _loadTasks();
    }
  }

  Future<void> _deleteProtoGroup(List<Map<String, dynamic>> groupe) async {
    final label = (groupe.first['titre'] ?? groupe.first['label'] ?? '') as String;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Supprimer le protocole du jour ?',
          style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        content: Text(label, style: const TextStyle(fontFamily: 'Galey')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(context, true),
            child: const Text('Supprimer', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (confirmed == true) {
      // Par id uniquement (ce sont les lignes affichées, les récurrences
      // futures sont d'autres lignes) : le groupe contient aussi les tâches en
      // retard reportées sur le jour, qu'un filtre sur la date laissait.
      final ids = groupe.map((t) => t['id']).toList();
      await _supa.from('plan_taches').delete().inFilter('id', ids);
      _loadTasks();
    }
  }

  Future<void> _showReporterDialog(Map<String, dynamic> t, {required bool isProtocole}) async {
    final currentDateStr = isProtocole
        ? (t['date_prevue'] as String? ?? t['date'] as String? ?? '')
        : (t['date'] as String? ?? '');
    final currentDate = DateTime.tryParse(currentDateStr) ?? DateTime.now();
    final minDate = DateTime.now();

    final picked = await showDatePicker(
      context: context,
      initialDate: currentDate.isAfter(minDate) ? currentDate : minDate.add(const Duration(days: 1)),
      firstDate: minDate,
      lastDate: DateTime(2030),
      locale: const Locale('fr'),
    );
    if (picked == null || !mounted) return;
    final dateStr = '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';

    if (isProtocole) {
      await _supa.from('plan_taches').update({'date_prevue': '${dateStr}T00:00:00'}).eq('id', t['id']);
    } else {
      await _supa.from('taches_elevage').update({'date': dateStr}).eq('id', t['id']);
    }
    _loadTasks();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Tâche reportée au ${DateFormat('d MMMM yyyy', 'fr').format(picked)}',
            style: const TextStyle(fontFamily: 'Galey')),
        backgroundColor: _kTeal,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  void _prevMonth() { _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month - 1); _load(); _loadTasks(); }
  void _nextMonth() { _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month + 1); _load(); _loadTasks(); }

  // ── Vue semaine ──────────────────────────────────────────────────────────────

  DateTime _mondayOf(DateTime d) => d.subtract(Duration(days: d.weekday - 1));

  void _shiftWeek(int deltaDays) {
    final newDay = (_selectedDay ?? DateTime.now()).add(Duration(days: deltaDays));
    final monthChanged = newDay.month != _focusedMonth.month || newDay.year != _focusedMonth.year;
    setState(() {
      _selectedDay = newDay;
      if (monthChanged) _focusedMonth = DateTime(newDay.year, newDay.month);
    });
    if (monthChanged) { _load(); _loadTasks(); }
  }

  // ── Add tâche manuelle ─────────────────────────────────────────────────────

  /// Élevage : RDV vétérinaire à venir (carnet et registre remplis à la validation).
  Widget _boutonRdvVeto(DateTime day) => Padding(
        padding: const EdgeInsets.only(right: 6),
        child: GestureDetector(
          onTap: () async {
            final ownerUid = await _effectiveUid();
            if (!mounted) return;
            final ok = await showNouveauRdvVeto(context, uid: ownerUid,
                profileId: User_Info.activeProfileId.isNotEmpty ? User_Info.activeProfileId : null, jour: day,
                profilSource: User_Info.activeType == 'association' ? 'association' : 'eleveur');
            if (ok && mounted) _loadTasks();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: _kTeal.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _kTeal.withValues(alpha: 0.3)),
            ),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.add, size: 12, color: _kTeal),
              SizedBox(width: 3),
              Text('RDV véto / ostéo', style: TextStyle(fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w600, color: _kTeal)),
            ]),
          ),
        ),
      );

  Future<void> _showAddTacheSheet(DateTime day) async {
    final ownerUid = await _effectiveUid();
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: true,
      enableDrag: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => AddTacheSheet(
        day: day,
        uid: ownerUid,
        myUid: _uid,
        profilSource: _taskProfilSource,
        employes: _employes,
        onSaved: _loadTasks,
      ),
    );
  }

  // ── Édition tâche manuelle ─────────────────────────────────────────────────

  Future<void> _showEditTacheSheet(Map<String, dynamic> tache) async {
    final ownerUid = await _effectiveUid();
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: true,
      enableDrag: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _EditTacheSheet(
        tache: tache,
        uid: ownerUid,
        employes: _employes,
        onSaved: _loadTasks,
      ),
    );
  }

  // ── Édition protocole ──────────────────────────────────────────────────────

  Future<void> _showEditProtocoleSheet(List<Map<String, dynamic>> groupe) async {
    final ownerUid = await _effectiveUid();
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: true,
      enableDrag: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _EditProtocoleSheet(
        groupe: groupe,
        uid: ownerUid,
        employes: _employes,
        onSaved: _loadTasks,
      ),
    );
  }

  // ── Add event ──────────────────────────────────────────────────────────────

  void _showAddSheet({DateTime? initialDate}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: true,
      enableDrag: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _AddEventSheet(
        initialDate: initialDate ?? _selectedDay ?? DateTime.now(),
        uid: _uid,
        source: _taskProfilSource,
        onSaved: _load,
      ),
    );
  }

  void _showDaySheet(DateTime day) {
    final evts = _eventsForDay(day);
    if (evts.isEmpty) { _showAddSheet(initialDate: day); return; }
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isDismissible: true,
      enableDrag: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _DaySheet(day: day, events: evts, onAdd: () { Navigator.pop(context); _showAddSheet(initialDate: day); }, onRefresh: _load),
    );
  }

  // ── Toggle vue Mois / Semaine / Jour ─────────────────────────────────────────

  PreferredSizeWidget _viewModeToggleBar() {
    Widget seg(String label, int value) {
      final selected = _viewMode == value;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _viewMode = value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            alignment: Alignment.center,
            height: 30,
            decoration: BoxDecoration(
              color: selected ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                fontWeight: FontWeight.w700, color: selected ? _kTeal : Colors.white)),
          ),
        ),
      );
    }
    return PreferredSize(
      preferredSize: const Size.fromHeight(50),
      child: Container(
        color: _kTeal,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
          child: Row(children: [seg('Mois', 0), seg('Semaine', 3), seg('Jour', 1)]),
        ),
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8F8F8),
      appBar: AppBar(
        backgroundColor: _kTeal,
        foregroundColor: Colors.white,
        automaticallyImplyLeading: false,
        leading: widget.onBack != null
            ? IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded),
                tooltip: 'Retour',
                // Depuis une vue Jour/Liste, revenir d'abord à la vue Mois
                // plutôt que de quitter directement l'agenda.
                onPressed: _viewMode != 0
                    ? () => setState(() => _viewMode = 0)
                    : widget.onBack,
              )
            : null,
        title: const Text('Mon Agenda',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        actions: [
          // Bouton toujours visible (même pour un particulier) — jusqu'ici le
          // seul moyen d'ajouter un événement était le lien qui n'apparaît
          // que quand la vue Liste est totalement vide. Même fonction que
          // le bouton « + Ajouter » de l'agenda web (website/src/app/agenda/page.tsx).
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'Ajouter un événement',
            onPressed: () => _showAddSheet(),
          ),
        ],
        bottom: _viewModeToggleBar(),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _kTeal))
          : _viewMode == 0 ? _calendarView()
          : _viewMode == 1 ? _dayView()
          : _viewMode == 3 ? _weekView()
          : _listView(),
    );
  }

  // ── Calendar view ──────────────────────────────────────────────────────────

  Widget _calendarView() {
    return Column(children: [
      _monthHeader(),
      _weekdayRow(),
      Expanded(child: _calendarGrid()),
      _legend(showTasksEntry: _canShowTasks()),
    ]);
  }

  Widget _monthHeader() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(children: [
        IconButton(icon: const Icon(Icons.chevron_left, color: _kTeal), onPressed: _prevMonth),
        Expanded(
          child: Text(
            DateFormat('MMMM yyyy', 'fr').format(_focusedMonth),
            textAlign: TextAlign.center,
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                fontSize: 16, color: Color(0xFF1E2025)),
          ),
        ),
        IconButton(icon: const Icon(Icons.chevron_right, color: _kTeal), onPressed: _nextMonth),
      ]),
    );
  }

  Widget _weekdayRow() {
    const days = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: days.map((d) => Expanded(
          child: Text(d, textAlign: TextAlign.center,
              style: const TextStyle(fontFamily: 'Galey', fontSize: 12,
                  fontWeight: FontWeight.w600, color: Colors.grey)),
        )).toList(),
      ),
    );
  }

  Widget _calendarGrid() {
    final first = DateTime(_focusedMonth.year, _focusedMonth.month, 1);
    final last  = DateTime(_focusedMonth.year, _focusedMonth.month + 1, 0);
    // Monday = 1, so offset = weekday - 1
    final startOffset = (first.weekday - 1) % 7;
    final totalCells  = startOffset + last.day;
    final rows        = (totalCells / 7).ceil();
    final today       = DateTime.now();

    return RefreshIndicator(
      onRefresh: _load,
      color: _kTeal,
      child: GridView.builder(
        padding: const EdgeInsets.all(8),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7, childAspectRatio: 0.85, mainAxisSpacing: 4, crossAxisSpacing: 4),
        itemCount: rows * 7,
        itemBuilder: (_, index) {
          final dayNum = index - startOffset + 1;
          if (dayNum < 1 || dayNum > last.day) return const SizedBox();
          final day = DateTime(_focusedMonth.year, _focusedMonth.month, dayNum);
          final evts = _eventsForDay(day);
          final tasks = _tasksForDay(day);
          final isToday = day.year == today.year && day.month == today.month && day.day == today.day;
          final isSelected = _selectedDay != null &&
              day.year == _selectedDay!.year && day.month == _selectedDay!.month && day.day == _selectedDay!.day;

          return GestureDetector(
            onTap: () { setState(() { _selectedDay = day; _viewMode = 1; }); },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              decoration: BoxDecoration(
                color: isSelected ? _kTeal : isToday ? _kTeal.withValues(alpha: 0.1) : Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: isToday && !isSelected ? Border.all(color: _kTeal, width: 1.5) : null,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('$dayNum',
                    style: TextStyle(
                      fontFamily: 'Galey',
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: isSelected ? Colors.white : const Color(0xFF1E2025),
                    )),
                  if (evts.isNotEmpty || tasks.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 2,
                      children: [
                        ...evts.take(2).map((e) => Container(
                          width: 6, height: 6,
                          decoration: BoxDecoration(
                            color: _colorFor(e),
                            shape: BoxShape.circle,
                            border: isSelected ? Border.all(color: Colors.white, width: 0.75) : null,
                          ),
                        )),
                        if (tasks.isNotEmpty) Container(
                          width: 6, height: 6,
                          decoration: BoxDecoration(
                            color: const Color(0xFF6E9E57),
                            shape: BoxShape.circle,
                            border: isSelected ? Border.all(color: Colors.white, width: 0.75) : null,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ── Légende ───────────────────────────────────────────────────────────────

  Widget _legend({required bool showTasksEntry}) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
      child: Wrap(spacing: 12, runSpacing: 6, children: [
        ..._typesForProfile().map((t) => _legendDot(_colorFor({'type': t}), _kTypeLabel[t] ?? t,
            onTap: () => _pickColorForType(t))),
        if (showTasksEntry) _legendDot(const Color(0xFF6E9E57), 'Tâches'),
      ]),
    );
  }

  Widget _legendDot(Color color, String label, {VoidCallback? onTap}) => GestureDetector(
    onTap: onTap,
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 5),
      Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600)),
      if (onTap != null) ...[
        const SizedBox(width: 2),
        Icon(Icons.edit, size: 10, color: Colors.grey.shade400),
      ],
    ]),
  );

  // ── Day view ───────────────────────────────────────────────────────────────

  Widget _dayView() {
    final day = _selectedDay ?? DateTime.now();
    return Column(children: [
      // Navigation jour
      Container(
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(children: [
          IconButton(
            icon: const Icon(Icons.chevron_left, color: _kTeal),
            onPressed: () => setState(() => _selectedDay = day.subtract(const Duration(days: 1))),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: day,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2030),
                  locale: const Locale('fr'),
                );
                if (picked != null && mounted) setState(() => _selectedDay = picked);
              },
              child: Text(
                DateFormat('EEEE d MMMM', 'fr').format(day),
                textAlign: TextAlign.center,
                style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                    fontSize: 15, color: Color(0xFF1E2025)),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right, color: _kTeal),
            onPressed: () => setState(() => _selectedDay = day.add(const Duration(days: 1))),
          ),
        ]),
      ),
      _dayBody(day),
    ]);
  }

  Widget _dayBody(DateTime day) {
    final evts = _eventsForDay(day);
    final dayTasks = _tasksForDay(day);
    final hasTasks = dayTasks.isNotEmpty;
    final hasEvents = evts.isNotEmpty;

    // Pas d'événement mais des tâches : la section tâches occupe tout l'écran,
    // pas besoin d'afficher le placeholder "Aucun événement ce jour".
    if (hasTasks && !hasEvents) {
      return Expanded(
        child: Column(children: [
          const Divider(height: 1),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async { await _load(); await _loadTasks(); },
              color: _kTeal,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: _buildDayTasksSection(dayTasks, day: day),
              ),
            ),
          ),
        ]),
      );
    }

    return Expanded(
      child: Column(children: [
        const Divider(height: 1),
        if (dayTasks.isNotEmpty)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.4),
            child: SingleChildScrollView(child: _buildDayTasksSection(dayTasks, day: day)),
          )
        else if (_canShowTasks())
          Container(
            color: const Color(0xFFEDF6F7),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(children: [
              const Text('✅', style: TextStyle(fontSize: 12)),
              const SizedBox(width: 6),
              const Text('Tâches du jour',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 12, color: _kTeal)),
              const Spacer(),
              if (User_Info.activeType == 'eleveur' || User_Info.activeType == 'association') _boutonRdvVeto(day),
              GestureDetector(
                onTap: () => _showAddTacheSheet(day),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _kTeal.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _kTeal.withValues(alpha: 0.3)),
                  ),
                  child: const Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.add, size: 12, color: _kTeal),
                    SizedBox(width: 2),
                    Text('Tâche', style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                        fontWeight: FontWeight.w600, color: _kTeal)),
                  ]),
                ),
              ),
            ]),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async { await _load(); await _loadTasks(); },
            color: _kTeal,
            child: evts.isEmpty
                ? ListView(physics: const AlwaysScrollableScrollPhysics(), children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 80, left: 32, right: 32),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.event_available_outlined, size: 64, color: Colors.grey.shade200),
                        const SizedBox(height: 12),
                        Text('Aucun événement ce jour',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 15,
                                color: Colors.grey.shade400, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 8),
                        Text('Appuyez sur + pour en ajouter un',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                                color: Colors.grey.shade300)),
                      ]),
                    ),
                  ])
                : ProDayTimeline(
                    rdvs: evts,
                    date: day,
                    heureDebut: 7,
                    heureFin: 22,
                    onRdvTap: (e) {
                      final hasLink = (e['rdv_id']?.toString().isNotEmpty ?? false)
                          || (e['couleur']?.toString() ?? '').startsWith('rdv:')
                          || (e['couleur']?.toString() ?? '').startsWith('recup:');
                      if (e['type'] == 'rdv' && hasLink) {
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          useSafeArea: true,
                          backgroundColor: Colors.white,
                          shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
                          builder: (_) => _RdvDetailSheet(event: e, onRefresh: _load),
                        );
                      } else {
                        showModalBottomSheet(
                          context: context,
                          useSafeArea: true,
                          backgroundColor: Colors.white,
                          shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
                          builder: (_) => _DaySheet(
                            day: day,
                            events: [e],
                            onAdd: () { Navigator.pop(context); _showAddSheet(initialDate: day); },
                            onRefresh: _load,
                          ),
                        );
                      }
                    },
                    showCurrentTimeLine: true,
                  ),
          ),
        ),
      ]),
    );
  }

  // ── Week view ──────────────────────────────────────────────────────────────

  Widget _weekView() {
    final day = _selectedDay ?? DateTime.now();
    final monday = _mondayOf(day);
    final days = List.generate(7, (i) => monday.add(Duration(days: i)));
    final sunday = days.last;
    final sameMonth = monday.month == sunday.month;
    final label = sameMonth
        ? 'Semaine du ${monday.day} au ${sunday.day} ${DateFormat('MMMM', 'fr').format(sunday)}'
        : 'Semaine du ${DateFormat('d MMM', 'fr').format(monday)} au ${DateFormat('d MMM', 'fr').format(sunday)}';

    return Column(children: [
        // Navigation semaine
        Container(
          color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(children: [
            IconButton(icon: const Icon(Icons.chevron_left, color: _kTeal), onPressed: () => _shiftWeek(-7)),
            Expanded(
              child: Text(label, textAlign: TextAlign.center,
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                      fontSize: 14, color: Color(0xFF1E2025))),
            ),
            IconButton(icon: const Icon(Icons.chevron_right, color: _kTeal), onPressed: () => _shiftWeek(7)),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async { await _load(); await _loadTasks(); },
            color: _kTeal,
            child: WeekEventsGrid(
              days: days,
              selectedDay: day,
              eventsForDay: _eventsForDay,
              colorFor: _colorFor,
              onDayHeaderTap: (d) => setState(() { _selectedDay = d; _viewMode = 1; }),
              onEventTap: (e) {
                final hasLink = (e['rdv_id']?.toString().isNotEmpty ?? false)
                    || (e['couleur']?.toString() ?? '').startsWith('rdv:')
                          || (e['couleur']?.toString() ?? '').startsWith('recup:');
                if (e['type'] == 'rdv' && hasLink) {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    backgroundColor: Colors.white,
                    shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
                    builder: (_) => _RdvDetailSheet(event: e, onRefresh: _load),
                  );
                } else {
                  final d = _parseDate(e['date_debut'] as String);
                  showModalBottomSheet(
                    context: context,
                    useSafeArea: true,
                    backgroundColor: Colors.white,
                    shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
                    builder: (_) => _DaySheet(
                      day: d,
                      events: [e],
                      onAdd: () { Navigator.pop(context); _showAddSheet(initialDate: d); },
                      onRefresh: _load,
                    ),
                  );
                }
              },
            ),
          ),
        ),
      ]);
  }

  // ── List view ──────────────────────────────────────────────────────────────

  Widget _listView() {
    if (_upcoming.isEmpty) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('📅', style: TextStyle(fontSize: 48)),
          const SizedBox(height: 12),
          const Text('Aucun événement à venir',
              style: TextStyle(fontFamily: 'Galey', fontSize: 15, color: Colors.grey)),
          const SizedBox(height: 16),
          TextButton(onPressed: () => _showAddSheet(),
              child: const Text('Ajouter un événement',
                  style: TextStyle(fontFamily: 'Galey', color: _kTeal))),
        ]),
      );
    }

    // Group by date
    final Map<String, List<Map<String, dynamic>>> grouped = {};
    for (final e in _upcoming) {
      final key = DateFormat('yyyy-MM-dd').format(_parseDate(e['date_debut'] as String));
      grouped.putIfAbsent(key, () => []).add(e);
    }
    final keys = grouped.keys.toList()..sort();

    return RefreshIndicator(
      onRefresh: _load,
      color: _kTeal,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: keys.length,
        itemBuilder: (_, i) {
          final key  = keys[i];
          final day  = DateTime.parse(key);
          final evts = grouped[key]!;
          final today = DateTime.now();
          final isToday = day.year == today.year && day.month == today.month && day.day == today.day;

          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 6, top: 12),
              child: Row(children: [
                Text(
                  isToday ? "Aujourd'hui" : DateFormat('EEEE d MMMM', 'fr').format(day),
                  style: TextStyle(
                    fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13,
                    color: isToday ? _kTeal : const Color(0xFF555555),
                  ),
                ),
                if (isToday) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: _kTeal, borderRadius: BorderRadius.circular(10)),
                    child: const Text('Aujourd\'hui',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 10,
                          fontWeight: FontWeight.w700, color: Colors.white)),
                  ),
                ]
              ]),
            ),
            ...evts.map((e) => _EventTile(event: e, onRefresh: _load)),
          ]);
        },
      ),
    );
  }
}

// ── EventTile ─────────────────────────────────────────────────────────────────

class _EventTile extends StatelessWidget {
  final Map<String, dynamic> event;
  final VoidCallback onRefresh;
  const _EventTile({required this.event, required this.onRefresh});

  bool get _isRdv => event['type'] == 'rdv';
  String? get _rdvId => event['rdv_id']?.toString().let((v) => v.isNotEmpty ? v : null);
  /// RDV ouvrable : événement côté client (rdv_id) OU côté pro (couleur `rdv:id`).
  bool get _hasRdvLink {
    if (_rdvId != null) return true;
    final c = event['couleur']?.toString() ?? '';
    return c.startsWith('rdv:');
  }
  // Limite d'annulation choisie par le pro (0 = toujours possible).
  int get _annulationLimiteH => (event['_annulation_limite_h'] as num?)?.toInt() ?? 0;
  bool get _canCancelRdv {
    if (_rdvId == null) return false;
    if (_annulationLimiteH <= 0) return true;
    final d = _parseDate(event['date_debut'] as String);
    return d.isAfter(DateTime.now().add(Duration(hours: _annulationLimiteH)));
  }

  Future<void> _showCancelOrModify(BuildContext context) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 36, height: 4, margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
          const Text('Que souhaitez-vous faire ?',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 16),
          ListTile(
            leading: const Icon(Icons.edit_calendar_outlined, color: _kTeal),
            title: const Text('Modifier le rendez-vous',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
            subtitle: const Text('Choisir un autre créneau disponible',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: Colors.grey.shade200)),
            onTap: () => Navigator.pop(ctx, 'modifier'),
          ),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.cancel_outlined, color: Colors.red),
            title: const Text('Annuler définitivement',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, color: Colors.red)),
            subtitle: const Text('Le professionnel sera notifié',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: Colors.grey.shade200)),
            onTap: () => Navigator.pop(ctx, 'annuler'),
          ),
        ]),
      ),
    );
    if (choice == 'modifier' && context.mounted) {
      final motif = await _demanderMotif(context, 'Modifier le rendez-vous', 'Continuer');
      if (motif == null || !context.mounted) return;
      await _proposeNewSlot(context, motif);
    } else if (choice == 'annuler' && context.mounted) {
      await _cancelRdv(context);
    }
  }

  /// Motif obligatoire (liste client + « Autre ») ; null si abandon.
  Future<String?> _demanderMotif(BuildContext context, String titre, String bouton, {bool danger = false}) async {
    var motif = '';
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setM) => Padding(
        padding: EdgeInsets.fromLTRB(24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 32),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titre, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 4),
          const Text('Le professionnel sera prévenu, avec votre motif.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 16),
          MotifAnnulationField(motifs: kMotifsClient, onChanged: (v) => setM(() => motif = v)),
          const SizedBox(height: 20),
          SizedBox(width: double.infinity, child: ElevatedButton(
            onPressed: motif.isEmpty ? null : () => Navigator.pop(ctx, motif),
            style: ElevatedButton.styleFrom(
              backgroundColor: danger ? Colors.red.shade600 : _kTeal, foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)), elevation: 0),
            child: Text(bouton, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
          )),
        ]),
      )),
    );
  }

  Future<void> _proposeNewSlot(BuildContext context, String motif) async {
    final supa = Supabase.instance.client;
    final rdvId = _rdvId!;

    // Charger les infos du RDV (pro_uid, durée)
    final rdvRow = await supa.from('rdv')
        .select('pro_uid, duree_minutes, motif')
        .eq('id', rdvId).maybeSingle();
    if (rdvRow == null || !context.mounted) return;
    final proUid     = rdvRow['pro_uid'] as String;
    final duration   = (rdvRow['duree_minutes'] as num?)?.toInt() ?? 30;

    final now        = DateTime.now();
    final todayStr   = '${now.year}-${now.month.toString().padLeft(2,'0')}-${now.day.toString().padLeft(2,'0')}';
    final maxDate    = DateTime(now.year, now.month + 3, now.day);
    final maxDateStr = '${maxDate.year}-${maxDate.month.toString().padLeft(2,'0')}-${maxDate.day.toString().padLeft(2,'0')}';

    // Charger créneaux + RDVs existants (hors le RDV modifié)
    final results = await Future.wait([
      supa.from('creneaux_pro')
          .select('date, heure_debut, heure_fin')
          .eq('pro_uid', proUid).eq('statut', 'disponible')
          .gte('date', todayStr).lte('date', maxDateStr)
          .order('date', ascending: true).order('heure_debut', ascending: true),
      supa.from('rdv')
          .select('date_heure, duree_minutes')
          .eq('pro_uid', proUid)
          .inFilter('statut', ['confirme', 'demande', 'contre_proposition'])
          .neq('id', rdvId)
          .gte('date_heure', now.toUtc().toIso8601String()),
    ]);

    if (!context.mounted) return;

    final creneaux   = List<Map<String, dynamic>>.from(results[0]);
    final rdvsExist  = List<Map<String, dynamic>>.from(results[1]);
    final smartSlots = _SmartSlotCalc.compute(
        creneaux: creneaux, existingRdvs: rdvsExist,
        duration: duration, now: now);

    if (smartSlots.isEmpty) {
      // Fallback: sélecteur libre si aucun créneau configuré
      final pickedDate = await showDatePicker(
        context: context,
        initialDate: now.add(const Duration(days: 1)),
        firstDate: now,
        lastDate: now.add(const Duration(days: 365)),
        locale: const Locale('fr'),
      );
      if (pickedDate == null || !context.mounted) return;
      final pickedTime = await showTimePicker(
        context: context,
        initialTime: const TimeOfDay(hour: 10, minute: 0),
      );
      if (pickedTime == null || !context.mounted) return;
      final chosen = DateTime(pickedDate.year, pickedDate.month, pickedDate.day,
          pickedTime.hour, pickedTime.minute);
      await _applyModification(context, supa, rdvId, proUid, chosen, duration, motif);
      return;
    }

    final dates = smartSlots.keys.toList()..sort();
    String selDate = dates.first;
    String? selTime;

    final chosen = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 32),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(child: Container(width: 36, height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
            const Text('Modifier le rendez-vous',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 4),
            Text('Durée estimée : ${_fmtDuration(duration)}',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500)),
            const SizedBox(height: 16),
            // Date chips
            SizedBox(
              height: 68,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: dates.length,
                itemBuilder: (_, i) {
                  final d = dates[i];
                  final dt = DateTime.parse(d);
                  final sel = d == selDate;
                  final count = smartSlots[d]?.length ?? 0;
                  return GestureDetector(
                    onTap: () => setModal(() { selDate = d; selTime = null; }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: sel ? _kTeal : Colors.white,
                        border: Border.all(color: sel ? _kTeal : Colors.grey.shade300),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(DateFormat('EEE', 'fr').format(dt),
                            style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                                color: sel ? Colors.white70 : Colors.grey.shade500)),
                        Text('${dt.day}/${dt.month}',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: sel ? Colors.white : const Color(0xFF1E2025))),
                        Text('$count crén.',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 10,
                                color: sel ? Colors.white60 : Colors.grey.shade400)),
                      ]),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
            Text(DateFormat('EEEE d MMMM', 'fr').format(DateTime.parse(selDate)),
                style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8, runSpacing: 8,
              children: (smartSlots[selDate] ?? []).map((time) {
                final sel = time == selTime;
                return GestureDetector(
                  onTap: () => setModal(() => selTime = time),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    decoration: BoxDecoration(
                      color: sel ? _kTeal : Colors.white,
                      border: Border.all(color: sel ? _kTeal : Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(time,
                        style: TextStyle(fontFamily: 'Galey', fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: sel ? Colors.white : const Color(0xFF1E2025))),
                  ),
                );
              }).toList(),
            ),
            if (selTime != null) ...[
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    final dt  = DateTime.parse(selDate);
                    final tParts = selTime!.split(':');
                    Navigator.pop(ctx, DateTime(dt.year, dt.month, dt.day,
                        int.parse(tParts[0]), int.parse(tParts[1])));
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _kTeal, foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    elevation: 0,
                  ),
                  child: const Text('Confirmer la modification',
                      style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
                ),
              ),
            ],
          ]),
        ),
      ),
    );

    if (chosen == null || !context.mounted) return;
    await _applyModification(context, supa, rdvId, proUid, chosen, duration, motif);
  }

  Future<void> _applyModification(BuildContext context, dynamic supa,
      String rdvId, String proUid, DateTime chosen, int duration, String motif) async {
    try {
      final updated = await supa.from('rdv').update({
        'statut':              'contre_proposition',
        'date_heure':          chosen.toUtc().toIso8601String(),
        'reminder_1h_sent':    false,  // reset reminders pour le nouveau créneau
        'reminder_15min_sent': false,
      }).eq('id', rdvId).select('pro_profile_id').maybeSingle();

      final clientName = FirebaseAuth.instance.currentUser?.displayName ?? 'Le client';
      final dateStr = DateFormat('d MMM à HH:mm', 'fr').format(chosen);
      final proProfileId = updated?['pro_profile_id'] as String?;
      await supa.from('notifications').insert({
        'uid':   proUid,
        'type':  'rdv_contre_proposition',
        'title': 'Modification demandée par $clientName',
        'body':  '$clientName souhaite déplacer le RDV au $dateStr — Motif : $motif',
        if ((proProfileId ?? '').isNotEmpty) 'profile_id': proProfileId,
        'data':  {'rdv_id': rdvId},
        'read':  false,
      });

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Proposition envoyée au professionnel',
              style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: _kTeal,
          behavior: SnackBarBehavior.floating,
        ));
      }
      onRefresh();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  Future<void> _cancelRdv(BuildContext context) async {
    // Motif obligatoire (liste client + « Autre »), transmis au professionnel.
    final choisi = await _demanderMotif(context, 'Annuler définitivement', 'Confirmer l\'annulation', danger: true);
    if (choisi == null) return;

    try {
      final supa = Supabase.instance.client;
      final rdvId = _rdvId!;
      final motif = choisi.trim();

      // Load rdv to get pro_uid
      final rdvRows = await supa.from('rdv').select('pro_uid, pro_profile_id').eq('id', rdvId);
      final proUid = rdvRows.isNotEmpty ? rdvRows[0]['pro_uid'] as String? : null;
      final proProfileId = rdvRows.isNotEmpty ? rdvRows[0]['pro_profile_id'] as String? : null;

      // Cancel the RDV
      await supa.from('rdv').update({
        'statut': 'annule',
        if (motif.isNotEmpty) 'notes_annulation': motif,
      }).eq('id', rdvId);

      // Remove from agenda
      await supa.from('agenda_events').delete().eq('id', event['id']);

      // Notify pro
      if (proUid != null) {
        final clientName = FirebaseAuth.instance.currentUser?.displayName ?? 'Le client';
        final motifPart = motif.isNotEmpty ? ' — Motif : $motif' : '';
        await supa.from('notifications').insert({
          'uid':   proUid,
          'type':  'rdv_annule_client',
          'title': 'RDV annulé par $clientName',
          'body':  '$clientName a annulé son rendez-vous$motifPart',
          if ((proProfileId ?? '').isNotEmpty) 'profile_id': proProfileId,
          'data':  {'rdv_id': rdvId},
          'read':  false,
        });
      }

      onRefresh();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _colorFor(event);
    final time  = DateFormat('HH:mm').format(_parseDate(event['date_debut'] as String));
    final type  = event['type'] as String? ?? 'autre';

    Widget trailing;
    if (_isRdv && _rdvId != null) {
      if (_canCancelRdv) {
        trailing = IconButton(
          icon: const Icon(Icons.edit_calendar_outlined, size: 20, color: _kTeal),
          tooltip: 'Annuler ou modifier',
          onPressed: () => _showCancelOrModify(context),
        );
      } else {
        trailing = Tooltip(
          message: 'Annulation impossible moins de ${_annulationLimiteH}h avant — contactez le professionnel',
          child: const Icon(Icons.lock_outline, size: 18, color: Colors.grey),
        );
      }
    } else {
      trailing = IconButton(
        icon: const Icon(Icons.delete_outline, size: 18, color: Colors.grey),
        onPressed: () async {
          final supa = Supabase.instance.client;
          await supa.from('agenda_events').delete().eq('id', event['id']);
          onRefresh();
        },
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border(left: BorderSide(color: color, width: 4)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 6, offset: const Offset(0, 2))],
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        leading: Container(
          width: 38, height: 38,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
          child: Center(child: Text(_kTypeIcon[type] ?? '📅', style: const TextStyle(fontSize: 18))),
        ),
        title: Text(event['titre'] ?? '',
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                fontSize: 14, color: Color(0xFF1E2025))),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(_eventSubtitle(time, type, event['duree_minutes']),
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500)),
          // Lieu + itinéraire — surtout utile pour un cours collectif
          // (agenda_events.lieu/lieu_lat/lieu_lng, cf. _syncAgendaForParticipant
          // dans education_planning_page.dart), jusqu'ici invisible dès qu'on
          // quittait la liste "Demandes/À venir" du pro.
          if ((event['lieu']?.toString() ?? '').isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: GestureDetector(
                onTap: () {
                  final lat = event['lieu_lat'], lng = event['lieu_lng'];
                  final q = (lat != null && lng != null) ? '$lat,$lng' : Uri.encodeComponent(event['lieu'].toString());
                  launchUrl(Uri.parse('https://www.google.com/maps/search/?api=1&query=$q'),
                      mode: LaunchMode.externalApplication);
                },
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.place_outlined, size: 12, color: _kTeal),
                  const SizedBox(width: 3),
                  Flexible(child: Text(event['lieu'].toString(), overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: _kTeal))),
                  const SizedBox(width: 4),
                  const Icon(Icons.directions_outlined, size: 12, color: _kTeal),
                ]),
              ),
            ),
        ]),
        trailing: trailing,
        onTap: _isRdv && _hasRdvLink
            ? () => showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                backgroundColor: Colors.white,
                shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
                builder: (_) => _RdvDetailSheet(event: event, onRefresh: onRefresh),
              )
            : null,
      ),
    );
  }
}

extension _Let<T> on T {
  R let<R>(R Function(T) block) => block(this);
}

// ── Algorithme créneaux intelligents (partagé avec rdv_booking_page) ──────────

String _fmtDuration(int min) {
  if (min < 60) return '$min min';
  final h = min ~/ 60; final m = min % 60;
  return m > 0 ? '${h}h$m' : '${h}h';
}

class _SmartSlotCalc {
  /// Calcule les créneaux disponibles (pas 15 min) en tenant compte
  /// des RDVs existants et de la durée de la prestation.
  static Map<String, List<String>> compute({
    required List<Map<String, dynamic>> creneaux,
    required List<Map<String, dynamic>> existingRdvs,
    required int duration,
    required DateTime now,
  }) {
    final todayKey   = '${now.year}-${now.month.toString().padLeft(2,'0')}-${now.day.toString().padLeft(2,'0')}';
    final nowMinutes = now.hour * 60 + now.minute + 30; // marge 30 min

    // 1. Regrouper les créneaux par date
    final creneauxByDate = <String, List<({int startMin, int endMin})>>{};
    for (final slot in creneaux) {
      final date = slot['date'] as String;
      final sp = (slot['heure_debut'] as String).split(':');
      final ep = (slot['heure_fin']   as String).split(':');
      final s  = int.parse(sp[0]) * 60 + int.parse(sp[1]);
      final e  = int.parse(ep[0]) * 60 + int.parse(ep[1]);
      creneauxByDate.putIfAbsent(date, () => []).add((startMin: s, endMin: e));
    }

    final result = <String, List<String>>{};
    for (final entry in creneauxByDate.entries) {
      final date  = entry.key;
      final slots = entry.value..sort((a, b) => a.startMin.compareTo(b.startMin));

      // 2. Fusionner les créneaux consécutifs
      final windows = <({int startMin, int endMin})>[];
      for (final s in slots) {
        if (windows.isNotEmpty && s.startMin <= windows.last.endMin) {
          windows[windows.length - 1] = (
            startMin: windows.last.startMin,
            endMin: s.endMin > windows.last.endMin ? s.endMin : windows.last.endMin,
          );
        } else {
          windows.add(s);
        }
      }

      // 3. Intervalles bloqués
      final blocked = <({int startMin, int endMin})>[];
      for (final rdv in existingRdvs) {
        final dh = DateTime.tryParse(rdv['date_heure'] as String? ?? '')?.toLocal();
        if (dh == null) continue;
        final rdvDate = '${dh.year}-${dh.month.toString().padLeft(2,'0')}-${dh.day.toString().padLeft(2,'0')}';
        if (rdvDate != date) continue;
        final d     = (rdv['duree_minutes'] as num?)?.toInt() ?? duration;
        final start = dh.hour * 60 + dh.minute;
        blocked.add((startMin: start, endMin: start + d));
      }

      // 4. Générer les créneaux (pas 15 min)
      final available = <String>[];
      for (final window in windows) {
        for (int t = window.startMin; t + duration <= window.endMin; t += 15) {
          if (date == todayKey && t < nowMinutes) continue;
          final overlaps = blocked.any((b) => t < b.endMin && t + duration > b.startMin);
          if (!overlaps) {
            final h = t ~/ 60; final m = t % 60;
            available.add('${h.toString().padLeft(2,'0')}:${m.toString().padLeft(2,'0')}');
          }
        }
      }
      if (available.isNotEmpty) result[date] = available;
    }
    return result;
  }
}

// ── Vue détail RDV (client) ───────────────────────────────────────────────────

class _RdvDetailSheet extends StatefulWidget {
  final Map<String, dynamic> event; // agenda_event row
  final VoidCallback onRefresh;
  const _RdvDetailSheet({required this.event, required this.onRefresh});

  @override
  State<_RdvDetailSheet> createState() => _RdvDetailSheetState();
}

class _RdvDetailSheetState extends State<_RdvDetailSheet> {
  static const _teal = Color(0xFF0C5C6C);
  final _supa = Supabase.instance.client;

  bool _loading = true;
  Map<String, dynamic>? _rdv;
  Map<String, dynamic>? _pro;
  Map<String, dynamic>? _animal;
  bool _iAmPro = false;
  String _ownerName = '';
  String _ownerTel = '';

  String? get _rdvIdResolved {
    final rid = widget.event['rdv_id']?.toString();
    if (rid != null && rid.isNotEmpty) return rid;
    final c = widget.event['couleur']?.toString() ?? '';
    // 'recup:<rdv>' : récupération de l'animal après une intervention.
    if (c.startsWith('recup:')) return c.substring(6);
    return c.startsWith('rdv:') ? c.substring(4) : null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rdvId = _rdvIdResolved;
    if (rdvId == null) { setState(() => _loading = false); return; }
    try {
      final rdvRows = await _supa.from('rdv')
          .select('id, pro_uid, pro_profile_id, client_uid, client_profile_id, animal_id, '
              'animal_nom_manuel, client_nom_manuel, client_telephone_manuel, '
              'date_heure, motif, statut, duree_minutes, notes_client, lieu, lieu_lat, lieu_lng, adresse_depart, '
              'intervention_type, heure_recuperation, consignes_preop, admis_le, sortie_le')
          .eq('id', rdvId).maybeSingle();
      if (rdvRows == null) { setState(() => _loading = false); return; }
      _rdv = Map<String, dynamic>.from(rdvRows);
      final myUid = FirebaseAuth.instance.currentUser?.uid ?? '';
      _iAmPro = myUid.isNotEmpty && myUid == _rdv!['pro_uid']?.toString();

      // Profil du pro concerné (par pro_profile_id sinon compte principal) —
      // sert au nom affiché ET au repli GPS (adresse cabinet).
      try {
        final ppid = _rdv!['pro_profile_id']?.toString();
        final proRows = (ppid != null && ppid.isNotEmpty)
            ? await _supa.from('user_profiles_complet')
                .select('uid, firstname, lastname, name_elevage:nom, profession_pro, adress_elevage:adresse, lat, lng')
                .eq('id', ppid).maybeSingle()
            : await _supa.from('user_profiles_complet')
                .select('uid, firstname, lastname, name_elevage:nom, profession_pro, adress_elevage:adresse, lat, lng')
                .eq('uid', _rdv!['pro_uid']).eq('is_main', true).maybeSingle();
        if (proRows != null) _pro = Map<String, dynamic>.from(proRows);
      } catch (_) {}

      // Animal
      final animalId = _rdv!['animal_id']?.toString();
      if (animalId != null && animalId.isNotEmpty) {
        try {
          final aRows = await _supa.from('animaux')
              .select('id, nom, espece, race, photo_url').eq('id', animalId).maybeSingle();
          if (aRows != null) _animal = Map<String, dynamic>.from(aRows);
        } catch (_) {}
      }

      // Maître de l'animal (client) : nom + téléphone, via client_profile_id
      // sinon compte principal du client_uid, sinon champs manuels du RDV.
      try {
        final cpid = _rdv!['client_profile_id']?.toString();
        Map<String, dynamic>? c;
        if (cpid != null && cpid.isNotEmpty) {
          c = await _supa.from('user_profiles_complet')
              .select('firstname, lastname, nom, phone_number, telephone')
              .eq('id', cpid).maybeSingle();
        } else if ((_rdv!['client_uid']?.toString() ?? '').isNotEmpty) {
          c = await _supa.from('user_profiles_complet')
              .select('firstname, lastname, nom, phone_number, telephone')
              .eq('uid', _rdv!['client_uid']).eq('is_main', true).maybeSingle();
        }
        if (c != null) {
          final nom = (c['nom'] as String?)?.trim() ?? '';
          final composed = '${c['firstname'] ?? ''} ${c['lastname'] ?? ''}'.trim();
          _ownerName = composed.isNotEmpty ? composed : nom;
          _ownerTel = (c['phone_number'] as String?)?.trim().isNotEmpty == true
              ? c['phone_number'].toString().trim()
              : (c['telephone'] as String?)?.trim() ?? '';
        }
        if (_ownerName.isEmpty) {
          _ownerName = (_rdv!['client_nom_manuel'] as String?)?.trim() ?? '';
        }
        if (_ownerTel.isEmpty) {
          _ownerTel = (_rdv!['client_telephone_manuel'] as String?)?.trim() ?? '';
        }
      } catch (_) {}

      if (mounted) setState(() => _loading = false);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool get _canModify {
    final d = _parseDate(widget.event['date_debut'] as String);
    return d.isAfter(DateTime.now().add(const Duration(hours: 24)));
  }

  String _proName() {
    if (_pro == null) return widget.event['titre']?.toString() ?? 'Professionnel';
    final elevage = _pro!['name_elevage']?.toString() ?? '';
    if (elevage.isNotEmpty) return elevage;
    final fn = _pro!['firstname']?.toString() ?? '';
    final ln = _pro!['lastname']?.toString() ?? '';
    final prof = _pro!['profession_pro']?.toString() ?? '';
    final name = '$fn $ln'.trim();
    if (name.isNotEmpty) return prof.isNotEmpty ? '$prof — $name' : name;
    return prof.isNotEmpty ? prof : 'Professionnel';
  }

  Future<void> _openNav() async {
    // Priorité au lieu précis du RDV (ex. visite à domicile) sur l'adresse
    // fixe du cabinet du pro, sinon on navigue au mauvais endroit.
    final lat = (_rdv?['lieu_lat'] as num?)?.toDouble() ?? (_pro?['lat'] as num?)?.toDouble();
    final lng = (_rdv?['lieu_lng'] as num?)?.toDouble() ?? (_pro?['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return;

    await showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 40),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Center(child: Container(width: 36, height: 4, margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
          const Text('Ouvrir l\'itinéraire dans',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 16),
          ListTile(
            leading: const CircleAvatar(backgroundColor: Color(0xFF00CFFD),
                child: Text('W', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
            title: const Text('Waze', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
            onTap: () async {
              Navigator.pop(ctx);
              final uri = Uri.parse('waze://?ll=$lat,$lng&navigate=yes');
              if (await canLaunchUrl(uri)) {
                await launchUrl(uri);
              } else {
                await launchUrl(Uri.parse('https://waze.com/ul?ll=$lat,$lng&navigate=yes'),
                    mode: LaunchMode.externalApplication);
              }
            },
          ),
          ListTile(
            leading: const CircleAvatar(backgroundColor: Color(0xFF4285F4),
                child: Icon(Icons.map_outlined, color: Colors.white, size: 20)),
            title: const Text('Google Maps', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
            onTap: () async {
              Navigator.pop(ctx);
              await launchUrl(
                Uri.parse('https://maps.google.com/?q=$lat,$lng'),
                mode: LaunchMode.externalApplication,
              );
            },
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final eventTile = _EventTile(event: widget.event, onRefresh: () {
      Navigator.pop(context);
      widget.onRefresh();
    });

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      maxChildSize: 0.9,
      minChildSize: 0.4,
      builder: (_, scroll) => _loading
          ? const Center(child: Padding(
              padding: EdgeInsets.all(40),
              child: CircularProgressIndicator(color: _teal)))
          : SingleChildScrollView(
              controller: scroll,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  // Handle
                  Center(child: Container(width: 40, height: 4,
                      margin: const EdgeInsets.only(bottom: 20),
                      decoration: BoxDecoration(color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(2)))),

                  // ── Animal + maître ───────────────────────────────────────
                  if (_animal != null || _rdv?['animal_nom_manuel'] != null) ...[
                    Row(children: [
                      CircleAvatar(
                        radius: 28,
                        backgroundColor: _teal.withValues(alpha: 0.10),
                        backgroundImage: (_animal?['photo_url']?.toString() ?? '').isNotEmpty
                            ? CachedNetworkImageProvider(_animal!['photo_url'].toString()) as ImageProvider
                            : null,
                        child: (_animal?['photo_url']?.toString() ?? '').isEmpty
                            ? const Icon(Icons.pets, color: _teal, size: 24) : null,
                      ),
                      const SizedBox(width: 14),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_animal?['nom']?.toString() ?? _rdv?['animal_nom_manuel']?.toString() ?? 'Animal',
                            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800,
                                fontSize: 18, color: Color(0xFF1F2A2E))),
                        if ((_animal?['espece']?.toString() ?? '').isNotEmpty)
                          Text(
                            [_animal!['espece'], _animal!['race']].where((s) => s?.toString().isNotEmpty == true).join(' · '),
                            style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: _teal, fontWeight: FontWeight.w600),
                          ),
                        if (_ownerName.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text('Maître : $_ownerName',
                                style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade600)),
                          ),
                      ])),
                      if (_ownerTel.isNotEmpty)
                        IconButton(
                          tooltip: 'Appeler le maître',
                          icon: const Icon(Icons.phone_outlined, color: _teal),
                          onPressed: () => launchUrl(Uri.parse('tel:$_ownerTel')),
                        ),
                    ]),
                    if (_iAmPro && (_animal?['id']?.toString() ?? '').isNotEmpty) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.push(context, MaterialPageRoute(
                            builder: (_) => AnimalFichePage(
                              animalId: _animal!['id'].toString(),
                              readOnly: true,
                              rdvId: _rdv?['id']?.toString(),
                              // Vue RDV pro (« Maître : … » ci-dessus) : passer en
                              // mode "pro viewer" pour restreindre Consultations/
                              // Documents/carnet santé selon le métier — sans ça un
                              // pet-sitter (ou autre pro non-santé) atterrissait sur
                              // les onglets complets du propriétaire.
                              vetMode: User_Info.isPro && User_Info.catPro != 'education',
                              educationMode: User_Info.catPro == 'education',
                            ),
                          )),
                          icon: const Icon(Icons.pets_outlined, size: 18),
                          label: const Text('Voir la fiche de l\'animal',
                              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _teal,
                            side: const BorderSide(color: _teal),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                          ),
                        ),
                      ),
                    ],
                    if (_iAmPro && (_animal?['id']?.toString() ?? '').isNotEmpty) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () => sendGardeNews(context, {
                            ..._rdv ?? const {},
                            '_animal_nom': _animal?['nom'],
                          }),
                          icon: const Icon(Icons.photo_camera_outlined, size: 18),
                          label: const Text('Envoyer des nouvelles au maître',
                              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                          style: FilledButton.styleFrom(
                            backgroundColor: _teal,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    const Divider(),
                    const SizedBox(height: 12),
                  ],

                  // ── Date + heure + motif ──────────────────────────────────
                  _InfoRow(
                    icon: Icons.calendar_today_outlined,
                    text: DateFormat("EEEE d MMMM 'à' HH'h'mm", 'fr').format(
                        _parseDate(widget.event['date_debut'] as String)),
                  ),
                  if (_rdv?['motif']?.toString().isNotEmpty == true) ...[
                    const SizedBox(height: 8),
                    _InfoRow(icon: Icons.sticky_note_2_outlined,
                        text: _rdv!['motif'].toString()),
                  ],
                  if ((_rdv?['notes_client']?.toString() ?? '').isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _InfoRow(icon: Icons.chat_bubble_outline,
                        text: _rdv!['notes_client'].toString()),
                  ],
                  // Intervention : dépôt, récupération, consignes à respecter.
                  if (_rdv?['intervention_type'] != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: const Color(0xFFF1F7F8), borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _teal.withValues(alpha: 0.2))),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Intervention — dépôt ${DateFormat("HH'h'mm").format(DateTime.parse(_rdv!['date_heure'].toString()).toLocal())}',
                            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, color: _teal)),
                        if (_rdv!['heure_recuperation'] != null && _rdv!['sortie_le'] == null)
                          Padding(padding: const EdgeInsets.only(top: 4), child: Text(
                              'Récupération prévue vers ${DateFormat("HH'h'mm").format(DateTime.parse(_rdv!['heure_recuperation'].toString()).toLocal())} — la clinique vous prévient quand votre animal est prêt.',
                              style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
                        if (_rdv!['sortie_le'] != null)
                          Padding(padding: const EdgeInsets.only(top: 4), child: Text(
                              'Votre animal a été récupéré le ${DateFormat("dd/MM 'à' HH'h'mm").format(DateTime.parse(_rdv!['sortie_le'].toString()).toLocal())}.',
                              style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF2E7D5E)))),
                        if ((_rdv!['consignes_preop']?.toString() ?? '').trim().isNotEmpty) ...[
                          const SizedBox(height: 8),
                          const Text('Consignes à respecter', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13)),
                          const SizedBox(height: 2),
                          Text(_rdv!['consignes_preop'].toString(), style: const TextStyle(fontFamily: 'Galey', fontSize: 13)),
                        ],
                      ]),
                    ),
                  ],
                  if (_rdv?['duree_minutes'] != null) ...[
                    const SizedBox(height: 8),
                    _InfoRow(icon: Icons.timer_outlined,
                        text: _durationLabel((_rdv!['duree_minutes'] as num).toInt())),
                  ],
                  const SizedBox(height: 12),

                  // ── Autre partie (pro si je suis client) ──────────────────
                  const Divider(),
                  const SizedBox(height: 12),
                  if (!_iAmPro)
                    _InfoRow(icon: Icons.person_outlined, text: _proName(), bold: true),
                  // Client : moyens de paiement du pro (+ RIB s'il accepte le virement).
                  if (!_iAmPro && _rdv?['statut'] != 'annule' && (_rdv?['pro_profile_id']?.toString() ?? '').isNotEmpty)
                    MoyensPaiementDuPro(proProfileId: _rdv!['pro_profile_id'].toString()),
                  if (_iAmPro && _ownerName.isNotEmpty)
                    _InfoRow(icon: Icons.person_outlined, text: _ownerName, bold: true),

                  // ── Lieu du rendez-vous ──────────────────────────────────
                  if ((_rdv?['lieu']?.toString() ?? '').isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _InfoRow(icon: Icons.location_on_outlined, text: _rdv!['lieu'].toString()),
                  ] else if ((_rdv?['adresse_depart']?.toString() ?? '').isNotEmpty) ...[
                    const SizedBox(height: 8),
                    _InfoRow(icon: Icons.location_on_outlined, text: _rdv!['adresse_depart'].toString()),
                  ] else if ((_pro?['adress_elevage']?.toString() ?? '').isNotEmpty && !_iAmPro) ...[
                    const SizedBox(height: 8),
                    _InfoRow(icon: Icons.location_on_outlined, text: _pro!['adress_elevage'].toString()),
                  ],

                  // ── Bouton GPS ────────────────────────────────────────────
                  if ((_rdv?['lieu_lat'] != null && _rdv?['lieu_lng'] != null) ||
                      (_pro?['lat'] != null && _pro?['lng'] != null)) ...[
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _openNav,
                        icon: const Icon(Icons.navigation_outlined),
                        label: const Text('Calculer l\'itinéraire',
                            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _teal,
                          side: const BorderSide(color: _teal),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),

                  // ── Actions (modifier / annuler) ──────────────────────────
                  if (_canModify) ...[
                    const Divider(),
                    const SizedBox(height: 12),
                    eventTile,
                  ] else ...[
                    const Divider(),
                    const SizedBox(height: 8),
                    Row(children: [
                      const Icon(Icons.lock_outline, size: 14, color: Colors.grey),
                      const SizedBox(width: 6),
                      Text('Modification impossible — RDV dans moins de 24h.',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                              color: Colors.grey.shade500, fontStyle: FontStyle.italic)),
                    ]),
                    const SizedBox(height: 4),
                    Text('Contactez directement le cabinet pour annuler.',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                            color: Colors.grey.shade400)),
                  ],
                ]),
              ),
            ),
    );
  }

  String _durationLabel(int min) {
    if (min < 60) return '$min min';
    final h = min ~/ 60; final m = min % 60;
    return m > 0 ? '${h}h$m' : '${h}h';
  }
}

class _InfoRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool bold;
  const _InfoRow({required this.icon, required this.text, this.bold = false});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 16, color: Colors.grey.shade500),
      const SizedBox(width: 10),
      Expanded(child: Text(text, style: TextStyle(
          fontFamily: 'Galey',
          fontSize: 14,
          fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
          color: const Color(0xFF1E2025),
          height: 1.4))),
    ],
  );
}

// ── DaySheet ─────────────────────────────────────────────────────────────────

class _DaySheet extends StatelessWidget {
  final DateTime day;
  final List<Map<String, dynamic>> events;
  final VoidCallback onAdd;
  final VoidCallback onRefresh;
  const _DaySheet({required this.day, required this.events, required this.onAdd, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(DateFormat('EEEE d MMMM', 'fr').format(day),
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16, color: Color(0xFF1E2025))),
          const Spacer(),
          IconButton(icon: const Icon(Icons.close_rounded, size: 20), onPressed: () => Navigator.pop(context)),
        ]),
        const SizedBox(height: 8),
        ...events.map((e) => _EventTile(event: e, onRefresh: () { Navigator.pop(context); onRefresh(); })),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Ajouter un événement',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
            style: OutlinedButton.styleFrom(
              foregroundColor: _kTeal,
              side: const BorderSide(color: _kTeal),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
      ]),
    );
  }
}

// ── AddEventSheet ─────────────────────────────────────────────────────────────

class _AddEventSheet extends StatefulWidget {
  final DateTime initialDate;
  final String uid;
  final VoidCallback onSaved;
  /// Profil actif (eleveur, association, pension, particulier, métier pro).
  final String source;
  const _AddEventSheet({required this.initialDate, required this.uid, required this.onSaved, this.source = 'eleveur'});
  @override
  State<_AddEventSheet> createState() => _AddEventSheetState();
}

class _AddEventSheetState extends State<_AddEventSheet> {
  final _supa   = Supabase.instance.client;
  final _titreCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  late String _type;
  late DateTime _dateDebut;
  bool _saving = false;
  /// Animaux concernés (présents seulement), recherche par nom.
  List<Map<String, dynamic>>? _animaux;
  List<String> _choisis = [];

  Future<void> _choisirAnimaux() async {
    final res = await showRattachementSheet(context,
        titre: 'Animaux concernés', recherche: 'Rechercher par nom…',
        items: [for (final a in _animaux ?? const <Map<String, dynamic>>[])
          ItemRattachement(a['id'].toString(), (a['nom'] ?? '').toString(),
              (a['espece'] ?? '').toString().isEmpty ? 'Autre' : a['espece'].toString())],
        initial: _choisis);
    if (res != null && mounted) setState(() => _choisis = res);
  }

  @override
  void initState() {
    super.initState();
    // Si l'heure n'est pas définie (minuit = sélection depuis calendrier), on met 8h par défaut.
    final d = widget.initialDate;
    _dateDebut = (d.hour == 0 && d.minute == 0)
        ? DateTime(d.year, d.month, d.day, 8, 0)
        : d;
    final types = _typesForProfile();
    _type = types.contains('autre') ? 'autre' : types.last;
    final pid = User_Info.activeProfileId.isNotEmpty ? User_Info.activeProfileId : null;
    animauxPourAgenda(widget.source, pid, widget.uid).then((l) { if (mounted) setState(() => _animaux = l); });
  }

  @override
  void dispose() {
    _titreCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDateTime() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _dateDebut,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      locale: const Locale('fr'),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_dateDebut));
    if (time == null || !mounted) return;
    setState(() => _dateDebut = DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  Future<void> _save() async {
    if (_titreCtrl.text.trim().isEmpty) return;
    setState(() => _saving = true);
    try {
      // Animaux : nommés dans le titre (visibles partout), animal_id = le premier,
      // animaux_ids = la liste (migration_agenda_events_animaux).
      final noms = [for (final a in _animaux ?? const <Map<String, dynamic>>[]) if (_choisis.contains(a['id'].toString())) (a['nom'] ?? '').toString()];
      final t = _titreCtrl.text.trim();
      final titre = noms.isNotEmpty && !noms.every(t.contains) ? '$t — ${noms.join(', ')}' : t;
      await _supa.from('agenda_events').insert({
        if (_choisis.isNotEmpty) 'animal_id': _choisis.first,
        if (_choisis.length > 1) 'animaux_ids': _choisis,
        'uid':            widget.uid,
        'titre':          titre,
        'type':           _type,
        'date_debut':     _dateDebut.toUtc().toIso8601String(),
        'notes':          _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        'pro_profile_id': User_Info.activeProfileId,
      });
      if (mounted) { Navigator.pop(context); widget.onSaved(); }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
        ));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Text('Nouvel événement',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 17, color: Color(0xFF1E2025))),
          const Spacer(),
          IconButton(icon: const Icon(Icons.close_rounded, size: 20), onPressed: () => Navigator.pop(context)),
        ]),
        const SizedBox(height: 14),

        // Titre
        TextField(
          controller: _titreCtrl,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
          decoration: InputDecoration(
            labelText: 'Titre *',
            labelStyle: const TextStyle(fontFamily: 'Galey'),
            filled: true, fillColor: const Color(0xFFF5F5F5),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
        const SizedBox(height: 12),
        if ((_animaux ?? const []).isNotEmpty) ...[
          OutlinedButton.icon(
            onPressed: _choisirAnimaux,
            icon: const Icon(Icons.pets_outlined, size: 18),
            label: Text(_choisis.isEmpty ? 'Animaux concernés (facultatif)'
                : '${_choisis.length} animal${_choisis.length > 1 ? 'aux' : ''} : ${[for (final a in _animaux!) if (_choisis.contains(a['id'].toString())) a['nom']].join(', ')}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
            style: OutlinedButton.styleFrom(foregroundColor: _kTeal, side: const BorderSide(color: _kTeal), alignment: Alignment.centerLeft),
          ),
        ],
        const SizedBox(height: 12),

        // Type chips
        const Text('Type', style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: _typesForProfile().map((t) {
          final sel = _type == t;
          final col = _kTypeColor[t]!;
          return GestureDetector(
            onTap: () => setState(() => _type = t),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: sel ? col : col.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text('${_kTypeIcon[t]} ', style: const TextStyle(fontSize: 13)),
                Text(_kTypeLabel[t]!,
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                    fontWeight: FontWeight.w600, color: sel ? Colors.white : col)),
              ]),
            ),
          );
        }).toList()),
        const SizedBox(height: 12),

        // Date
        GestureDetector(
          onTap: _pickDateTime,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: const Color(0xFFF5F5F5), borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              const Icon(Icons.event_rounded, color: _kTeal, size: 20),
              const SizedBox(width: 10),
              Text(DateFormat('EEE d MMM yyyy  ·  HH:mm', 'fr').format(_dateDebut),
                style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: Color(0xFF1E2025))),
            ]),
          ),
        ),
        const SizedBox(height: 12),

        // Notes
        TextField(
          controller: _notesCtrl,
          maxLines: 2,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
          decoration: InputDecoration(
            labelText: 'Notes (optionnel)',
            labelStyle: const TextStyle(fontFamily: 'Galey'),
            filled: true, fillColor: const Color(0xFFF5F5F5),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
        const SizedBox(height: 20),

        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(
              backgroundColor: _kTeal,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: _saving
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : const Text('Enregistrer', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
          ),
        ),
      ]),
    );
  }
}

// ── Bottom sheet protocole agenda ─────────────────────────────────────────────

class _AgendaProtoSheet extends StatefulWidget {
  final List<Map<String, dynamic>> groupe;
  final String label;
  final String emoji;
  final VoidCallback onDone;
  final Future<void> Function(List<dynamic> ids)? onDelete;
  const _AgendaProtoSheet({
    required this.groupe, required this.label, required this.emoji, required this.onDone,
    this.onDelete,
  });
  @override
  State<_AgendaProtoSheet> createState() => _AgendaProtoSheetState();
}

class _AgendaProtoSheetState extends State<_AgendaProtoSheet> {
  final _supa = Supabase.instance.client;
  late List<Map<String, dynamic>> _items;

  @override
  void initState() {
    super.initState();
    _items = List<Map<String, dynamic>>.from(widget.groupe);
  }

  Future<void> _toggle(int idx) async {
    final t         = _items[idx];
    final isDone    = t['statut'] == 'fait';
    final newStatut = isDone ? 'en_attente' : 'fait';
    await _supa.from('plan_taches').update({'statut': newStatut}).eq('id', t['id']);
    setState(() => _items[idx] = {...t, 'statut': newStatut});
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final total = _items.length;
    final done  = _items.where((t) => t['statut'] == 'fait').length;
    final pct   = total > 0 ? done / total : 0.0;

    return DraggableScrollableSheet(
      initialChildSize: 0.55,
      minChildSize: 0.35,
      maxChildSize: 0.85,
      builder: (_, ctrl) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: ListView(controller: ctrl, padding: EdgeInsets.zero, children: [
          // Handle
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10, bottom: 4),
              width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
            ),
          ),

          // En-tête
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 12, 0),
            child: Row(children: [
              Text(widget.emoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 10),
              Expanded(child: Text(widget.label,
                style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16, color: _kTeal),
                maxLines: 2)),
              Text('$done/$total',
                style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14, color: _kTeal)),
              if (widget.onDelete != null)
                IconButton(
                  icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
                  tooltip: 'Supprimer ce protocole',
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (_) => AlertDialog(
                        title: const Text('Supprimer le protocole ?',
                          style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                        content: Text(widget.label,
                          style: const TextStyle(fontFamily: 'Galey')),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context, false),
                            child: const Text('Annuler')),
                          TextButton(onPressed: () => Navigator.pop(context, true),
                            child: const Text('Supprimer', style: TextStyle(color: Colors.red))),
                        ],
                      ),
                    );
                    if (confirmed == true && mounted) {
                      final ids = _items.map((t) => t['id']).toList();
                      await widget.onDelete!(ids);
                      if (mounted) Navigator.pop(context); // ignore: use_build_context_synchronously
                    }
                  },
                ),
            ]),
          ),

          // Barre de progression
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              LinearProgressIndicator(
                value: pct,
                backgroundColor: _kTeal.withValues(alpha: 0.12),
                valueColor: AlwaysStoppedAnimation(done == total ? Colors.grey.shade300 : _kTeal),
                minHeight: 5,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 2),
              Text('${(pct * 100).round()} %',
                style: TextStyle(fontFamily: 'Galey', fontSize: 10, color: Colors.grey.shade500)),
            ]),
          ),

          const Divider(height: 24),

          // Liste animaux
          ..._items.asMap().entries.map((e) {
            final idx    = e.key;
            final t      = e.value;
            final isDone = t['statut'] == 'fait';
            final nom    = (t['animal_nom'] as String?)?.isNotEmpty == true
                ? t['animal_nom'] as String
                : 'Animal #${idx + 1}';
            return Dismissible(
              key: Key('pt_${t['id']}'),
              direction: DismissDirection.endToStart,
              background: Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 20),
                color: Colors.red.shade50,
                child: Icon(Icons.delete_outline, color: Colors.red.shade400),
              ),
              confirmDismiss: (_) => showDialog<bool>(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('Supprimer ?',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                  content: Text(nom, style: const TextStyle(fontFamily: 'Galey')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false),
                      child: const Text('Annuler')),
                    TextButton(onPressed: () => Navigator.pop(context, true),
                      child: const Text('Supprimer', style: TextStyle(color: Colors.red))),
                  ],
                ),
              ),
              onDismissed: (_) async {
                await _supa.from('plan_taches').delete().eq('id', t['id']);
                setState(() => _items.removeAt(idx));
                widget.onDone();
              },
              child: CheckboxListTile(
                value: isDone,
                onChanged: (_) => _toggle(idx),
                activeColor: _kTeal,
                title: Text(nom,
                  style: TextStyle(
                    fontFamily: 'Galey', fontSize: 14,
                    color: isDone ? Colors.grey.shade400 : const Color(0xFF1E2025),
                    decoration: isDone ? TextDecoration.lineThrough : null,
                  )),
                secondary: const Icon(Icons.pets, size: 18, color: _kTeal),
                controlAffinity: ListTileControlAffinity.leading,
              ),
            );
          }),

          const SizedBox(height: 24),
        ]),
      ),
    );
  }
}

// ── Ajout protocole depuis l'agenda ───────────────────────────────────────────

const _kActeOptions = [
  ('vermifuge',       '💊 Vermifuge'),
  ('vaccination',     '💉 Vaccination'),
  ('antiparasitaire', '🛡️ Antiparasitaire'),
  ('traitement',      '🩺 Traitement'),
  ('visite',          '🏥 Visite'),
  ('alimentaire',     '🍽️ Alimentaire'),
  ('toilettage',      '✂️ Toilettage'),
  ('nettoyage',       '🧴 Nettoyage'),
  ('promenade',       '🦮 Promenade'),
  ('socialisation',   '🦮 Socialisation'),
  ('autre',           '📋 Autre'),
];

class _AddProtocoleSheet extends StatefulWidget {
  final DateTime day;
  final String uid;
  final String profilSource;
  final List<Map<String, dynamic>> employes;
  final VoidCallback onSaved;
  const _AddProtocoleSheet({
    required this.day, required this.uid, required this.profilSource,
    required this.employes, required this.onSaved,
  });
  @override State<_AddProtocoleSheet> createState() => _AddProtocoleSheetState();
}

class _AddProtocoleSheetState extends State<_AddProtocoleSheet> {
  final _labelCtrl  = TextEditingController();
  String _typeActe = 'autre';
  String? _selectedEmployeUid;
  List<Map<String, dynamic>> _selectedAnimaux = [];
  bool _saving = false;

  @override void dispose() { _labelCtrl.dispose(); super.dispose(); }

  Future<void> _pickAnimaux() async {
    final pid = User_Info.activeProfileId;
    final result = await AnimalPickerSheet.pickMany(
      context,
      uid: widget.uid,
      profileId: pid.isNotEmpty ? pid : null,
      current: _selectedAnimaux,
      accentColor: const Color(0xFFD97706),
      seulementPrisEnCharge: true,
    );
    if (result != null && mounted) setState(() => _selectedAnimaux = result);
  }

  Future<void> _save() async {
    if (_labelCtrl.text.trim().isEmpty) return;
    setState(() => _saving = true);
    final dateStr = DateFormat('yyyy-MM-dd').format(widget.day);
    final supa = Supabase.instance.client;
    final profileId = User_Info.activeProfileId;
    String? employeProfileId;
    if (_selectedEmployeUid != null) {
      final p = await supa.from('user_profiles_complet')
          .select('id').eq('uid', _selectedEmployeUid!).eq('profile_type', 'particulier').maybeSingle();
      employeProfileId = p?['id'] as String?;
    }

    // Une ligne + une notification par animal sélectionné (portée entière =
    // 1 tâche + 1 notif par chiot), ou une seule ligne sans animal si aucun
    // choisi. Évite toute confusion à l'employé qui décoche au fur et à mesure.
    final List<Map<String, dynamic>?> animaux =
        _selectedAnimaux.isEmpty ? [null] : _selectedAnimaux;
    final insertedPairs = <(Map<String, dynamic>?, String)>[];
    for (final animal in animaux) {
      final result = await supa.from('plan_taches').insert({
        'uid_eleveur':   widget.uid,
        'label':         _labelCtrl.text.trim(),
        'date_prevue':   dateStr,
        'statut':        'a_faire',
        'type_acte':     _typeActe,
        if (animal != null) 'animal_id':  animal['id'],
        if (animal != null) 'animal_nom': animal['nom']?.toString(),
        'profil_source': widget.profilSource,
        if (profileId.isNotEmpty) 'profile_id': profileId,
        'assigned_to':   _selectedEmployeUid,
        if ((employeProfileId ?? '').isNotEmpty) 'assigned_profile_id': employeProfileId,
      }).select('id').single();
      final id = result['id'] as String?;
      if (id != null) insertedPairs.add((animal, id));
    }

    if (_selectedEmployeUid != null) {
      try {
        final moi = await supa.from('user_profiles_complet')
            .select('firstname,lastname,nom,profile_type')
            .eq('uid', widget.uid).eq('is_main', true).maybeSingle();
        final nomEleveur = moi != null
            ? (moi['profile_type'] == 'eleveur'
                ? (moi['nom'] ?? 'Votre éleveur')
                : '${moi['firstname'] ?? ''} ${moi['lastname'] ?? ''}'.trim())
            : 'Votre éleveur';
        final nomEmploye = widget.employes.firstWhere(
          (e) => e['uid'] == _selectedEmployeUid,
          orElse: () => const {},
        )['nom'] as String? ?? 'un employé';
        // UNE notification (+ copie éleveur) pour toute l'assignation.
        if (insertedPairs.isNotEmpty) {
          final suffix = resumeAssignation(animaux: [for (final p in insertedPairs) p.$1]);
          final ids = [for (final p in insertedPairs) p.$2];
          final data = <String, dynamic>{'tacheId': ids.first, 'tacheIds': ids};
          await supa.from('notifications').insert({
            'uid': _selectedEmployeUid, 'type': 'tache_assignee',
            'title': 'Nouveau protocole assigné 📋',
            'body': '$nomEleveur vous a assigné : ${_labelCtrl.text.trim()}$suffix',
            if ((employeProfileId ?? '').isNotEmpty) 'profile_id': employeProfileId,
            'data': data, 'read': false,
          });
          // Copie à l'éleveur (créateur) pour suivre qui fait quoi.
          await supa.from('notifications').insert({
            'uid': widget.uid, 'type': 'tache_assignee',
            'title': 'Protocole assigné 📋',
            'body': 'Assigné à $nomEmploye : ${_labelCtrl.text.trim()}$suffix',
            if (profileId.isNotEmpty) 'profile_id': profileId,
            'data': data, 'read': false,
          });
        }
      } catch (_) {}
    }
    setState(() => _saving = false);
    widget.onSaved();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    const kOrange = Color(0xFFD97706);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Center(child: Container(
            width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
          )),
          const SizedBox(height: 16),
          const Text('Nouveau protocole',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18, color: Color(0xFF1E2025))),
          const SizedBox(height: 16),
          const Text('Intitulé *', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
          const SizedBox(height: 6),
          TextField(
            controller: _labelCtrl,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Ex: Vermifugation, Vaccination…',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: kOrange, width: 2)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
          ),
          const SizedBox(height: 12),
          const Text("Type d'acte", style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            value: _typeActe,
            onChanged: (v) => setState(() => _typeActe = v ?? 'autre'),
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: kOrange, width: 2)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
            items: _kActeOptions.map((o) => DropdownMenuItem(
              value: o.$1,
              child: Text(o.$2, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
            )).toList(),
          ),
          const SizedBox(height: 12),
          const Text('Animaux concernés (optionnel)', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
          const SizedBox(height: 6),
          AnimalPickerField(
            selected: _selectedAnimaux,
            onTap: _pickAnimaux,
            accentColor: kOrange,
          ),
          if (widget.employes.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Attribuer à (optionnel)', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
            const SizedBox(height: 6),
            DropdownButtonFormField<String?>(
              value: _selectedEmployeUid,
              onChanged: (v) => setState(() => _selectedEmployeUid = v),
              decoration: InputDecoration(
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: kOrange, width: 2)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('— Personne —', style: TextStyle(fontFamily: 'Galey', fontSize: 14))),
                ...widget.employes.map((e) => DropdownMenuItem<String?>(
                  value: e['uid'] as String,
                  child: Text(e['nom'] as String, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
                )),
              ],
            ),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: Colors.grey.shade300),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey', color: Colors.grey)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ElevatedButton(
                onPressed: _saving || _labelCtrl.text.trim().isEmpty ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: kOrange,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(_saving ? 'Ajout…' : 'Ajouter',
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

// ── Ajout tâche manuelle depuis l'agenda ──────────────────────────────────────

class AddTacheSheet extends StatefulWidget {
  final DateTime day;
  /// Propriétaire de l'élevage (uid_eleveur écrit sur la tâche créée).
  final String uid;
  /// Identité réelle de la personne connectée (défaut : [uid]) — sert
  /// uniquement à détecter "assigné à Moi" ; distincte de [uid] pour un
  /// cogérant (elevage_cogerants), dont l'uid Firebase diffère du gérant.
  final String? myUid;
  final String profilSource;
  /// Personnes assignables : {'uid', 'nom'}.
  final List<Map<String, dynamic>> employes;
  final VoidCallback onSaved;
  /// Profil propriétaire de la tâche (défaut : profil actif) — ex. un employé
  /// qui crée une tâche pour son employeur depuis « Mes employeurs ».
  final String? profileId;
  /// Personne pré-sélectionnée dans « Attribuer à ».
  final String? initialEmployeUid;
  /// Tâche posée depuis le tableau de bord d'une portée : portée déjà choisie.
  final PorteeRattachement? porteeInitiale;
  const AddTacheSheet({
    super.key,
    required this.day, required this.uid, this.myUid, required this.profilSource,
    required this.employes, required this.onSaved, this.profileId, this.initialEmployeUid, this.porteeInitiale,
  });
  @override State<AddTacheSheet> createState() => AddTacheSheetState();
}

class AddTacheSheetState extends State<AddTacheSheet> {
  final _titreCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  TimeOfDay _heure = const TimeOfDay(hour: 8, minute: 0);
  String? _selectedEmployeUid;
  // Rattachement choisi par l'utilisateur (jamais déduit du titre) : aucun
  // par défaut, sinon des animaux OU des portées — jamais mélangés.
  String _rattachement = 'aucun'; // 'aucun' | 'animal' | 'portee'
  List<String> _animalIds = [];
  List<String> _porteeIds = [];
  List<Map<String, dynamic>>? _dispo; // chargés au 1er choix Animal / Portée
  bool _chargementDispo = false;
  bool _plusieursJours = false;

  List<PorteeRattachement> get _portees {
    if (_sansPortee) return const [];
    final l = porteesDepuis(_dispo ?? const []);
    // Portée ouverte depuis son tableau de bord : proposée même plus âgée.
    final init = widget.porteeInitiale;
    if (init != null && init.membres.isNotEmpty && !l.any((p) => p.id == init.id)) return [init, ...l];
    return l;
  }

  /// Portées : éleveur et association uniquement.
  bool get _sansPortee => widget.profilSource != 'eleveur' && widget.profilSource != 'association';
  /// Équipe et employés : éleveur, association, pension (particulier, pro : tâche pour soi).
  bool get _structure => !_sansPortee || widget.profilSource == 'pension';

  /// Animaux réellement concernés à l'enregistrement (portée = ses membres).
  List<Map<String, dynamic>> get _selectedAnimaux {
    final dispo = _dispo ?? const <Map<String, dynamic>>[];
    if (_rattachement == 'animal') {
      return dispo.where((a) => _animalIds.contains(a['id']?.toString())).toList();
    }
    if (_rattachement == 'portee') {
      final seen = <String>{};
      return [
        for (final p in _portees.where((p) => _porteeIds.contains(p.id)))
          for (final a in p.membres)
            if (seen.add(a['id'].toString())) a,
      ];
    }
    return const [];
  }
  late DateTime _dateDebut;
  DateTime? _dateFin;
  bool _saving = false;

  List<DateTime> get _jours {
    if (_dateFin == null) return [_dateDebut];
    final days = <DateTime>[];
    var cur = _dateDebut;
    while (!cur.isAfter(_dateFin!)) {
      days.add(cur);
      cur = cur.add(const Duration(days: 1));
    }
    return days;
  }

  @override
  void initState() {
    super.initState();
    _dateDebut = widget.day;
    _selectedEmployeUid = widget.initialEmployeUid;
    if (widget.porteeInitiale != null) {
      _rattachement = 'portee';
      _porteeIds = [widget.porteeInitiale!.id];
    }
  }

  @override void dispose() { _titreCtrl.dispose(); _notesCtrl.dispose(); super.dispose(); }

  Future<void> _pickDebut() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _dateDebut,
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 730)),
      locale: const Locale('fr'),
    );
    if (d != null && mounted) {
      setState(() {
        _dateDebut = d;
        if (_dateFin != null && _dateFin!.isBefore(d)) _dateFin = null;
      });
    }
  }

  Future<void> _pickFin() async {
    final d = await showDatePicker(
      context: context,
      initialDate: (_dateFin ?? _dateDebut).add(const Duration(days: 1)),
      firstDate: _dateDebut.add(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 730)),
      locale: const Locale('fr'),
    );
    if (d != null && mounted) setState(() => _dateFin = d);
  }

  Future<void> _chargerDispo() async {
    if (_dispo != null || _chargementDispo) return;
    setState(() => _chargementDispo = true);
    try {
      _dispo = await _animauxEligibles();
    } catch (_) {
      _dispo = [];
    }
    if (mounted) setState(() => _chargementDispo = false);
  }

  /// Animaux actuellement pris en charge, rechargés tels quels à
  /// l'enregistrement pour vérifier que la sélection est toujours valable.
  Future<List<Map<String, dynamic>>> _animauxEligibles() async {
    if (widget.profilSource == 'pension') {
      // Pension : pas d'animaux possédés, on propose les pensionnaires actuels.
      final rows = await Supabase.instance.client.from('pension_entrees')
          .select('id, animal_nom, espece')
          .eq('pro_uid', widget.uid).eq('statut', 'en_pension').order('animal_nom');
      return (rows as List).map((r) => <String, dynamic>{
        'id': r['id'], 'nom': r['animal_nom'], 'espece': r['espece'],
      }).toList();
    }
    final pid = (widget.profileId ?? User_Info.activeProfileId);
    // Élevage : animaux présents de CE profil (même règle que le RDV vétérinaire).
    if (widget.profilSource == 'eleveur' && pid.isNotEmpty) return animauxPresentsElevage(pid);
    // Profil pro : les animaux de ses clients, de ce profil uniquement.
    if (!_structure && widget.profilSource != 'particulier') {
      if (pid.isEmpty) return [];
      final rows = await Supabase.instance.client.rpc('pm_mes_clients', params: {'p_profile': pid}) as List;
      final vus = <String>{};
      return [
        for (final r in rows)
          if ((r['animal_id']?.toString() ?? '').isNotEmpty && vus.add(r['animal_id'].toString()))
            {'id': r['animal_id'], 'nom': r['animal_nom'], 'espece': r['espece']},
      ];
    }
    return chargerAnimauxRattachement(widget.uid, pid.isNotEmpty ? pid : null);
  }

  bool get _aucunAnimalEligible => _rattachement == 'animal' && _dispo != null && _dispo!.isEmpty;

  Future<void> _choisirRattachement(String mode) async {
    setState(() => _rattachement = mode);
    if (mode == 'aucun') return;
    await _chargerDispo();
    if (!mounted) return;
    await _ouvrirSelection();
  }

  Future<void> _ouvrirSelection() async {
    if (_aucunAnimalEligible) return;
    if (_rattachement == 'animal') {
      final items = (_dispo ?? []).map((a) => ItemRattachement(
            a['id'].toString(), (a['nom'] ?? '').toString(),
            ((a['espece'] ?? '').toString().isEmpty ? 'Autre' : a['espece'].toString()),
            detail: (a['race'] ?? a['espece'])?.toString())).toList();
      final res = await showRattachementSheet(context,
          titre: 'Animaux concernés', recherche: 'Rechercher un animal…', items: items, initial: _animalIds);
      if (res != null && mounted) setState(() => _animalIds = res);
    } else if (_rattachement == 'portee') {
      final items = _portees.map((p) => ItemRattachement(
            p.id, p.label,
            ((p.membres.first['espece'] ?? '').toString().isEmpty ? 'Autre' : p.membres.first['espece'].toString()),
            detail: '${p.membres.length} ${p.membres.length > 1 ? 'petits' : 'petit'}')).toList();
      final res = await showRattachementSheet(context,
          titre: 'Portées concernées', recherche: 'Rechercher une portée (nom de la mère)…', items: items, initial: _porteeIds);
      if (res != null && mounted) setState(() => _porteeIds = res);
    }
  }

  void _message(String texte) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texte)));

  Future<void> _save() async {
    if (_titreCtrl.text.trim().isEmpty) return;
    if (_aucunAnimalEligible) {
      _message('Aucun animal actuellement pris en charge : choisissez « Aucun » ou un autre rattachement.');
      return;
    }
    setState(() => _saving = true);
    // Un animal adopté / cédé entre l'ouverture du formulaire et la
    // validation : assignation bloquée, liste actualisée.
    if (_rattachement == 'animal' && _animalIds.isNotEmpty) {
      try {
        final frais = await _animauxEligibles();
        final valides = frais.map((a) => a['id'].toString()).toSet();
        final partis = (_dispo ?? const <Map<String, dynamic>>[])
            .where((a) => _animalIds.contains(a['id']?.toString()) && !valides.contains(a['id']?.toString()))
            .map((a) => (a['nom'] ?? '').toString()).toList();
        if (partis.isNotEmpty) {
          if (!mounted) return;
          setState(() {
            _dispo = frais;
            _animalIds = _animalIds.where(valides.contains).toList();
            _saving = false;
          });
          _message('${partis.join(', ')} ${partis.length > 1 ? "ne sont plus pris en charge" : "n'est plus pris en charge"} '
              '(adopté, cédé ou sorti) : la liste a été actualisée, vérifiez la sélection.');
          return;
        }
      } catch (_) {}
    }
    try {
      final heureStr = '${_heure.hour.toString().padLeft(2, '0')}:${_heure.minute.toString().padLeft(2, '0')}';
      final supa = Supabase.instance.client;
      // Toujours le profil concerné : profil actif, sinon le profil principal.
      var profileIdTache = (widget.profileId ?? User_Info.activeProfileId);
      if (profileIdTache.isEmpty) {
        profileIdTache = User_Info.availableProfiles
            .firstWhere((p) => p['is_main'] == true, orElse: () => const {})['id']?.toString() ?? '';
      }
      final isSelfAssign = _selectedEmployeUid == (widget.myUid ?? widget.uid);
      String? assigneProfileId;
      if (isSelfAssign) {
        // Profil de la personne connectée (≠ profil propriétaire de la tâche
        // quand un employé crée une tâche pour son employeur).
        assigneProfileId = User_Info.activeProfileId.isNotEmpty ? User_Info.activeProfileId : null;
      } else if (_selectedEmployeUid != null) {
        final assigneProfileData = await supa.from('user_profiles_complet')
            .select('id').eq('uid', _selectedEmployeUid!).eq('profile_type', 'particulier').maybeSingle();
        assigneProfileId = assigneProfileData?['id'] as String?;
      }

      final List<Map<String, dynamic>?> animaux =
          _selectedAnimaux.isEmpty ? [null] : _selectedAnimaux;
      final insertedPairs = <(Map<String, dynamic>?, String)>[];
      // Une tâche par jour × par animal
      for (final jour in _jours) {
        final dateStr = DateFormat('yyyy-MM-dd').format(jour);
        for (final animal in animaux) {
          final result = await supa.from('taches_elevage').insert({
            'uid_eleveur': widget.uid,
            'titre': _titreCtrl.text.trim(),
            'date': dateStr,
            'heure': heureStr,
            'notes': _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
            'statut': 'a_faire',
            'profil_source': widget.profilSource,
            if (profileIdTache.isNotEmpty) 'profile_id': profileIdTache,
            if (profileIdTache.isNotEmpty) 'eleveur_profile_id': profileIdTache,
            'assigne_a': _selectedEmployeUid,
            'assignes_a': _selectedEmployeUid != null ? [_selectedEmployeUid] : null,
            if (assigneProfileId != null) 'assigne_profile_id': assigneProfileId,
            if (animal != null) 'animal_id': animal['id'],
            if (animal != null) 'animal_nom': animal['nom']?.toString(),
          }).select('id').single();
          final id = result['id']?.toString();
          if (id != null) insertedPairs.add((animal, id));
        }
      }

      if (_selectedEmployeUid != null && !isSelfAssign) {
        try {
          final moi = await supa.from('user_profiles_complet')
              .select('firstname,lastname,nom,profile_type')
              .eq('uid', widget.uid).eq('is_main', true).maybeSingle();
          final nomEleveur = moi != null
              ? (moi['profile_type'] == 'eleveur'
                  ? (moi['nom'] ?? 'Votre éleveur')
                  : '${moi['firstname'] ?? ''} ${moi['lastname'] ?? ''}'.trim())
              : 'Votre éleveur';
          final nomEmploye = widget.employes.firstWhere(
            (e) => e['uid'] == _selectedEmployeUid,
            orElse: () => const {},
          )['nom'] as String? ?? 'un employé';
          // UNE notification (+ copie éleveur) pour tous les jours et animaux
          // — avant : un push par jour et par animal.
          if (insertedPairs.isNotEmpty) {
            final suffix = resumeAssignation(animaux: [for (final p in insertedPairs) p.$1], jours: _jours);
            final ids = [for (final p in insertedPairs) p.$2];
            final data = <String, dynamic>{'tacheId': ids.first, 'tacheIds': ids};
            await supa.from('notifications').insert({
              'uid': _selectedEmployeUid, 'type': 'tache_assignee',
              'title': 'Nouvelle tâche assignée 📋',
              'body': '$nomEleveur vous a assigné : ${_titreCtrl.text.trim()}$suffix',
              if ((assigneProfileId ?? '').isNotEmpty) 'profile_id': assigneProfileId,
              'data': data, 'read': false,
            });
            await supa.from('notifications').insert({
              'uid': widget.uid, 'type': 'tache_assignee',
              'title': 'Tâche assignée 📋',
              'body': 'Assigné à $nomEmploye : ${_titreCtrl.text.trim()}$suffix',
              if (profileIdTache.isNotEmpty) 'profile_id': profileIdTache,
              'data': data, 'read': false,
            });
          }
        } catch (_) {}
      }

      widget.onSaved();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Erreur lors de l\'ajout de la tâche')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _dec({String? hint}) => InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade400),
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: Colors.grey.shade300)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _kTeal, width: 2)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      );

  Widget _libelle(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(t, style: TextStyle(fontFamily: 'Galey', fontSize: 12,
            fontWeight: FontWeight.w600, color: Colors.grey.shade600)),
      );

  Widget _boite({required Widget child, VoidCallback? onTap, bool actif = false}) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            border: Border.all(color: actif ? _kTeal : Colors.grey.shade300),
            borderRadius: BorderRadius.circular(12),
            color: actif ? _kTeal.withValues(alpha: 0.05) : null,
          ),
          child: child,
        ),
      );

  Widget _buildRattachement() {
    final indispoPortee = _sansPortee;
    final choix = [('aucun', 'Aucun'), ('animal', 'Animal'), if (!indispoPortee) ('portee', 'Portée')];
    final n = _rattachement == 'animal' ? _animalIds.length : _rattachement == 'portee' ? _porteeIds.length : 0;
    final nbCibles = _selectedAnimaux.length;
    final etiquettes = <(String, VoidCallback)>[
      if (_rattachement == 'animal')
        for (final a in (_dispo ?? const <Map<String, dynamic>>[]).where((a) => _animalIds.contains(a['id']?.toString())))
          ((a['nom'] ?? '').toString(), () => setState(() => _animalIds = _animalIds.where((x) => x != a['id'].toString()).toList())),
      if (_rattachement == 'portee')
        for (final p in _portees.where((p) => _porteeIds.contains(p.id)))
          (p.label, () => setState(() => _porteeIds = _porteeIds.where((x) => x != p.id).toList())),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _libelle('Rattachement (optionnel)'),
      Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(12)),
        child: Row(children: choix.map((c) {
          final actif = _rattachement == c.$1;
          return Expanded(child: GestureDetector(
            onTap: () => _choisirRattachement(c.$1),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                color: actif ? Colors.white : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
                boxShadow: actif ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 4)] : null,
              ),
              child: Text(c.$2, textAlign: TextAlign.center, style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                  fontWeight: FontWeight.w700, color: actif ? _kTeal : Colors.grey.shade600)),
            ),
          ));
        }).toList()),
      ),
      if (_rattachement != 'aucun') ...[
        const SizedBox(height: 8),
        _boite(
          onTap: _chargementDispo ? null : () async { await _chargerDispo(); if (mounted) await _ouvrirSelection(); },
          actif: n > 0,
          child: Row(children: [
            Icon(_rattachement == 'animal' ? Icons.pets_outlined : Icons.groups_outlined, size: 17,
                color: n > 0 ? _kTeal : Colors.grey.shade500),
            const SizedBox(width: 8),
            Expanded(child: Text(
              _chargementDispo
                  ? 'Chargement…'
                  : _aucunAnimalEligible
                      ? 'Aucun animal actuellement pris en charge'
                  : n == 0
                      ? (_rattachement == 'animal' ? 'Choisir des animaux…' : 'Choisir des portées…')
                      : _rattachement == 'animal'
                          ? '$n ${n > 1 ? 'animaux' : 'animal'} sélectionné${n > 1 ? 's' : ''}'
                          : '$n portée${n > 1 ? 's' : ''} sélectionnée${n > 1 ? 's' : ''}',
              style: TextStyle(fontFamily: 'Galey', fontSize: 14, color: n > 0 ? const Color(0xFF1E2025) : Colors.grey.shade500),
            )),
            Icon(Icons.keyboard_arrow_down_rounded, color: Colors.grey.shade500),
          ]),
        ),
        if (etiquettes.isNotEmpty) ...[
          const SizedBox(height: 8),
          if (etiquettes.length > 6)
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: _kTeal.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(20)),
                child: Text('${etiquettes.length} ${_rattachement == 'animal' ? 'animaux' : 'portées'}',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700, color: _kTeal)),
              ),
              TextButton(onPressed: _ouvrirSelection,
                  child: const Text('Modifier', style: TextStyle(fontFamily: 'Galey', color: _kTeal))),
              TextButton(
                onPressed: () => setState(() { _animalIds = []; _porteeIds = []; }),
                child: Text('Tout retirer', style: TextStyle(fontFamily: 'Galey', color: Colors.grey.shade500)),
              ),
            ])
          else
            Wrap(spacing: 6, runSpacing: 6, children: etiquettes.map((e) => InputChip(
              label: Text(e.$1, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: _kTeal)),
              onDeleted: e.$2,
              deleteIconColor: _kTeal,
              backgroundColor: _kTeal.withValues(alpha: 0.08),
              side: BorderSide.none,
              visualDensity: VisualDensity.compact,
            )).toList()),
        ],
        if (_rattachement == 'portee' && nbCibles > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Une tâche sera créée pour chacun des $nbCibles petits.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
          ),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final nbCibles = _selectedAnimaux.length * _jours.length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // En-tête
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
            child: Column(children: [
              Container(width: 40, height: 4,
                  decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2))),
              Row(children: [
                const Expanded(child: Text('Nouvelle tâche',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 18, color: Color(0xFF1E2025)))),
                IconButton(icon: Icon(Icons.close_rounded, color: Colors.grey.shade500), onPressed: () => Navigator.pop(context)),
              ]),
            ]),
          ),
          // Formulaire (défile seul ; le bouton reste visible)
          Flexible(child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _libelle('Titre *'),
              TextField(
                controller: _titreCtrl,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
                decoration: _dec(hint: 'Ex : Faire l\'inventaire des croquettes'),
              ),
              const SizedBox(height: 14),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _libelle(_plusieursJours ? 'Du *' : 'Date *'),
                  _boite(onTap: _pickDebut, child: Text(DateFormat('EEE d MMM', 'fr_FR').format(_dateDebut),
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: Color(0xFF1E2025)))),
                ])),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _libelle('Heure'),
                  _boite(
                    onTap: () async {
                      final t = await showTimePicker(context: context, initialTime: _heure);
                      if (t != null && mounted) setState(() => _heure = t);
                    },
                    child: Text(_heure.format(context),
                        style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: Color(0xFF1E2025))),
                  ),
                ])),
              ]),
              if (_plusieursJours) ...[
                const SizedBox(height: 10),
                _libelle('Au'),
                _boite(
                  onTap: _pickFin,
                  actif: _dateFin != null,
                  child: Row(children: [
                    Expanded(child: Text(
                      _dateFin != null ? DateFormat('EEE d MMM', 'fr_FR').format(_dateFin!) : 'Choisir la date de fin',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 14,
                          color: _dateFin != null ? const Color(0xFF1E2025) : Colors.grey.shade500))),
                    if (_dateFin != null)
                      Text('${_jours.length} jours', style: const TextStyle(fontFamily: 'Galey', fontSize: 11,
                          color: _kTeal, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() { _plusieursJours = !_plusieursJours; if (!_plusieursJours) _dateFin = null; }),
                  style: TextButton.styleFrom(foregroundColor: _kTeal, padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 32), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  child: Text(_plusieursJours ? 'Un seul jour' : '+ Sur plusieurs jours',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(height: 8),
              if (_structure || (widget.profilSource == 'particulier' && widget.employes.isNotEmpty)) ...[
              Row(children: [
                Expanded(child: _libelle('Attribuer à')),
                if (_structure)
                GestureDetector(
                  onTap: () async {
                    final created = await showModalBottomSheet<bool>(
                      context: context,
                      isScrollControlled: true,
                      useSafeArea: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => AddEmployeManuelSheet(uid: widget.uid, teal: _kTeal, profilSource: widget.profilSource),
                    );
                    if (created == true && mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Employé ajouté — visible dans "Mes employés"', style: TextStyle(fontFamily: 'Galey')),
                        backgroundColor: _kTeal,
                      ));
                    }
                  },
                  child: const Padding(
                    padding: EdgeInsets.only(bottom: 6),
                    child: Text('+ Nouvel employé',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700, color: _kTeal)),
                  ),
                ),
              ]),
              if (widget.employes.isNotEmpty)
                DropdownButtonFormField<String?>(
                  value: _selectedEmployeUid,
                  isExpanded: true,
                  onChanged: (v) => setState(() => _selectedEmployeUid = v),
                  decoration: _dec(),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Personne', style: TextStyle(fontFamily: 'Galey', fontSize: 14))),
                    ...widget.employes.map((e) => DropdownMenuItem<String?>(
                      value: e['uid'] as String,
                      child: Text(e['nom'] as String, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
                    )),
                  ],
                )
              else
                Text('Aucun employé pour le moment', style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade400)),
              const SizedBox(height: 14),
              ],
              _buildRattachement(),
              const SizedBox(height: 14),
              _libelle('Note (optionnel)'),
              TextField(
                controller: _notesCtrl,
                minLines: 2,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
                decoration: _dec(hint: 'Consignes, détails…'),
              ),
            ]),
          )),
          // Pied fixe
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: Colors.grey.shade100))),
              child: Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: Colors.grey.shade300),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey', color: Colors.grey)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: ElevatedButton(
                    onPressed: _saving || _titreCtrl.text.trim().isEmpty ? null : _save,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _kTeal,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: Text(
                      _saving ? 'Création…' : nbCibles > 1 ? 'Créer la tâche (×$nbCibles)' : 'Créer la tâche',
                      style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                  ),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

// ── Édition tâche manuelle depuis l'agenda ────────────────────────────────────

class _EditTacheSheet extends StatefulWidget {
  final Map<String, dynamic> tache;
  final String uid;
  final List<Map<String, dynamic>> employes;
  final VoidCallback onSaved;
  const _EditTacheSheet({
    required this.tache, required this.uid,
    required this.employes, required this.onSaved,
  });
  @override State<_EditTacheSheet> createState() => _EditTacheSheetState();
}

class _EditTacheSheetState extends State<_EditTacheSheet> {
  late final TextEditingController _titreCtrl;
  late final TextEditingController _notesCtrl;
  TimeOfDay _heure = const TimeOfDay(hour: 8, minute: 0);
  String? _selectedEmployeUid;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _titreCtrl = TextEditingController(text: widget.tache['titre'] as String? ?? '');
    _notesCtrl = TextEditingController(text: widget.tache['notes'] as String? ?? '');
    _selectedEmployeUid = widget.tache['assigne_a'] as String?;
    final h = widget.tache['heure'] as String?;
    if (h != null && h.length >= 5) {
      final parts = h.split(':');
      _heure = TimeOfDay(hour: int.tryParse(parts[0]) ?? 8, minute: int.tryParse(parts[1]) ?? 0);
    }
  }

  @override void dispose() { _titreCtrl.dispose(); _notesCtrl.dispose(); super.dispose(); }

  Future<void> _save() async {
    if (_titreCtrl.text.trim().isEmpty) return;
    setState(() => _saving = true);
    final heureStr = '${_heure.hour.toString().padLeft(2, '0')}:${_heure.minute.toString().padLeft(2, '0')}';
    final supa = Supabase.instance.client;
    final prevAssigne = widget.tache['assigne_a'] as String?;
    final newAssigne = _selectedEmployeUid;
    String? newAssigneProfileId;
    if (newAssigne != null) {
      final assigneProfileData = await supa.from('user_profiles_complet')
          .select('id').eq('uid', newAssigne).eq('profile_type', 'particulier').maybeSingle();
      newAssigneProfileId = assigneProfileData?['id'] as String?;
    }
    await supa.from('taches_elevage').update({
      'titre': _titreCtrl.text.trim(),
      'heure': heureStr,
      'notes': _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
      'assigne_a': newAssigne,
      'assignes_a': newAssigne != null ? [newAssigne] : null,
      'assigne_profile_id': newAssigneProfileId,
    }).eq('id', widget.tache['id'] as String);
    if (newAssigne != null && newAssigne != prevAssigne) {
      try {
        final moi = await supa.from('user_profiles_complet')
            .select('firstname,lastname,nom,profile_type')
            .eq('uid', widget.uid).eq('is_main', true).maybeSingle();
        final nomEleveur = moi != null
            ? (moi['profile_type'] == 'eleveur'
                ? (moi['nom'] ?? 'Votre éleveur')
                : '${moi['firstname'] ?? ''} ${moi['lastname'] ?? ''}'.trim())
            : 'Votre éleveur';
        await supa.from('notifications').insert({
          'uid': newAssigne, 'type': 'tache_assignee',
          'title': 'Tâche assignée 📋',
          'body': '$nomEleveur vous a assigné : ${_titreCtrl.text.trim()}',
          if ((newAssigneProfileId ?? '').isNotEmpty) 'profile_id': newAssigneProfileId,
          'data': <String, dynamic>{'tacheId': widget.tache['id']}, 'read': false,
        });
      } catch (_) {}
    }
    setState(() => _saving = false);
    widget.onSaved();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Center(child: Container(
            width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
          )),
          const SizedBox(height: 16),
          const Text('Modifier la tâche',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18, color: Color(0xFF1E2025))),
          const SizedBox(height: 16),
          const Text('Titre *', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
          const SizedBox(height: 6),
          TextField(
            controller: _titreCtrl,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _kTeal, width: 2)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
          ),
          const SizedBox(height: 12),
          const Text('Heure (optionnel)', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
          const SizedBox(height: 6),
          GestureDetector(
            onTap: () async {
              final t = await showTimePicker(context: context, initialTime: _heure);
              if (t != null && mounted) setState(() => _heure = t);
            },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey.shade400),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _heure.format(context),
                style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: Color(0xFF1E2025)),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text('Notes (optionnel)', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
          const SizedBox(height: 6),
          TextField(
            controller: _notesCtrl,
            maxLines: 2,
            textCapitalization: TextCapitalization.sentences,
            style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Informations complémentaires…',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _kTeal, width: 2)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
          ),
          if (widget.employes.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Attribuer à', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
            const SizedBox(height: 6),
            DropdownButtonFormField<String?>(
              value: _selectedEmployeUid,
              onChanged: (v) => setState(() => _selectedEmployeUid = v),
              decoration: InputDecoration(
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _kTeal, width: 2)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('— Personne —', style: TextStyle(fontFamily: 'Galey', fontSize: 14))),
                ...widget.employes.map((e) => DropdownMenuItem<String?>(
                  value: e['uid'] as String,
                  child: Text(e['nom'] as String, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
                )),
              ],
            ),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: Colors.grey.shade300),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey', color: Colors.grey)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ElevatedButton(
                onPressed: _saving || _titreCtrl.text.trim().isEmpty ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kTeal,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(_saving ? 'Sauvegarde…' : 'Enregistrer',
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

// ── Édition protocole depuis l'agenda ─────────────────────────────────────────

class _EditProtocoleSheet extends StatefulWidget {
  final List<Map<String, dynamic>> groupe;
  final String uid;
  final List<Map<String, dynamic>> employes;
  final VoidCallback onSaved;
  const _EditProtocoleSheet({
    required this.groupe, required this.uid,
    required this.employes, required this.onSaved,
  });
  @override State<_EditProtocoleSheet> createState() => _EditProtocoleSheetState();
}

class _EditProtocoleSheetState extends State<_EditProtocoleSheet> {
  late final TextEditingController _labelCtrl;
  late String _typeActe;
  String? _selectedEmployeUid;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final first = widget.groupe.first;
    _labelCtrl = TextEditingController(text: (first['titre'] ?? first['label'] ?? '') as String);
    _typeActe = (first['type_acte'] as String?) ?? 'autre';
    _selectedEmployeUid = first['assigned_to'] as String?;
  }

  @override void dispose() { _labelCtrl.dispose(); super.dispose(); }

  Future<void> _save() async {
    if (_labelCtrl.text.trim().isEmpty) return;
    setState(() => _saving = true);
    final supa = Supabase.instance.client;
    final ids = widget.groupe.map((t) => t['id'] as String).toList();
    final prevAssigned = widget.groupe.first['assigned_to'] as String?;
    final newAssigned = _selectedEmployeUid;
    String? newAssignedProfileId;
    if (newAssigned != null) {
      final p = await supa.from('user_profiles_complet')
          .select('id').eq('uid', newAssigned).eq('profile_type', 'particulier').maybeSingle();
      newAssignedProfileId = p?['id'] as String?;
    }
    await supa.from('plan_taches').update({
      'label': _labelCtrl.text.trim(),
      'type_acte': _typeActe,
      'assigned_to': newAssigned,
      'assigned_profile_id': newAssignedProfileId,
    }).inFilter('id', ids);
    if (newAssigned != null && newAssigned != prevAssigned) {
      try {
        final moi = await supa.from('user_profiles_complet')
            .select('firstname,lastname,nom,profile_type')
            .eq('uid', widget.uid).eq('is_main', true).maybeSingle();
        final nomEleveur = moi != null
            ? (moi['profile_type'] == 'eleveur'
                ? (moi['nom'] ?? 'Votre éleveur')
                : '${moi['firstname'] ?? ''} ${moi['lastname'] ?? ''}'.trim())
            : 'Votre éleveur';
        await supa.from('notifications').insert({
          'uid': newAssigned, 'type': 'tache_assignee',
          'title': 'Protocole assigné 📋',
          'body': '$nomEleveur vous a assigné : ${_labelCtrl.text.trim()}',
          if ((newAssignedProfileId ?? '').isNotEmpty) 'profile_id': newAssignedProfileId,
          'data': <String, dynamic>{}, 'read': false,
        });
      } catch (_) {}
    }
    setState(() => _saving = false);
    widget.onSaved();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    const kOrange = Color(0xFFD97706);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Center(child: Container(
            width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
          )),
          const SizedBox(height: 16),
          const Text('Modifier le protocole',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18, color: Color(0xFF1E2025))),
          const SizedBox(height: 16),
          const Text('Intitulé *', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
          const SizedBox(height: 6),
          TextField(
            controller: _labelCtrl,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: kOrange, width: 2)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
          ),
          const SizedBox(height: 12),
          const Text("Type d'acte", style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
          const SizedBox(height: 6),
          DropdownButtonFormField<String>(
            value: _typeActe,
            onChanged: (v) => setState(() => _typeActe = v ?? 'autre'),
            decoration: InputDecoration(
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: kOrange, width: 2)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
            items: _kActeOptions.map((o) => DropdownMenuItem(
              value: o.$1,
              child: Text(o.$2, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
            )).toList(),
          ),
          if (widget.employes.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('Attribuer à', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
            const SizedBox(height: 6),
            DropdownButtonFormField<String?>(
              value: _selectedEmployeUid,
              onChanged: (v) => setState(() => _selectedEmployeUid = v),
              decoration: InputDecoration(
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: kOrange, width: 2)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('— Personne —', style: TextStyle(fontFamily: 'Galey', fontSize: 14))),
                ...widget.employes.map((e) => DropdownMenuItem<String?>(
                  value: e['uid'] as String,
                  child: Text(e['nom'] as String, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
                )),
              ],
            ),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: Colors.grey.shade300),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey', color: Colors.grey)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ElevatedButton(
                onPressed: _saving || _labelCtrl.text.trim().isEmpty ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: kOrange,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                child: Text(_saving ? 'Sauvegarde…' : 'Enregistrer',
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
