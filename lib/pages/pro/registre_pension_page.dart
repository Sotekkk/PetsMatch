import 'package:PetsMatch/utils/animal_proprietaire.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:PetsMatch/utils/pension_occupation.dart' show confirmerLogementLibre;
import 'package:PetsMatch/utils/pension_protocoles.dart' show changerLogementSejour;
import 'package:PetsMatch/utils/pension_impressions.dart' show imprimerFeuilleJour, imprimerFichesBox;
import 'package:PetsMatch/pages/pro/pension_tarifs_page.dart' show logementAccepteEspece;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/config.dart';
import 'package:PetsMatch/pages/contrats/contrat_signature_page.dart';
import 'package:http/http.dart' as http;
import 'package:PetsMatch/pages/pro/pension_journal_page.dart';
import 'dart:convert';
import 'package:PetsMatch/main.dart';
import 'package:PetsMatch/services/chip_scanner_service.dart';
import 'package:PetsMatch/pages/pro/animal_fiche_pension_page.dart';
import 'package:PetsMatch/pages/pro/fiches_pension_page.dart';
import 'package:PetsMatch/pages/eleveur/admin/facturation.dart' show CreerFacturePage, FacturePrefillLigne;
import 'package:PetsMatch/services/plan_service.dart';
import 'package:PetsMatch/pages/pro/pension_abonnement_page.dart';
import 'package:PetsMatch/utils/client_pension.dart';
import 'package:PetsMatch/utils/pension_facture_groupee.dart';
import 'package:PetsMatch/utils/site_api.dart';
import 'package:PetsMatch/pages/pro/pension_arrivee_depart.dart' show confirmerArriveePension, enregistrerDepartPension, dernierGroupePension;
import 'package:PetsMatch/pages/pro/pension_finalisation.dart' show finaliserSejourPension;
import 'package:PetsMatch/pages/pro/toilettage_dossier_seance.dart' show signerContratAvecSignaturePro;
import 'package:PetsMatch/pages/pro/pension_tarifs_page.dart'
    show pensionTarifKeyForEspece, pensionTarifPourKey, especeMatchesLogement, pensionPrixNuit,
        pensionLogementTypeLabel, pensionAlimentationSejourApplicable;

class RegistrePensionPage extends StatefulWidget {
  /// 'presents' / 'arrivees' / 'departs' : ouvre la page filtrée (cartes
  /// « Animaux présents / Arrivées / Départs aujourd'hui » de l'accueil).
  final String? initialMouvement;
  const RegistrePensionPage({super.key, this.initialMouvement});

  @override
  State<RegistrePensionPage> createState() => _RegistrePensionPageState();
}

class _RegistrePensionPageState extends State<RegistrePensionPage> {
  static const _teal  = Color(0xFF0C5C6C);
  static const _green = Color(0xFF6E9E57);
  static const _bg    = Color(0xFFF8F8F6);

  final _supa = Supabase.instance.client;
  static String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  List<Map<String, dynamic>> _entrees      = [];
  Map<String, String> _puceToAnimalId      = {}; // puce normalisée → animal_id
  Map<String, String> _puceToPhotoUrl      = {}; // puce normalisée → photo_url
  Map<String, String> _logementNoms        = {}; // logement_id → nom
  // Planning : logements (espèces, pour changer le logement attribué) et
  // état du contrat d'hébergement par séjour.
  List<Map<String, dynamic>> _logementsListe = [];
  Map<String, String> _contrats = {};
  bool _essaiFacture = false;
  bool _loading                            = true;
  String? _filterEspece;
  String? _filterStatut;
  // Mouvements d'un jour : 'arrivees' (date d'entrée) / 'departs' (sortie
  // prévue ou effective) ; null = tous les séjours.
  String? _mouvement;
  DateTime _jourMvt = DateTime.now();

  // Alertes facturation (Phase 2 item 2/4)
  Set<String> _entreesFacturees            = {}; // entree_id ayant au moins une facture
  List<Map<String, dynamic>> _debiteurs    = []; // factures envoyées non payées depuis >15j

  int get _activeFilters =>
      (_filterEspece != null ? 1 : 0) + (_filterStatut != null ? 1 : 0);

  @override
  void initState() {
    super.initState();
    _mouvement = widget.initialMouvement;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final pid = User_Info.activeProfileId;
      var qEntrees = _supa.from('pension_entrees').select().eq('pro_uid', _uid).neq('statut', 'annule');
      qEntrees = qEntrees.eq('pro_profile_id', pid);
      var qAcces = _supa.from('animal_access').select('animal_id').eq('pro_profile_id', pid).eq('statut', 'active');
      // Factures pension : anciennes (table dédiée, envoyées avant la
      // migration vers le moteur commun) + nouvelles (table `factures`,
      // reliées via source_pension_entree_id).
      var qFacturesLegacy = _supa.from('pension_factures').select().eq('pro_uid', _uid).eq('pro_profile_id', pid);
      var qFacturesNew = _supa.from('factures').select().eq('profile_id', pid).not('source_pension_entree_id', 'is', null);
      final results = await Future.wait([
        qEntrees.order('date_entree', ascending: false),
        qAcces,
        qFacturesLegacy,
        _supa.from('enclos_chenil').select('id, nom, especes').eq('uid_eleveur', _uid),
        qFacturesNew,
      ]);

      final entrees  = List<Map<String, dynamic>>.from(results[0] as List);
      final approved = List<Map<String, dynamic>>.from(results[1] as List);
      final facturesLegacy = List<Map<String, dynamic>>.from(results[2] as List);
      final facturesNew    = List<Map<String, dynamic>>.from(results[4] as List);
      final logementNoms = <String, String>{
        for (final l in (results[3] as List))
          (l as Map)['id'].toString(): (l['nom'] ?? '').toString(),
      };
      final entreesFacturees = <String>{
        ...facturesLegacy.map((f) => f['entree_id'].toString()),
        ...facturesNew.map((f) => f['source_pension_entree_id'].toString()),
        // Lignes d'une facture groupée (plusieurs animaux du même client).
        ...sejoursDesFactures(facturesNew),
      };
      final seuil15j = DateTime.now().subtract(const Duration(days: 15));
      final debiteurs = <Map<String, dynamic>>[
        ...facturesLegacy.where((f) {
          if (f['statut'] != 'envoyee') return false;
          final dEnvoi = DateTime.tryParse(f['date_envoi']?.toString() ?? '');
          return dEnvoi != null && dEnvoi.isBefore(seuil15j);
        }).map((f) => {...f, '_table': 'pension_factures'}),
        ...facturesNew.where((f) {
          if (f['statut'] != 'emise' && f['statut'] != 'partiellement_payee') return false;
          final d = DateTime.tryParse((f['created_at'] ?? f['date_facture'])?.toString() ?? '');
          return d != null && d.isBefore(seuil15j);
        }).map((f) => {...f, '_table': 'factures'}),
      ];
      // Photo/puce affichées pour tout animal déjà lié (via son animal_id sur
      // l'entrée) — indépendamment de l'accès santé/alimentation, pas encore
      // forcément validé par le propriétaire (voir animal_access ci-dessus,
      // qui reste lui réservé à l'onglet "Voir fiche").
      final animalIds = {
        ...approved.map((a) => a['animal_id'] as String),
        ...entrees.map((e) => e['animal_id']).whereType<String>(),
      }.toList();

      // Charge les puces + photos des animaux liés pour le lien "Voir fiche"
      final Map<String, String> puceToId    = {};
      final Map<String, String> puceToPhoto = {};
      if (animalIds.isNotEmpty) {
        final animaux = await _supa
            .from('animaux')
            .select('id, identification, photo_url')
            .inFilter('id', animalIds);
        for (final a in animaux as List) {
          final puce = (a['identification'] ?? '').toString()
              .replaceAll(RegExp(r'[\s\-]'), '');
          if (puce.isNotEmpty) {
            puceToId[puce] = a['id'] as String;
            final photo = a['photo_url'] as String? ?? '';
            if (photo.isNotEmpty) puceToPhoto[puce] = photo;
          }
        }
      }

      // État du contrat d'hébergement des séjours en cours.
      final contrats = <String, String>{};
      final enCours = [for (final e in entrees) if (e['statut'] == 'en_pension') e['id'].toString()].take(300).toList();
      if (enCours.isNotEmpty) {
        try {
          final docs = await _supa.from('documents_animaux').select('pension_entree_id, statut')
              .inFilter('type', ['contrat_hebergement', 'contrat_document_pro']).inFilter('pension_entree_id', enCours);
          for (final d in docs as List) {
            contrats[d['pension_entree_id'].toString()] = (d['statut'] ?? 'brouillon').toString();
          }
          // Contrats groupés (plusieurs animaux) : l'état vaut pour chaque séjour couvert.
          final grp = await _supa.from('documents_animaux').select('statut, metadata')
              .eq('uid_eleveur', _uid).inFilter('type', ['contrat_hebergement', 'contrat_document_pro']).not('metadata->entree_ids', 'is', null);
          for (final g in grp as List) {
            for (final id in ((g['metadata'] as Map?)?['entree_ids'] as List?) ?? const []) {
              contrats.putIfAbsent(id.toString(), () => (g['statut'] ?? 'brouillon').toString());
            }
          }
        } catch (_) {}
      }

      var essaiFacture = false;
      try {
        final tp = await _supa.from('user_profiles').select('tarifs_pension').eq('id', pid).maybeSingle();
        essaiFacture = (((tp?['tarifs_pension'] as Map?)?['essai'] as Map?)?['facture']) == true;
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _essaiFacture     = essaiFacture;
        _logementsListe   = List<Map<String, dynamic>>.from(results[3] as List);
        _contrats         = contrats;
        _entrees          = entrees;
        _entreesFacturees = entreesFacturees;
        _debiteurs        = debiteurs;
        _puceToAnimalId = puceToId;
        _puceToPhotoUrl = puceToPhoto;
        _logementNoms   = logementNoms;
        _loading        = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur chargement registre : $e'),
              duration: const Duration(seconds: 6)),
        );
      }
    }
  }

  String get _jourIso => DateFormat('yyyy-MM-dd').format(_jourMvt);

  List<Map<String, dynamic>> get _filtered {
    var list = _entrees;
    // Présents : en pension et arrivée enregistrée (réservés / pas encore arrivés exclus).
    if (_mouvement == 'presents') {
      final auj = DateFormat('yyyy-MM-dd').format(DateTime.now());
      list = list.where((d) {
        final e = d['date_entree']?.toString() ?? '';
        return d['statut'] == 'en_pension' && d['arrivee_reelle_le'] != null && e.isNotEmpty && e.substring(0, e.length < 10 ? e.length : 10).compareTo(auj) <= 0;
      }).toList();
    } else if (_mouvement == 'arrivees') {
      list = list.where((d) => (d['date_entree']?.toString() ?? '').startsWith(_jourIso)).toList();
    } else if (_mouvement == 'departs') {
      list = list.where((d) => (d['date_sortie_prevue']?.toString() ?? '').startsWith(_jourIso)
          || (d['date_sortie_effective']?.toString() ?? '').startsWith(_jourIso)).toList();
    } else if (_mouvement == 'a_enregistrer') {
      // Arrivées pas encore faites (retards compris) jusqu'à 14 jours.
      final limite = DateFormat('yyyy-MM-dd').format(DateTime.now().add(const Duration(days: 14)));
      list = list.where((d) {
        final e = d['date_entree']?.toString() ?? '';
        return d['statut'] == 'en_pension' && d['arrivee_reelle_le'] == null && e.isNotEmpty
            && e.substring(0, e.length < 10 ? e.length : 10).compareTo(limite) <= 0;
      }).toList();
    }
    // Planning : par jour puis par heure prévue.
    String jour(Object? v) { final t = v?.toString() ?? ''; return t.length >= 10 ? t.substring(0, 10) : t; }
    if (_mouvement == 'arrivees' || _mouvement == 'a_enregistrer') {
      list = [...list]..sort((a, b) => '${jour(a['date_entree'])} ${a['heure_arrivee_prevue'] ?? '99'}'
          .compareTo('${jour(b['date_entree'])} ${b['heure_arrivee_prevue'] ?? '99'}'));
    } else if (_mouvement == 'departs') {
      list = [...list]..sort((a, b) => (a['heure_depart_prevue']?.toString() ?? '99').compareTo(b['heure_depart_prevue']?.toString() ?? '99'));
    }
    if (_filterEspece != null) list = list.where((d) => d['espece'] == _filterEspece).toList();
    if (_filterStatut != null) list = list.where((d) => d['statut'] == _filterStatut).toList();
    return list;
  }

  // Séjours terminés (sortie effective enregistrée) sans aucune facture liée.
  List<Map<String, dynamic>> get _sejoursNonFactures => _entrees.where((e) {
        // Essai non facturé (réglage Tarifs) : jamais « à facturer ».
        if (e['essai'] == true && !_essaiFacture) return false;
        final sortieEff = e['date_sortie_effective'];
        if (sortieEff == null || (sortieEff as String).isEmpty) return false;
        return !_entreesFacturees.contains(e['id'].toString());
      }).toList();

  // ── Saisie manuelle puce ──────────────────────────────────────────────────

  Future<void> _enterChipManually() async {
    final ctrl = TextEditingController();
    final chip = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Saisir le numéro de puce',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 15, letterSpacing: 1.2),
          decoration: InputDecoration(
            hintText: '250 269 810 000 000',
            hintStyle: const TextStyle(fontFamily: 'Galey', color: Colors.grey),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: _teal, width: 1.5)),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey'))),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: _teal,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Rechercher', style: TextStyle(fontFamily: 'Galey')),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (chip == null || chip.trim().isEmpty || !mounted) return;
    await _processChip(chip.trim());
  }

  // ── Scan puce ──────────────────────────────────────────────────────────────

  Future<void> _scanChip() async {
    final chip = await ChipScannerService.showScanner(context);
    if (chip == null || chip.isEmpty || !mounted) return;
    await _processChip(chip);
  }

  Future<void> _processChip(String chip) async {
    final normalized = chip.replaceAll(RegExp(r'[\s\-]'), '');

    // 1. Déjà en pension → proposer sortie
    final inPension = _entrees.where((e) {
      final p = (e['puce'] ?? '').toString().replaceAll(RegExp(r'[\s\-]'), '');
      return p == normalized && e['statut'] == 'en_pension';
    }).toList();

    if (inPension.isNotEmpty) {
      final entree = inPension.first;
      if (!mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('${entree['animal_nom'] ?? 'Cet animal'} est en pension',
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          content: const Text('Voulez-vous enregistrer sa sortie ?',
              style: TextStyle(fontFamily: 'Galey', fontSize: 14, height: 1.5)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _teal,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Marquer sorti', style: TextStyle(fontFamily: 'Galey')),
            ),
          ],
        ),
      );
      if (confirm == true) await _marquerSorti(entree);
      return;
    }

    // 2. Recherche dans la base + infos proprio si accès approuvé
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator(color: _teal)),
    );

    final prefill = await _lookupAnimalByChip(chip);

    if (!mounted) return;
    Navigator.pop(context); // ferme le loader

    // 3. Ouvre directement le formulaire d'admission (pré-rempli)
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PensionEntreeSheet(
        initialNom:                 prefill['nom'] as String?,
        initialEspece:              prefill['espece'] as String?,
        initialRace:                prefill['race'] as String?,
        initialPuce:                prefill['puce'] as String? ?? chip,
        initialPhotoUrl:            prefill['photoUrl'] as String?,
        initialAnimalId:            prefill['animalId'] as String?,
        initialOwnerUid:            prefill['ownerUid'] as String?,
        initialProprietaireNom:     prefill['proprietaireNom'] as String?,
        initialProprietaireContact: prefill['proprietaireContact'] as String?,
        initialProprietaireEmail:   prefill['proprietaireEmail'] as String?,
        initialProprietaireAdresse: prefill['proprietaireAdresse'] as String?,
      ),
    );
    if (added == true && mounted) _load();
  }

  // ── Marquer sorti ──────────────────────────────────────────────────────────

  /// Arrivée : fiche d'arrivée (heure, déposant, hébergement, apports,
  /// consignes), puis enchaînement contrat / signature / facture d'acompte.
  Future<void> _enregistrerArrivee(Map<String, dynamic> entree) async {
    if (!await confirmerArriveePension(context, entree) || !mounted) return;
    await _load();
    if (!mounted) return;
    // Finalisation par étapes : contrat signé d'office et envoyé, facture.
    await finaliserSejourPension(context, entree, arrivee: true,
        autresIds: dernierGroupePension.where((i) => i != entree['id'].toString()).toList());
    if (mounted) await _load();
  }

  /// Sortie : fiche de départ (heure, personne qui récupère, restitutions,
  /// règlement), puis facture du séjour si pas encore faite, puis accès à la fiche.
  Future<void> _marquerSorti(Map<String, dynamic> entree) async {
    if (!await enregistrerDepartPension(context, entree) || !mounted) return;
    // Finalisation par étapes : contrat (relance), facture du séjour.
    await finaliserSejourPension(context, entree, arrivee: false,
        autresIds: dernierGroupePension.where((i) => i != entree['id'].toString()).toList());
    if (!mounted) return;
    await _load();
    if (!mounted) return;

    // Proposer de révoquer l'accès lecture
    final puce     = (entree['puce'] ?? '').toString().replaceAll(RegExp(r'[\s\-]'), '');
    final animalId = (entree['animal_id'] as String?) ?? _puceToAnimalId[puce];
    if (animalId != null && mounted) {
      final revoke = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Révoquer l\'accès ?',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
          content: Text(
            'Souhaitez-vous retirer l\'accès à la fiche de ${entree['animal_nom'] ?? 'cet animal'} ?',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 14, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Conserver', style: TextStyle(fontFamily: 'Galey'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade600,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Révoquer', style: TextStyle(fontFamily: 'Galey',
                  color: Colors.white)),
            ),
          ],
        ),
      );
      if (revoke == true && mounted) {
        final pid = User_Info.activeProfileId;
        await _supa.from('animal_access')
            .update({'statut': 'revoked', 'revoked_at': DateTime.now().toUtc().toIso8601String()})
            .eq('pro_profile_id', pid)
            .eq('animal_id', animalId);
      }
    }
    await _load();
  }

  // ── Clause spécifique par espèce ──────────────────────────────────────────

  String? _clauseSpecifique(String espece) {
    switch (espece.toLowerCase()) {
      case 'chien':
        return 'Le chien bénéficie de sorties quotidiennes adaptées à son niveau d\'activité et à son état de santé. '
               'Il est hébergé dans un espace sécurisé et ne peut être laissé sans surveillance dans les espaces collectifs. '
               'Le propriétaire fournit à l\'admission le carnet de vaccination à jour (rage obligatoire) ainsi que le certificat de primo-vaccination si l\'animal est jeune.';
      case 'chat':
        return 'Le chat est hébergé dans un espace dédié exclusivement aux félins afin de minimiser le stress. '
               'Il dispose d\'un espace privatif (cage ou box) avec griffoir, litière et cachette. '
               'L\'accès à un espace de socialisation est possible selon le tempérament de l\'animal. '
               'Le propriétaire fournit le carnet de vaccination à jour (typhus, coryza, leucose recommandée).';
      case 'cheval':
      case 'poney':
      case 'ane':
      case 'âne':
        return 'Le propriétaire certifie que l\'équidé est à jour de ferrure et de vermifugation. '
               'Une assurance équine (responsabilité civile et mortalité) est obligatoire et une attestation doit être fournie à l\'admission. '
               'Les frais de maréchal-ferrant, vétérinaire et dentiste restent à la charge exclusive du propriétaire. '
               'La pension assure le pâturage/box, le foin et l\'eau. Les concentrés et compléments sont à fournir par le propriétaire.';
      case 'lapin':
      case 'nac':
        return 'Les NAC et lapins nécessitent une alimentation spécifique. Le propriétaire est invité à fournir les aliments habituels '
               '(foin, légumes, granulés) ainsi que tout complément prescrit. '
               'La pension assure une température ambiante adaptée et un hébergement protégé de toute source de stress (prédateurs, bruits intenses). '
               'Tout traitement en cours doit être signalé et le médicament fourni avec le protocole vétérinaire.';
      case 'oiseau':
        return 'La cage, les perchoirs et les accessoires habituels de l\'animal sont fournis par le propriétaire. '
               'Le régime alimentaire (graines, fruits, légumes, granulés) doit être précisé à l\'admission. '
               'La pension assure une température ambiante stable et un ensoleillement suffisant. '
               'Les oiseaux exotiques doivent être accompagnés des documents CITES si requis.';
      default:
        return null;
    }
  }

  // ── Générer contrat PDF ───────────────────────────────────────────────────

  Future<void> _envoyerLienReclamation(Map<String, dynamic> e, String animalId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final email = (e['proprietaire_email'] as String?)?.trim();
    if (uid == null || email == null || email.isEmpty) return;
    try {
      final row = await _supa.from('animal_claims').insert({
        'animal_id': animalId,
        'created_by_uid': uid,
        'email_destinataire': email,
        'nom_destinataire': e['proprietaire_nom'],
        'tel_destinataire': e['proprietaire_contact'],
      }).select('token').single();
      final token = row['token'] as String?;
      if (token == null) return;
      final claimUrl = '$kSiteBaseUrl/reclamer-animal/$token';
      await http.post(
        Uri.parse('$kSiteBaseUrl/api/animal-claim/notify-email'),
        headers: await siteApiHeaders(),
        body: jsonEncode({
          'email': email,
          'nom_destinataire': e['proprietaire_nom'],
          'animal_nom': e['animal_nom'],
          'pro_nom': User_Info.nameElevage.isNotEmpty
              ? User_Info.nameElevage : '${User_Info.firstname} ${User_Info.lastname}'.trim(),
          'claim_url': claimUrl,
        }),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Lien de réclamation envoyé par email', style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: const Color(0xFF6E9E57),
        ));
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erreur : $err')));
      }
    }
  }

  Future<void> _genererContratSignature(Map<String, dynamic> e) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final planCode = await PlanService.getPensionPlanCode(uid);
    if (planCode != 'premium') {
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Signature — Plan Premium requis',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            content: const Text('La signature électronique de contrats est disponible avec l\'abonnement Premium.',
                style: TextStyle(fontFamily: 'Galey')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer')),
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const PensionAbonnementPage()));
                },
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
                child: const Text('👑 Voir les plans', style: TextStyle(fontFamily: 'Galey', color: Colors.white)),
              ),
            ],
          ),
        );
      }
      return;
    }
    try {
      final token = await _preparerContrat(e);
      if (token == null) return;
      // Transmis au client : à signer + notification (sur son profil).
      final doc = await _supa.from('documents_animaux').select('id, statut, metadata').eq('token', token).maybeSingle();
      // Signé d'avance avec la signature enregistrée de la pension.
      if (doc != null && ((doc['metadata'] as Map?)?['signature_eleveur']?.toString() ?? '').isEmpty && mounted) {
        await signerContratAvecSignaturePro(context, doc['id'].toString());
      }
      if (doc?['statut'] == 'brouillon') {
        await _supa.from('documents_animaux').update({'statut': 'en_attente'}).eq('token', token);
      }
      final meta = (doc?['metadata'] as Map?) ?? {};
      final clientUid = meta['client_uid']?.toString();
      if (clientUid != null && clientUid.isNotEmpty) {
        try {
          await _supa.from('notifications').insert({
            'uid': clientUid,
            if ((meta['client_profile_id']?.toString() ?? '').isNotEmpty) 'profile_id': meta['client_profile_id'],
            'type': 'contrat_invite', 'title': 'Contrat à signer',
            'body': "${User_Info.nameElevage.isNotEmpty ? User_Info.nameElevage : 'La pension'} vous envoie le contrat d'hébergement de ${e['animal_nom'] ?? 'votre animal'} : vérifiez et signez",
            'data': {'token': token, 'url': '/signer-contrat/$token'}, 'read': false,
          });
        } catch (_) {}
      }
      if (mounted) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => ContratSignaturePage(token: token),
        ));
      }
    } catch (e2) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erreur : $e2')));
      }
    }
  }

  /// Contrat d'hébergement du séjour : créé / mis à jour depuis l'appli avec
  /// toutes les données (client, animal, dates, logement, tarif / nuit, total),
  /// puis ouvert dans la visionneuse des contrats (lecture + signature), comme
  /// les contrats d'élevage. Les signatures déjà posées sont conservées.
  Future<String?> _preparerContrat(Map<String, dynamic> e) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    final pid = User_Info.activeProfileId;
    String t(dynamic v) => (v?.toString() ?? '').trim();
    Map<String, dynamic>? up;
    try {
      up = await _supa.from('user_profiles_complet')
          .select('tarifs_pension')
          .eq('id', pid).maybeSingle();
    } catch (_) {}
    // Logement + tarif (tarifs par espèce, box / pré, réductions séjour long).
    String logementNom = '', logementType = '';
    if (t(e['logement_id']).isNotEmpty) {
      try {
        final lg = await _supa.from('enclos_chenil').select('nom, type').eq('id', e['logement_id']).maybeSingle();
        logementNom = t(lg?['nom']); logementType = t(lg?['type']);
      } catch (_) {}
    }
    final debut = DateTime.tryParse(t(e['date_entree']));
    final fin = DateTime.tryParse(t(e['date_sortie_prevue']));
    final nuits = debut != null && fin != null ? fin.difference(debut).inDays.clamp(1, 3650) : null;
    double tarifNuit = 0, reduction = 0;
    final tp = up?['tarifs_pension'];
    if (tp is Map) {
      final key = pensionTarifKeyForEspece(t(e['espece']));
      final tarif = key == null ? null : pensionTarifPourKey((tp['especes'] as List?) ?? const [], key);
      if (tarif != null) {
        tarifNuit = pensionPrixNuit(tarif, seul: e['seul_dans_logement'] != false, hebergement: logementType);
      }
      for (final r in (tp['reductions_long_sejour'] as List?) ?? const []) {
        if (r is Map && nuits != null && nuits >= ((r['min_nuits'] as num?)?.toInt() ?? 0)) {
          reduction = (r['pourcentage'] as num?)?.toDouble() ?? 0;
        }
      }
    }
    final total = tarifNuit > 0 && nuits != null ? tarifNuit * nuits * (1 - reduction / 100) : 0.0;
    // Règlement (Tarifs) : arrhes facultatives + moment du solde.
    final reglement = tp is Map ? tp['reglement'] as Map? : null;
    final arrhesPct = (reglement?['arrhes_pct'] as num?)?.toDouble() ?? 0;
    final soldeMoment = reglement?['solde']?.toString() == 'depart' ? 'depart' : 'arrivee';

    // Client du séjour (demande, sinon propriétaire de la fiche — profil exact).
    final client = await clientDuSejour(e);
    final clientUid = client.uid, clientProfileId = client.profileId;
    final clientNom = client.nomComplet, clientAdresse = client.adresse;

    final esp = t(e['espece']), race = t(e['race']);
    final email = client.email, tel = client.tel;
    final arrondi = (double v) => (v * 100).roundToDouble() / 100;
    final snapshot = <String, dynamic>{
      'client_nom': clientNom.isEmpty ? null : clientNom,
      'client_email': email.isEmpty ? null : email, 'client_tel': tel.isEmpty ? null : tel,
      'client_adresse': clientAdresse.isEmpty ? null : clientAdresse,
      'client_uid': clientUid, 'client_profile_id': clientProfileId,
      'acquereur_nom': clientNom.isEmpty ? null : clientNom, 'acquereur_email': email.isEmpty ? null : email,
      'animal_nom': t(e['animal_nom']), 'espece': esp.isEmpty ? null : esp, 'race': race.isEmpty ? null : race,
      'puce': t(e['puce']).isEmpty ? null : t(e['puce']),
      'date_entree': t(e['date_entree']).isEmpty ? null : t(e['date_entree']),
      'date_sortie_prevue': t(e['date_sortie_prevue']).isEmpty ? null : t(e['date_sortie_prevue']),
      'logement_nom': logementNom.isEmpty ? null : logementNom,
      'tarif_nuit': tarifNuit > 0 ? tarifNuit : null, 'nb_nuits': nuits,
      'reduction_pct': reduction > 0 ? reduction : null, 'prix_total': total > 0 ? arrondi(total) : null,
      'notes': _clauseSpecifique(esp),
      'arrhes_pourcentage': arrhesPct > 0 ? arrhesPct : null,
      'arrhes_montant': arrhesPct > 0 && total > 0 ? arrondi(total * arrhesPct / 100) : null,
      'solde_moment': soldeMoment,
    };
    try {
      final ex = await _supa.from('documents_animaux').select('id, token, metadata')
          .eq('pension_entree_id', e['id']).eq('type', 'contrat_hebergement').limit(1).maybeSingle();
      if (ex != null) {
        await _supa.from('documents_animaux').update({
          'metadata': {...((ex['metadata'] as Map?) ?? {}), ...snapshot},
          if (pid.isNotEmpty) 'pro_profile_id': pid,
          if (clientUid != null) 'uid_acquereur': clientUid,
          if (clientProfileId != null) 'acquereur_profile_id': clientProfileId,
        }).eq('id', ex['id']);
        return ex['token']?.toString();
      }
      final row = await _supa.from('documents_animaux').insert({
        'uid_eleveur': uid,
        if (pid.isNotEmpty) 'pro_profile_id': pid,
        'pension_entree_id': e['id'],
        if (t(e['animal_id']).isNotEmpty) 'animal_id': e['animal_id'],
        'type': 'contrat_hebergement',
        'titre': "Contrat d'hébergement — ${t(e['animal_nom'])}",
        'statut': 'brouillon',
        'metadata': snapshot,
        if (clientUid != null) 'uid_acquereur': clientUid,
        if (clientProfileId != null) 'acquereur_profile_id': clientProfileId,
      }).select('token').single();
      return row['token']?.toString();
    } catch (err) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Contrat impossible : $err')));
      return null;
    }
  }

  Future<void> _genererContrat(Map<String, dynamic> e) async {
    final token = await _preparerContrat(e);
    if (token == null || !mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ContratSignaturePage(token: token)));
  }

  // ── Supprimer entrée ──────────────────────────────────────────────────────

  Future<void> _supprimerEntree(Map<String, dynamic> entree) async {
    final nom = entree['animal_nom']?.toString() ?? 'cet animal';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer cette entrée ?',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
        content: Text(
          'L\'entrée de $nom sera définitivement supprimée du registre.',
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey'))),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Colors.red.shade600,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer',
                style: TextStyle(fontFamily: 'Galey', color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      await _supa.from('pension_entrees').delete().eq('id', entree['id']);
      await _load();
    }
  }

  // ── Filtre ─────────────────────────────────────────────────────────────────

  Future<void> _openFilter() async {
    final especes = _entrees
        .map((e) => e['espece'] as String? ?? '')
        .where((s) => s.isNotEmpty)
        .toSet();

    String? tmpEspece = _filterEspece;
    String? tmpStatut = _filterStatut;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Container(
          decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
          padding: EdgeInsets.only(
              left: 20, right: 20, top: 12,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 28),
          child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(child: Container(width: 40, height: 4,
                decoration: BoxDecoration(color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 16),
            Row(children: [
              const Text('Filtrer',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 17)),
              const Spacer(),
              if (tmpEspece != null || tmpStatut != null)
                TextButton(
                  onPressed: () {
                    setSheet(() { tmpEspece = null; tmpStatut = null; });
                    setState(() { _filterEspece = null; _filterStatut = null; });
                  },
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  child: const Text('Réinitialiser',
                      style: TextStyle(fontFamily: 'Galey', color: _green)),
                ),
            ]),
            const SizedBox(height: 16),
            const Text('Espèce', style: TextStyle(fontFamily: 'Galey',
                fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF6F767B))),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _filterChip('Toutes', null, tmpEspece, (v) {
                setSheet(() => tmpEspece = v);
                setState(() => _filterEspece = v);
              }),
              for (final e in especes)
                _filterChip(_espLabel(e), e, tmpEspece, (v) {
                  setSheet(() => tmpEspece = v);
                  setState(() => _filterEspece = v);
                }),
            ]),
            const SizedBox(height: 18),
            const Text('Statut', style: TextStyle(fontFamily: 'Galey',
                fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF6F767B))),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              _filterChip('Tous', null, tmpStatut, (v) {
                setSheet(() => tmpStatut = v);
                setState(() => _filterStatut = v);
              }),
              _filterChip('En pension', 'en_pension', tmpStatut, (v) {
                setSheet(() => tmpStatut = v);
                setState(() => _filterStatut = v);
              }),
              _filterChip('Sortis', 'sorti', tmpStatut, (v) {
                setSheet(() => tmpStatut = v);
                setState(() => _filterStatut = v);
              }),
            ]),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
  }

  Widget _filterChip(String label, String? value, String? current,
      void Function(String?) onTap) {
    final sel = current == value;
    return GestureDetector(
      onTap: () => onTap(value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: sel ? _teal.withValues(alpha: 0.12) : Colors.transparent,
          border: Border.all(color: sel ? _teal : Colors.grey.shade300),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 12,
            color: sel ? _teal : Colors.black87,
            fontWeight: sel ? FontWeight.w600 : FontWeight.normal)),
      ),
    );
  }

  // ── Export PDF ─────────────────────────────────────────────────────────────

  Future<void> _exportPdf(List<Map<String, dynamic>> docs) async {
    final pdf     = pw.Document();
    final font    = await PdfGoogleFonts.robotoRegular();
    final fontBold = await PdfGoogleFonts.robotoBold();
    final fmt     = DateFormat('dd/MM/yyyy');
    final logo    = pw.MemoryImage(
        (await rootBundle.load('assets/Logo_petsmatch_fond_blanc.png'))
            .buffer.asUint8List());

    final headers = [
      'Nom', 'Espèce', 'Race', 'Puce', 'Client', 'Contact',
      'Date entrée', 'Sortie prévue', 'Sortie effective', 'Statut', 'Notes',
    ];

    String fmtIso(Map d, String key) {
      final iso = d[key] as String?;
      if (iso == null || iso.isEmpty) return '—';
      final dt = DateTime.tryParse(iso);
      return dt != null ? fmt.format(dt) : '—';
    }

    final rows = docs.map((d) => [
      d['animal_nom'] ?? '—',
      _espLabel(d['espece'] ?? ''),
      d['race']?.toString().isNotEmpty == true ? d['race'] : '—',
      d['puce']?.toString().isNotEmpty == true ? d['puce'] : '—',
      d['proprietaire_nom']?.toString().isNotEmpty == true ? d['proprietaire_nom'] : '—',
      d['proprietaire_contact']?.toString().isNotEmpty == true ? d['proprietaire_contact'] : '—',
      fmtIso(d, 'date_entree'),
      fmtIso(d, 'date_sortie_prevue'),
      fmtIso(d, 'date_sortie_effective'),
      d['statut'] == 'en_pension' ? 'En pension' : 'Sorti',
      d['notes']?.toString().isNotEmpty == true ? d['notes'] : '—',
    ]).toList();

    pdf.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(20),
      header: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Image(logo, width: 32, height: 32),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text('REGISTRE PENSION — ENTRÉES & SORTIES',
                style: pw.TextStyle(font: fontBold, fontSize: 11)),
            pw.Text('Édité le ${fmt.format(DateTime.now())}',
                style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey600)),
          ]),
        ]),
        pw.SizedBox(height: 8),
        pw.Divider(thickness: 0.5),
        pw.SizedBox(height: 4),
      ]),
      build: (ctx) => [
        pw.TableHelper.fromTextArray(
          headers: headers,
          data: rows,
          headerStyle: pw.TextStyle(font: fontBold, fontSize: 7, color: PdfColors.white),
          headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFF0C5C6C)),
          cellStyle: pw.TextStyle(font: font, fontSize: 6.5),
          cellAlignments: {for (var i = 0; i < headers.length; i++) i: pw.Alignment.centerLeft},
          rowDecoration: const pw.BoxDecoration(color: PdfColors.white),
          oddRowDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF5F5F5)),
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.3),
          cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          columnWidths: {
            0:  const pw.FlexColumnWidth(1.2),
            1:  const pw.FlexColumnWidth(0.8),
            2:  const pw.FlexColumnWidth(0.9),
            3:  const pw.FlexColumnWidth(1.0),
            4:  const pw.FlexColumnWidth(1.3),
            5:  const pw.FlexColumnWidth(1.1),
            6:  const pw.FlexColumnWidth(0.8),
            7:  const pw.FlexColumnWidth(0.8),
            8:  const pw.FlexColumnWidth(0.8),
            9:  const pw.FlexColumnWidth(0.7),
            10: const pw.FlexColumnWidth(1.5),
          },
        ),
      ],
    ));

    await Printing.layoutPdf(onLayout: (_) async => pdf.save());
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        title: const Text('Nos pensionnaires',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 17)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.print_outlined),
            tooltip: 'Feuille du jour',
            onPressed: () async {
              final p = await _supa.from('user_profiles').select('nom').eq('id', User_Info.activeProfileId).maybeSingle();
              await imprimerFeuilleJour(proUid: _uid, proProfileId: User_Info.activeProfileId,
                  date: _mouvement == 'arrivees' || _mouvement == 'departs' ? _jourMvt : DateTime.now(),
                  pensionNom: p?['nom']?.toString() ?? 'Pension');
            },
          ),
          IconButton(
            icon: const Icon(Icons.sensors_rounded),
            tooltip: 'Scanner une puce',
            onPressed: _scanChip,
          ),
          IconButton(
            icon: const Icon(Icons.keyboard_outlined),
            tooltip: 'Saisir la puce manuellement',
            onPressed: _enterChipManually,
          ),
          IconButton(
            icon: const Icon(Icons.picture_as_pdf_outlined),
            tooltip: 'Exporter PDF',
            onPressed: _entrees.isEmpty ? null : () => _exportPdf(filtered.isEmpty ? _entrees : filtered),
          ),
          Stack(alignment: Alignment.topRight, children: [
            IconButton(
              icon: const Icon(Icons.tune_outlined),
              onPressed: _openFilter,
            ),
            if (_activeFilters > 0)
              Positioned(top: 8, right: 8, child: Container(
                width: 16, height: 16,
                decoration: BoxDecoration(color: _green, shape: BoxShape.circle,
                    border: Border.all(color: _teal, width: 1.5)),
                child: Center(child: Text('$_activeFilters',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 9,
                        fontWeight: FontWeight.w700, color: Colors.white))),
              )),
          ]),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: _teal,
        onPressed: _openAjout,
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _teal))
          : Column(children: [
              _buildMouvements(),
              _buildAlertesFacturation(),
              Expanded(child: filtered.isEmpty
              ? _buildEmpty()
              : RefreshIndicator(
                  onRefresh: _load,
                  color: _teal,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
                    itemCount: filtered.length,
                    itemBuilder: (_, i) {
                      final e    = filtered[i];
                      final puce = (e['puce'] ?? '').toString().replaceAll(RegExp(r'[\s\-]'), '');
                      final animalId = (e['animal_id'] as String?) ?? _puceToAnimalId[puce];
                      return _PensionCard(
                        entree: e,
                        animalId: animalId,
                        photoUrl: _puceToPhotoUrl[puce],
                        onTap: () => _openEdit(e),
                        onLongPress: () => _supprimerEntree(e),
                        onContrat: () => _genererContrat(e),
                        onSignature: () => _genererContratSignature(e),
                        onEnvoyerLien: (animalId != null && (e['proprietaire_email']?.toString().isNotEmpty ?? false))
                            ? () => _envoyerLienReclamation(e, animalId)
                            : null,
                        onJournal: () => Navigator.push(context, MaterialPageRoute(
                          builder: (_) => PensionJournalPage(
                            animalId: animalId,
                            pensionEntreeId: e['id'] as String?,
                            animalNom: e['animal_nom']?.toString() ?? 'Animal',
                          ),
                        )),
                        onFicheTap: animalId != null ? () => Navigator.push(context, MaterialPageRoute(
                          builder: (_) => AnimalFichePensionPage(
                            animalId: animalId,
                            animalNom: e['animal_nom'] as String?,
                          ),
                        )) : null,
                        onArrivee: e['statut'] == 'en_pension' && e['arrivee_reelle_le'] == null
                            ? () => _enregistrerArrivee(e)
                            : null,
                        onSorti: e['statut'] == 'en_pension'
                            ? () => _marquerSorti(e)
                            : null,
                        // Facturation dispo dès l'entrée (acompte / réservation) :
                        // nuits estimées d'après la sortie prévue tant que le
                        // séjour n'est pas terminé.
                        onFacture: () => _genererFacture(e),
                        factureFaite: _entreesFacturees.contains(e['id'].toString()),
                        logementNom: _logementNoms[e['logement_id']?.toString()],
                        contratStatut: _contrats[e['id'].toString()],
                        onLogement: e['statut'] == 'en_pension' ? () => _changerLogement(e) : null,
                      );
                    },
                  ),
                ),
              ),
            ]),
    );
  }

  // Filtre des mouvements du jour : arrivées / départs, date au choix.
  Widget _buildMouvements() {
    final now = DateTime.now();
    final estAujourdhui = DateUtils.isSameDay(_jourMvt, now);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _filterChip('Tous les séjours', null, _mouvement, (v) => setState(() => _mouvement = v)),
        _filterChip('Arrivées à enregistrer', 'a_enregistrer', _mouvement, (v) => setState(() => _mouvement = v)),
        _filterChip('Présents', 'presents', _mouvement, (v) => setState(() => _mouvement = v)),
        _filterChip('Arrivées', 'arrivees', _mouvement, (v) => setState(() => _mouvement = v)),
        _filterChip('Départs', 'departs', _mouvement, (v) => setState(() => _mouvement = v)),
        if (_mouvement == 'arrivees' || _mouvement == 'departs')
          OutlinedButton.icon(
            onPressed: () async {
              final d = await showDatePicker(context: context, initialDate: _jourMvt,
                  firstDate: DateTime(now.year - 2), lastDate: DateTime(now.year + 2), locale: const Locale('fr', 'FR'));
              if (d != null) setState(() => _jourMvt = d);
            },
            icon: const Icon(Icons.event_outlined, size: 16),
            label: Text(estAujourdhui ? "Aujourd'hui" : DateFormat('EEE d MMM', 'fr_FR').format(_jourMvt),
                style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
            style: OutlinedButton.styleFrom(foregroundColor: _teal, visualDensity: VisualDensity.compact,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
          ),
      ]),
    );
  }

  // Bandeau d'alerte facturation — séjours terminés non facturés + clients
  // débiteurs (facture envoyée non payée depuis >15 jours).
  Widget _buildAlertesFacturation() {
    final nonFactures = _sejoursNonFactures;
    if (nonFactures.isEmpty && _debiteurs.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.orange.shade200),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (nonFactures.isNotEmpty)
          Row(children: [
            Icon(Icons.receipt_long_outlined, size: 16, color: Colors.orange.shade800),
            const SizedBox(width: 8),
            Expanded(child: Text(
                '${nonFactures.length} séjour(s) terminé(s) non facturé(s)',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12.5,
                    fontWeight: FontWeight.w600, color: Colors.orange.shade900))),
          ]),
        if (nonFactures.isNotEmpty && _debiteurs.isNotEmpty) const SizedBox(height: 6),
        if (_debiteurs.isNotEmpty)
          InkWell(
            onTap: _showFacturesImpayees,
            child: Row(children: [
              Icon(Icons.warning_amber_rounded, size: 16, color: Colors.red.shade700),
              const SizedBox(width: 8),
              Expanded(child: Text(
                  '${_debiteurs.length} facture(s) impayée(s) depuis plus de 15 jours',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12.5,
                      fontWeight: FontWeight.w600, color: Colors.red.shade800))),
              Icon(Icons.chevron_right, size: 18, color: Colors.red.shade700),
            ]),
          ),
      ]),
    );
  }

  Future<void> _marquerFacturePayee(String factureId, {String table = 'pension_factures'}) async {
    await _supa.from(table).update(table == 'factures'
        ? {'statut': 'payee'}
        : {'statut': 'payee', 'date_paiement': DateTime.now().toIso8601String()},
    ).eq('id', factureId);
    if (mounted) Navigator.pop(context);
    _load();
  }

  Future<void> _showFacturesImpayees() async {
    // Toutes les factures non payées (pas seulement celles >15j du bandeau),
    // anciennes (pension_factures) + nouvelles (factures, moteur commun) —
    // normalisées vers un même affichage.
    final pid = User_Info.activeProfileId;
    List<Map<String, dynamic>> impayees = [];
    try {
      final rowsLegacy = await _supa.from('pension_factures').select()
          .eq('pro_uid', _uid).eq('pro_profile_id', pid).eq('statut', 'envoyee')
          .order('date_envoi');
      final rowsNew = await _supa.from('factures').select()
          .eq('profile_id', pid).inFilter('statut', ['emise', 'partiellement_payee'])
          .not('source_pension_entree_id', 'is', null)
          .order('created_at');
      impayees = [
        ...List<Map<String, dynamic>>.from(rowsLegacy as List).map((f) => {
              'id': f['id'], '_table': 'pension_factures',
              'nom': '${f['animal_nom'] ?? ''} — ${f['proprietaire_nom'] ?? ''}',
              'montant': (f['montant'] as num?)?.toDouble() ?? 0,
              'date': f['date_envoi'],
            }),
        ...List<Map<String, dynamic>>.from(rowsNew as List).map((f) => {
              'id': f['id'], '_table': 'factures',
              'nom': '${f['prenom_client'] ?? ''} ${f['nom_client'] ?? ''}'.trim(),
              // Reste à payer (règlements partiels déduits).
              'montant': ((f['total_ttc'] as num?)?.toDouble() ?? 0) - ((f['montant_regle'] as num?)?.toDouble() ?? 0),
              'date': f['date_facture'] ?? f['created_at'],
            }),
      ];
    } catch (_) {}
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 10),
          Center(child: Container(width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('Factures impayées (${impayees.length})',
                style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          ),
          Flexible(
            child: impayees.isEmpty
                ? Padding(padding: const EdgeInsets.all(24),
                    child: Text('Aucune facture impayée.',
                        style: TextStyle(fontFamily: 'Galey', color: Colors.grey.shade400)))
                : ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: impayees.length,
                    itemBuilder: (_, i) {
                      final f = impayees[i];
                      final dEnvoi = DateTime.tryParse(f['date']?.toString() ?? '')?.toLocal();
                      final montant = (f['montant'] as num?)?.toDouble() ?? 0;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: const Color(0xFFF8F8F6), borderRadius: BorderRadius.circular(12)),
                        child: Row(children: [
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text((f['nom'] ?? '').toString(),
                                style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
                            const SizedBox(height: 2),
                            Text(
                                '${montant.toStringAsFixed(2)} € · envoyée le ${dEnvoi != null ? "${dEnvoi.day.toString().padLeft(2, "0")}/${dEnvoi.month.toString().padLeft(2, "0")}/${dEnvoi.year}" : "?"}',
                                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
                          ])),
                          TextButton.icon(
                            onPressed: () => _marquerFacturePayee(f['id'].toString(),
                                table: (f['_table'] ?? 'pension_factures').toString()),
                            icon: const Icon(Icons.check_circle_outline, size: 18, color: Color(0xFF6E9E57)),
                            label: const Text('Marquer payée',
                                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, color: Color(0xFF6E9E57))),
                          ),
                        ]),
                      );
                    },
                  ),
          ),
          SizedBox(height: MediaQuery.of(context).padding.bottom + 12),
        ]),
      ),
    );
  }

  Widget _buildEmpty() => Center(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.pets, size: 56, color: Colors.grey.shade300),
      const SizedBox(height: 12),
      const Text('Aucun animal dans le registre',
          style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600,
              fontSize: 15, color: Color(0xFF1F2A2E))),
      const SizedBox(height: 4),
      Text('Scannez une puce ou ajoutez manuellement\nvia le bouton +',
          textAlign: TextAlign.center,
          style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade400)),
    ]),
  );

  /// Logement du séjour : seuls ceux qui acceptent l'espèce de l'animal.
  Future<void> _changerLogement(Map<String, dynamic> e) async {
    final proposes = [for (final l in _logementsListe)
      if (logementAccepteEspece(l['especes'] as List?, e['espece']?.toString()) || l['id'].toString() == e['logement_id']?.toString()) l];
    if (proposes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Aucun logement n'accepte cette espèce : cochez-la dans Chenil / logements.")));
      return;
    }
    final choix = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text('Logement de ${e['animal_nom'] ?? "l'animal"}', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16))),
        for (final l in proposes)
          ListTile(
            title: Text(l['nom']?.toString() ?? 'Logement', style: const TextStyle(fontFamily: 'Galey')),
            trailing: l['id'].toString() == e['logement_id']?.toString() ? const Icon(Icons.check, color: _teal) : null,
            onTap: () => Navigator.pop(ctx, l['id'].toString()),
          ),
        ListTile(
          title: const Text('Sans logement attribué', style: TextStyle(fontFamily: 'Galey', color: Colors.grey)),
          onTap: () => Navigator.pop(ctx, ''),
        ),
      ])),
    );
    if (choix == null) return;
    // Logement complet sur les dates du séjour : avertir avant de surbooker.
    if (!mounted || !await confirmerLogementLibre(context, choix, e, exclure: [e['id'].toString()])) return;
    try {
      await _supa.from('pension_entrees').update({'logement_id': choix.isEmpty ? null : choix}).eq('id', e['id'].toString());
      // Protocoles du séjour : tâches à venir sur le nouveau logement.
      await changerLogementSejour([e['id'].toString()]);
      await _load();
    } catch (err) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Logement non enregistré : $err')));
    }
  }

  Future<void> _genererFacture(Map<String, dynamic> entree) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PensionFacturationSheet(entree: entree),
    );
  }

  Future<void> _openAjout() async {
    final prefill = await pickAnimalForAdmission(context);
    if (prefill == null || !mounted) return;
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      isDismissible: true,
      enableDrag: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PensionEntreeSheet(
        initialNom: prefill['nom'] as String?,
        initialEspece: prefill['espece'] as String?,
        initialRace: prefill['race'] as String?,
        initialPuce: prefill['puce'] as String?,
        initialPhotoUrl: prefill['photoUrl'] as String?,
        initialAnimalId: prefill['animalId'] as String?,
        initialOwnerUid: prefill['ownerUid'] as String?,
        initialProprietaireNom: prefill['proprietaireNom'] as String?,
        initialProprietaireContact: prefill['proprietaireContact'] as String?,
        initialProprietaireEmail: prefill['proprietaireEmail'] as String?,
        initialProprietaireAdresse: prefill['proprietaireAdresse'] as String?,
      ),
    );
    if (added == true) _load();
  }

  Future<void> _openEdit(Map<String, dynamic> entree) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PensionEditSheet(entree: entree, supa: _supa),
    );
    _load();
  }
}

// ── Carte registre ─────────────────────────────────────────────────────────────

class _PensionCard extends StatelessWidget {
  final Map<String, dynamic> entree;
  final String? animalId;
  final String? photoUrl;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onFicheTap;
  final VoidCallback? onSorti;
  final VoidCallback? onArrivee;
  final VoidCallback? onContrat;
  final VoidCallback? onSignature;
  final VoidCallback? onFacture;
  final bool factureFaite;
  final VoidCallback? onEnvoyerLien;
  final VoidCallback? onJournal;
  final String? logementNom;
  /// État du contrat d'hébergement (null = pas encore fait).
  final String? contratStatut;
  /// Changer le logement attribué (logements de l'espèce).
  final VoidCallback? onLogement;

  static const _teal  = Color(0xFF0C5C6C);
  static const _green = Color(0xFF6E9E57);
  static const _purple = Color(0xFF7B5EA7);

  const _PensionCard({
    required this.entree,
    required this.onTap,
    this.animalId,
    this.photoUrl,
    this.onLongPress,
    this.onFicheTap,
    this.onSorti,
    this.onArrivee,
    this.onContrat,
    this.onSignature,
    this.onFacture,
    this.factureFaite = false,
    this.onEnvoyerLien,
    this.onJournal,
    this.logementNom,
    this.contratStatut,
    this.onLogement,
  });

  bool get _hasActions =>
      onSorti != null || onArrivee != null || onContrat != null || onSignature != null ||
      onFacture != null || onEnvoyerLien != null || onJournal != null;

  void _showActionsSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        Widget tile(IconData icon, String label, VoidCallback? cb, {Color? color}) {
          if (cb == null) return const SizedBox.shrink();
          return ListTile(
            leading: Icon(icon, color: color ?? _teal, size: 22),
            title: Text(label,
                style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600)),
            onTap: () { Navigator.pop(ctx); cb(); },
          );
        }
        return Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            top: false,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const SizedBox(height: 10),
              Container(width: 40, height: 4,
                  decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2))),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(entree['animal_nom']?.toString() ?? 'Actions',
                      style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
                ),
              ),
              const Divider(height: 1),
              // Dans l'ordre du séjour : arrivée (+ contrat), suivi, facture, sortie.
              tile(Icons.login_rounded, "Enregistrer l'arrivée", onArrivee, color: _green),
              tile(Icons.description_outlined, 'Contrat', onContrat, color: _purple),
              tile(Icons.draw_outlined, 'Signature en ligne', onSignature),
              tile(Icons.photo_camera_back_outlined, 'Journal', onJournal, color: _green),
              tile(Icons.link_rounded, 'Lien de réclamation', onEnvoyerLien, color: _purple),
              tile(
                factureFaite ? Icons.check_circle_outline : Icons.receipt_long_outlined,
                factureFaite ? 'Facturé — voir / refaire' : 'Facturer',
                onFacture,
                color: factureFaite ? _green : _teal,
              ),
              tile(Icons.logout_rounded, 'Enregistrer la sortie', onSorti),
              const SizedBox(height: 8),
            ]),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final nom          = '${entree['animal_nom'] ?? '—'}${entree['essai'] == true ? ' · essai' : ''}';
    final espece       = entree['espece']?.toString() ?? '';
    final race         = entree['race']?.toString() ?? '';
    final puce         = entree['puce']?.toString() ?? '';
    final client       = entree['proprietaire_nom']?.toString() ?? '';
    final contact      = entree['proprietaire_contact']?.toString() ?? '';
    final inPension    = entree['statut'] == 'en_pension';
    // Photo stockée à l'admission, sinon photo live depuis pension_acces
    final effectivePhotoUrl = (entree['photo_url'] as String?)?.isNotEmpty == true
        ? entree['photo_url'] as String : photoUrl;
    final fmt          = DateFormat('dd/MM/yyyy');

    String fmtIso(String? iso) {
      if (iso == null || iso.isEmpty) return '—';
      final dt = DateTime.tryParse(iso);
      return dt != null ? fmt.format(dt) : '—';
    }

    final bgColor = inPension ? const Color(0xFFE8F5E9) : const Color(0xFFE3F2FD);
    final statusColor = inPension ? _green : _teal;
    final statusLabel = inPension ? 'En pension' : 'Sorti';
    final statusIcon  = inPension ? Icons.home_outlined : Icons.logout_outlined;

    // Séjour en cours dont la date de sortie prévue est passée : à sortir.
    final sortiePrevue = DateTime.tryParse(entree['date_sortie_prevue']?.toString() ?? '');
    final enRetard = inPension && sortiePrevue != null &&
        sortiePrevue.isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day));

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 6, offset: const Offset(0, 2))],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Photo ou icône espèce
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: effectivePhotoUrl != null
                    ? CachedNetworkImage(
                        imageUrl: effectivePhotoUrl,
                        width: 52, height: 52,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Container(
                          width: 52, height: 52,
                          color: bgColor,
                          child: Center(child: _speciesIcon(espece, 22, statusColor)),
                        ),
                        errorWidget: (_, __, ___) => Container(
                          width: 52, height: 52,
                          color: bgColor,
                          child: Center(child: _speciesIcon(espece, 22, statusColor)),
                        ),
                      )
                    : Container(
                        width: 52, height: 52,
                        color: bgColor,
                        child: Center(child: _speciesIcon(espece, 22, statusColor)),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // Ligne 1: nom + badge statut
                Row(children: [
                  Expanded(child: Text(nom,
                      style: const TextStyle(fontFamily: 'Galey',
                          fontWeight: FontWeight.w700, fontSize: 14, color: Color(0xFF1F2A2E)),
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (enRetard)
                    Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(color: const Color(0xFFFDECEA), borderRadius: BorderRadius.circular(8)),
                      child: const Text('Sortie prévue dépassée',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 10,
                              fontWeight: FontWeight.w700, color: Color(0xFFC62828))),
                    ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(8)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(statusIcon, size: 10, color: statusColor),
                      const SizedBox(width: 3),
                      Text(statusLabel,
                          style: TextStyle(fontFamily: 'Galey', fontSize: 10,
                              fontWeight: FontWeight.w600, color: statusColor)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 3),
                // Espèce + race + puce
                Text(
                  [_espLabel(espece), if (race.isNotEmpty) race, if (puce.isNotEmpty) 'Puce $puce']
                      .where((s) => s.isNotEmpty).join(' · '),
                  style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500),
                ),
                const SizedBox(height: 4),
                // Client
                if (client.isNotEmpty)
                  Row(children: [
                    const Icon(Icons.person_outline, size: 11, color: Color(0xFF6F767B)),
                    const SizedBox(width: 3),
                    Expanded(child: Text(
                      [client, if (contact.isNotEmpty) contact].join(' · '),
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 11,
                          color: Color(0xFF6F767B)),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                    )),
                  ]),
                const SizedBox(height: 3),
                // Dates
                Row(children: [
                  _dateChip(Icons.login_outlined, 'Entrée',
                      fmtIso(entree['date_entree'] as String?)),
                  if (inPension && entree['date_sortie_prevue'] != null &&
                      entree['date_sortie_prevue'].toString().isNotEmpty) ...[
                    const SizedBox(width: 10),
                    _dateChip(Icons.event_outlined, 'Prévue',
                        fmtIso(entree['date_sortie_prevue'] as String?)),
                  ],
                  if (!inPension && entree['date_sortie_effective'] != null &&
                      entree['date_sortie_effective'].toString().isNotEmpty) ...[
                    const SizedBox(width: 10),
                    _dateChip(Icons.logout_outlined, 'Sorti le',
                        fmtIso(entree['date_sortie_effective'] as String?)),
                  ],
                ]),
                // Planning : heures prévues, hébergement souhaité, contrat, logement.
                if (inPension) ...[
                  const SizedBox(height: 6),
                  Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (entree['heure_arrivee_prevue'] != null && entree['arrivee_reelle_le'] == null)
                      Text('Arrivée prévue ${entree['heure_arrivee_prevue'].toString().replaceAll(':', 'h')}'
                          '${entree['duree_arrivee_min'] != null ? ' (${entree['duree_arrivee_min']} min)' : ''}',
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 11.5, fontWeight: FontWeight.w700, color: _teal)),
                    if (entree['heure_depart_prevue'] != null)
                      Text('Départ prévu ${entree['heure_depart_prevue'].toString().replaceAll(':', 'h')}'
                          '${entree['duree_depart_min'] != null ? ' (${entree['duree_depart_min']} min)' : ''}',
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 11.5, fontWeight: FontWeight.w700, color: _teal)),
                    if (RegExp(r'Hébergement souhaité : (box|pré)').firstMatch(entree['notes']?.toString() ?? '') case final m?)
                      Text('${m.group(1) == 'pré' ? 'Pré' : 'Box'} souhaité',
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Color(0xFF374151))),
                    Text(switch (contratStatut) {
                          null => 'Contrat à faire', 'signe' => 'Contrat signé', 'en_attente' => 'Contrat envoyé, à signer',
                          'partiellement_signe' => 'Contrat signé en partie (une signature manque)', _ => 'Contrat en brouillon' },
                        style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, fontWeight: FontWeight.w700,
                            color: contratStatut == 'signe' ? _green : contratStatut == null ? const Color(0xFFB3261E) : const Color(0xFFB45309))),
                    InkWell(
                      onTap: () async => imprimerFichesBox([entree['id'].toString()], 'Pension'),
                      child: const Text('Fiche box',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, fontWeight: FontWeight.w700, color: _teal, decoration: TextDecoration.underline)),
                    ),
                    if (onLogement != null)
                      InkWell(
                        onTap: onLogement,
                        child: Text((logementNom ?? '').isEmpty ? 'Attribuer un logement' : 'Changer de logement',
                            style: const TextStyle(fontFamily: 'Galey', fontSize: 11.5, fontWeight: FontWeight.w700, color: _teal, decoration: TextDecoration.underline)),
                      ),
                  ]),
                ],
                if ((logementNom ?? '').isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF5F6),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.meeting_room_outlined, size: 11, color: _teal),
                      const SizedBox(width: 4),
                      Text('Logement · ${logementNom!}',
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 10,
                              fontWeight: FontWeight.w600, color: _teal)),
                    ]),
                  ),
                ],
                if (entree['alimentation_sejour'] != null) ...[
                  const SizedBox(height: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0F5EC),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text('🌾 Alimentation séjour renseignée',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 10,
                            fontWeight: FontWeight.w600, color: Color(0xFF4d7a3c))),
                  ),
                ],
                // Menu Actions — regroupe journal / contrat / signature /
                // lien de réclamation / facturation / sortie sur un seul bouton.
                if (_hasActions) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      onPressed: () => _showActionsSheet(context),
                      icon: const Icon(Icons.more_horiz, size: 16),
                      label: const Text('Actions',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _teal,
                        side: const BorderSide(color: _teal),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                        minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ),
                ],
              ])),
              // Bouton voir fiche (si accès approuvé)
              if (onFicheTap != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: IconButton(
                    icon: const Icon(Icons.visibility_outlined, size: 18, color: Color(0xFF7B5EA7)),
                    onPressed: onFicheTap,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    tooltip: 'Voir la fiche',
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  static Widget _dateChip(IconData icon, String label, String value) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 10, color: const Color(0xFF6F767B)),
      const SizedBox(width: 3),
      Text('$label : $value',
          style: const TextStyle(fontFamily: 'Galey', fontSize: 10, color: Color(0xFF6F767B))),
    ],
  );
}

Widget _speciesIcon(String espece, double size, Color color) {
  const emojis = {
    'chien': '🐕', 'chat': '🐈', 'lapin': '🐇',
    'oiseau': '🦜', 'cheval': '🐴', 'nac': '🐹',
    'ovin': '🐑', 'caprin': '🐐', 'porcin': '🐷',
  };
  final emoji = emojis[espece];
  if (emoji != null) {
    return Text(emoji, style: TextStyle(fontSize: size));
  }
  return Icon(Icons.pets, size: size, color: color);
}

String _espLabel(String e) {
  const m = {
    'chien': 'Chien', 'chat': 'Chat', 'cheval': 'Cheval', 'lapin': 'Lapin',
    'ovin': 'Ovin', 'caprin': 'Caprin', 'porcin': 'Porcin', 'nac': 'NAC',
    'oiseau': 'Oiseau', 'autre': 'Autre',
  };
  return m[e] ?? e;
}

// ── Sheet édition entrée ───────────────────────────────────────────────────────

class PensionEditSheet extends StatefulWidget {
  final Map<String, dynamic> entree;
  final SupabaseClient supa;
  const PensionEditSheet({required this.entree, required this.supa});

  @override
  State<PensionEditSheet> createState() => PensionEditSheetState();
}

class PensionEditSheetState extends State<PensionEditSheet> {
  static const _teal  = Color(0xFF0C5C6C);
  static const _green = Color(0xFF6E9E57);

  late String  _statut;
  DateTime?    _dateEntree;
  DateTime?    _dateSortiePrevue;
  DateTime?    _dateSortieEff;
  late final TextEditingController _especeCtrl;
  late final TextEditingController _raceCtrl;
  late final TextEditingController _clientCtrl;
  late final TextEditingController _contactCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _notesCtrl;
  bool _saving = false;
  bool _linkingFiche = false;
  late bool _seul;
  Map<String, dynamic> _alimSejour = {};
  String? _animalId;
  String? _accessStatus; // null = pas de demande, 'pending' | 'active' | 'refused'
  bool _checkingAccess = false;
  final _fmt   = DateFormat('dd/MM/yyyy');

  @override
  void initState() {
    super.initState();
    final d = widget.entree;
    _statut           = d['statut'] as String? ?? 'en_pension';
    _dateEntree       = DateTime.tryParse(d['date_entree'] as String? ?? '');
    _dateSortiePrevue = DateTime.tryParse(d['date_sortie_prevue'] as String? ?? '');
    _dateSortieEff    = DateTime.tryParse(d['date_sortie_effective'] as String? ?? '');
    _especeCtrl  = TextEditingController(text: d['espece'] as String? ?? '');
    _raceCtrl    = TextEditingController(text: d['race'] as String? ?? '');
    _clientCtrl  = TextEditingController(text: d['proprietaire_nom'] as String? ?? '');
    _contactCtrl = TextEditingController(text: d['proprietaire_contact'] as String? ?? '');
    _emailCtrl   = TextEditingController(text: d['proprietaire_email'] as String? ?? '');
    _notesCtrl   = TextEditingController(text: d['notes'] as String? ?? '');
    _seul        = d['seul_dans_logement'] as bool? ?? false;
    _alimSejour  = alimSejourFromRaw(d['alimentation_sejour']);
    _animalId    = d['animal_id'] as String?;
    if (_animalId != null) _checkAccessStatus();
  }

  Future<void> _checkAccessStatus() async {
    setState(() => _checkingAccess = true);
    try {
      final pid = User_Info.activeProfileId;
      final row = await widget.supa.from('animal_access')
          .select('statut').eq('pro_profile_id', pid).eq('animal_id', _animalId!).maybeSingle();
      if (mounted) setState(() => _accessStatus = row?['statut'] as String?);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _checkingAccess = false);
    }
  }

  Future<void> _demanderAcces() async {
    if (_animalId == null) return;
    setState(() => _checkingAccess = true);
    try {
      final propRow = await widget.supa.from('animaux_proprietes')
          .select('uid_proprio').eq('animal_id', _animalId!)
          .filter('date_fin', 'is', null).order('date_debut', ascending: false)
          .limit(1).maybeSingle();
      final ownerUid = propRow?['uid_proprio'] as String?;
      if (ownerUid == null || ownerUid.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Propriétaire introuvable pour cet animal.', style: TextStyle(fontFamily: 'Galey'))));
        }
        return;
      }
      await _requestAccessTo(_animalId!, ownerUid);
      if (mounted) {
        setState(() => _accessStatus = 'pending');
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Demande d\'accès envoyée au propriétaire', style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: _green,
        ));
      }
    } finally {
      if (mounted) setState(() => _checkingAccess = false);
    }
  }

  Future<void> _retrouverViaPuce() async {
    final puce = widget.entree['puce']?.toString().trim() ?? '';
    if (puce.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Aucun numéro de puce enregistré pour ce séjour.', style: TextStyle(fontFamily: 'Galey'))));
      return;
    }
    setState(() => _linkingFiche = true);
    try {
      final prefill = await _lookupAnimalByChip(puce);
      if (prefill['animalId'] == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Aucun animal trouvé avec cette puce.', style: TextStyle(fontFamily: 'Galey'))));
        }
        return;
      }
      final update = <String, dynamic>{};
      final entreeAnimalNom = widget.entree['animal_nom']?.toString() ?? '';
      if (entreeAnimalNom.trim().isEmpty && (prefill['nom'] as String?)?.isNotEmpty == true) {
        update['animal_nom'] = prefill['nom'];
      }
      if (puce.isEmpty && (prefill['puce'] as String?)?.isNotEmpty == true) {
        update['puce'] = prefill['puce'];
      }
      setState(() {
        if (_especeCtrl.text.trim().isEmpty && (prefill['espece'] as String?)?.isNotEmpty == true) {
          _especeCtrl.text = prefill['espece'] as String;
          update['espece'] = _especeCtrl.text.trim().toLowerCase();
        }
        if (_raceCtrl.text.trim().isEmpty && (prefill['race'] as String?)?.isNotEmpty == true) {
          _raceCtrl.text = prefill['race'] as String;
          update['race'] = _raceCtrl.text.trim();
        }
        if (_clientCtrl.text.trim().isEmpty && (prefill['proprietaireNom'] as String?)?.isNotEmpty == true) {
          _clientCtrl.text = prefill['proprietaireNom'] as String;
          update['proprietaire_nom'] = _clientCtrl.text.trim();
        }
        if (_contactCtrl.text.trim().isEmpty && (prefill['proprietaireContact'] as String?)?.isNotEmpty == true) {
          _contactCtrl.text = prefill['proprietaireContact'] as String;
          update['proprietaire_contact'] = _contactCtrl.text.trim();
        }
        if (_emailCtrl.text.trim().isEmpty && (prefill['proprietaireEmail'] as String?)?.isNotEmpty == true) {
          _emailCtrl.text = prefill['proprietaireEmail'] as String;
          update['proprietaire_email'] = _emailCtrl.text.trim();
        }
        if (_animalId == null) {
          _animalId = prefill['animalId'] as String?;
          _accessStatus = null;
          if (_animalId != null) update['animal_id'] = _animalId;
        }
      });
      if (update.isNotEmpty) {
        await widget.supa.from('pension_entrees').update(update).eq('id', widget.entree['id']);
      }
      // Accorder/vérifier l'accès à la fiche, indépendamment des champs à
      // compléter (l'animal peut déjà être entièrement rempli en base sans
      // avoir jamais reçu l'accès).
      final ownerUid = prefill['ownerUid'] as String?;
      if (_animalId != null && ownerUid != null && ownerUid.isNotEmpty) {
        await _requestAccessTo(_animalId!, ownerUid);
        if (mounted) setState(() => _accessStatus = 'pending');
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Infos retrouvées via la puce', style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: _green,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Échec de l\'enregistrement : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
        ));
      }
    } finally {
      if (mounted) setState(() => _linkingFiche = false);
    }
  }

  Future<void> _linkFiche() async {
    final prefill = await pickAnimalForAdmission(context, allowSkip: false);
    if (prefill == null || !mounted) return;
    final animalId = prefill['animalId'] as String?;
    if (animalId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Aucun animal trouvé avec cette puce.', style: TextStyle(fontFamily: 'Galey'))));
      return;
    }
    setState(() => _linkingFiche = true);
    try {
      final update = <String, dynamic>{'animal_id': animalId};
      final entreeAnimalNom = widget.entree['animal_nom']?.toString() ?? '';
      if (entreeAnimalNom.trim().isEmpty && (prefill['nom'] as String?)?.isNotEmpty == true) update['animal_nom'] = prefill['nom'];
      final entreePuce = widget.entree['puce']?.toString() ?? '';
      if (entreePuce.trim().isEmpty && (prefill['puce'] as String?)?.isNotEmpty == true) update['puce'] = prefill['puce'];
      if ((prefill['espece'] as String?)?.isNotEmpty ?? false) update['espece'] = prefill['espece'];
      if ((prefill['race'] as String?)?.isNotEmpty ?? false) update['race'] = prefill['race'];
      if ((prefill['proprietaireNom'] as String?)?.isNotEmpty ?? false) update['proprietaire_nom'] = prefill['proprietaireNom'];
      if ((prefill['proprietaireContact'] as String?)?.isNotEmpty ?? false) update['proprietaire_contact'] = prefill['proprietaireContact'];
      if ((prefill['proprietaireEmail'] as String?)?.isNotEmpty ?? false) update['proprietaire_email'] = prefill['proprietaireEmail'];
      await widget.supa.from('pension_entrees').update(update).eq('id', widget.entree['id']);
      final ownerUid = prefill['ownerUid'] as String?;
      if (ownerUid != null && ownerUid.isNotEmpty) {
        await _requestAccessTo(animalId, ownerUid);
      }
      if (mounted) {
        setState(() {
          _animalId = animalId;
          _accessStatus = (ownerUid != null && ownerUid.isNotEmpty) ? 'pending' : null;
          if (update.containsKey('proprietaire_nom')) _clientCtrl.text = update['proprietaire_nom'] as String;
          if (update.containsKey('proprietaire_contact')) _contactCtrl.text = update['proprietaire_contact'] as String;
          if (update.containsKey('proprietaire_email')) _emailCtrl.text = update['proprietaire_email'] as String;
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Fiche rattachée — demande d\'accès envoyée au propriétaire', style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: _green,
        ));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erreur : $e')));
    } finally {
      if (mounted) setState(() => _linkingFiche = false);
    }
  }

  Future<void> _requestAccessTo(String animalId, String ownerUid) async {
    try {
      final pid = User_Info.activeProfileId;
      if (pid.isEmpty) return;
      // Profil du propriétaire — celui PRÉCIS lié via animaux_proprietes en
      // priorité (peut différer du profil principal du compte, ex: animal du
      // profil particulier d'un éleveur), sinon repli sur is_main.
      String? ownerProfileId;
      try {
        final propRow = await widget.supa.from('animaux_proprietes')
            .select('profile_id_proprio').eq('animal_id', animalId)
            .filter('date_fin', 'is', null).order('date_debut', ascending: false)
            .limit(1).maybeSingle();
        ownerProfileId = propRow?['profile_id_proprio'] as String?;
      } catch (_) {}
      if (ownerProfileId == null) {
        final ownerProfiles = await widget.supa.from('user_profiles_complet')
            .select('id, is_main').eq('uid', ownerUid) as List;
        ownerProfileId = ownerProfiles.isEmpty ? null : (ownerProfiles.firstWhere(
            (p) => (p as Map)['is_main'] == true, orElse: () => ownerProfiles.first) as Map)['id'] as String?;
      }
      if (ownerProfileId == null) return;
      final existing = await widget.supa.from('animal_access')
          .select('id, statut').eq('pro_profile_id', pid).eq('animal_id', animalId).maybeSingle();
      final pensionNom = User_Info.nameElevage.isNotEmpty
          ? User_Info.nameElevage : '${User_Info.firstname} ${User_Info.lastname}'.trim();
      final animalNom = widget.entree['animal_nom'] as String? ?? 'votre animal';
      // Demande d'accès en attente — pas de lecture avant validation du
      // propriétaire depuis sa fiche animal (dialog notification ou fiche).
      if (existing != null) {
        if (existing['statut'] == 'active' || existing['statut'] == 'pending') return;
        await widget.supa.from('animal_access').update({'statut': 'pending'}).eq('id', existing['id']);
      } else {
        await widget.supa.from('animal_access').insert({
          'pro_profile_id': pid, 'animal_id': animalId,
          'granted_by_profile_id': ownerProfileId,
          'permissions': ['read_basic', 'read_alimentation', 'read_sante', 'write_notes'],
          'statut': 'pending',
        });
      }
      await widget.supa.from('notifications').insert({
        'uid': ownerUid, 'type': 'pension_acces',
        'title': 'Demande d\'accès à la fiche de $animalNom',
        'body': '$pensionNom demande à consulter la fiche santé/alimentation de $animalNom (admission en pension). À valider depuis la fiche de l\'animal.',
        'profile_id': ownerProfileId,
        'data': {'pensionUid': FirebaseAuth.instance.currentUser?.uid, 'pensionNom': pensionNom, 'animalId': animalId},
        'read': false,
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _especeCtrl.dispose();
    _raceCtrl.dispose();
    _clientCtrl.dispose();
    _contactCtrl.dispose();
    _emailCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate(DateTime? current, ValueChanged<DateTime> cb,
      {bool allowFuture = false}) async {
    final d = await showDatePicker(
      context: context,
      initialDate: current ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: allowFuture
          ? DateTime.now().add(const Duration(days: 365))
          : DateTime.now(),
      builder: (ctx, child) => Theme(
        data: ThemeData.light()
            .copyWith(colorScheme: const ColorScheme.light(primary: _teal)),
        child: child!,
      ),
    );
    if (d != null) setState(() => cb(d));
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      // Un animal identifié (fiche rattachée) ne peut pas avoir deux séjours
      // en_pension aux dates qui se chevauchent — même pension (double
      // réservation) ou une autre.
      final animalId = widget.entree['animal_id'] as String?;
      if (_statut == 'en_pension' && animalId != null && _dateEntree != null) {
        final autres = await widget.supa.from('pension_entrees')
            .select('id, date_entree, date_sortie_prevue, date_sortie_effective')
            .eq('animal_id', animalId).eq('statut', 'en_pension')
            .neq('id', widget.entree['id']);
        final newStart = DateTime(_dateEntree!.year, _dateEntree!.month, _dateEntree!.day);
        final newEnd = _dateSortiePrevue != null
            ? DateTime(_dateSortiePrevue!.year, _dateSortiePrevue!.month, _dateSortiePrevue!.day)
            : DateTime(2100);
        final conflit = (autres as List).any((raw) {
          final a = raw as Map;
          final aStart = DateTime.tryParse(a['date_entree']?.toString() ?? '');
          if (aStart == null) return false;
          final aEndRaw = a['date_sortie_effective'] ?? a['date_sortie_prevue'];
          final aEnd = aEndRaw != null ? (DateTime.tryParse(aEndRaw.toString()) ?? DateTime(2100)) : DateTime(2100);
          return !newStart.isAfter(aEnd) && !aStart.isAfter(newEnd);
        });
        if (conflit) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('${widget.entree['animal_nom'] ?? 'Cet animal'} a déjà un séjour en pension sur ces dates. Vérifiez son autre réservation avant d\'enregistrer celle-ci.',
                  style: const TextStyle(fontFamily: 'Galey')),
              backgroundColor: Colors.red,
            ));
            setState(() => _saving = false);
          }
          return;
        }
      }

      await widget.supa.from('pension_entrees').update({
        'statut':                _statut,
        'espece':                _especeCtrl.text.trim().toLowerCase(),
        'race':                  _raceCtrl.text.trim(),
        'proprietaire_nom':      _clientCtrl.text.trim(),
        'proprietaire_contact':  _contactCtrl.text.trim(),
        'proprietaire_email':    _emailCtrl.text.trim(),
        'notes':                 _notesCtrl.text.trim(),
        'date_entree':           _dateEntree != null
            ? DateFormat('yyyy-MM-dd').format(_dateEntree!) : null,
        'date_sortie_prevue':    _dateSortiePrevue != null
            ? DateFormat('yyyy-MM-dd').format(_dateSortiePrevue!) : null,
        'date_sortie_effective': _statut == 'sorti' && _dateSortieEff != null
            ? DateFormat('yyyy-MM-dd').format(_dateSortieEff!) : null,
        'seul_dans_logement':    _seul,
        'alimentation_sejour':   pensionAlimentationSejourApplicable(_especeCtrl.text) && _alimSejour.isNotEmpty
            ? _alimSejour : null,
      }).eq('id', widget.entree['id']);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erreur : $e')));
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _delete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer ce séjour ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        content: const Text('Cette action est irréversible (annulation de la réservation).',
            style: TextStyle(fontFamily: 'Galey', fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Supprimer', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => _saving = true);
    try {
      await widget.supa.from('pension_entrees').delete().eq('id', widget.entree['id']);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erreur : $e')));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nom = widget.entree['animal_nom']?.toString() ?? '—';
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFF8F8F6),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.85,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, ctrl) => Column(children: [
          // Header
          Container(
            padding: const EdgeInsets.fromLTRB(20, 14, 16, 14),
            decoration: const BoxDecoration(
              color: _teal,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Row(children: [
              Container(width: 36, height: 4,
                  decoration: BoxDecoration(
                      color: Colors.white38, borderRadius: BorderRadius.circular(2))),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(nom, style: const TextStyle(fontFamily: 'Galey',
                    fontWeight: FontWeight.w700, fontSize: 16, color: Colors.white),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                const Text('Modifier l\'entrée',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.white70)),
              ])),
              if (_saving)
                const SizedBox(width: 20, height: 20,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
              else
                TextButton(
                  onPressed: _save,
                  child: const Text('Enregistrer',
                      style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                          color: Colors.white, fontSize: 14)),
                ),
            ]),
          ),
          Expanded(child: ListView(
            controller: ctrl,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
            children: [
              // Statut
              _sectionTitle('Statut'),
              const SizedBox(height: 10),
              _card([Row(children: [
                _statutChip('en_pension', 'En pension', _green),
                const SizedBox(width: 8),
                _statutChip('sorti', 'Sorti', _teal),
              ])]),
              const SizedBox(height: 16),

              // Animal
              _sectionTitle('Animal'),
              const SizedBox(height: 10),
              _card([
                _tf('Espèce', _especeCtrl),
                const SizedBox(height: 10),
                _tf('Race', _raceCtrl),
                if ((widget.entree['puce']?.toString().trim() ?? '').isNotEmpty) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _linkingFiche ? null : _retrouverViaPuce,
                      icon: _linkingFiche
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retrouver via la puce', style: TextStyle(fontFamily: 'Galey')),
                      style: OutlinedButton.styleFrom(foregroundColor: _teal, side: const BorderSide(color: _teal)),
                    ),
                  ),
                ],
              ]),
              const SizedBox(height: 16),

              // Fiche animal
              _sectionTitle('Fiche animal'),
              const SizedBox(height: 10),
              _card([
                if (_animalId != null) ...[
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.push(context, MaterialPageRoute(
                        builder: (_) => AnimalFichePensionPage(
                          animalId: _animalId!,
                          animalNom: widget.entree['animal_nom']?.toString(),
                        ),
                      )),
                      icon: const Icon(Icons.badge_outlined, size: 16),
                      label: const Text('Voir la fiche', style: TextStyle(fontFamily: 'Galey')),
                      style: OutlinedButton.styleFrom(foregroundColor: _teal, side: const BorderSide(color: _teal)),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_accessStatus == null && !_checkingAccess)
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _demanderAcces,
                        icon: const Icon(Icons.lock_open_outlined, size: 16),
                        label: const Text('Demander l\'accès à la fiche', style: TextStyle(fontFamily: 'Galey')),
                        style: OutlinedButton.styleFrom(foregroundColor: _green, side: const BorderSide(color: _green)),
                      ),
                    )
                  else if (_checkingAccess)
                    const Center(child: Padding(padding: EdgeInsets.symmetric(vertical: 8),
                        child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))))
                  else
                    Text(
                      _accessStatus == 'active' ? 'Accès accordé par le propriétaire'
                          : _accessStatus == 'pending' ? 'Demande d\'accès en attente'
                          : 'Accès refusé par le propriétaire',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500),
                    ),
                ] else ...[
                  Text('Aucune fiche rattachée à ce séjour.',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500)),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _linkingFiche ? null : _linkFiche,
                      icon: _linkingFiche
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.link_rounded, size: 16),
                      label: const Text('Rattacher une fiche (puce)', style: TextStyle(fontFamily: 'Galey')),
                      style: OutlinedButton.styleFrom(foregroundColor: _green, side: const BorderSide(color: _green)),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                CheckboxListTile(
                  value: _seul,
                  onChanged: (v) => setState(() => _seul = v ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  activeColor: _teal,
                  title: const Text('Animal doit être seul dans le logement',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 13)),
                ),
              ]),
              const SizedBox(height: 16),

              // Client
              _sectionTitle('Propriétaire / Client'),
              const SizedBox(height: 10),
              _card([
                _tf('Nom du propriétaire', _clientCtrl),
                const SizedBox(height: 10),
                _tf('Téléphone', _contactCtrl,
                    keyboardType: TextInputType.phone),
                const SizedBox(height: 10),
                _tf('Email', _emailCtrl,
                    keyboardType: TextInputType.emailAddress),
              ]),
              const SizedBox(height: 16),

              // Dates
              _sectionTitle('Séjour'),
              const SizedBox(height: 10),
              _card([
                _datePicker('Date d\'entrée', _dateEntree,
                    (d) => _dateEntree = d, allowFuture: false),
                const SizedBox(height: 10),
                _datePicker('Sortie prévue', _dateSortiePrevue,
                    (d) => _dateSortiePrevue = d, allowFuture: true),
                if (_statut == 'sorti') ...[
                  const SizedBox(height: 10),
                  _datePicker('Sortie effective', _dateSortieEff,
                      (d) => _dateSortieEff = d, allowFuture: false),
                ],
              ]),
              const SizedBox(height: 16),

              // Notes
              _sectionTitle('Notes'),
              const SizedBox(height: 10),
              _card([_tf('Consignes, médicaments, comportement…', _notesCtrl,
                  maxLines: 3)]),

              if (pensionAlimentationSejourApplicable(_especeCtrl.text)) ...[
                const SizedBox(height: 12),
                AlimentationSejourFields(
                  initial: _alimSejour,
                  onChanged: (m) => _alimSejour = m,
                ),
              ],
              const SizedBox(height: 20),

              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _green,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(width: 20, height: 20,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Text('Enregistrer',
                          style: TextStyle(fontFamily: 'Galey',
                              fontWeight: FontWeight.w700, fontSize: 15, color: Colors.white)),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _saving ? null : _delete,
                  icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                  label: const Text('Supprimer le séjour (annulation)',
                      style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, color: Colors.red)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.red),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
            ],
          )),
        ]),
      ),
    );
  }

  Widget _statutChip(String value, String label, Color color) {
    final active = _statut == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _statut = value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: active ? color : Colors.transparent,
            border: Border.all(color: active ? color : Colors.grey.shade300),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Center(child: Text(label,
              style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                  fontWeight: active ? FontWeight.w700 : FontWeight.normal,
                  color: active ? Colors.white : Colors.black87))),
        ),
      ),
    );
  }

  Widget _datePicker(String label, DateTime? value, ValueChanged<DateTime> cb,
      {bool allowFuture = false}) {
    return GestureDetector(
      onTap: () => _pickDate(value, cb, allowFuture: allowFuture),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          border: Border.all(color: value != null ? _teal : Colors.grey.shade300),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(children: [
          Icon(Icons.calendar_today_outlined, size: 15,
              color: value != null ? _teal : Colors.grey),
          const SizedBox(width: 10),
          Text(value != null ? _fmt.format(value) : label,
              style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                  color: value != null ? const Color(0xFF1F2A2E) : Colors.grey)),
        ]),
      ),
    );
  }

  Widget _tf(String label, TextEditingController ctrl,
      {TextInputType? keyboardType, int maxLines = 1}) =>
      TextFormField(
        controller: ctrl,
        keyboardType: keyboardType,
        maxLines: maxLines,
        style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFF6F767B)),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFE4E7E2))),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFE4E7E2))),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _teal, width: 1.5)),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          isDense: true,
        ),
      );

  static Widget _sectionTitle(String t) => Text(t,
      style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
          fontSize: 14, color: Color(0xFF1F2A2E)));

  static Widget _card(List<Widget> children) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      boxShadow: [BoxShadow(
          color: Colors.black.withValues(alpha: 0.04),
          blurRadius: 6, offset: const Offset(0, 2))],
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
  );
}

// ── Scan/saisie puce réutilisable (registre + planning) ─────────────────────

const _kChipTeal = Color(0xFF0C5C6C);

/// Propose Scanner / Saisir la puce / Sans puce, puis cherche l'animal
/// correspondant en base. Retourne les valeurs à préremplir dans
/// PensionEntreeSheet (map vide si "sans puce" ou animal non trouvé),
/// ou null si l'utilisateur annule le choix initial.
/// Mes clients (pm_mes_clients, profil actif uniquement) : fiche et coordonnées reprises.
/// Client sans fiche : la fiche sera créée à l'enregistrement du séjour.
Future<Map<String, dynamic>?> _choisirDansMesClients(BuildContext context) async {
  var liste = <Map<String, dynamic>>[];
  final pid = User_Info.activeProfileId;
  if (pid.isNotEmpty) {
    try {
      final rows = await Supabase.instance.client.rpc('pm_mes_clients', params: {'p_profile': pid});
      liste = [for (final r in rows as List) Map<String, dynamic>.from(r as Map)];
    } catch (_) {}
  }
  if (!context.mounted) return null;
  var q = '';
  final choisi = await showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
      final trouves = liste.where((c) =>
          '${c['animal_nom']} ${c['client_nom']} ${c['telephone']} ${c['identification']}'.toLowerCase().contains(q.toLowerCase())).take(30).toList();
      return Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            autofocus: true,
            onChanged: (v) => setSheet(() => q = v.trim()),
            style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
            decoration: InputDecoration(
              labelText: 'Animal, client, téléphone ou puce',
              labelStyle: const TextStyle(fontFamily: 'Galey'),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 8),
          if (trouves.isEmpty)
            const Padding(padding: EdgeInsets.all(16), child: Text('Aucun client trouvé.', style: TextStyle(fontFamily: 'Galey')))
          else
            Flexible(child: ListView(shrinkWrap: true, children: [
              for (final c in trouves) ListTile(
                title: Text((c['animal_nom'] ?? '').toString().isEmpty ? 'Animal' : c['animal_nom'].toString(),
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                subtitle: Text([c['client_nom'], c['telephone']].where((x) => (x ?? '').toString().isNotEmpty).join(' · '),
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
                onTap: () => Navigator.pop(ctx, c),
              ),
            ])),
        ]),
      );
    }),
  );
  if (choisi == null) return null;
  String? vide(dynamic v) => (v ?? '').toString().isEmpty ? null : v.toString();
  final animalId = vide(choisi['animal_id']);
  String? race;
  if (animalId != null) {
    try {
      final a = await Supabase.instance.client.from('animaux').select('race').eq('id', animalId).maybeSingle();
      race = vide(a?['race']);
    } catch (_) {}
  }
  return {
    'nom': vide(choisi['animal_nom']), 'espece': vide(choisi['espece']), 'race': race, 'puce': vide(choisi['identification']),
    'animalId': animalId, 'ownerUid': vide(choisi['client_uid']),
    'proprietaireNom': vide(choisi['client_nom']), 'proprietaireContact': vide(choisi['telephone']), 'proprietaireEmail': vide(choisi['email']),
  };
}

/// Saisie à corriger avant d'enregistrer un séjour (message affiché tel quel).
class _SaisieSejour implements Exception {
  final String message;
  const _SaisieSejour(this.message);
  @override
  String toString() => message;
}

Future<Map<String, dynamic>?> pickAnimalForAdmission(BuildContext context, {bool allowSkip = true}) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
          child: Align(alignment: Alignment.centerLeft, child: Text('Identifier l\'animal',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16))),
        ),
        if (allowSkip)
          ListTile(
            leading: const Icon(Icons.people_outline, color: _kChipTeal),
            title: const Text('Chercher dans mes clients', style: TextStyle(fontFamily: 'Galey')),
            onTap: () => Navigator.pop(ctx, 'clients'),
          ),
        ListTile(
          leading: const Icon(Icons.sensors_rounded, color: _kChipTeal),
          title: const Text('Scanner une puce', style: TextStyle(fontFamily: 'Galey')),
          onTap: () => Navigator.pop(ctx, 'scan'),
        ),
        ListTile(
          leading: const Icon(Icons.keyboard_outlined, color: _kChipTeal),
          title: const Text('Saisir le numéro de puce', style: TextStyle(fontFamily: 'Galey')),
          onTap: () => Navigator.pop(ctx, 'manual'),
        ),
        if (allowSkip)
          ListTile(
            leading: const Icon(Icons.edit_note_outlined, color: Colors.grey),
            title: const Text('Sans puce (saisie manuelle)', style: TextStyle(fontFamily: 'Galey')),
            onTap: () => Navigator.pop(ctx, 'skip'),
          ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (choice == null) return null;
  if (choice == 'skip') return {};
  if (choice == 'clients') return context.mounted ? _choisirDansMesClients(context) : null;

  String? chip;
  if (choice == 'scan') {
    chip = await ChipScannerService.showScanner(context);
  } else if (context.mounted) {
    final ctrl = TextEditingController();
    chip = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Saisir le numéro de puce',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 15, letterSpacing: 1.2),
          decoration: InputDecoration(
            hintText: '250 269 810 000 000',
            hintStyle: const TextStyle(fontFamily: 'Galey', color: Colors.grey),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: _kChipTeal, width: 1.5)),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _kChipTeal,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Rechercher', style: TextStyle(fontFamily: 'Galey')),
          ),
        ],
      ),
    );
    ctrl.dispose();
  }
  if (chip == null || chip.trim().isEmpty) return {};

  return _lookupAnimalByChip(chip.trim());
}

/// Fiche existante pour cette puce (une puce = un animal) : animal_id, nom,
/// espece, detenteur (particulier / eleveur / pro), a_vous, deja_lie,
/// owner_uid, owner_profile_id — sinon null.
Future<Map<String, dynamic>?> puceExistante(String puce) async {
  if (puce.replaceAll(RegExp(r'[^0-9A-Za-z]'), '').length < 6) return null;
  try {
    final pid = User_Info.activeProfileId;
    final r = await Supabase.instance.client.rpc('pm_puce_existante',
        params: {'p_identification': puce, 'p_profile': pid.isNotEmpty ? pid : null});
    final l = List<Map<String, dynamic>>.from(r as List);
    return l.isEmpty ? null : l.first;
  } catch (_) {
    return null;
  }
}

Future<Map<String, dynamic>> _lookupAnimalByChip(String chip) async {
  final supa = Supabase.instance.client;
  Map<String, dynamic>? found;
  String? ownerNom, ownerContact, ownerEmail, ownerAdresse, ownerUid;

  try {
    // Une puce = une fiche : recherche côté serveur (pm_puce_existante), sur
    // toutes les fiches — avant, seules les fiches lisibles par la pension
    // étaient parcourues (jusqu'à 2000, dans l'appli).
    String? ownerProfileId;
    final hit = await puceExistante(chip);
    if (hit != null) {
      final row = await supa.from('animaux')
          .select('id,nom,espece,race,identification,photo_url,uid_eleveur,uid_proprietaire')
          .eq('id', hit['animal_id'].toString()).maybeSingle();
      found = row != null
          ? Map<String, dynamic>.from(row)
          : {'id': hit['animal_id'], 'nom': hit['nom'], 'espece': hit['espece'], 'identification': chip};
      ownerUid = hit['owner_uid']?.toString();
      ownerProfileId = hit['owner_profile_id']?.toString();
    }
    if (found != null && hit?['detenteur'] != 'pro') {
      final animalId = found['id'] as String;
      // Propriétaire actuel = animaux_proprietes (source unique, date_fin IS NULL),
      // fallback sur uid_eleveur/uid_proprietaire si jamais peuplée pour cet animal.
      try {
        final propRow = await supa.from('animaux_proprietes')
            .select('uid_proprio, profile_id_proprio')
            .eq('animal_id', animalId)
            .filter('date_fin', 'is', null)
            .order('date_debut', ascending: false)
            .limit(1)
            .maybeSingle();
        ownerUid = (propRow?['uid_proprio'] as String?) ?? ownerUid ??
            (found['uid_eleveur'] ?? found['uid_proprietaire'])?.toString();
        ownerProfileId = (propRow?['profile_id_proprio'] as String?) ?? ownerProfileId;
      } catch (_) {
        ownerUid ??= (found['uid_eleveur'] ?? found['uid_proprietaire'])?.toString();
      }

      if (ownerUid != null && ownerUid.isNotEmpty) {
        try {
          // Supabase, pas Firestore (obsolète depuis la migration — documents
          // vides/périmés, ce qui laissait ces champs vides à l'admission).
          // Profil PRÉCIS lié via animaux_proprietes en priorité (un compte
          // peut avoir plusieurs profils — éleveur, particulier... — et le
          // profil "principal" n'est pas forcément celui qui possède cet
          // animal, ex: animal du profil particulier d'un éleveur).
          final d = ownerProfileId != null
              ? await supa.from('user_profiles_complet').select().eq('id', ownerProfileId).maybeSingle()
              : await supa.from('user_profiles_complet').select().eq('uid', ownerUid).eq('is_main', true).maybeSingle();
          if (d != null) {
            // Éleveur/pro → nom d'élevage + adresse pro en priorité, sinon nom perso.
            final nameElevage = d['nom'] as String?;
            final firstLast = [d['firstname'] as String? ?? '', d['lastname'] as String? ?? '']
                .where((s) => s.isNotEmpty).join(' ');
            ownerNom = (nameElevage != null && nameElevage.isNotEmpty) ? nameElevage : firstLast;

            // Un éleveur déclare son numéro professionnel sur numero_elevage,
            // distinct du numéro personnel éventuel sur phone.
            final profileType = d['profile_type'] as String?;
            final phone = d['phone'] as String?;
            final numeroElevage = d['numero_elevage'] as String?;
            ownerContact = profileType == 'eleveur'
                ? ((numeroElevage?.isNotEmpty ?? false) ? numeroElevage! : (phone ?? ''))
                : ((phone?.isNotEmpty ?? false) ? phone! : (numeroElevage ?? ''));
            // email : aucun équivalent fiable sur user_profiles, reste sur users.
            try {
              final userRow = await supa.from('users_complet').select('email').eq('uid', ownerUid).maybeSingle();
              ownerEmail = (userRow?['email'] as String?) ?? '';
            } catch (_) {}

            final ruePro   = d['rue_pro'] as String? ?? d['adress_elevage'] as String? ?? d['rue_elevage'] as String?;
            final cpPro    = d['code_postal_pro'] as String?;
            final villePro = d['ville_pro'] as String? ?? d['ville_elevage'] as String?;
            final rue      = ruePro ?? d['rue'] as String?;
            final cp       = cpPro ?? d['code_postal'] as String?;
            final ville    = villePro ?? d['ville'] as String?;
            ownerAdresse = [rue, [cp, ville].where((s) => (s ?? '').isNotEmpty).join(' ')]
                .where((s) => (s ?? '').isNotEmpty).join(', ');
          }
        } catch (_) {}
      }
    }
  } catch (_) {}

  return {
    'nom':                 found?['nom']?.toString(),
    'espece':              found?['espece']?.toString(),
    'race':                found?['race']?.toString(),
    'puce':                found?['identification']?.toString() ?? chip,
    'photoUrl':            found?['photo_url']?.toString(),
    'animalId':            found?['id']?.toString(),
    'ownerUid':            ownerUid,
    'proprietaireNom':     ownerNom,
    'proprietaireContact': ownerContact,
    'proprietaireEmail':   ownerEmail,
    'proprietaireAdresse': ownerAdresse,
  };
}

// ── Alimentation « pour ce séjour » (équidés / ferme) ─────────────────────────

const List<(String, String)> kAlimSejourFournisPar = [
  ('pension', 'Par la pension'),
  ('proprietaire', 'Par le propriétaire'),
  ('mixte', 'Partagée'),
];

String alimSejourFournisParLabel(String? v) => switch (v) {
      'pension' => 'Fournie par la pension',
      'proprietaire' => 'Fournie par le propriétaire',
      'mixte' => 'Alimentation partagée',
      _ => '',
    };

/// Parse la valeur DB (Map JSONB ou String JSON) en Map.
Map<String, dynamic> alimSejourFromRaw(dynamic raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final d = jsonDecode(raw);
      if (d is Map) return Map<String, dynamic>.from(d);
    } catch (_) {}
  }
  return {};
}

/// Bloc éditable réutilisé par PensionEntreeSheet + PensionEditSheet.
/// `onChanged` reçoit le Map courant (vide si tous les champs sont vides).
class AlimentationSejourFields extends StatefulWidget {
  final Map<String, dynamic> initial;
  final ValueChanged<Map<String, dynamic>> onChanged;
  const AlimentationSejourFields({super.key, required this.initial, required this.onChanged});
  @override
  State<AlimentationSejourFields> createState() => _AlimentationSejourFieldsState();
}

class _AlimentationSejourFieldsState extends State<AlimentationSejourFields> {
  static const _teal = Color(0xFF0C5C6C);
  late String _fournisPar;
  late final TextEditingController _foin;
  late final TextEditingController _granules;
  late final TextEditingController _complements;
  late final TextEditingController _autres;
  late final TextEditingController _consignes;

  @override
  void initState() {
    super.initState();
    final d = widget.initial;
    _fournisPar  = (d['fournis_par'] as String?) ?? 'mixte';
    _foin        = TextEditingController(text: d['foin']?.toString() ?? '');
    _granules    = TextEditingController(text: d['granules']?.toString() ?? '');
    _complements = TextEditingController(text: d['complements']?.toString() ?? '');
    _autres      = TextEditingController(text: d['autres']?.toString() ?? '');
    _consignes   = TextEditingController(text: d['consignes']?.toString() ?? '');
  }

  @override
  void dispose() {
    _foin.dispose(); _granules.dispose(); _complements.dispose();
    _autres.dispose(); _consignes.dispose();
    super.dispose();
  }

  void _emit() {
    final m = <String, dynamic>{
      if (_foin.text.trim().isNotEmpty) 'foin': _foin.text.trim(),
      if (_granules.text.trim().isNotEmpty) 'granules': _granules.text.trim(),
      if (_complements.text.trim().isNotEmpty) 'complements': _complements.text.trim(),
      if (_autres.text.trim().isNotEmpty) 'autres': _autres.text.trim(),
      if (_consignes.text.trim().isNotEmpty) 'consignes': _consignes.text.trim(),
    };
    if (m.isNotEmpty) m['fournis_par'] = _fournisPar;
    widget.onChanged(m);
  }

  Widget _fld(String label, TextEditingController c) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: c,
          maxLines: 2,
          onChanged: (_) => _emit(),
          style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFF6F767B)),
            border: const OutlineInputBorder(),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 6, bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F8F5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE0E7DD)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('🌾  Alimentation pour ce séjour',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13, color: Color(0xFF1F2A2E))),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: kAlimSejourFournisPar.map((o) {
          final active = _fournisPar == o.$1;
          return GestureDetector(
            onTap: () { setState(() => _fournisPar = o.$1); _emit(); },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: active ? _teal : Colors.white,
                border: Border.all(color: active ? _teal : Colors.grey.shade300),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(o.$2, style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                  color: active ? Colors.white : Colors.black87)),
            ),
          );
        }).toList()),
        const SizedBox(height: 12),
        _fld('Foin (type / quantité / fréquence)', _foin),
        _fld('Granulés / concentrés (marque, dose, nb de repas)', _granules),
        _fld('Compléments (CMV, huile, électrolytes…)', _complements),
        _fld('Autres (carottes, mash…)', _autres),
        _fld('Consignes de distribution / horaires', _consignes),
      ]),
    );
  }
}

// ── Sheet ajout nouvelle entrée ────────────────────────────────────────────────

class PensionEntreeSheet extends StatefulWidget {
  final String? initialNom;
  final String? initialEspece;
  final String? initialRace;
  final String? initialPuce;
  final String? initialProprietaireNom;
  final String? initialProprietaireContact;
  final String? initialProprietaireEmail;
  final String? initialProprietaireAdresse;
  final String? initialPhotoUrl;
  final String? initialAnimalId;   // passé depuis le scan pour éviter une 2e recherche
  final String? initialOwnerUid;   // passé depuis le scan pour la notif directe
  final String? initialLogementId; // passé depuis le planning — assigne directement le logement
  final DateTime? initialDateEntree; // passé depuis le planning — jour cliqué

  const PensionEntreeSheet({
    this.initialNom,
    this.initialEspece,
    this.initialRace,
    this.initialPuce,
    this.initialProprietaireNom,
    this.initialProprietaireContact,
    this.initialProprietaireEmail,
    this.initialProprietaireAdresse,
    this.initialPhotoUrl,
    this.initialAnimalId,
    this.initialOwnerUid,
    this.initialLogementId,
    this.initialDateEntree,
  });

  @override
  State<PensionEntreeSheet> createState() => _PensionEntreeSheetState();
}

class _PensionEntreeSheetState extends State<PensionEntreeSheet> {
  static const _teal = Color(0xFF0C5C6C);
  final _formKey = GlobalKey<FormState>();
  final _supa    = Supabase.instance.client;

  late final TextEditingController _nomCtrl;
  late final TextEditingController _especeCtrl;
  late final TextEditingController _raceCtrl;
  late final TextEditingController _puceCtrl;
  late final TextEditingController _clientCtrl;
  late final TextEditingController _contactCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _adresseCtrl;
  final _notesCtrl    = TextEditingController();
  DateTime _dateEntree = DateTime.now();
  DateTime? _dateSortiePrevue;
  bool _seul = false;
  String? _logementId;
  Map<String, dynamic> _alimSejour = {};
  List<Map<String, dynamic>> _logements = [];
  // Séjours non sortis assignés à un logement, avec leurs dates.
  List<Map<String, dynamic>> _occupants = [];
  bool _loadingLogements = true;

  @override
  void initState() {
    super.initState();
    _nomCtrl    = TextEditingController(text: widget.initialNom ?? '');
    _especeCtrl = TextEditingController(text: widget.initialEspece ?? '');
    _raceCtrl   = TextEditingController(text: widget.initialRace ?? '');
    _puceCtrl   = TextEditingController(text: widget.initialPuce ?? '');
    _clientCtrl  = TextEditingController(text: widget.initialProprietaireNom ?? '');
    _contactCtrl = TextEditingController(text: widget.initialProprietaireContact ?? '');
    _emailCtrl   = TextEditingController(text: widget.initialProprietaireEmail ?? '');
    _adresseCtrl = TextEditingController(text: widget.initialProprietaireAdresse ?? '');
    if (widget.initialDateEntree != null) _dateEntree = widget.initialDateEntree!;
    _logementId = widget.initialLogementId;
    _loadLogements();
  }
  bool _saving = false;

  Future<void> _loadLogements() async {
    try {
      final results = await Future.wait([
        _supa.from('enclos_chenil').select('id, nom, type, capacite, especes').eq('uid_eleveur', _uid).order('nom'),
        _supa.from('pension_entrees')
            .select('id, logement_id, date_entree, date_sortie_prevue, date_sortie_effective')
            .eq('pro_uid', _uid).neq('statut', 'sorti').not('logement_id', 'is', null),
      ]);
      if (mounted) setState(() {
        _logements  = List<Map<String, dynamic>>.from(results[0] as List);
        _occupants  = List<Map<String, dynamic>>.from(results[1] as List);
        _loadingLogements = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingLogements = false);
    }
  }

  /// Occupation du logement sur la période demandée (chevauchement de dates).
  int _occupationPeriode(String logementId) {
    final reqStart = DateTime(_dateEntree.year, _dateEntree.month, _dateEntree.day);
    final reqEnd = _dateSortiePrevue != null
        ? DateTime(_dateSortiePrevue!.year, _dateSortiePrevue!.month, _dateSortiePrevue!.day)
        : DateTime(2100);
    var n = 0;
    for (final o in _occupants) {
      if (o['logement_id'] != logementId) continue;
      final oStart = DateTime.tryParse(o['date_entree']?.toString() ?? '') ?? DateTime(1900);
      final oEnd = DateTime.tryParse(o['date_sortie_effective']?.toString() ?? '')
          ?? DateTime.tryParse(o['date_sortie_prevue']?.toString() ?? '')
          ?? DateTime(2100);
      if (oStart.isBefore(reqEnd) && oEnd.isAfter(reqStart)) n++;
    }
    return n;
  }

  static String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void dispose() {
    _nomCtrl.dispose(); _especeCtrl.dispose(); _raceCtrl.dispose();
    _puceCtrl.dispose(); _clientCtrl.dispose(); _contactCtrl.dispose();
    _emailCtrl.dispose(); _notesCtrl.dispose(); _adresseCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate(bool isEntree) async {
    final initial = isEntree ? _dateEntree
        : (_dateSortiePrevue ?? DateTime.now().add(const Duration(days: 3)));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      builder: (ctx, child) => Theme(
        data: ThemeData.light()
            .copyWith(colorScheme: const ColorScheme.light(primary: _teal)),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isEntree) _dateEntree = picked;
      else _dateSortiePrevue = picked;
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    _formKey.currentState!.save();
    setState(() => _saving = true);
    try {
      // Animal inconnu (pas trouvé via scan/recherche) → on crée sa fiche
      // complète en base tout de suite, même sans compte propriétaire.
      // uid_eleveur = la pension (gestionnaire actuel), owner_uid sera
      // renseigné si le propriétaire réclame la fiche plus tard.
      String? animalId = widget.initialAnimalId;
      // Une puce = une fiche : puce déjà enregistrée → on réutilise sa fiche.
      // Créée par un autre pro → rattachement « identité seule » (son carnet et
      // ses documents restent privés) ; propriétaire / éleveur → demande
      // d'accès au carnet plus bas.
      final pid = User_Info.activeProfileId;
      final hit = await puceExistante(_puceCtrl.text.trim());
      if (hit != null) animalId ??= hit['animal_id']?.toString();
      // Nouveau séjour : e-mail obligatoire, sauf propriétaire déjà sur PetsMatch (ses
      // coordonnées restent privées). C'est lui qui permet au client de récupérer la fiche.
      final courriel = _emailCtrl.text.trim();
      if (courriel.isNotEmpty && !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(courriel)) {
        throw const _SaisieSejour('Adresse e-mail du propriétaire invalide.');
      }
      if (courriel.isEmpty) {
        final fiche = animalId == null ? null : await _supa.from('animaux')
            .select('uid_proprietaire, uid_eleveur, cree_par_pro_profile_id, client_clinique_id').eq('id', animalId).maybeSingle();
        final compte = fiche != null ? proprietaireFiche(fiche)
            : (hit?['owner_uid']?.toString() ?? widget.initialOwnerUid);
        if ((compte ?? '').isEmpty) {
          throw const _SaisieSejour('E-mail du propriétaire obligatoire : il lui permettra de récupérer la fiche en créant son compte.');
        }
      }
      final detenteur = hit?['detenteur']?.toString();
      final dejaSuivi = hit?['a_vous'] == true || hit?['deja_lie'] == true;
      if (hit != null && detenteur == 'pro' && !dejaSuivi && pid.isNotEmpty) {
        await _supa.rpc('pm_rattacher_fiche_pro', params: {
          'p_profile': pid,
          'p_animal': animalId,
          'p_client_id': null,
          'p_client': _clientCtrl.text.trim().isEmpty ? null : {
            'nom': _clientCtrl.text.trim(), 'telephone': _contactCtrl.text.trim(),
            'email': _emailCtrl.text.trim(), 'adresse': _adresseCtrl.text.trim(),
          },
        });
      }
      final justCreatedFiche = animalId == null && _nomCtrl.text.trim().isNotEmpty;
      if (justCreatedFiche) {
        animalId = DateTime.now().millisecondsSinceEpoch.toString();
        await _supa.from('animaux').insert({
          'id':            animalId,
          'uid_eleveur':   _uid,
          'nom':           _nomCtrl.text.trim(),
          'espece':        _especeCtrl.text.trim().toLowerCase(),
          'race':          _raceCtrl.text.trim(),
          'identification': _puceCtrl.text.trim(),
          if (widget.initialPhotoUrl != null) 'photo_url': widget.initialPhotoUrl,
          'statut': 'present',
          // Fiche créée par la pension pour un client sans appli, sur CE profil.
          if (pid.isNotEmpty) 'profile_id': pid,
          if (pid.isNotEmpty) 'cree_par_pro_profile_id': pid,
        });
      }

      // Un animal identifié (fiche rattachée) ne peut pas avoir deux séjours
      // en_pension aux dates qui se chevauchent — même pension (double
      // réservation) ou une autre.
      if (!justCreatedFiche && animalId != null) {
        final autres = await _supa.from('pension_entrees')
            .select('id, date_entree, date_sortie_prevue, date_sortie_effective')
            .eq('animal_id', animalId).eq('statut', 'en_pension');
        final newStart = DateTime(_dateEntree.year, _dateEntree.month, _dateEntree.day);
        final newEnd = _dateSortiePrevue != null
            ? DateTime(_dateSortiePrevue!.year, _dateSortiePrevue!.month, _dateSortiePrevue!.day)
            : DateTime(2100);
        final conflit = (autres as List).any((raw) {
          final a = raw as Map;
          final aStart = DateTime.tryParse(a['date_entree']?.toString() ?? '');
          if (aStart == null) return false;
          final aEndRaw = a['date_sortie_effective'] ?? a['date_sortie_prevue'];
          final aEnd = aEndRaw != null ? (DateTime.tryParse(aEndRaw.toString()) ?? DateTime(2100)) : DateTime(2100);
          return !newStart.isAfter(aEnd) && !aStart.isAfter(newEnd);
        });
        if (conflit) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('${_nomCtrl.text.trim()} a déjà un séjour en pension sur ces dates. Vérifiez son autre réservation avant d\'enregistrer celle-ci.',
                  style: const TextStyle(fontFamily: 'Galey')),
              backgroundColor: Colors.red,
            ));
            setState(() => _saving = false);
          }
          return;
        }
      }

      await _supa.from('pension_entrees').insert({
        'pro_uid':              _uid,
        'pro_profile_id':       User_Info.activeProfileId,
        'animal_id':            animalId,
        'animal_nom':           _nomCtrl.text.trim(),
        'espece':               _especeCtrl.text.trim().toLowerCase(),
        'race':                 _raceCtrl.text.trim(),
        'puce':                 _puceCtrl.text.trim(),
        'proprietaire_nom':     _clientCtrl.text.trim(),
        'proprietaire_contact': _contactCtrl.text.trim(),
        'proprietaire_email':   _emailCtrl.text.trim(),
        'proprietaire_adresse': _adresseCtrl.text.trim(),
        if (widget.initialPhotoUrl != null) 'photo_url': widget.initialPhotoUrl,
        'logement_id': _logementId,
        'seul_dans_logement':   _seul,
        'date_entree':          DateFormat('yyyy-MM-dd').format(_dateEntree),
        if (_dateSortiePrevue != null)
          'date_sortie_prevue': DateFormat('yyyy-MM-dd').format(_dateSortiePrevue!),
        'notes':   _notesCtrl.text.trim(),
        if (pensionAlimentationSejourApplicable(_especeCtrl.text) && _alimSejour.isNotEmpty)
          'alimentation_sejour': _alimSejour,
        'statut':  'en_pension',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });

      // Demande d'accès à la fiche en parallèle (silencieux si déjà accordé)
      // — inutile si on vient de créer la fiche nous-mêmes (on est déjà gestionnaire)
      if (!justCreatedFiche && detenteur != 'pro' && !dejaSuivi) {
        _requestFicheAcces(animalId: animalId, ownerUid: hit?['owner_uid']?.toString(),
            ownerProfileId: hit?['owner_profile_id']?.toString()).ignore();
      }

      if (mounted) Navigator.pop(context, true);
    } on PostgrestException catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
            e.code == '23505' || e.code == 'P0001' ? e.message : 'Erreur : ${e.message}')));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e is _SaisieSejour ? e.message : 'Erreur : $e')));
      }
    }
  }

  /// Demande d'accès au carnet envoyée au propriétaire (ou à l'éleveur) de la
  /// fiche trouvée par la puce (pm_puce_existante).
  Future<void> _requestFicheAcces({String? animalId, String? ownerUid, String? ownerProfileId}) async {
    try {
      animalId ??= widget.initialAnimalId;
      ownerUid ??= widget.initialOwnerUid;
      final String animalNom = _nomCtrl.text.trim();
      if (animalId == null || ownerUid == null || ownerUid.isEmpty) return;

      // Résoudre profile IDs — celui PRÉCIS lié via animaux_proprietes en
      // priorité (peut différer du profil is_main du compte propriétaire).
      final pid = User_Info.activeProfileId;
      try {
        final propRow = await _supa.from('animaux_proprietes')
            .select('profile_id_proprio').eq('animal_id', animalId)
            .filter('date_fin', 'is', null).order('date_debut', ascending: false)
            .limit(1).maybeSingle();
        ownerProfileId = propRow?['profile_id_proprio'] as String?;
      } catch (_) {}
      if (ownerProfileId == null) {
        final ownerProfile = await _supa.from('user_profiles_complet')
            .select('id').eq('uid', ownerUid).eq('is_main', true).maybeSingle();
        ownerProfileId = ownerProfile?['id'] as String?;
      }
      if (pid.isEmpty || ownerProfileId == null) return;

      // Vérifier si accès déjà existant
      final existing = await _supa.from('animal_access')
          .select('id, statut')
          .eq('pro_profile_id', pid)
          .eq('animal_id', animalId)
          .maybeSingle();
      if (existing != null && (existing['statut'] == 'active' || existing['statut'] == 'pending')) return;

      final pensionNom = User_Info.nameElevage.isNotEmpty
          ? User_Info.nameElevage
          : '${User_Info.firstname} ${User_Info.lastname}'.trim();

      // Demande d'accès en attente — pas de lecture avant validation du propriétaire.
      if (existing != null) {
        await _supa.from('animal_access').update({'statut': 'pending'}).eq('id', existing['id']);
      } else {
        await _supa.from('animal_access').insert({
          'pro_profile_id':        pid,
          'animal_id':             animalId,
          'granted_by_profile_id': ownerProfileId,
          'permissions':           ['read_basic', 'read_alimentation', 'read_sante', 'write_notes'],
          'statut':                'pending',
        });
      }

      await _supa.from('notifications').insert({
        'uid':   ownerUid,
        'type':  'pension_acces',
        'title': 'Demande d\'accès à la fiche de $animalNom',
        'body':  '$pensionNom demande à consulter la fiche santé/alimentation de $animalNom (admission en pension). À valider depuis la fiche de l\'animal.',
        'profile_id': ownerProfileId,
        'data':  {
          'pensionUid': _uid,
          'pensionNom': pensionNom,
          'animalId':   animalId,
          'animalNom':  animalNom,
        },
        'read': false,
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 20, right: 20, top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + 28,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 16),
          Row(children: [
            const Expanded(child: Text('Nouvelle entrée',
                style: TextStyle(fontFamily: 'Galey',
                    fontWeight: FontWeight.w700, fontSize: 18))),
            IconButton(icon: const Icon(Icons.close, size: 22, color: Colors.grey),
                onPressed: () => Navigator.pop(context),
                padding: EdgeInsets.zero, constraints: const BoxConstraints()),
          ]),
          const SizedBox(height: 20),

          _lbl('Nom de l\'animal *'),
          TextFormField(
            controller: _nomCtrl,
            decoration: _dec('Ex : Médor'),
            validator: (v) => (v?.trim().isEmpty ?? true) ? 'Obligatoire' : null,
          ),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _lbl('Espèce'),
              TextFormField(controller: _especeCtrl, decoration: _dec('Chien'),
                  onChanged: (_) => setState(() {})),
            ])),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _lbl('Race'),
              TextFormField(controller: _raceCtrl, decoration: _dec('Labrador')),
            ])),
          ]),
          const SizedBox(height: 10),
          _lbl('Numéro de puce'),
          TextFormField(controller: _puceCtrl, decoration: _dec('250 269 810 000 000')),
          const SizedBox(height: 20),

          _lbl('Propriétaire'),
          TextFormField(controller: _clientCtrl, decoration: _dec('Nom du propriétaire')),
          const SizedBox(height: 10),
          _lbl('Téléphone'),
          TextFormField(controller: _contactCtrl, decoration: _dec('06 XX XX XX XX'),
              keyboardType: TextInputType.phone),
          const SizedBox(height: 10),
          _lbl('Email'),
          TextFormField(controller: _emailCtrl, decoration: _dec('E-mail (obligatoire sans compte PetsMatch)'),
              keyboardType: TextInputType.emailAddress),
          const SizedBox(height: 10),
          _lbl('Adresse'),
          TextFormField(controller: _adresseCtrl, decoration: _dec('Rue, code postal, ville')),
          const SizedBox(height: 8),
          CheckboxListTile(
            value: _seul,
            onChanged: (v) => setState(() => _seul = v ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: _teal,
            title: const Text('Animal doit être seul dans le logement',
                style: TextStyle(fontFamily: 'Galey', fontSize: 13)),
          ),
          const SizedBox(height: 8),

          Row(children: [
            Expanded(child: _DateTile(label: 'Entrée *', date: _dateEntree,
                onTap: () => _pickDate(true))),
            const SizedBox(width: 10),
            Expanded(child: _DateTile(label: 'Sortie prévue', date: _dateSortiePrevue,
                onTap: () => _pickDate(false))),
          ]),
          const SizedBox(height: 14),

          // Logement — après les dates : la dispo dépend de la période choisie.
          _lbl('Logement'),
          _loadingLogements
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: SizedBox(width: 18, height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: _teal)),
                )
              : DropdownButtonFormField<String?>(
                  initialValue: _logementId,
                  decoration: _dec('Non assigné'),
                  isExpanded: true,
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Non assigné', style: TextStyle(fontFamily: 'Galey'))),
                    ...(() {
                      final rows = _logements.map((l) {
                        final cap = l['capacite'] as int? ?? 1;
                        final occ = _occupationPeriode(l['id'] as String);
                        final compatible = especeMatchesLogement(_especeCtrl.text, l['especes'] as List?);
                        final libre = occ < cap;
                        return {'l': l, 'cap': cap, 'occ': occ, 'compatible': compatible, 'libre': libre};
                      }).toList()
                        ..sort((a, b) {
                          int rank(Map m) => ((m['compatible'] as bool) ? 0 : 2) + ((m['libre'] as bool) ? 0 : 1);
                          return rank(a).compareTo(rank(b));
                        });
                      return rows.map((m) {
                        final l = m['l'] as Map;
                        final compatible = m['compatible'] as bool;
                        final libre = m['libre'] as bool;
                        final isCurrent = l['id'] == widget.initialLogementId;
                        final raison = !compatible ? ' · espèce non acceptée'
                            : !libre ? ' · complet sur la période' : '';
                        final grise = (!compatible || !libre) && !isCurrent;
                        final typeLbl = pensionLogementTypeLabel(l['type']?.toString());
                        return DropdownMenuItem<String?>(
                          value: l['id'] as String,
                          enabled: !grise,
                          child: Text('${l['nom']}${typeLbl.isNotEmpty ? ' · $typeLbl' : ''} (${m['occ']}/${m['cap']} places)$raison',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: grise ? Colors.grey : null)),
                        );
                      });
                    })(),
                  ],
                  onChanged: (v) => setState(() => _logementId = v),
                ),
          const SizedBox(height: 4),
          Text(
            _logements.isEmpty
                ? 'Aucun logement — créez-en dans Logements / Chenil.'
                : 'Logements de la bonne espèce et libres sur la période (les autres grisés).',
            style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade500),
          ),
          const SizedBox(height: 14),

          _lbl('Notes'),
          TextFormField(controller: _notesCtrl,
              decoration: _dec('Consignes, médicaments, comportement…'), maxLines: 3),

          if (pensionAlimentationSejourApplicable(_especeCtrl.text)) ...[
            const SizedBox(height: 14),
            AlimentationSejourFields(
              initial: _alimSejour,
              onChanged: (m) => _alimSejour = m,
            ),
          ],
          const SizedBox(height: 24),

          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(
                  backgroundColor: _teal,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              child: _saving
                  ? const SizedBox(width: 20, height: 20,
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Text('Enregistrer l\'entrée',
                      style: TextStyle(fontFamily: 'Galey',
                          fontWeight: FontWeight.w700, fontSize: 16)),
            ),
          ),
        ])),
      ),
    );
  }

  Widget _lbl(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(t, style: const TextStyle(fontFamily: 'Galey',
          fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF6F767B))));

  InputDecoration _dec(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(fontFamily: 'Galey', color: Colors.grey),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: Colors.grey.shade300)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: Colors.grey.shade300)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: _teal, width: 1.5)),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    filled: true,
    fillColor: const Color(0xFFF8F8F8),
  );
}

// ── DateTile ──────────────────────────────────────────────────────────────────

class _DateTile extends StatelessWidget {
  final String label;
  final DateTime? date;
  final VoidCallback onTap;

  static const _teal = Color(0xFF0C5C6C);

  const _DateTile({required this.label, required this.date, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final fmt = date != null ? DateFormat('dd/MM/yyyy').format(date!) : 'Choisir';
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFFF8F8F8),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontFamily: 'Galey', fontSize: 11,
              color: Color(0xFF6F767B), fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Row(children: [
            const Icon(Icons.calendar_today_outlined, size: 14, color: _teal),
            const SizedBox(width: 6),
            Text(fmt, style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                fontWeight: FontWeight.w600,
                color: date != null ? const Color(0xFF1E2025) : Colors.grey)),
          ]),
        ]),
      ),
    );
  }
}

// ── Sheet demande d'accès fiche animal ────────────────────────────────────────

class _AccessRequestSheet extends StatefulWidget {
  final Map<String, dynamic> animal;
  final String chip;
  final String pensionUid;
  final String pensionNom;
  final SupabaseClient supa;
  final VoidCallback onSent;
  final void Function(String animalId, String animalNom) onAlreadyApproved;
  final void Function(String animalNom) onAlreadyPending;

  const _AccessRequestSheet({
    required this.animal,
    required this.chip,
    required this.pensionUid,
    required this.pensionNom,
    required this.supa,
    required this.onSent,
    required this.onAlreadyApproved,
    required this.onAlreadyPending,
  });

  @override
  State<_AccessRequestSheet> createState() => _AccessRequestSheetState();
}

class _AccessRequestSheetState extends State<_AccessRequestSheet> {
  static const _teal = Color(0xFF0C5C6C);
  bool _sending = false;

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      final ownerUid = (widget.animal['uid_eleveur'] ??
          widget.animal['uid_proprietaire'])?.toString() ?? '';
      if (ownerUid.isEmpty) throw Exception('Propriétaire introuvable');

      final animalId  = widget.animal['id']?.toString()  ?? '';
      final animalNom = widget.animal['nom']?.toString()  ?? 'Animal';

      final proProfile = await widget.supa.from('user_profiles_complet')
          .select('id').eq('uid', widget.pensionUid).eq('is_main', true).maybeSingle();
      final proProfileId = proProfile?['id'] as String?;
      // Profil propriétaire PRÉCIS via animaux_proprietes en priorité.
      String? ownerProfileId;
      try {
        final propRow = await widget.supa.from('animaux_proprietes')
            .select('profile_id_proprio').eq('animal_id', animalId)
            .filter('date_fin', 'is', null).order('date_debut', ascending: false)
            .limit(1).maybeSingle();
        ownerProfileId = propRow?['profile_id_proprio'] as String?;
      } catch (_) {}
      if (ownerProfileId == null) {
        final ownerProfile = await widget.supa.from('user_profiles_complet')
            .select('id').eq('uid', ownerUid).eq('is_main', true).maybeSingle();
        ownerProfileId = ownerProfile?['id'] as String?;
      }
      if (proProfileId == null || ownerProfileId == null) throw Exception('Profils introuvables');

      final existing = await widget.supa
          .from('animal_access')
          .select('id,statut')
          .eq('pro_profile_id', proProfileId)
          .eq('animal_id', animalId)
          .maybeSingle();

      if (existing != null) {
        final statut = existing['statut'] as String? ?? '';
        if (statut == 'active')  { widget.onAlreadyApproved(animalId, animalNom); return; }
        if (statut == 'pending') { if (mounted) widget.onSent(); return; }
        // Demande d'accès en attente — pas de lecture avant validation du propriétaire.
        await widget.supa.from('animal_access').update({
          'statut': 'pending',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }).eq('id', existing['id']);
      } else {
        await widget.supa.from('animal_access').insert({
          'pro_profile_id':        proProfileId,
          'animal_id':             animalId,
          'granted_by_profile_id': ownerProfileId,
          'permissions':           ['read_basic', 'read_alimentation', 'read_sante', 'write_notes'],
          'statut':                'pending',
        });
      }

      await widget.supa.from('notifications').insert({
        'uid':   ownerUid,
        'type':  'pension_acces',
        'title': 'Demande d\'accès à la fiche de $animalNom',
        'body':  '${widget.pensionNom} demande à consulter la fiche santé/alimentation de $animalNom (admission en pension). À valider depuis la fiche de l\'animal.',
        'profile_id': ownerProfileId,
        'data':  {
          'pensionUid': widget.pensionUid,
          'pensionNom': widget.pensionNom,
          'animalId':   animalId,
          'animalNom':  animalNom,
        },
        'read': false,
      });

      if (mounted) widget.onSent();
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur : $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nom    = widget.animal['nom']?.toString() ?? 'Animal';
    final espece = widget.animal['espece']?.toString() ?? '';
    final race   = widget.animal['race']?.toString() ?? '';

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        left: 20, right: 20, top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + 32,
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _teal.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _teal.withValues(alpha: 0.15)),
          ),
          child: Row(children: [
            Container(width: 48, height: 48,
                decoration: BoxDecoration(color: _teal.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10)),
                child: Center(child: _speciesIcon(espece, 24, _teal))),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(nom, style: const TextStyle(fontFamily: 'Galey',
                  fontWeight: FontWeight.w700, fontSize: 16, color: Color(0xFF1E2025))),
              Text([_espLabel(espece), if (race.isNotEmpty) race].join(' · '),
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey)),
              Text('Puce : ${widget.chip}',
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey)),
            ])),
          ]),
        ),
        const SizedBox(height: 20),
        const Text(
          'Envoyer une demande au propriétaire pour consulter la fiche de cet animal en lecture seule (santé, alimentation, comportement) ?',
          textAlign: TextAlign.center,
          style: TextStyle(fontFamily: 'Galey', fontSize: 14, height: 1.5, color: Color(0xFF374151)),
        ),
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _sending ? null : _send,
            style: FilledButton.styleFrom(
                backgroundColor: _teal,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            child: _sending
                ? const SizedBox(width: 20, height: 20,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : const Text('Demander l\'accès à la fiche',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
          ),
        ),
      ]),
    );
  }
}

// ── Facturation pension ───────────────────────────────────────────────────────

/// Séjour d'un autre animal du même client, ajoutable à la facture.
class _AutreSejour {
  final Map<String, dynamic> entree;
  final TextEditingController nuits, tarif, reduction;
  // Animaux du même client : inclus d'office (arrivée groupée, facture unique), décochables.
  bool inclus = true;
  _AutreSejour(this.entree, int n, double prixNuit, double reductionPct)
      : nuits = TextEditingController(text: '$n'),
        tarif = TextEditingController(text: prixNuit > 0 ? prixNuit.toStringAsFixed(2) : ''),
        reduction = TextEditingController(text: reductionPct > 0 ? reductionPct.toString().replaceAll(RegExp(r'\.0$'), '') : '');
  int get n => int.tryParse(nuits.text) ?? 1;
  double get prix => double.tryParse(tarif.text.replaceAll(',', '.')) ?? 0;
  double get red => (double.tryParse(reduction.text.replaceAll(',', '.')) ?? 0).clamp(0, 100).toDouble();
}

class PensionFacturationSheet extends StatefulWidget {
  final Map<String, dynamic> entree;
  /// Arrhes à la réservation : facture d'acompte pré-cochée, au pourcentage donné.
  final int? acompte;
  const PensionFacturationSheet({super.key, required this.entree, this.acompte});

  @override
  State<PensionFacturationSheet> createState() => _FacturationSheetState();
}

class _FacturationSheetState extends State<PensionFacturationSheet> {
  static const _teal   = Color(0xFF0C5C6C);

  late final TextEditingController _tarifCtrl;
  late final TextEditingController _nbNuitsCtrl;
  late final TextEditingController _suppDescCtrl;
  late final TextEditingController _suppMontantCtrl;
  late final TextEditingController _acomptePctCtrl;
  final _reductionCtrl = TextEditingController();
  List<_AutreSejour> _autres = [];
  bool _avecTVA    = false;
  bool _isAcompte  = false;
  bool _continuing = false;

  @override
  void initState() {
    super.initState();
    final d = widget.entree;
    final dateEntree     = DateTime.tryParse(d['date_entree']            as String? ?? '');
    final dateSortieEff  = DateTime.tryParse(d['date_sortie_effective']  as String? ?? '');
    final dateSortiePrev = DateTime.tryParse(d['date_sortie_prevue']     as String? ?? '');
    final dateSortie     = dateSortieEff ?? dateSortiePrev;

    int nbNuits = 1;
    if (dateEntree != null) {
      final diff = (dateSortie ?? DateTime.now()).difference(dateEntree).inDays;
      if (diff > 0) nbNuits = diff;
    }

    _tarifCtrl       = TextEditingController();
    _nbNuitsCtrl     = TextEditingController(text: '$nbNuits');
    _suppDescCtrl    = TextEditingController();
    _suppMontantCtrl = TextEditingController();
    _acomptePctCtrl  = TextEditingController(text: '${widget.acompte ?? 30}');
    if (widget.acompte != null) _isAcompte = true;
    _suggererTarif();
  }

  // Tarification automatisée — pré-remplit le tarif/nuit suggéré à partir de
  // la config du pro (tranches de poids + réduction séjour long), reste
  // librement modifiable ensuite. N'écrase jamais une saisie déjà en cours.
  Future<void> _suggererTarif() async {
    final pid = User_Info.activeProfileId;
    if (pid.isEmpty) return;
    try {
      final profil = await Supabase.instance.client.from('user_profiles_complet')
          .select('tarifs_pension').eq('id', pid).maybeSingle();
      final config = profil?['tarifs_pension'];
      // Essai facturé : prix de l'essai (Tarifs), une journée.
      final essaiCfg = config is Map ? config['essai'] : null;
      final estEssai = widget.entree['essai'] == true;
      if (estEssai && essaiCfg is Map && essaiCfg['facture'] == true && ((essaiCfg['prix'] as num?) ?? 0) > 0 && mounted) {
        setState(() {
          if (_tarifCtrl.text.isEmpty) _tarifCtrl.text = (essaiCfg['prix'] as num).toDouble().toStringAsFixed(2);
          _nbNuitsCtrl.text = '1';
        });
      }
      // Plein tarif (espèce + logement attribué) + réduction long séjour à part.
      // Essai facturé à son prix : celui-ci ; sinon (essai non facturé dans
      // Tarifs mais facturé quand même) : le tarif normal, comme au contrat.
      final essaiPrix = estEssai && essaiCfg is Map && essaiCfg['facture'] == true && ((essaiCfg['prix'] as num?) ?? 0) > 0;
      final sugg = essaiPrix ? null : await tarifPensionSuggere(widget.entree, config, _nbNuits);
      if (mounted && sugg != null && sugg.prixNuit > 0) {
        setState(() {
          if (_tarifCtrl.text.isEmpty) _tarifCtrl.text = sugg.prixNuit.toStringAsFixed(2);
          if (_reductionCtrl.text.isEmpty && sugg.reductionPct > 0) _reductionCtrl.text = _pctTxt(sugg.reductionPct);
        });
      }
      // Autres animaux du même client présents sur la période : facture groupée.
      final autres = await sejoursMemeClient(widget.entree, pid);
      final liste = <_AutreSejour>[];
      for (final x in autres) {
        final n = nuitsSejour(x);
        final sx = await tarifPensionSuggere(x, config, n);
        liste.add(_AutreSejour(x, n, sx?.prixNuit ?? 0, sx?.reductionPct ?? 0));
      }
      if (mounted) setState(() => _autres = liste);
      // Factures d'arrhes (acompte) du séjour : réglées = déduites du solde ;
      // non réglées = signalées, jamais déduites.
      final ids = [widget.entree['id'].toString(), for (final x in autres) x['id'].toString()];
      final fa = await Supabase.instance.client.from('factures')
          .select('id, numero_affichage, numero_facture, total_ttc, statut, source_pension_entree_id')
          .eq('type_facture', 'acompte').inFilter('source_pension_entree_id', ids).neq('statut', 'annulee');
      if (mounted) {
        setState(() => _arrhes = [
              for (final f in fa as List)
                if (((f['total_ttc'] as num?)?.toDouble() ?? 0) > 0)
                  (numero: (f['numero_affichage'] ?? f['numero_facture'] ?? '').toString(), total: (f['total_ttc'] as num).toDouble(),
                   statut: f['statut']?.toString() ?? '', sejour: f['source_pension_entree_id'].toString()),
            ]);
      }
    } catch (_) {}
  }

  List<({String numero, double total, String statut, String sejour})> _arrhes = [];
  Set<String> get _sejoursInclus => {widget.entree['id'].toString(), for (final a in _autresInclus) a.entree['id'].toString()};
  List<({String numero, double total, String statut, String sejour})> get _arrhesReglees =>
      _isAcompte ? const [] : _arrhes.where((a) => a.statut == 'payee' && _sejoursInclus.contains(a.sejour)).toList();
  List<({String numero, double total, String statut, String sejour})> get _arrhesNonReglees =>
      _isAcompte ? const [] : _arrhes.where((a) => a.statut != 'payee' && _sejoursInclus.contains(a.sejour)).toList();
  double get _totalArrhes => (_arrhesReglees.fold<double>(0, (n, a) => n + a.total) * 100).round() / 100;

  String _pctTxt(double p) => p == p.roundToDouble() ? p.toStringAsFixed(0) : p.toString();

  @override
  void dispose() {
    _tarifCtrl.dispose();
    _nbNuitsCtrl.dispose();
    _suppDescCtrl.dispose();
    _suppMontantCtrl.dispose();
    _acomptePctCtrl.dispose();
    _reductionCtrl.dispose();
    for (final a in _autres) { a.nuits.dispose(); a.tarif.dispose(); a.reduction.dispose(); }
    super.dispose();
  }

  double get _tarif     => double.tryParse(_tarifCtrl.text.replaceAll(',', '.'))       ?? 0;
  int    get _nbNuits   => int.tryParse(_nbNuitsCtrl.text)                             ?? 1;
  double get _supp      => double.tryParse(_suppMontantCtrl.text.replaceAll(',', '.')) ?? 0;
  double get _reduction => (double.tryParse(_reductionCtrl.text.replaceAll(',', '.')) ?? 0).clamp(0, 100).toDouble();
  List<_AutreSejour> get _autresInclus => _autres.where((a) => a.inclus).toList();
  /// Pension d'un animal, réduction long séjour déduite (arrondie au centime).
  double _pension(double tarifNuit, int nuits, double red) => (tarifNuit * nuits * (1 - red / 100) * 100).roundToDouble() / 100;
  double get _sousTotal => _pension(_tarif, _nbNuits, _reduction)
      + _autresInclus.fold<double>(0, (s, a) => s + _pension(a.prix, a.n, a.red)) + _supp;
  // Tarifs de la pension = prix TTC annoncés au client : la TVA est comprise
  // (le HT en est déduit), jamais ajoutée par-dessus.
  double get _tva       => _avecTVA ? ((_sousTotal - _sousTotal / 1.2) * 100).round() / 100 : 0;
  double get _total     => _sousTotal;
  int    get _acomptePct     => (int.tryParse(_acomptePctCtrl.text) ?? 30).clamp(1, 100);
  // Montant réellement facturé : total du séjour, ou une fraction si acompte.
  double get _montantFacture => _isAcompte ? _total * _acomptePct / 100 : _total;
  double get _solde          => _total - _montantFacture;

  String _fmt(double v) => '${v.toStringAsFixed(2).replaceAll('.', ',')} €';

  @override
  Widget build(BuildContext context) {
    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      duration: const Duration(milliseconds: 150),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 10),
          Center(child: Container(width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 8),
          // En-tête
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                    color: _teal.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.receipt_long_outlined, color: _teal, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Facturation pension', style: TextStyle(fontFamily: 'Galey',
                    fontWeight: FontWeight.w700, fontSize: 16, color: Color(0xFF1F2A2E))),
                Text(_isAcompte ? "Acompte à la réservation" : 'Générer une facture PDF',
                    style: const TextStyle(fontFamily: 'Galey',
                        fontSize: 12, color: Color(0xFF6B7280))),
              ])),
              IconButton(
                icon: const Icon(Icons.close, size: 20, color: Color(0xFF6B7280)),
                onPressed: () => Navigator.pop(context),
              ),
            ]),
          ),
          const Divider(height: 1),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // Résumé animal
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8F8F6),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Row(children: [
                    _speciesIcon(widget.entree['espece']?.toString() ?? '', 18, _teal),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(widget.entree['animal_nom']?.toString() ?? '—',
                          style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                              fontSize: 13, color: Color(0xFF1F2A2E))),
                      Text(widget.entree['proprietaire_nom']?.toString() ?? '—',
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 11,
                              color: Color(0xFF6B7280))),
                    ])),
                  ]),
                ),
                const SizedBox(height: 16),

                // Tarif/nuit + nb nuits
                Row(children: [
                  Expanded(child: _field(_tarifCtrl, 'Tarif par nuit (€ TTC)', '25',
                      type: const TextInputType.numberWithOptions(decimal: true))),
                  const SizedBox(width: 12),
                  Expanded(child: _field(_nbNuitsCtrl, 'Nombre de nuits', '1',
                      suffix: 'nuits', type: TextInputType.number)),
                ]),
                const SizedBox(height: 12),
                _field(_reductionCtrl, 'Réduction long séjour (%)', '0',
                    type: const TextInputType.numberWithOptions(decimal: true), suffix: '%'),
                const SizedBox(height: 12),
                if (_autres.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.grey.shade200)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Autres animaux de ce client sur la période',
                          style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13, color: Color(0xFF374151))),
                      const Text('Cochés : facturés sur la même facture, une section par animal.',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Color(0xFF6B7280))),
                      for (final a in _autres) ...[
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: _teal,
                          value: a.inclus,
                          onChanged: (v) => setState(() => a.inclus = v ?? false),
                          title: Text('${a.entree['animal_nom'] ?? 'Animal'} · ${a.n} nuit${a.n > 1 ? 's' : ''}',
                              style: const TextStyle(fontFamily: 'Galey', fontSize: 13)),
                        ),
                        if (a.inclus)
                          Row(children: [
                            Expanded(child: _field(a.tarif, 'Tarif / nuit (€ TTC)', '25', type: const TextInputType.numberWithOptions(decimal: true))),
                            const SizedBox(width: 8),
                            Expanded(child: _field(a.nuits, 'Nuits', '1', type: TextInputType.number)),
                            const SizedBox(width: 8),
                            Expanded(child: _field(a.reduction, 'Réduction (%)', '0', type: const TextInputType.numberWithOptions(decimal: true))),
                          ]),
                      ],
                    ]),
                  ),
                  const SizedBox(height: 12),
                ],

                // Suppléments
                _field(_suppDescCtrl, 'Suppléments (optionnel)',
                    'Ex : Frais vétérinaires, médicaments...'),
                const SizedBox(height: 8),
                _field(_suppMontantCtrl, 'Montant suppléments (€ TTC)', '0',
                    type: const TextInputType.numberWithOptions(decimal: true)),
                const SizedBox(height: 16),

                // TVA toggle
                GestureDetector(
                  onTap: () => setState(() => _avecTVA = !_avecTVA),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: _avecTVA ? _teal.withValues(alpha: 0.05) : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: _avecTVA ? _teal.withValues(alpha: 0.3) : Colors.grey.shade200),
                    ),
                    child: Row(children: [
                      Icon(Icons.percent_rounded, size: 16,
                          color: _avecTVA ? _teal : Colors.grey.shade400),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Assujetti à la TVA (20%)',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                              color: Color(0xFF374151)))),
                      Switch.adaptive(
                        value: _avecTVA,
                        onChanged: (v) => setState(() => _avecTVA = v),
                        activeColor: _teal,
                      ),
                    ]),
                  ),
                ),
                const SizedBox(height: 10),

                // Acompte toggle (réservation)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: _isAcompte ? _teal.withValues(alpha: 0.05) : Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: _isAcompte ? _teal.withValues(alpha: 0.3) : Colors.grey.shade200),
                  ),
                  child: Column(children: [
                    Row(children: [
                      Icon(Icons.savings_outlined, size: 16,
                          color: _isAcompte ? _teal : Colors.grey.shade400),
                      const SizedBox(width: 8),
                      const Expanded(child: Text("Facture d'acompte (réservation)",
                          style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                              color: Color(0xFF374151)))),
                      Switch.adaptive(
                        value: _isAcompte,
                        onChanged: (v) => setState(() => _isAcompte = v),
                        activeColor: _teal,
                      ),
                    ]),
                    if (_isAcompte) ...[
                      const SizedBox(height: 8),
                      Row(children: [
                        SizedBox(width: 110, child: _field(_acomptePctCtrl, 'Acompte %', '30',
                            type: TextInputType.number, suffix: '%')),
                        const SizedBox(width: 10),
                        Expanded(child: Text('Solde ${_fmt(_solde)} facturé à la sortie',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                                color: Colors.grey.shade600))),
                      ]),
                    ],
                  ]),
                ),
                const SizedBox(height: 16),

                // Récap
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _teal.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _teal.withValues(alpha: 0.15)),
                  ),
                  child: Column(children: [
                    _totalRow(
                      'Pension${_autresInclus.isNotEmpty ? ' ${widget.entree['animal_nom'] ?? ''}' : ''} ($_nbNuits nuit${_nbNuits > 1 ? 's' : ''} × ${_fmt(_tarif)})'
                          '${_reduction > 0 ? ' − ${_pctTxt(_reduction)} %' : ''}',
                      _fmt(_pension(_tarif, _nbNuits, _reduction)),
                    ),
                    for (final a in _autresInclus) ...[
                      const SizedBox(height: 4),
                      _totalRow('Pension ${a.entree['animal_nom'] ?? ''} (${a.n} nuit${a.n > 1 ? 's' : ''} × ${_fmt(a.prix)})'
                          '${a.red > 0 ? ' − ${_pctTxt(a.red)} %' : ''}', _fmt(_pension(a.prix, a.n, a.red))),
                    ],
                    if (_supp > 0) ...[
                      const SizedBox(height: 4),
                      _totalRow('Suppléments', _fmt(_supp)),
                    ],
                    const Divider(height: 16, color: Color(0xFFE5E7EB)),
                    if (_avecTVA) ...[
                      _totalRow('Sous-total HT', _fmt(_sousTotal - _tva)),
                      const SizedBox(height: 4),
                      _totalRow('TVA 20%', _fmt(_tva)),
                      const Divider(height: 12, color: Color(0xFFE5E7EB)),
                    ],
                    _totalRow(
                      _avecTVA
                          ? (_isAcompte ? 'Total TTC séjour' : 'TOTAL TTC')
                          : (_isAcompte ? 'Total séjour' : 'TOTAL'),
                      _fmt(_total), bold: !_isAcompte),
                    for (final a in _arrhesReglees) ...[
                      const SizedBox(height: 4),
                      _totalRow('Arrhes réglées (facture n° ${a.numero}, acquittée)', '− ${_fmt(a.total)}'),
                    ],
                    if (_totalArrhes > 0) ...[
                      const Divider(height: 12, color: Color(0xFFE5E7EB)),
                      _totalRow('Reste à payer', _fmt((_total - _totalArrhes).clamp(0, double.infinity).toDouble()), bold: true),
                    ],
                    for (final a in _arrhesNonReglees)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text("Facture d'arrhes n° ${a.numero} (${_fmt(a.total)}) non réglée : elle n'est pas déduite. "
                            'Enregistrez son paiement dans la Facturation pour la déduire.',
                            style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFFB45309))),
                      ),
                    if (_isAcompte) ...[
                      const SizedBox(height: 4),
                      _totalRow('Solde restant à la sortie', _fmt(_solde)),
                      const Divider(height: 12, color: Color(0xFFE5E7EB)),
                      _totalRow('Acompte $_acomptePct% à facturer', _fmt(_montantFacture), bold: true),
                    ],
                  ]),
                ),
                const SizedBox(height: 20),

                // Bascule vers le moteur de facturation commun (numérotation,
                // PDF archivé, envoi email + notification) — mêmes lignes que
                // celles calculées ci-dessus (pension/nuit, acompte, TVA…).
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _tarif > 0 && !_continuing ? _continuerVersFacturation : null,
                    icon: _continuing
                        ? const SizedBox(width: 18, height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.arrow_forward_outlined, size: 18),
                    label: Text(_continuing ? 'Préparation...' : 'Continuer vers la facture',
                        style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                    style: FilledButton.styleFrom(
                      backgroundColor: _teal,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _field(TextEditingController ctrl, String label, String hint,
      {TextInputType? type, String? suffix}) =>
    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontFamily: 'Galey', fontSize: 12,
          fontWeight: FontWeight.w600, color: Color(0xFF374151))),
      const SizedBox(height: 6),
      TextField(
        controller: ctrl,
        keyboardType: type,
        onChanged: (_) => setState(() {}),
        style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade400),
          suffixText: suffix,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _teal, width: 1.5)),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: Colors.grey.shade200)),
        ),
      ),
    ]);

  Widget _totalRow(String label, String value, {bool bold = false}) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: bold ? 14 : 13,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          color: bold ? const Color(0xFF1F2A2E) : const Color(0xFF6B7280))),
      Text(value, style: TextStyle(fontFamily: 'Galey', fontSize: bold ? 16 : 13,
          fontWeight: FontWeight.w700,
          color: bold ? _teal : const Color(0xFF1F2A2E))),
    ],
  );

  // Bascule vers le moteur de facturation commun (CreerFacturePage) avec les
  // lignes déjà calculées ci-dessus — numérotation, PDF archivé, envoi email
  // + notification au propriétaire sont ensuite gérés par ce moteur, comme
  // pour tous les autres profils (garde, taxi, photographe, toilettage…).
  Future<void> _continuerVersFacturation() async {
    setState(() => _continuing = true);
    try {
      final e = widget.entree;

      // Client du séjour (demande de séjour, sinon propriétaire de la fiche —
      // profil exact, un élevage reste l'élevage) et ses coordonnées.
      final client = await clientDuSejour(e);
      final animalId = e['animal_id']?.toString();

      String fmtDate(String? iso) {
        final d = DateTime.tryParse(iso ?? '');
        if (d == null) return '?';
        return '${d.day.toString().padLeft(2, "0")}/${d.month.toString().padLeft(2, "0")}/${d.year}';
      }
      final dateSortie = (e['date_sortie_effective'] ?? e['date_sortie_prevue'])?.toString();
      final desc = 'Pension du ${fmtDate(e['date_entree']?.toString())} au ${fmtDate(dateSortie)} — '
          '${e['animal_nom'] ?? ''}';
      final tauxTVA = _avecTVA ? 20.0 : 0.0;
      // Identification de chaque animal : sa fiche, sinon la puce du registre.
      final sejours = [e, ..._autresInclus.map((a) => a.entree)];
      final identParId = <String, String>{};
      final idsAnimaux = [for (final s in sejours) if ((s['animal_id'] ?? '').toString().isNotEmpty) s['animal_id'].toString()];
      if (idsAnimaux.isNotEmpty) {
        try {
          final rows = await Supabase.instance.client.from('animaux').select('id, identification').inFilter('id', idsAnimaux);
          for (final a in rows as List) { identParId[a['id'].toString()] = (a['identification'] ?? '').toString().trim(); }
        } catch (_) {}
      }
      String identDe(Map<String, dynamic> s) {
        final fiche = identParId[s['animal_id']?.toString()] ?? '';
        return fiche.isNotEmpty ? fiche : (s['puce'] ?? '').toString().trim();
      }
      // Une ligne de pension par animal (section du PDF), réduction long
      // séjour en remise identifiable ; suppléments rattachés au 1er animal.
      FacturePrefillLigne lignePension(Map<String, dynamic> s, double tarifNuit, int nuits, double red) => FacturePrefillLigne(
            designation: 'Pension du ${fmtDate(s['date_entree']?.toString())} au '
                '${fmtDate((s['date_sortie_effective'] ?? s['date_sortie_prevue'])?.toString())}',
            // Prix TTC : le moteur de facturation en déduit le HT selon le régime de TVA.
            prixHT: tauxTVA > 0 ? ((tarifNuit / (1 + tauxTVA / 100)) * 100).round() / 100 : tarifNuit,
            prixTTC: tarifNuit, quantite: nuits.toDouble(), tauxTVA: tauxTVA,
            animalId: s['animal_id']?.toString(), animalNom: s['animal_nom']?.toString(), animalIdentification: identDe(s),
            pensionEntreeId: s['id']?.toString(),
            remisePct: red > 0 ? red : null,
            remiseMotif: red > 0 ? 'Réduction long séjour ($nuits nuit${nuits > 1 ? 's' : ''})' : null,
          );
      final lignes = <FacturePrefillLigne>[
        if (_isAcompte)
          FacturePrefillLigne(designation: 'Acompte $_acomptePct% — $desc'
                  '${_autresInclus.isNotEmpty ? ' — ${[e['animal_nom'], ..._autresInclus.map((a) => a.entree['animal_nom'])].where((x) => (x?.toString() ?? '').isNotEmpty).join(', ')}' : ''}',
              prixHT: tauxTVA > 0 ? ((_montantFacture / (1 + tauxTVA / 100)) * 100).round() / 100 : _montantFacture,
              prixTTC: _montantFacture, tauxTVA: tauxTVA,
              animalId: _autresInclus.isEmpty ? animalId : null, animalNom: _autresInclus.isEmpty ? e['animal_nom']?.toString() : null,
              animalIdentification: _autresInclus.isEmpty ? identDe(e) : null,
              animaux: _autresInclus.isEmpty ? const [] : [
                for (final s in sejours) {'id': s['animal_id']?.toString(), 'nom': s['animal_nom']?.toString(), 'identification': identDe(s)},
              ])
        else ...[
          lignePension(e, _tarif, _nbNuits, _reduction),
          if (_supp > 0)
            FacturePrefillLigne(
                designation: _suppDescCtrl.text.trim().isNotEmpty ? _suppDescCtrl.text.trim() : 'Suppléments',
                prixHT: tauxTVA > 0 ? ((_supp / (1 + tauxTVA / 100)) * 100).round() / 100 : _supp,
                prixTTC: _supp, tauxTVA: tauxTVA, animalId: animalId, animalNom: e['animal_nom']?.toString(), animalIdentification: identDe(e)),
          for (final a in _autresInclus) lignePension(a.entree, a.prix, a.n, a.red),
          // Arrhes réglées (facture d'acompte acquittée) : déduites du solde.
          for (final a in _arrhesReglees)
            FacturePrefillLigne(designation: 'Arrhes déjà réglées (facture n° ${a.numero})',
                prixHT: tauxTVA > 0 ? -((a.total / (1 + tauxTVA / 100)) * 100).round() / 100 : -a.total,
                prixTTC: -a.total, quantite: 1, tauxTVA: tauxTVA),
        ],
      ];

      if (!mounted) return;
      // La facture s'ouvre par-dessus la feuille, qui se ferme au retour :
      // l'écran d'origine (demandes de séjour, registre…) se met à jour après
      // l'émission et l'on y reste.
      final nav = Navigator.of(context);
      await nav.push(MaterialPageRoute(
        builder: (_) => CreerFacturePage(
          clientNom: client.nom.isEmpty ? null : client.nom,
          clientPrenom: client.prenom.isEmpty ? null : client.prenom,
          clientEmail: client.email.isEmpty ? null : client.email,
          clientTel: client.tel.isEmpty ? null : client.tel,
          clientRue: client.rue.isEmpty ? null : client.rue,
          clientCp: client.cp.isEmpty ? null : client.cp,
          clientVille: client.ville.isEmpty ? null : client.ville,
          clientUid: client.uid,
          clientProfileId: client.profileId,
          sourceAnimalId: animalId,
          sourcePensionEntreeId: e['id']?.toString(),
          typeFacture: _isAcompte ? 'acompte' : null,
          noteInitiale: _isAcompte
              ? 'Total du séjour : ${_fmt(_total)} — solde de ${_fmt(_solde)} facturé à la sortie.'
              : null,
          lignesPrefill: lignes,
        ),
      ));
      if (mounted) nav.pop(); // ferme la feuille de saisie
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $err', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
        ));
      }
    } finally {
      if (mounted) setState(() => _continuing = false);
    }
  }
}
