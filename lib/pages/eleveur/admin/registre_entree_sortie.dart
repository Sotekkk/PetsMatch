import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/pages/eleveur/abonnement_page.dart';
import 'package:PetsMatch/pages/eleveur/animaux/animal_fiche.dart';
import 'package:PetsMatch/pages/eleveur/animaux/mes_animaux.dart';
import 'package:PetsMatch/services/plan_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/utils/choisir_date.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Page Registre Entrées / Sorties
// ─────────────────────────────────────────────────────────────────────────────

/// Libellé de la cause du décès (toutes valeurs connues).
String _causeMortLibelle(String v) => const {
  'maladie': 'Maladie', 'accident': 'Accident', 'naturelle': 'Mort naturelle',
  'euthanasie': 'Euthanasie', 'inconnue': 'Cause inconnue', 'autre': 'Autre',
}[v] ?? v;

class RegistreEntreeSortiePage extends StatefulWidget {
  final bool isAssociation;
  const RegistreEntreeSortiePage({super.key, this.isAssociation = false});

  @override
  State<RegistreEntreeSortiePage> createState() =>
      _RegistreEntreeSortiePageState();
}

class _RegistreEntreeSortiePageState extends State<RegistreEntreeSortiePage> {
  static const _teal  = Color(0xFF0C5C6C);
  static const _green = Color(0xFF6E9E57);
  static const _bg    = Color(0xFFF8F8F6);

  String? _filterEspece;
  String? _filterStatut; // null = tous

  bool _planLoading  = true;
  bool _hasRegistres = false;
  // Animaux acquis par cession (uid_acquereur = moi) non encore filtrés par uid_eleveur
  List<Map<String, dynamic>> _acquisAnimaux = [];
  // Animaux historiques passés par le registre mouvements (re-cédés)
  List<Map<String, dynamic>> _historiqueAnimaux = [];
  // Mouvements (registre_mouvements) enregistrés à MON nom — un même animal
  // peut avoir une sortie pour le cédant et une entrée pour l'acquéreur ;
  // sert à retraduire animaux.statut du point de vue du visualisateur.
  List<Map<String, dynamic>> _mouvements = [];

  static String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';
  final _supa = Supabase.instance.client;

  static const _animalCols = 'id, nom, espece, race, sexe, identification, date_naissance, statut, date_entree, date_sortie, provenance_qualite, provenance_nom, provenance_adresse, destinataire_qualite, destinataire_nom, destinataire_adresse, cause_mort, circonstances_deces, importation_ref, is_association, uid_eleveur, nom_mere, puce_mere, date_naissance_mere';

  @override
  void initState() {
    super.initState();
    _checkPlan();
    _loadAcquis();
    _loadMouvementsAndHistorique();
  }

  Future<void> _loadAcquis() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final res = await _supa
          .from('animaux')
          .select(_animalCols)
          .eq('uid_acquereur', uid)
          .neq('uid_eleveur', uid);
      if (mounted) setState(() => _acquisAnimaux = List<Map<String, dynamic>>.from(res));
    } catch (_) {}
  }

  // Charge mes mouvements (registre_mouvements) puis les animaux qui n'ont eu
  // un mouvement enregistré par moi que sur cet historique (cas: acquéreur qui
  // a re-cédé un animal — il n'est plus uid_eleveur ni uid_acquereur).
  Future<void> _loadMouvementsAndHistorique() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final mvts = await _supa
          .from('registre_mouvements')
          .select('animal_id, type, date_mouvement, provenance_qualite, provenance_nom, provenance_adresse, destinataire_qualite, destinataire_nom, destinataire_adresse, cause_mort, circonstances_deces, notes, eleveur_profile_id')
          .eq('uid_eleveur', uid);
      // Multi-profil : un même compte (élevage + association) partage
      // l'uid — ne garder que les mouvements du profil actif. Les anciens
      // mouvements sans profil restent, départagés plus bas par
      // animaux.is_association.
      final actif = User_Info.activeProfileId;
      final mouvements = List<Map<String, dynamic>>.from(mvts).where((m) {
        final pid = m['eleveur_profile_id'];
        return pid == null || actif.isEmpty || pid == actif;
      }).toList();
      if (mounted) setState(() => _mouvements = mouvements);
      final animalIds = mouvements.map((m) => m['animal_id'] as String).toSet().toList();
      if (animalIds.isEmpty) return;
      final res = await _supa
          .from('animaux')
          .select(_animalCols)
          .inFilter('id', animalIds);
      if (mounted) setState(() => _historiqueAnimaux = List<Map<String, dynamic>>.from(res));
    } catch (_) {}
  }

  // Retraduit un animal du point de vue de MOI (uid) à partir de mes propres
  // mouvements : la fiche animaux.statut/date_entree/date_sortie ne reflète
  // que le dernier écrivain (ex: le cédant), donc un même animal peut être
  // "sorti" pour lui et "entré" pour l'acquéreur. Sans mouvement enregistré à
  // mon nom, je ne peux avoir une vue correcte que si je suis le propriétaire
  // de référence (uid_eleveur) — sinon (cession pas encore finalisée) exclu.
  Map<String, dynamic>? _resolveForViewer(Map<String, dynamic> doc) {
    final animalId = doc['id'];
    final mine = _mouvements.where((m) => m['animal_id'] == animalId).toList()
      ..sort((a, b) => ((a['date_mouvement'] as String?) ?? '')
          .compareTo((b['date_mouvement'] as String?) ?? ''));

    if (mine.isEmpty) {
      if (doc['uid_eleveur'] != _uid) return null;
      return doc;
    }

    final last = mine.last;
    final resolved = Map<String, dynamic>.from(doc)
      ..['_via_mouvement'] = true
      // Mouvement rattaché explicitement au profil actif (sinon : ancien
      // mouvement sans profil → départage par is_association).
      ..['_via_profil'] = mine.any((m) => m['eleveur_profile_id'] != null);
    if (last['type'] == 'entree') {
      resolved['statut']               = 'present';
      resolved['date_entree']          = last['date_mouvement'];
      resolved['provenance_qualite']   = last['provenance_qualite'];
      resolved['provenance_nom']       = last['provenance_nom'];
      resolved['provenance_adresse']   = last['provenance_adresse'];
      resolved['date_sortie']          = null;
      resolved['destinataire_qualite'] = null;
      resolved['destinataire_nom']     = null;
      resolved['destinataire_adresse'] = null;
      resolved['destinataire_complement'] = null;
      resolved['cause_mort']           = null;
      resolved['circonstances_deces']  = null;
    } else {
      final causeMort = last['cause_mort'] as String?;
      resolved['statut']               = (causeMort != null && causeMort.isNotEmpty) ? 'decede' : 'sorti';
      resolved['date_sortie']          = last['date_mouvement'];
      resolved['destinataire_qualite'] = last['destinataire_qualite'];
      resolved['destinataire_nom']     = last['destinataire_nom'];
      resolved['destinataire_adresse'] = last['destinataire_adresse'];
      // Acquéreur personne morale : représentant, SIRET / RNA.
      resolved['destinataire_complement'] = (causeMort != null && causeMort.isNotEmpty) ? null : last['notes'];
      resolved['cause_mort']           = causeMort;
      resolved['circonstances_deces']  = last['circonstances_deces'] ?? doc['circonstances_deces'];
      final entreesAvant = mine.where((m) =>
          m['type'] == 'entree' &&
          ((m['date_mouvement'] as String?) ?? '')
              .compareTo(last['date_mouvement'] as String? ?? '') <= 0);
      resolved['date_entree'] = entreesAvant.isNotEmpty
          ? entreesAvant.last['date_mouvement']
          : doc['date_entree'];
    }
    return resolved;
  }

  Future<void> _checkPlan() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) { setState(() => _planLoading = false); return; }
    final code   = await PlanService.getPlanCode(uid);
    final config = await PlanService.getConfig(code);
    if (!mounted) return;
    setState(() { _hasRegistres = config.hasRegistres; _planLoading = false; });
  }

  int get _activeFilters =>
      (_filterEspece != null ? 1 : 0) + (_filterStatut != null ? 1 : 0);

  Future<void> _openFilterSheet(List<Map<String, dynamic>> docs) async {
    final availableEspeces = docs
        .map((d) => d['espece'] as String? ?? '')
        .where((e) => e.isNotEmpty)
        .toSet();

    if (!mounted) return;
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
                  style: TextStyle(fontFamily: 'Galey',
                      fontWeight: FontWeight.w700, fontSize: 17)),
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
            Wrap(spacing: 8, runSpacing: 8,
                children: kSpeciesData.where((sp) =>
                    sp.value == 'tous' || availableEspeces.contains(sp.value))
                    .map((sp) {
                  final sel = sp.value == 'tous' ? tmpEspece == null : tmpEspece == sp.value;
                  return GestureDetector(
                    onTap: () {
                      final v = sp.value == 'tous' ? null : sp.value;
                      setSheet(() => tmpEspece = v);
                      setState(() => _filterEspece = v);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: sel ? sp.color : Colors.transparent,
                        border: Border.all(color: sel ? sp.color : Colors.grey.shade300),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (sp.value != 'tous') ...[
                          speciesIcon(sp.value, 13, sel ? Colors.white : sp.color),
                          const SizedBox(width: 5),
                        ],
                        Text(sp.label,
                            style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                                color: sel ? Colors.white : Colors.black87,
                                fontWeight: sel ? FontWeight.w600 : FontWeight.normal)),
                      ]),
                    ),
                  );
                }).toList()),
            const SizedBox(height: 18),
            const Text('Statut', style: TextStyle(fontFamily: 'Galey',
                fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF6F767B))),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8,
                children: [
                  (null, 'Tous', Icons.list, Colors.grey.shade300),
                  ('present', 'Présents', Icons.home_outlined, const Color(0xFF6E9E57)),
                  ('sorti', 'Sortis', Icons.logout_outlined, const Color(0xFF0C5C6C)),
                  ('decede', 'Décédés', Icons.close, Colors.redAccent),
                ].map((t) {
                  final sel = tmpStatut == t.$1;
                  final color = sel
                      ? (t.$1 == null ? Colors.grey.shade700 : t.$3 == Icons.home_outlined
                          ? const Color(0xFF6E9E57)
                          : t.$1 == 'sorti' ? const Color(0xFF0C5C6C) : Colors.redAccent)
                      : Colors.grey.shade700;
                  return GestureDetector(
                    onTap: () {
                      setSheet(() => tmpStatut = t.$1);
                      setState(() => _filterStatut = t.$1);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: sel ? t.$4.withValues(alpha: 0.15) : Colors.transparent,
                        border: Border.all(color: sel ? t.$4 : Colors.grey.shade300),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(t.$3, size: 13, color: color),
                        const SizedBox(width: 4),
                        Text(t.$2, style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                            color: color,
                            fontWeight: sel ? FontWeight.w600 : FontWeight.normal)),
                      ]),
                    ),
                  );
                }).toList()),
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
  }

  Future<void> _exportPdf(List<Map<String, dynamic>> docs) async {
    final pdf = pw.Document();
    final font = await PdfGoogleFonts.robotoRegular();
    final fontBold = await PdfGoogleFonts.robotoBold();
    final fmt = DateFormat('dd/MM/yyyy');
    final logo = pw.MemoryImage(
        (await rootBundle.load('assets/Logo_petsmatch_fond_blanc.png')).buffer.asUint8List());

    final headers = ['Nom', 'Espèce', 'Sexe', 'Identification', 'Né(e) le',
      'Date entrée', 'Provenance', 'Mère (nom / puce)', 'Statut', 'Date sortie', 'Destination'];

    final rows = docs.map((d) {
      String fmtIso(String key) {
        final iso = d[key] as String?;
        if (iso == null || iso.isEmpty) return '—';
        final dt = DateTime.tryParse(iso);
        return dt != null ? fmt.format(dt) : '—';
      }
      final statut = d['statut'] as String? ?? 'present';
      final nomMere  = d['nom_mere']  as String? ?? '';
      final puceMere = d['puce_mere'] as String? ?? '';
      // Mère : nom, puce, date de naissance (traçabilité des entrées).
      final nMere = DateTime.tryParse(d['date_naissance_mere']?.toString() ?? '');
      final mereInfo = [
        if (nomMere.isNotEmpty) nomMere, if (puceMere.isNotEmpty) 'Puce $puceMere',
        if (nMere != null) 'née le ${fmt.format(nMere)}',
      ].join(' / ');
      return [
        d['nom'] ?? '—',
        _espLabel(d['espece'] ?? ''),
        d['sexe'] ?? '—',
        d['identification'] ?? '—',
        fmtIso('date_naissance'),
        fmtIso('date_entree'),
        [d['provenance_nom'], d['provenance_qualite']].where((v) => v != null && v.toString().isNotEmpty).join(' / '),
        mereInfo.isNotEmpty ? mereInfo : '—',
        statut == 'present' ? 'Présent' : statut == 'sorti' ? 'Sorti' : 'Décédé',
        fmtIso('date_sortie'),
        statut == 'decede'
            ? [if ((d['cause_mort'] ?? '').toString().isNotEmpty) 'Cause : ${_causeMortLibelle(d['cause_mort'].toString())}',
               if ((d['circonstances_deces'] ?? '').toString().isNotEmpty) d['circonstances_deces'].toString()].join(' — ')
            : [d['destinataire_nom'], d['destinataire_complement'], d['destinataire_adresse']].where((v) => v != null && v.toString().isNotEmpty).join(' / '),
      ];
    }).toList();

    pdf.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.all(20),
      header: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Image(logo, width: 32, height: 32),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text('REGISTRE DES ENTRÉES ET SORTIES',
                style: pw.TextStyle(font: fontBold, fontSize: 12)),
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
            0: const pw.FlexColumnWidth(1.2),
            1: const pw.FlexColumnWidth(0.7),
            2: const pw.FlexColumnWidth(0.5),
            3: const pw.FlexColumnWidth(1.0),
            4: const pw.FlexColumnWidth(0.7),
            5: const pw.FlexColumnWidth(0.7),
            6: const pw.FlexColumnWidth(1.2),
            7: const pw.FlexColumnWidth(1.2),
            8: const pw.FlexColumnWidth(0.6),
            9: const pw.FlexColumnWidth(0.7),
            10: const pw.FlexColumnWidth(1.3),
          },
        ),
      ],
    ));

    await Printing.layoutPdf(onLayout: (_) async => pdf.save());
  }

  @override
  Widget build(BuildContext context) {
    if (_planLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: Color(0xFF0C5C6C))),
      );
    }
    if (!_hasRegistres) {
      return Scaffold(
        backgroundColor: const Color(0xFFF8F8F6),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0C5C6C),
          foregroundColor: Colors.white,
          title: const Text('Entrées / Sorties',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18)),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('🔒', style: TextStyle(fontSize: 56)),
              const SizedBox(height: 16),
              const Text('Fonctionnalité Pro',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                      fontSize: 22, color: Color(0xFF1F2A2E))),
              const SizedBox(height: 8),
              const Text(
                'Le registre entrées / sorties est réservé aux éleveurs avec un plan payant.',
                textAlign: TextAlign.center,
                style: TextStyle(fontFamily: 'Galey', fontSize: 14, color: Color(0xFF6F767B)),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const AbonnementPage())),
                  icon: const Text('⚡', style: TextStyle(fontSize: 18)),
                  label: const Text('Voir les plans',
                      style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0C5C6C), foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );
    }
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _supa
          .from('animaux')
          .stream(primaryKey: ['id'])
          .eq('uid_eleveur', _uid),
      builder: (ctx, snap) {
        var allDocs = snap.data ?? [];
        // Fusionner avec acquis + historique (animaux passés par ici mais re-cédés)
        final existingIds = allDocs.map((d) => d['id']).toSet();
        final acquisFiltered = _acquisAnimaux.where((d) => !existingIds.contains(d['id'])).toList();
        allDocs = [...allDocs, ...acquisFiltered];
        final existingIds2 = allDocs.map((d) => d['id']).toSet();
        final historiqueFiltered = _historiqueAnimaux.where((d) => !existingIds2.contains(d['id'])).toList();
        allDocs = [...allDocs, ...historiqueFiltered];
        // Retraduit chaque animal du point de vue de MOI à partir de mes
        // mouvements — exclut les cessions reçues mais pas encore
        // finalisées (aucun mouvement à mon nom, je ne suis pas encore
        // uid_eleveur).
        final resolvedDocs = <Map<String, dynamic>>[];
        for (final d in allDocs) {
          final r = _resolveForViewer(d);
          if (r != null) resolvedDocs.add(r);
        }
        allDocs = resolvedDocs;
        // Isolation multi-profil : filtre is_association pour ne pas mélanger
        // — sauf pour les animaux résolus via un mouvement, déjà scopés à moi
        // (uid_eleveur du mouvement) donc pertinents quel que soit le nav
        // d'origine.
        allDocs = allDocs.where((d) {
          if (d['_via_profil'] == true) return true;
          // Fiche d'un client créée par un profil pro du même compte
          // (vétérinaire, ostéo…, client sans appli) : rien à voir avec l'élevage.
          if ((d['cree_par_pro_profile_id']?.toString() ?? '').isNotEmpty || d['statut'] == 'patient_clinique') return false;
          final flag = d['is_association'];
          return widget.isAssociation
              ? flag == true
              : flag == false || flag == null;
        }).toList();
        allDocs = List.from(allDocs)..sort((a, b) {
          final ta = DateTime.tryParse(a['date_entree'] as String? ?? '')?.millisecondsSinceEpoch ?? 0;
          final tb = DateTime.tryParse(b['date_entree'] as String? ?? '')?.millisecondsSinceEpoch ?? 0;
          return tb.compareTo(ta);
        });

        var docs = allDocs;
        if (_filterEspece != null) {
          docs = docs.where((d) => d['espece'] == _filterEspece).toList();
        }
        if (_filterStatut != null) {
          docs = docs.where((d) {
            final st = d['statut'] as String? ?? 'present';
            return st == _filterStatut;
          }).toList();
        }

        return Scaffold(
          backgroundColor: _bg,
          appBar: AppBar(
            backgroundColor: _teal,
            foregroundColor: Colors.white,
            title: const Text('Registre Entrées / Sorties',
                style: TextStyle(fontFamily: 'Galey',
                    fontWeight: FontWeight.w700, fontSize: 17)),
            actions: [
              IconButton(
                icon: const Icon(Icons.picture_as_pdf_outlined),
                tooltip: 'Exporter PDF',
                onPressed: allDocs.isEmpty
                    ? null
                    : () => _exportPdf(docs.isEmpty ? allDocs : docs),
              ),
              Stack(alignment: Alignment.topRight, children: [
                IconButton(
                  icon: const Icon(Icons.tune_outlined),
                  onPressed: () => _openFilterSheet(allDocs),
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
          body: snap.connectionState == ConnectionState.waiting
              ? const Center(child: CircularProgressIndicator())
              : docs.isEmpty
                  ? _buildEmpty()
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
                      itemCount: docs.length,
                      itemBuilder: (_, i) => _EntreeCard(
                        data: docs[i],
                        onTap: () => showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          useSafeArea: true,
                          backgroundColor: Colors.transparent,
                          builder: (_) => _RegistreEditSheet(
                            animalId: docs[i]['id'] as String,
                            animalData: docs[i],
                          ),
                        ),
                        onFicheTap: () => Navigator.push(context, MaterialPageRoute(
                          builder: (_) => AnimalFichePage(
                            animalId: docs[i]['id'] as String,
                            initialData: docs[i],
                          ),
                        )),
                      ),
                    ),
        );
      },
    );
  }

  Widget _buildEmpty() => Center(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.swap_horiz_outlined, size: 56, color: Colors.grey.shade300),
      const SizedBox(height: 12),
      const Text('Aucun animal dans le registre',
          style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600,
              fontSize: 15, color: Color(0xFF1F2A2E))),
      const SizedBox(height: 4),
      Text('Remplissez la section "Registre Entrée / Sortie"\ndans la fiche de chaque animal.',
          textAlign: TextAlign.center,
          style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade400)),
    ]),
  );
}

// ── Carte animal dans le registre ─────────────────────────────────────────────

class _EntreeCard extends StatelessWidget {
  final Map<String, dynamic> data;
  final VoidCallback onTap;
  final VoidCallback onFicheTap;
  const _EntreeCard({required this.data, required this.onTap, required this.onFicheTap});

  static const _statutColors = {
    'present': Color(0xFFE8F5E9),
    'sorti':   Color(0xFFE3F2FD),
    'decede':  Color(0xFFFFEBEE),
  };
  static const _statutLabels = {
    'present': 'Présent',
    'sorti':   'Sorti',
    'decede':  'Décédé',
  };
  static const _statutIcons = {
    'present': Icons.home_outlined,
    'sorti':   Icons.logout_outlined,
    'decede':  Icons.close,
  };

  @override
  Widget build(BuildContext context) {
    final nom      = data['nom'] as String? ?? '—';
    final espece   = data['espece'] as String? ?? '';
    final sexe     = data['sexe'] as String? ?? '';
    final ident    = data['identification'] as String? ?? '';
    final statut   = data['statut'] as String? ?? 'present';
    final fmt      = DateFormat('dd/MM/yyyy');
    String fmtIso(String key) {
      final iso = data[key] as String?;
      if (iso == null || iso.isEmpty) return '—';
      final dt = DateTime.tryParse(iso);
      return dt != null ? fmt.format(dt) : '—';
    }

    final bgColor = _statutColors[statut] ?? const Color(0xFFE8F5E9);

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
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                    color: bgColor, borderRadius: BorderRadius.circular(10)),
                child: speciesIcon(espece, 22, const Color(0xFF0C5C6C)),
              ),
              const SizedBox(width: 14),
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(nom,
                      style: const TextStyle(fontFamily: 'Galey',
                          fontWeight: FontWeight.w700, fontSize: 14,
                          color: Color(0xFF1F2A2E)),
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                        color: bgColor, borderRadius: BorderRadius.circular(8)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(_statutIcons[statut] ?? Icons.circle, size: 10,
                          color: const Color(0xFF0C5C6C)),
                      const SizedBox(width: 3),
                      Text(_statutLabels[statut] ?? statut,
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 10,
                              fontWeight: FontWeight.w600, color: Color(0xFF0C5C6C))),
                    ]),
                  ),
                ]),
                const SizedBox(height: 4),
                // Row 1: espèce + sexe + ident
                Text(
                  [_espLabel(espece), if (sexe.isNotEmpty) sexe, if (ident.isNotEmpty) ident].join(' · '),
                  style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500),
                ),
                const SizedBox(height: 4),
                // Row 2: dates
                Row(children: [
                  _dateChip(Icons.login_outlined, 'Entrée', fmtIso('date_entree')),
                  if (statut != 'present') ...[
                    const SizedBox(width: 10),
                    _dateChip(
                      statut == 'decede' ? Icons.close : Icons.logout_outlined,
                      statut == 'decede' ? 'Décès' : 'Sortie',
                      fmtIso('date_sortie'),
                    ),
                  ],
                ]),
                // Décès : cause et circonstances
                if (statut == 'decede' && ((data['cause_mort'] ?? '').toString().isNotEmpty ||
                    (data['circonstances_deces'] ?? '').toString().isNotEmpty)) ...[
                  const SizedBox(height: 3),
                  Text(
                    [if ((data['cause_mort'] ?? '').toString().isNotEmpty) _causeMortLibelle(data['cause_mort'].toString()),
                     if ((data['circonstances_deces'] ?? '').toString().isNotEmpty) data['circonstances_deces'].toString()].join(' — '),
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 10, color: Colors.redAccent),
                    maxLines: 3, overflow: TextOverflow.ellipsis,
                  ),
                ],
                // Provenance
                if ((data['provenance_nom'] ?? '').isNotEmpty ||
                    (data['provenance_qualite'] ?? '').isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    'Provenance : ${[data['provenance_nom'], data['provenance_qualite']].where((v) => v != null && v.toString().isNotEmpty).join(' / ')}',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 10, color: Colors.grey.shade400),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                  ),
                ],
                // Mère : nom, puce, date de naissance (traçabilité des entrées).
                if ((data['nom_mere'] as String? ?? '').isNotEmpty ||
                     (data['puce_mere'] as String? ?? '').isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    'Mère : ${[
                      if ((data['nom_mere'] as String? ?? '').isNotEmpty) data['nom_mere'] as String,
                      if ((data['puce_mere'] as String? ?? '').isNotEmpty) 'Puce ${data['puce_mere']}',
                      if (DateTime.tryParse(data['date_naissance_mere']?.toString() ?? '') != null)
                        'née le ${DateFormat('dd/MM/yyyy').format(DateTime.parse(data['date_naissance_mere'].toString()))}',
                    ].join(' · ')}',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 10, color: Colors.grey.shade400),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                  ),
                ],
              ])),
              IconButton(
                icon: const Icon(Icons.open_in_new_rounded, size: 16, color: Color(0xFF6F767B)),
                onPressed: onFicheTap,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                tooltip: 'Fiche complète',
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

String _espLabel(String e) {
  const m = {
    'chien': 'Chien', 'chat': 'Chat', 'cheval': 'Cheval', 'lapin': 'Lapin',
    'ovin': 'Ovin', 'caprin': 'Caprin', 'porcin': 'Porcin', 'nac': 'NAC',
    'oiseau': 'Oiseau', 'autre': 'Autre',
  };
  return m[e] ?? e;
}

// ── Bottom sheet édition registre ─────────────────────────────────────────────

class _RegistreEditSheet extends StatefulWidget {
  final String animalId;
  final Map<String, dynamic> animalData;
  const _RegistreEditSheet({required this.animalId, required this.animalData});

  @override
  State<_RegistreEditSheet> createState() => _RegistreEditSheetState();
}

class _RegistreEditSheetState extends State<_RegistreEditSheet> {
  static const _teal  = Color(0xFF0C5C6C);
  static const _green = Color(0xFF6E9E57);

  late String  _statut;
  DateTime?    _dateEntree;
  String       _provenanceQualite = '';
  late final TextEditingController _provenanceNomCtrl;
  late final TextEditingController _provenanceAdresseCtrl;
  late final TextEditingController _importationRefCtrl;
  DateTime?    _dateSortie;
  String       _destinataireQualite = '';
  late final TextEditingController _destinataireNomCtrl;
  late final TextEditingController _destinataireAdresseCtrl;
  String       _causeMort = '';
  late final TextEditingController _circonstancesCtrl;
  bool _saving = false;
  String? _nomElevage;
  String? _adresseElevage;

  final _fmt = DateFormat('dd/MM/yyyy');

  @override
  void initState() {
    super.initState();
    final d = widget.animalData;
    _statut             = d['statut'] as String? ?? 'present';
    _dateEntree         = DateTime.tryParse(d['date_entree'] as String? ?? '');
    _provenanceQualite  = d['provenance_qualite'] as String? ?? '';
    _provenanceNomCtrl  = TextEditingController(text: d['provenance_nom'] as String? ?? '');
    _provenanceAdresseCtrl = TextEditingController(text: d['provenance_adresse'] as String? ?? '');
    _importationRefCtrl = TextEditingController(text: d['importation_ref'] as String? ?? '');
    _dateSortie         = DateTime.tryParse(d['date_sortie'] as String? ?? '');
    _destinataireQualite= d['destinataire_qualite'] as String? ?? '';
    _destinataireNomCtrl= TextEditingController(text: d['destinataire_nom'] as String? ?? '');
    _destinataireAdresseCtrl = TextEditingController(text: d['destinataire_adresse'] as String? ?? '');
    _causeMort          = d['cause_mort'] as String? ?? '';
    _circonstancesCtrl  = TextEditingController(text: d['circonstances_deces'] as String? ?? '');
    _loadEleveurProfile();
  }

  @override
  void dispose() {
    _provenanceNomCtrl.dispose();
    _provenanceAdresseCtrl.dispose();
    _importationRefCtrl.dispose();
    _destinataireNomCtrl.dispose();
    _destinataireAdresseCtrl.dispose();
    _circonstancesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadEleveurProfile() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final profil = await Supabase.instance.client
          .from('user_profiles_complet')
          .select('nom, rue_pro, ville_pro')
          .eq('uid', uid)
          .eq('is_main', true)
          .maybeSingle();
      if (profil != null && mounted) {
        final rue    = profil['rue_pro']   as String? ?? '';
        final ville  = profil['ville_pro'] as String? ?? '';
        final adresse = [rue, ville].where((s) => s.isNotEmpty).join(', ');
        setState(() {
          _nomElevage     = profil['nom'] as String?;
          _adresseElevage = adresse.isNotEmpty ? adresse : null;
        });
      }
    } catch (_) {}
  }

  Widget _buildMereInfo() {
    final nomMere  = widget.animalData['nom_mere']  as String? ?? '';
    final puceMere = widget.animalData['puce_mere'] as String? ?? '';
    if (nomMere.isEmpty && puceMere.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F8EE),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFA7C79A)),
      ),
      child: Row(children: [
        const Icon(Icons.female, size: 16, color: Color(0xFF6E9E57)),
        const SizedBox(width: 8),
        Expanded(child: Text(
          'Mère : ${nomMere.isNotEmpty ? nomMere : '—'}'
          '${puceMere.isNotEmpty ? ' · Puce $puceMere' : ''}',
          style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFF4A7A3A)),
        )),
      ]),
    );
  }

  Future<void> _pickDate(DateTime? current, ValueChanged<DateTime> onPicked) async {
    final d = await choisirDate(
      context: context,
      initialDate: current ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      builder: (ctx, child) => Theme(
        data: ThemeData.light().copyWith(
            colorScheme: const ColorScheme.light(primary: _teal)),
        child: child!,
      ),
    );
    if (d != null) onPicked(d);
  }

  static bool _statutSorti(String s) =>
      s == 'sorti' || s == 'decede' || s == 'adopte' || s == 'transfere';

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      // Statut avant modification (chargé à l'ouverture du sheet) — pour
      // répercuter un passage « présent → sorti » sur animaux_proprietes +
      // registre_mouvements, sinon l'animal reste "présent" dans Mes Animaux
      // malgré un statut "sorti" (même correctif que animal_fiche.dart).
      final oldStatut = widget.animalData['statut'] as String? ?? 'present';
      final ownerUid = widget.animalData['uid_eleveur'] as String?;

      await Supabase.instance.client.from('animaux').update({
        'statut':               _statut,
        'date_entree':          _dateEntree?.toIso8601String(),
        'provenance_qualite':   _provenanceQualite,
        'provenance_nom':       _provenanceNomCtrl.text.trim(),
        'provenance_adresse':   _provenanceAdresseCtrl.text.trim(),
        'importation_ref':      _importationRefCtrl.text.trim(),
        'date_sortie':          _dateSortie?.toIso8601String(),
        'destinataire_qualite': _statut == 'sorti' ? _destinataireQualite : '',
        'destinataire_nom':     _statut == 'sorti' ? _destinataireNomCtrl.text.trim() : '',
        'destinataire_adresse': _statut == 'sorti' ? _destinataireAdresseCtrl.text.trim() : '',
        'cause_mort':           _statut == 'decede' ? _causeMort : '',
        'circonstances_deces':  _statut == 'decede' && _circonstancesCtrl.text.trim().isNotEmpty ? _circonstancesCtrl.text.trim() : null,
        'updated_at':           DateTime.now().toUtc().toIso8601String(),
      }).eq('id', widget.animalId);

      // Décès déjà au registre : circonstances / cause modifiées reprises sur la sortie.
      if (_statut == 'decede' && _statutSorti(oldStatut)) {
        try {
          await Supabase.instance.client.from('registre_mouvements').update({
            'circonstances_deces': _circonstancesCtrl.text.trim().isEmpty ? null : _circonstancesCtrl.text.trim(),
            if (_causeMort.isNotEmpty) 'cause_mort': _causeMort,
          }).eq('animal_id', widget.animalId).eq('type', 'sortie').not('cause_mort', 'is', null);
        } catch (_) {}
      }

      final devientSorti = _statutSorti(_statut) && !_statutSorti(oldStatut);
      final redevientPresent = !_statutSorti(_statut) && _statutSorti(oldStatut);
      final dateMvt = (_dateSortie ?? DateTime.now()).toIso8601String().split('T').first;

      if (devientSorti && ownerUid != null) {
        try {
          await Supabase.instance.client.from('animaux_proprietes')
              .update({'date_fin': dateMvt})
              .eq('animal_id', widget.animalId).eq('uid_proprio', ownerUid)
              .isFilter('date_fin', null);
        } catch (_) {}
        try {
          final dejaSorti = await Supabase.instance.client.from('registre_mouvements')
              .select('id').eq('animal_id', widget.animalId).eq('type', 'sortie').limit(1);
          if ((dejaSorti as List).isEmpty) {
            await Supabase.instance.client.from('registre_mouvements').insert({
              'animal_id':            widget.animalId,
              'uid_eleveur':          ownerUid,
              'type':                 'sortie',
              'date_mouvement':       dateMvt,
              'motif':                _statut == 'decede' ? 'autre' : 'cession',
              if (User_Info.activeProfileId.isNotEmpty) 'eleveur_profile_id': User_Info.activeProfileId,
              if (_destinataireQualite.isNotEmpty) 'destinataire_qualite': _destinataireQualite,
              if (_destinataireNomCtrl.text.trim().isNotEmpty) 'destinataire_nom': _destinataireNomCtrl.text.trim(),
              if (_destinataireAdresseCtrl.text.trim().isNotEmpty) 'destinataire_adresse': _destinataireAdresseCtrl.text.trim(),
              if (_statut == 'decede' && _causeMort.isNotEmpty) 'cause_mort': _causeMort,
              if (_statut == 'decede' && _circonstancesCtrl.text.trim().isNotEmpty)
                'circonstances_deces': _circonstancesCtrl.text.trim(),
            });
          }
        } catch (_) {}
      } else if (redevientPresent && ownerUid != null) {
        try {
          await Supabase.instance.client.from('animaux_proprietes')
              .update({'date_fin': null})
              .eq('animal_id', widget.animalId).eq('uid_proprio', ownerUid)
              .not('date_fin', 'is', null);
        } catch (_) {}
      }

      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Erreur : $e',
                style: const TextStyle(fontFamily: 'Galey'))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nom = widget.animalData['nom'] as String? ?? '—';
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
              Center(child: Container(width: 36, height: 4,
                  decoration: BoxDecoration(color: Colors.white38,
                      borderRadius: BorderRadius.circular(2)))),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(nom,
                    style: const TextStyle(fontFamily: 'Galey',
                        fontWeight: FontWeight.w700, fontSize: 16, color: Colors.white),
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                const Text('Registre Entrée / Sortie',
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

          Expanded(
            child: ListView(
              controller: ctrl,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
              children: [

                // ── Statut ────────────────────────────────────────────────────
                _sectionTitle('Statut'),
                const SizedBox(height: 10),
                _card([
                  Row(children: [
                    _statutChip('present', 'Présent', _green),
                    const SizedBox(width: 8),
                    _statutChip('sorti',   'Sorti',   _teal),
                    const SizedBox(width: 8),
                    _statutChip('decede',  'Décédé',  Colors.redAccent),
                  ]),
                ]),
                const SizedBox(height: 16),

                // ── Entrée ────────────────────────────────────────────────────
                _sectionTitle('Entrée'),
                const SizedBox(height: 10),
                _card([
                  _datePicker('Date d\'entrée', _dateEntree, (d) => setState(() => _dateEntree = d)),
                  const SizedBox(height: 12),
                  _dropdownField(
                    'Qualité du fournisseur',
                    _provenanceQualite,
                    const ['', 'naissance', 'eleveur', 'particulier', 'refuge', 'importation', 'autre'],
                    const ['—', 'Naissance dans l\'élevage', 'Éleveur', 'Particulier',
                        'Refuge / Association', 'Importation', 'Autre'],
                    (v) {
                      setState(() => _provenanceQualite = v ?? '');
                      if (v == 'naissance') {
                        if (_provenanceNomCtrl.text.isEmpty && (_nomElevage?.isNotEmpty ?? false)) {
                          _provenanceNomCtrl.text = _nomElevage!;
                        }
                        if (_provenanceAdresseCtrl.text.isEmpty && (_adresseElevage?.isNotEmpty ?? false)) {
                          _provenanceAdresseCtrl.text = _adresseElevage!;
                        }
                        // Né à l'élevage : l'entrée au registre, c'est la naissance.
                        final dn = widget.animalData['date_naissance'] as String?;
                        final parsed = dn != null ? DateTime.tryParse(dn) : null;
                        if (parsed != null) setState(() => _dateEntree = parsed);
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  _textField('Nom / Élevage du fournisseur', _provenanceNomCtrl),
                  const SizedBox(height: 10),
                  _textField('Adresse du fournisseur', _provenanceAdresseCtrl),
                  if (_provenanceQualite == 'naissance') _buildMereInfo(),
                  if (_provenanceQualite == 'importation') ...[
                    const SizedBox(height: 10),
                    _textField('Référence justificatif importation', _importationRefCtrl),
                  ],
                ]),
                const SizedBox(height: 16),

                // ── Sortie / Décès ────────────────────────────────────────────
                if (_statut != 'present') ...[
                  _sectionTitle(_statut == 'decede' ? 'Décès' : 'Sortie'),
                  const SizedBox(height: 10),
                  _card([
                    _datePicker(
                      _statut == 'decede' ? 'Date de décès' : 'Date de sortie',
                      _dateSortie,
                      (d) => setState(() => _dateSortie = d),
                    ),
                    if (_statut == 'sorti') ...[
                      const SizedBox(height: 12),
                      _dropdownField(
                        'Qualité du destinataire',
                        _destinataireQualite,
                        const ['', 'eleveur', 'particulier', 'animalerie', 'refuge', 'autre'],
                        const ['—', 'Éleveur', 'Particulier', 'Animalerie', 'Refuge', 'Autre'],
                        (v) => setState(() => _destinataireQualite = v ?? ''),
                      ),
                      const SizedBox(height: 10),
                      _textField('Nom / Élevage du destinataire', _destinataireNomCtrl),
                      const SizedBox(height: 10),
                      _textField('Adresse du destinataire', _destinataireAdresseCtrl),
                    ],
                    if (_statut == 'decede') ...[
                      const SizedBox(height: 12),
                      _dropdownField(
                        'Cause du décès',
                        _causeMort,
                        const ['', 'maladie', 'accident', 'naturelle', 'euthanasie', 'autre'],
                        const ['—', 'Maladie', 'Accident', 'Mort naturelle', 'Euthanasie', 'Autre'],
                        (v) => setState(() => _causeMort = v ?? ''),
                      ),
                      const SizedBox(height: 10),
                      _textField('Circonstances (texte libre)', _circonstancesCtrl),
                    ],
                  ]),
                  const SizedBox(height: 16),
                ],

                // ── Bouton enregistrer ─────────────────────────────────────────
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _green,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(width: 20, height: 20,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2))
                        : const Text('Enregistrer',
                            style: TextStyle(fontFamily: 'Galey',
                                fontWeight: FontWeight.w700,
                                fontSize: 15, color: Colors.white)),
                  ),
                ),
              ],
            ),
          ),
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
          child: Center(
            child: Text(label,
                style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                    fontWeight: active ? FontWeight.w700 : FontWeight.normal,
                    color: active ? Colors.white : Colors.black87)),
          ),
        ),
      ),
    );
  }

  Widget _datePicker(String label, DateTime? value, ValueChanged<DateTime> onPicked) {
    return GestureDetector(
      onTap: () => _pickDate(value, onPicked),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          border: Border.all(
              color: value != null ? _teal : Colors.grey.shade300),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(children: [
          Icon(Icons.calendar_today_outlined, size: 15,
              color: value != null ? _teal : Colors.grey),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              value != null ? _fmt.format(value) : label,
              style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                  color: value != null ? const Color(0xFF1F2A2E) : Colors.grey),
            ),
          ),
          if (value != null)
            GestureDetector(
              onTap: () => onPicked(value), // re-tap to clear handled elsewhere
              child: const Icon(Icons.edit_outlined, size: 14, color: Colors.grey),
            ),
        ]),
      ),
    );
  }

  Widget _textField(String label, TextEditingController ctrl) => TextFormField(
    controller: ctrl,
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

  Widget _dropdownField(String label, String value, List<String> values,
      List<String> labels, ValueChanged<String?> onChanged) =>
      DropdownButtonFormField<String>(
        value: value.isEmpty ? '' : value,
        isExpanded: true,
        style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFF1F2A2E)),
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
        items: List.generate(values.length, (i) => DropdownMenuItem(
          value: values[i],
          child: Text(labels[i],
              style: const TextStyle(fontFamily: 'Galey', fontSize: 13)),
        )),
        onChanged: onChanged,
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
