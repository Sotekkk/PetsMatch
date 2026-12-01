import 'package:PetsMatch/pages/pro/transmission_document.dart';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:PetsMatch/config.dart';
import 'package:PetsMatch/main.dart';
import 'package:flutter/material.dart';
import 'package:PetsMatch/widgets/chiffre_affaires_card.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/pages/pro/pension_factures_page.dart' show PensionFacturesPage;
import 'package:PetsMatch/services/plan_service.dart';
import 'package:PetsMatch/pages/eleveur/abonnement_page.dart';
import 'package:PetsMatch/pages/pro/garde_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/pension_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/education_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/toilettage_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/vet_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/sante_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/photographe_abonnement_page.dart';
import 'package:PetsMatch/utils/site_api.dart';
import 'package:PetsMatch/utils/user_lookup.dart';
import 'package:PetsMatch/utils/facture_remise.dart';
import 'package:PetsMatch/utils/facture_animaux.dart';

// ─────────────────────────────────────────────────────────────
// HELPERS
// ─────────────────────────────────────────────────────────────

String _uuid() {
  final rng = Random.secure();
  final b = List<int>.generate(16, (_) => rng.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String h(int v) => v.toRadixString(16).padLeft(2, '0');
  return '${h(b[0])}${h(b[1])}${h(b[2])}${h(b[3])}'
      '-${h(b[4])}${h(b[5])}'
      '-${h(b[6])}${h(b[7])}'
      '-${h(b[8])}${h(b[9])}'
      '-${h(b[10])}${h(b[11])}${h(b[12])}${h(b[13])}${h(b[14])}${h(b[15])}';
}

// DD/MM/YYYY → YYYY-MM-DD  (pour écriture Supabase)
String? _frToIso(String? v) {
  if (v == null || v.isEmpty) return null;
  final p = v.split('/');
  if (p.length != 3) return null;
  return '${p[2]}-${p[1].padLeft(2, '0')}-${p[0].padLeft(2, '0')}';
}

// YYYY-MM-DD → DD/MM/YYYY  (pour affichage depuis Supabase)
String _isoToFr(dynamic v) {
  if (v == null) return '';
  final s = v.toString();
  if (s.length < 10) return s;
  final p = s.substring(0, 10).split('-');
  if (p.length == 3) return '${p[2]}/${p[1]}/${p[0]}';
  return s;
}

// Convertit une ligne Supabase (snake_case) → camelCase pour l'UI / PDF
Map<String, dynamic> _supaToUi(Map<String, dynamic> r) => {
  'id':                 r['id'],
  'numeroFacture':      r['numero_facture'],
  'numeroAffichage':    r['numero_affichage'],
  'numeroSeq':          r['numero_seq'],
  'typeFacture':        r['type_facture'],
  'factureParenteId':   r['facture_parente_id'],
  'pdfUrl':             r['pdf_url'],
  'pdfHash':            r['pdf_hash'],
  'dateFacture':        _isoToFr(r['date_facture']),
  'datePrestation':     _isoToFr(r['date_prestation']),
  'dateEcheance':       _isoToFr(r['date_echeance']),
  'lignes':             r['lignes'] ?? [],
  'totalHT':            r['total_ht'],
  'totalTVA':           r['total_tva'],
  'totalTTC':           r['total_ttc'],
  'regimeTVA':          r['regime_tva'],
  'nomClient':          r['nom_client'],
  'prenomClient':       r['prenom_client'],
  'emailClient':        r['email_client'],
  'telephoneClient':    r['telephone_client'],
  'rueClient':          r['rue_client'],
  'cpClient':           r['cp_client'],
  'villeClient':        r['ville_client'],
  'paysClient':         r['pays_client'],
  'siretClient':        r['siret_client'],
  'tvaClient':          r['tva_client'],
  'nomEmetteur':        r['nom_emetteur'],
  'rueEmetteur':        r['rue_emetteur'],
  'cpEmetteur':         r['cp_emetteur'],
  'villeEmetteur':      r['ville_emetteur'],
  'paysEmetteur':       r['pays_emetteur'],
  'telEmetteur':        r['tel_emetteur'],
  'siretEmetteur':      r['siret_emetteur'],
  'tvaEmetteur':        r['tva_emetteur'],
  'formeJuridiqueEmetteur': r['forme_juridique_emetteur'],
  'capitalEmetteur':    r['capital_emetteur'],
  'rcsEmetteur':        r['rcs_emetteur'],
  'rmEmetteur':         r['rm_emetteur'],
  'emailEmetteur':      r['email_emetteur'],
  'modePaiement':       r['mode_paiement'],
  'delaiPaiement':      r['delai_paiement'],
  'conditionsEscompte': r['conditions_escompte'],
  'noteComplementaire': r['note_complementaire'],
  'statut':             r['statut'],
  'datePaiement':       r['date_paiement'],
  'montantRegle':       r['montant_regle'],
  'uidEleveur':         r['uid_eleveur'],
  // Ligne brute (colonnes Supabase, dates ISO) : pour le chiffre d'affaires.
  '_ligne':             r,
};

const _kEscompteDefaut = 'Escompte pour paiement anticipé : néant.';

/// Numéro lisible d'une facture : le numéro d'affichage serveur (AAAA-NNNN)
/// s'il existe, sinon repli sur l'ancien entier.
String _numAff(Map<String, dynamic> d) {
  final a = d['numeroAffichage']?.toString() ?? '';
  if (a.trim().isNotEmpty) return a;
  final n = d['numeroFacture'];
  return n == null ? '—' : n.toString();
}

// ─────────────────────────────────────────────────────────────
// CONSTANTS
// ─────────────────────────────────────────────────────────────
const _green = Color(0xFF6E9E57);
const _teal = Color(0xFF0C5C6C);
const _bg = Color(0xFFF8F8F6);
const _dark = Color(0xFF1F2A2E);

// ─────────────────────────────────────────────────────────────
// 1. LIST PAGE
// ─────────────────────────────────────────────────────────────
class FacturationPage extends StatefulWidget {
  final bool isAssociation;
  const FacturationPage({super.key, this.isAssociation = false});
  @override
  State<FacturationPage> createState() => _FacturationPageState();
}

class _FacturationPageState extends State<FacturationPage> {
  final _supa = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _future;
  bool _planLoading = true;
  String _planCode = 'free';

  @override
  void initState() {
    super.initState();
    _future = _load();
    _loadPlan();
  }

  // Palier le plus haut par métier — diffère de 'premium' pour plusieurs
  // d'entre eux (grilles tarifaires distinctes, cf. plans_tarifaires / miroir
  // website/src/lib/use-plan.ts PROFESSION_TOP_TIER). Sans ce mapping, véto/
  // santé/maréchal-ferrant/photographe étaient bloqués en permanence (leur
  // vrai palier max — clinique/pro/pro/essentiel — n'égale jamais 'premium').
  static const Map<String, String> _topTierByMetier = {
    'veterinaire': 'clinique',
    'sante': 'pro',
    'marechal_ferrant': 'pro',
    'photographe': 'essentiel',
  };
  String get _requiredTier {
    final catPro = User_Info.catPro.isNotEmpty ? User_Info.catPro : 'eleveur';
    return _topTierByMetier[catPro] ?? 'premium';
  }
  String get _requiredTierLabel =>
      _requiredTier.isEmpty ? 'Premium' : _requiredTier[0].toUpperCase() + _requiredTier.substring(1);

  Widget _abonnementPageForMetier() {
    switch (User_Info.catPro) {
      case 'garde': return const GardeAbonnementPage();
      case 'pension': return const PensionAbonnementPage();
      case 'education': return const EducationAbonnementPage();
      case 'toilettage': return const ToilettageAbonnementPage();
      case 'veterinaire': return const VetAbonnementPage();
      case 'sante': return const SanteAbonnementPage(profilType: 'sante');
      case 'marechal_ferrant': return const SanteAbonnementPage(profilType: 'marechal_ferrant');
      case 'photographe': return const PhotographeAbonnementPage();
      default: return const AbonnementPage();
    }
  }

  // La facturation est réservée au palier le plus haut de chaque métier —
  // sauf association, gratuite par conception (pas de grille tarifaire).
  Future<void> _loadPlan() async {
    if (widget.isAssociation) {
      if (mounted) setState(() => _planLoading = false);
      return;
    }
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final catPro = User_Info.catPro;
    final code = catPro == 'pension'
        ? await PlanService.getPensionPlanCode(uid)
        : catPro == 'garde'
            ? await PlanService.getGardePlanCode(uid)
            : catPro == 'education'
                ? await PlanService.getEducationPlanCode(uid)
                : await PlanService.getPlanCode(uid, profilType: catPro.isNotEmpty ? catPro : 'eleveur');
    if (mounted) setState(() { _planCode = code; _planLoading = false; });
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return [];
    // Profil actif, pas "is_main" — sinon la page affiche les factures
    // d'un AUTRE profil du même compte (ex. association vue depuis éleveur).
    // Repli quand activeProfileId est vide (profil principal) : le profil dont
    // profile_type correspond au catPro réellement actif (association pour
    // widget.isAssociation) — jamais un fallback direct sur uid_eleveur seul,
    // qui remontait aussi les factures émises depuis un AUTRE profil pro du
    // même compte (ex. facture pet-sitting visible depuis le profil association).
    var profileId = User_Info.activeProfileId.isNotEmpty ? User_Info.activeProfileId : null;
    if (profileId == null && User_Info.availableProfiles.isNotEmpty) {
      final match = User_Info.availableProfiles.firstWhere(
        (p) => widget.isAssociation ? p['profile_type'] == 'association' : p['profile_type'] == User_Info.catPro,
        orElse: () => const {},
      );
      final id = match['id']?.toString();
      if (id != null && id.isNotEmpty) profileId = id;
    }

    dynamic q = profileId != null
        ? _supa.from('factures').select().eq('profile_id', profileId)
        : _supa.from('factures').select().eq('uid_eleveur', uid);

    // Association : uniquement ses factures. Sinon : tout ce qui n'est PAS
    // « association » (éleveur, garde, éducateur, taxi, photographe, toilettage…) —
    // le scoping par profile_id garantit qu'on ne voit que ses propres factures.
    final rows = widget.isAssociation
        ? await q.eq('profil_source', 'association').order('created_at', ascending: false)
        : await q.or('profil_source.is.null,profil_source.neq.association').order('created_at', ascending: false);
    // `rows` est de type `dynamic` (issu de `dynamic q`, nécessaire pour
    // unifier les deux branches de filtre ci-dessus) — appeler .map() dessus
    // renvoie un Iterable<dynamic>/List<dynamic> au lieu de
    // List<Map<String, dynamic>>, ce que le type de retour de cette fonction
    // async refuse au runtime (throw silencieux, jamais vu avant l'ajout de
    // l'affichage d'erreur ci-dessus : la page affichait juste « Aucune
    // facture » quoi qu'il arrive). Un cast explicite avant le map règle ça.
    final list = List<Map<String, dynamic>>.from(rows as List);
    return list.map(_supaToUi).toList();
  }

  void _refresh() => setState(() => _future = _load());

  Future<void> _exportCsv(List<Map<String, dynamic>> docs) async {
    if (docs.isEmpty) return;
    String esc(Object? v) => '"${(v?.toString() ?? '').replaceAll('"', '""')}"';
    final header = ['Numéro', 'Date', 'Client', 'Email', 'Statut', 'Total HT', 'Total TVA', 'Total TTC', 'Échéance'];
    final rows = docs.map((d) => [
      _numAff(d),
      d['dateFacture'],
      d['nomClient'],
      d['emailClient'],
      _libelleStatut(d['statut']),
      (d['totalHT'] ?? 0.0).toStringAsFixed(2),
      (d['totalTVA'] ?? 0.0).toStringAsFixed(2),
      (d['totalTTC'] ?? 0.0).toStringAsFixed(2),
      d['dateEcheance'],
    ]);
    final csv = [header, ...rows].map((r) => r.map(esc).join(';')).join('\r\n');
    final bytes = utf8.encode('﻿$csv');
    final xFile = XFile.fromData(
      Uint8List.fromList(bytes),
      mimeType: 'text/csv',
      name: 'factures_${DateTime.now().millisecondsSinceEpoch}.csv',
    );
    await Share.shareXFiles([xFile], subject: 'Export factures PetsMatch');
  }

  @override
  Widget build(BuildContext context) {
    if (_planLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator(color: _teal)));
    }
    // Photographe : Essentiel suffit pour la facturation ; Premium l'inclut.
    final planOk = User_Info.catPro == 'photographe'
        ? const ['essentiel', 'premium'].contains(_planCode)
        : _planCode == _requiredTier;
    if (!planOk && !widget.isAssociation) {
      return Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          backgroundColor: _teal,
          foregroundColor: Colors.white,
          title: const Text('Mes Factures',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18)),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.lock_outline, size: 64, color: Colors.grey.shade300),
              const SizedBox(height: 12),
              Text('Facturation — Plan $_requiredTierLabel requis',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 8),
              Text('La facturation est disponible avec l\'abonnement $_requiredTierLabel.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade500)),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => _abonnementPageForMetier())),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
                child: const Text('👑 Voir les plans',
                    style: TextStyle(fontFamily: 'Galey', color: Colors.white, fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        title: const Text('Mes Factures',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18)),
        actions: [
          // Pension a migré vers ce moteur commun ; les factures envoyées avant
          // la migration restent dans l'ancienne table, consultables ici.
          if (User_Info.catPro == 'pension')
            IconButton(
              icon: const Icon(Icons.history_outlined),
              tooltip: 'Historique (avant migration)',
              onPressed: () {
                Navigator.push(context, MaterialPageRoute(
                  builder: (_) => const PensionFacturesPage(),
                ));
              },
            ),
          IconButton(
            icon: const Icon(Icons.verified_user_outlined),
            tooltip: 'Attestation de conformité',
            onPressed: () {
              final uri = Uri.tryParse('$kSiteBaseUrl/facturation/attestation');
              if (uri != null) launchUrl(uri, mode: LaunchMode.externalApplication);
            },
          ),
          IconButton(
            icon: const Icon(Icons.ios_share_outlined),
            tooltip: 'Exporter (CSV)',
            onPressed: () async {
              final docs = await _future;
              if (docs.isNotEmpty) _exportCsv(docs);
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _green,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('Nouvelle facture',
            style: TextStyle(fontFamily: 'Galey', color: Colors.white, fontWeight: FontWeight.w600)),
        onPressed: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => const CreerFacturePage()));
          _refresh();
        },
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: _green));
          }
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Erreur de chargement : ${snap.error}',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontFamily: 'Galey', color: Colors.red.shade400, fontSize: 13)),
              ),
            );
          }
          final docs = snap.data ?? [];
          if (docs.isEmpty) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.receipt_long_outlined, size: 64, color: Colors.grey.shade300),
                const SizedBox(height: 16),
                Text('Aucune facture', style: TextStyle(fontFamily: 'Galey', color: Colors.grey.shade400, fontSize: 16)),
              ]),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 100),
            // En tête : chiffre d'affaires du mois / de l'année (ces factures).
            itemCount: docs.length + 1,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, j) {
              if (j == 0) {
                // Les docs sont renommés pour l'affichage (camelCase, dates
                // JJ/MM/AAAA) : le calcul lit les colonnes d'origine.
                return ChiffreAffairesCard(factures: [
                  for (final d in docs) (d['_ligne'] as Map<String, dynamic>?) ?? d,
                ]);
              }
              final i = j - 1;
              final d = docs[i];
              final statut = d['statut'] ?? 'emise';
              return _FactureCard(
                data: d,
                docId: d['id'].toString(),
                statut: statut,
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(
                    builder: (_) => FactureDetailPage(data: d, docId: d['id'].toString()),
                  ));
                  _refresh();
                },
              );
            },
          );
        },
      ),
    );
  }
}

class _FactureCard extends StatelessWidget {
  final Map<String, dynamic> data;
  final String docId;
  final String statut;
  final VoidCallback onTap;

  const _FactureCard({required this.data, required this.docId, required this.statut, required this.onTap});

  Color get _statutColor => statut == 'payee' ? _green : statut == 'annulee' ? Colors.red
      : statut == 'partiellement_payee' ? const Color(0xFF0284C7) : const Color(0xFFE9A825);
  String get _statutLabel => _libelleStatut(statut);

  @override
  Widget build(BuildContext context) {
    final total = (data['totalTTC'] ?? 0.0).toStringAsFixed(2);
    final client = data['nomClient'] ?? '';
    final num = _numAff(data);
    final date = data['dateFacture'] ?? '';
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 6, offset: const Offset(0, 2))],
        ),
        child: Row(children: [
          Container(
            width: 44, height: 44,
            decoration: BoxDecoration(color: const Color(0xFFEEF5EA), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.receipt_outlined, color: _green, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Facture n° $num', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14, color: _dark)),
            const SizedBox(height: 2),
            Text(client, style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
            Text(date, style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade400)),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('$total €', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15, color: _dark)),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: _statutColor.withOpacity(0.12), borderRadius: BorderRadius.circular(6)),
              child: Text(_statutLabel, style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: _statutColor, fontWeight: FontWeight.w600)),
            ),
          ]),
        ]),
      ),
    );
  }
}

String _libelleStatut(Object? s) => s == 'payee' ? 'Payée' : s == 'annulee' ? 'Annulée'
    : s == 'partiellement_payee' ? 'Partiellement payée' : 'Émise';

// ─────────────────────────────────────────────────────────────
// 2. DETAIL / REPRINT PAGE
// ─────────────────────────────────────────────────────────────
class FactureDetailPage extends StatelessWidget {
  final Map<String, dynamic> data;
  final String docId;
  // true quand on consulte une facture REÇUE (le payeur) — une fois émise,
  // seul l'émetteur peut en changer le statut ou la corriger par un avoir ;
  // le payeur ne doit avoir accès qu'à la consultation et à l'impression.
  final bool readOnly;

  const FactureDetailPage({super.key, required this.data, required this.docId, this.readOnly = false});

  @override
  Widget build(BuildContext context) {
    final lignes = List<Map<String, dynamic>>.from(data['lignes'] ?? []);
    final totalHT = (data['totalHT'] ?? 0.0) as num;
    final totalTVA = (data['totalTVA'] ?? 0.0) as num;
    final totalTTC = (data['totalTTC'] ?? 0.0) as num;
    final franchise = data['regimeTVA'] == 'franchise';

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        title: Text('Facture n° ${_numAff(data)}',
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18)),
        actions: [
          IconButton(
            icon: const Icon(Icons.print_outlined),
            tooltip: 'Imprimer / PDF',
            onPressed: () async {
              final bytes = await _buildPdf(data);
              await Printing.layoutPdf(onLayout: (_) async => bytes);
            },
          ),
          if (!readOnly)
            IconButton(
              icon: const Icon(Icons.forward_to_inbox_outlined),
              tooltip: 'Envoyer au client',
              onPressed: () => transmettreDocument(context,
                type: 'facture',
                nomFichier: 'Facture-${_numAff(data)}.pdf',
                expediteur: (data['nomEmetteur'] ?? '').toString(),
                emailParDefaut: (data['emailClient'] ?? '').toString(),
                destinataireNom: '${data['prenomClient'] ?? ''} ${data['nomClient'] ?? ''}'.trim(),
                pdf: () => _buildPdf(data),
              ),
            ),
          if (!readOnly)
            PopupMenuButton<String>(
              onSelected: (v) async {
                final maj = <String, dynamic>{'statut': v};
                if (v == 'payee') {
                  // Facture acquittée : mode + date de règlement (mention sur le PDF).
                  final mode = await showModalBottomSheet<String>(
                    context: context,
                    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
                    builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const ListTile(title: Text('Réglée par', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700))),
                      for (final m in const ['Carte bancaire', 'Espèces', 'Chèque', 'Virement'])
                        ListTile(title: Text(m, style: const TextStyle(fontFamily: 'Galey')), onTap: () => Navigator.pop(ctx, m)),
                    ])),
                  );
                  if (mode == null) return;
                  final reste = (((data['totalTTC'] as num?) ?? 0) - ((data['montantRegle'] as num?) ?? 0)) ;
                  if (reste > 0.005) {
                    // Règlement du reste : total réglé et statut recalculés en base.
                    await Supabase.instance.client.from('facture_reglements').insert({
                      'facture_id': docId, 'uid_eleveur': (data['uidEleveur'] ?? '').toString(),
                      'montant': (reste * 100).roundToDouble() / 100, 'mode': mode,
                      'date_reglement': DateTime.now().toIso8601String().substring(0, 10),
                    });
                    if (context.mounted) Navigator.pop(context);
                    return;
                  }
                  maj['mode_paiement'] = mode;
                  maj['date_paiement'] = DateTime.now().toUtc().toIso8601String();
                } else {
                  maj['date_paiement'] = null;
                }
                await Supabase.instance.client.from('factures').update(maj).eq('id', docId);
                if (context.mounted) Navigator.pop(context);
              },
              itemBuilder: (_) => [
                // Des règlements existent : on les supprime dans « Règlements ».
                if (((data['montantRegle'] as num?) ?? 0) <= 0)
                  const PopupMenuItem(value: 'emise', child: Text('Marquer Émise')),
                const PopupMenuItem(value: 'payee', child: Text('Marquer Payée (acquittée)')),
                const PopupMenuItem(value: 'annulee', child: Text('Annuler')),
              ],
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Émetteur / Client
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _InfoBlock(title: 'Émetteur', lines: [
              (data['nomEmetteur'] ?? '').toString(),
              if ((data['formeJuridiqueEmetteur'] ?? '').toString().isNotEmpty)
                '${data['formeJuridiqueEmetteur']}${(data['capitalEmetteur'] ?? '').toString().isNotEmpty ? ' — capital ${data['capitalEmetteur']}' : ''}',
              '${data['rueEmetteur'] ?? ''}',
              '${data['cpEmetteur'] ?? ''} ${data['villeEmetteur'] ?? ''}',
              (data['paysEmetteur'] ?? '').toString(),
              if ((data['telEmetteur'] ?? '').toString().isNotEmpty) 'Tél. : ${data['telEmetteur']}',
              if ((data['siretEmetteur'] ?? '').toString().isNotEmpty) 'SIRET : ${data['siretEmetteur']}',
              if ((data['tvaEmetteur'] ?? '').toString().isNotEmpty) 'N° TVA : ${data['tvaEmetteur']}',
              if ((data['rcsEmetteur'] ?? '').toString().isNotEmpty) (data['rcsEmetteur']).toString(),
              if ((data['rmEmetteur'] ?? '').toString().isNotEmpty) 'RM : ${data['rmEmetteur']}',
            ])),
            const SizedBox(width: 12),
            Expanded(child: _InfoBlock(title: 'Client :', lines: [
              '${data['prenomClient'] ?? ''} ${data['nomClient'] ?? ''}'.trim(),
              '${data['rueClient'] ?? ''}',
              '${data['cpClient'] ?? ''} ${data['villeClient'] ?? ''}',
              (data['paysClient'] ?? '').toString(),
              if ((data['emailClient'] ?? '').toString().isNotEmpty) (data['emailClient']).toString(),
              if ((data['telephoneClient'] ?? '').toString().isNotEmpty) (data['telephoneClient']).toString(),
              if ((data['siretClient'] ?? '').toString().isNotEmpty) 'SIRET : ${data['siretClient']}',
              if ((data['tvaClient'] ?? '').toString().isNotEmpty) 'N° TVA : ${data['tvaClient']}',
            ])),
          ]),
          const SizedBox(height: 16),
          // Dates
          _Card(child: Wrap(spacing: 24, runSpacing: 8, children: [
            _DateChip(label: 'Facture', value: data['dateFacture'] ?? ''),
            _DateChip(label: 'Prestation', value: data['datePrestation'] ?? ''),
            if ((data['dateEcheance'] ?? '').isNotEmpty)
              _DateChip(label: 'Échéance', value: data['dateEcheance'] ?? ''),
          ])),
          const SizedBox(height: 16),
          // Lignes
          _Card(child: Column(children: [
            _TableHeader(franchise: franchise),
            _AnimauxFacture(animauxDeLaFacture(lignes)),
            ...lignes.map((l) => _TableRow(ligne: l, franchise: franchise)),
          ])),
          const SizedBox(height: 16),
          // Totaux
          Align(
            alignment: Alignment.centerRight,
            child: _Card(child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (!franchise) ...[
                _TotalRow(label: 'Total HT', value: '${totalHT.toStringAsFixed(2)} €'),
                _TotalRow(label: 'TVA', value: '${totalTVA.toStringAsFixed(2)} €'),
              ],
              _TotalRow(label: 'Total TTC', value: '${totalTTC.toStringAsFixed(2)} €', bold: true),
            ])),
          ),
          const SizedBox(height: 16),
          // Paiement
          _Card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _DetailRow(label: 'Mode de paiement', value: data['modePaiement'] ?? ''),
            if ((data['delaiPaiement'] ?? '').isNotEmpty)
              _DetailRow(label: 'Délai', value: '${data['delaiPaiement']} jours'),
          ])),
          if ((data['typeFacture'] ?? '') != 'avoir' && !['annulee', 'brouillon'].contains(data['statut'])) ...[
            const SizedBox(height: 16),
            _ReglementsFacture(data: data, docId: docId, readOnly: readOnly),
          ],
          if ((data['noteComplementaire'] ?? '').isNotEmpty) ...[
            const SizedBox(height: 16),
            _Card(child: Text(data['noteComplementaire'], style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
          ],
          const SizedBox(height: 16),
          _MentionsLegales(franchise: franchise, escompte: data['conditionsEscompte'] as String?),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              icon: const Icon(Icons.print_outlined, color: Colors.white),
              label: const Text('Imprimer / Enregistrer en PDF',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, color: Colors.white)),
              style: ElevatedButton.styleFrom(
                backgroundColor: _green,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () async {
                final bytes = await _buildPdf(data);
                await Printing.layoutPdf(onLayout: (_) async => bytes);
              },
            ),
          ),
          if (!readOnly && (data['typeFacture'] ?? '') != 'avoir' && (data['statut'] ?? 'emise') != 'annulee') ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.undo_outlined, size: 18),
                label: const Text('Créer un avoir (corriger cette facture)',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _teal,
                  side: const BorderSide(color: _teal),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () => _creerAvoir(context),
              ),
            ),
          ],
        ]),
      ),
    );
  }

  Future<void> _creerAvoir(BuildContext context) async {
    final lignes = List<Map<String, dynamic>>.from(data['lignes'] ?? []);
    final numRef = _numAff(data);
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => CreerFacturePage(
        clientNom: data['nomClient'] as String?,
        clientPrenom: data['prenomClient'] as String?,
        clientEmail: data['emailClient'] as String?,
        clientTel: data['telephoneClient'] as String?,
        typeFacture: 'avoir',
        factureParenteId: docId,
        franchiseInitiale: data['regimeTVA'] == 'franchise',
        noteInitiale: 'Avoir sur la facture n° $numRef.',
        lignesPrefill: lignes.map((l) => FacturePrefillLigne(
              designation: 'Avoir — ${l['designation'] ?? ''}',
              description: (l['description'] ?? '').toString(),
              prixHT: -((l['prixUnitaireHT'] as num?)?.toDouble() ?? 0),
              quantite: (l['quantite'] as num?)?.toDouble() ?? 1,
              tauxTVA: (l['tauxTVA'] as num?)?.toDouble() ?? 20,
              // L'avoir annule le montant réellement facturé (remise comprise).
              remisePct: (l['remisePct'] as num?)?.toDouble(),
              remiseMotif: l['remiseMotif']?.toString(),
            )).toList(),
      ),
    ));
  }
}

// ─────────────────────────────────────────────────────────────
// 3. CREATE PAGE
// ─────────────────────────────────────────────────────────────
/// Une ligne pré-remplie à la création d'une facture.
class FacturePrefillLigne {
  final String designation;
  final String description;
  final double prixHT;
  /// Prix affiché TTC (catalogue, tarif annoncé au client) : le HT est
  /// déduit selon le régime de TVA (franchise : HT = TTC), pour que le total
  /// facturé reste le prix annoncé.
  final double? prixTTC;
  final double quantite;
  final double tauxTVA;
  /// Rattachement : un animal (section du PDF) ou prestation commune.
  final String? animalId;
  final String? animalNom;
  final String? animalIdentification;
  /// Animaux couverts par la ligne quand il y en a plusieurs (acompte groupé).
  final List<Map<String, dynamic>> animaux;
  final bool commune;
  /// Remise en % (une par ligne) et son motif.
  final double? remisePct;
  final String? remiseMotif;
  /// Séjour de pension facturé par cette ligne (facture groupée).
  final String? pensionEntreeId;
  const FacturePrefillLigne({
    required this.designation,
    this.description = '',
    this.prixHT = 0,
    this.prixTTC,
    this.quantite = 1,
    this.tauxTVA = 20,
    this.animalId,
    this.animalNom,
    this.animalIdentification,
    this.animaux = const [],
    this.commune = false,
    this.remisePct,
    this.remiseMotif,
    this.pensionEntreeId,
  });
}

class CreerFacturePage extends StatefulWidget {
  final String? clientNom;
  final String? clientPrenom;
  final String? clientEmail;
  final String? clientTel;
  final String? clientRue;
  final String? clientCp;
  final String? clientVille;
  final List<FacturePrefillLigne> lignesPrefill;
  final String? noteInitiale;
  final String? typeFacture; // 'acompte' | 'solde' | 'avoir' | null
  final String? factureParenteId; // facture corrigée (pour un avoir)
  /// Acompte d'une garde : son 1er RDV (factures.acompte_rdv_id), déduit ensuite.
  final String? acompteRdvId;
  final bool franchiseInitiale;
  // Traçabilité optionnelle (facture émise depuis un RDV / un animal — garde…).
  /// Facture d'un forfait éducateur : reliée à forfaits_souscrits.facture_id.
  final String? forfaitSouscritId;
  /// Facture d'un devis accepté : reliée à tous les forfaits activés par ce devis.
  final String? devisId;
  /// Tous les animaux du RDV, proposés sur chaque ligne de la facture.
  final List<String> animauxIds;
  final String? sourceRdvId;      // RDV « ancre »
  final List<String> sourceRdvIds; // tous les RDV couverts (garde multi-jours)
  /// Facture d'une consultation / séance : envoyée au client à la fin de la
  /// séance (avec CR, ordonnance…), pas à l'émission.
  final bool envoiEnFinDeSeance;
  final String? sourceAnimalId;
  final String? sourcePensionEntreeId; // séjour pension d'origine
  final String? clientUid;
  final String? clientProfileId;

  const CreerFacturePage({
    super.key,
    this.clientNom,
    this.clientPrenom,
    this.clientEmail,
    this.clientTel,
    this.clientRue,
    this.clientCp,
    this.clientVille,
    this.lignesPrefill = const [],
    this.noteInitiale,
    this.typeFacture,
    this.factureParenteId,
    this.acompteRdvId,
    this.franchiseInitiale = false,
    this.sourceRdvId,
    this.forfaitSouscritId,
    this.devisId,
    this.animauxIds = const [],
    this.sourceRdvIds = const [],
    this.envoiEnFinDeSeance = false,
    this.sourceAnimalId,
    this.sourcePensionEntreeId,
    this.clientUid,
    this.clientProfileId,
  });

  @override
  State<CreerFacturePage> createState() => _CreerFacturePageState();
}

class _CreerFacturePageState extends State<CreerFacturePage> {
  final _formKey = GlobalKey<FormState>();
  bool _saving = false;
  String? _profileId; // résolu dans _loadUserData

  // Émetteur
  final _nomEmetteur = TextEditingController();
  final _rueEmetteur = TextEditingController();
  final _cpEmetteur = TextEditingController();
  final _villeEmetteur = TextEditingController();
  final _paysEmetteur = TextEditingController(text: 'France');
  final _telEmetteur = TextEditingController();
  final _siretEmetteur = TextEditingController();
  final _tvaEmetteur = TextEditingController();
  final _emailEmetteur = TextEditingController();
  final _formeJuridiqueEmetteur = TextEditingController();
  final _capitalEmetteur = TextEditingController();
  final _rcsEmetteur = TextEditingController();
  final _rmEmetteur = TextEditingController();
  final _conditionsEscompte = TextEditingController(text: _kEscompteDefaut);

  // Client
  final _prenomClient = TextEditingController();
  final _nomClient = TextEditingController();
  final _rueClient = TextEditingController();
  final _cpClient = TextEditingController();
  final _villeClient = TextEditingController();
  final _paysClient = TextEditingController(text: 'France');
  final _emailClient = TextEditingController();
  final _telClient = TextEditingController();
  final _siretClient = TextEditingController();
  final _tvaClient = TextEditingController();

  // Facture
  String _dateFacture = DateFormat('dd/MM/yyyy').format(DateTime.now());
  String _datePrestation = DateFormat('dd/MM/yyyy').format(DateTime.now());
  String _dateEcheance = DateFormat('dd/MM/yyyy').format(DateTime.now().add(const Duration(days: 30)));
  String _modePaiement = 'Virement bancaire';
  /// Réglée à l'émission : facture acquittée (PAYÉE), c'est elle qui est envoyée.
  bool _acquittee = false;
  final _delaiPaiement = TextEditingController(text: '30');
  final _noteComplementaire = TextEditingController();
  bool _franchise = false;

  // Lignes
  List<_Ligne> _lignes = [];
  /// Animaux de la facture (lignes préparées + animal source) : nom et
  /// identification, pour rattacher chaque ligne à un animal ou au dossier client.
  List<({String id, String nom, String identification})> _animauxFacture = [];

  Future<void> _chargerAnimauxFacture() async {
    final ids = {
      for (final l in widget.lignesPrefill) if ((l.animalId ?? '').isNotEmpty) l.animalId!,
      if ((widget.sourceAnimalId ?? '').isNotEmpty) widget.sourceAnimalId!,
      ...widget.animauxIds,
    }.toList();
    if (ids.isEmpty) return;
    try {
      final rows = await Supabase.instance.client.from('animaux').select('id, nom, identification').inFilter('id', ids);
      final liste = [
        for (final a in rows as List)
          (id: a['id'].toString(), nom: (a['nom'] ?? 'Animal').toString(), identification: (a['identification'] ?? '').toString()),
      ];
      if (!mounted) return;
      setState(() {
        _animauxFacture = liste;
        // Un seul animal et lignes non rattachées : toutes à cet animal.
        for (final l in _lignes) {
          if (l.commune) continue;
          final a = liste.where((x) => x.id == l.animalId).firstOrNull ?? (liste.length == 1 && l.animalId == null && l.animalNom == null && l.animaux.isEmpty ? liste.first : null);
          if (a != null) { l.animalId = a.id; l.animalNom = a.nom; if (a.identification.isNotEmpty) l.animalIdentification = a.identification; }
        }
      });
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    // Pré-remplissage éventuel (facturation depuis une prestation taxi / photo /
    // toilettage, un RDV de garde…).
    if (widget.clientNom != null) _nomClient.text = widget.clientNom!;
    if (widget.clientPrenom != null) _prenomClient.text = widget.clientPrenom!;
    if (widget.clientEmail != null) _emailClient.text = widget.clientEmail!;
    if (widget.clientTel != null) _telClient.text = widget.clientTel!;
    if (widget.clientRue != null) _rueClient.text = widget.clientRue!;
    if (widget.clientCp != null) _cpClient.text = widget.clientCp!;
    if (widget.clientVille != null) _villeClient.text = widget.clientVille!;
    if (widget.noteInitiale != null) _noteComplementaire.text = widget.noteInitiale!;
    _franchise = widget.franchiseInitiale;
    for (final l in widget.lignesPrefill) {
      final ligne = _Ligne()
        ..designation.text = l.designation
        ..description.text = l.description
        ..quantite.text = l.quantite.toStringAsFixed(0)
        ..prixHT.text = l.prixHT.toStringAsFixed(2)
        ..tauxTVA = l.tauxTVA
        ..prixTTCRef = l.prixTTC
        ..animalId = l.animalId
        ..animalNom = l.animalNom
        ..animalIdentification = l.animalIdentification
        ..animaux = l.animaux
        ..commune = l.commune
        ..poserRemise(l.remisePct, l.remiseMotif)
        ..pensionEntreeId = l.pensionEntreeId;
      _lignes.add(ligne);
    }
    _appliquerPrixTTC();
    _chargerAnimauxFacture();
    _loadUserData();
  }

  /// Lignes saisies en TTC (prix annoncé) : HT recalculé selon le régime de
  /// TVA et le taux de la ligne. Une saisie manuelle du prix HT les libère.
  void _appliquerPrixTTC() {
    for (final l in _lignes) {
      final ttc = l.prixTTCRef;
      if (ttc == null) continue;
      final ht = _franchise ? ttc : ttc / (1 + l.tauxTVA / 100);
      l.prixHT.text = ht.toStringAsFixed(2);
    }
  }

  Future<void> _loadUserData() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final supa = Supabase.instance.client;
    // Profil depuis Firestore (repli pour les infos élevage historiques)
    final doc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
    final d = doc.data() ?? {};

    // Profil actif (pas is_main) : un pro secondaire facture avec sa propre identité.
    // User_Info.activeProfileId peut être vide (même piège que pro_agenda.dart
    // _resolveProProfileId) — un repli direct sur is_main donnait alors le nom
    // du profil PRINCIPAL du compte (souvent l'élevage), pas celui du pro qui
    // facture réellement (ex. pet-sitter secondaire) → mauvais nom émetteur,
    // y compris dans la notif « Nouvelle facture — … » envoyée au client.
    var activePid = User_Info.activeProfileId.isNotEmpty ? User_Info.activeProfileId : null;
    if (activePid == null && User_Info.availableProfiles.isNotEmpty) {
      // « Premier profil non-particulier » est ambigu dès que le compte a
      // PLUSIEURS profils pro secondaires (ex. garde + association) : l'ordre
      // de la liste est arbitraire et peut désigner le mauvais profil (facture
      // pet-sitting émise avec le profil_id de l'association). User_Info.catPro
      // reflète le sous-type réellement actif, y compris quand ce profil est
      // le profil principal du compte (activeProfileId vide) — on le préfère,
      // et on ne retombe sur « premier non-particulier » que s'il ne matche rien.
      final proProfile = User_Info.availableProfiles.firstWhere(
        (p) => p['profile_type'] == User_Info.catPro,
        orElse: () => User_Info.availableProfiles.firstWhere(
          (p) => p['profile_type'] != 'particulier',
          orElse: () => User_Info.availableProfiles.first,
        ),
      );
      activePid = proProfile['id']?.toString();
      if (activePid != null && activePid.isEmpty) activePid = null;
    }
    Map<String, dynamic>? prof;
    try {
      final pq = supa.from('user_profiles_complet').select(
          'id, nom, rue_pro, code_postal_pro, ville_pro, pays_pro, phone_number, phone, telephone, email_contact, rue, code_postal, ville, siret, numero_tva, '
          'forme_juridique_pro, capital_social_pro, rcs_pro, rm_pro, regime_tva_pro, iban_pro, bic_pro');
      prof = activePid != null
          ? await pq.eq('id', activePid).maybeSingle()
          : await pq.eq('uid', uid).eq('is_main', true).maybeSingle();
    } catch (_) {}
    _profileId = (prof?['id'] as String?) ?? activePid;

    // Repli : dernière facture émise (si le profil n'a pas encore tout).
    Map<String, dynamic>? lastFact;
    try {
      final fq = supa.from('factures').select(
          'nom_emetteur, rue_emetteur, cp_emetteur, ville_emetteur, pays_emetteur, tel_emetteur, '
          'siret_emetteur, tva_emetteur, forme_juridique_emetteur, capital_emetteur, rcs_emetteur, '
          'rm_emetteur, email_emetteur, conditions_escompte, note_complementaire');
      final fr = await (_profileId != null
              ? fq.eq('profile_id', _profileId!)
              : fq.eq('uid_eleveur', uid))
          .order('created_at', ascending: false)
          .limit(1);
      if (fr.isNotEmpty) lastFact = Map<String, dynamic>.from(fr.first);
    } catch (_) {}

    if (!mounted) return;
    // Priorité : profil pro → dernière facture → Firestore.
    String pick(String? profileVal, String factKey, [String? firestoreVal]) {
      if (profileVal != null && profileVal.trim().isNotEmpty) return profileVal;
      final f = lastFact?[factKey]?.toString();
      if (f != null && f.trim().isNotEmpty) return f;
      return firestoreVal ?? '';
    }
    setState(() {
      _nomEmetteur.text = pick(prof?['nom'] as String?, 'nom_emetteur', d['nameElevage'] ?? d['firstname']);
      String? pv(List<String> cles) {
        for (final k in cles) {
          final v = (prof?[k] ?? '').toString().trim();
          if (v.isNotEmpty) return v;
        }
        return null;
      }
      _rueEmetteur.text = pick(pv(['rue_pro', 'rue']), 'rue_emetteur', d['rueElevage']);
      _cpEmetteur.text = pick(pv(['code_postal_pro', 'code_postal']), 'cp_emetteur', d['codePostalElevage']);
      _villeEmetteur.text = pick(pv(['ville_pro', 'ville']), 'ville_emetteur', d['villeElevage']);
      _paysEmetteur.text = pick(prof?['pays_pro'] as String?, 'pays_emetteur', d['paysElevage'] ?? 'France');
      _telEmetteur.text = pick(pv(['phone_number', 'phone', 'telephone']), 'tel_emetteur', d['numeroElevage'] ?? d['phone_number']);
      _siretEmetteur.text = pick(prof?['siret'] as String?, 'siret_emetteur', d['siret']);
      _tvaEmetteur.text = pick(prof?['numero_tva'] as String?, 'tva_emetteur', d['numeroTVA']);
      _emailEmetteur.text = pick(pv(['email_contact']), 'email_emetteur', d['email']);
      _formeJuridiqueEmetteur.text = pick(prof?['forme_juridique_pro'] as String?, 'forme_juridique_emetteur');
      _capitalEmetteur.text = pick(prof?['capital_social_pro'] as String?, 'capital_emetteur');
      _rcsEmetteur.text = pick(prof?['rcs_pro'] as String?, 'rcs_emetteur', d['rcs']);
      _rmEmetteur.text = pick(prof?['rm_pro'] as String?, 'rm_emetteur');
      final esc = lastFact?['conditions_escompte']?.toString();
      _conditionsEscompte.text = (esc != null && esc.trim().isNotEmpty) ? esc : _kEscompteDefaut;
      if ((prof?['regime_tva_pro'] as String?) == 'franchise') _franchise = true;
      _appliquerPrixTTC();
      final iban = (prof?['iban_pro'] as String?)?.trim() ?? '';
      final bic = (prof?['bic_pro'] as String?)?.trim() ?? '';
      if (_noteComplementaire.text.trim().isEmpty && iban.isNotEmpty) {
        _noteComplementaire.text = 'Règlement par virement — IBAN $iban${bic.isNotEmpty ? ' · BIC $bic' : ''}';
      }
    });
    await _loadClientData();
  }

  /// Complète l'adresse/téléphone/SIRET du client depuis son profil
  /// (clientProfileId, à défaut clientUid → profil principal) — jusqu'ici
  /// seuls nom/prénom/email/téléphone passés en paramètre étaient pré-remplis,
  /// le reste restait vide même quand le client est un compte PetsMatch connu
  /// (ex. un élevage qui réserve une prestation de garde).
  Future<void> _loadClientData() async {
    if (widget.clientProfileId == null && widget.clientUid == null) return;
    final supa = Supabase.instance.client;
    try {
      const cols = 'rue, code_postal, ville, pays, phone, rue_pro, code_postal_pro, '
          'ville_pro, pays_pro, phone_number, siret, numero_tva';
      final cprof = widget.clientProfileId != null
          ? await supa.from('user_profiles_complet').select(cols)
              .eq('id', widget.clientProfileId!).maybeSingle()
          : await supa.from('user_profiles_complet').select(cols)
              .eq('uid', widget.clientUid!).eq('is_main', true).maybeSingle();
      if (cprof == null || !mounted) return;
      // Les colonnes génériques (rue/ville/…) sont renseignées pour tous les
      // types de profil (particulier ou pro) ; les "_pro" ne le sont que
      // pour certains flux d'édition — repli si les génériques sont vides.
      String pickC(String? generic, String? pro) =>
          (generic != null && generic.trim().isNotEmpty) ? generic : (pro?.trim() ?? '');
      setState(() {
        if (_rueClient.text.trim().isEmpty) {
          _rueClient.text = pickC(cprof['rue'] as String?, cprof['rue_pro'] as String?);
        }
        if (_cpClient.text.trim().isEmpty) {
          _cpClient.text = pickC(cprof['code_postal'] as String?, cprof['code_postal_pro'] as String?);
        }
        if (_villeClient.text.trim().isEmpty) {
          _villeClient.text = pickC(cprof['ville'] as String?, cprof['ville_pro'] as String?);
        }
        if (_paysClient.text.trim().isEmpty) {
          final p = pickC(cprof['pays'] as String?, cprof['pays_pro'] as String?);
          if (p.isNotEmpty) _paysClient.text = p;
        }
        if (_telClient.text.trim().isEmpty) {
          _telClient.text = pickC(cprof['phone'] as String?, cprof['phone_number'] as String?);
        }
        final siret = (cprof['siret'] as String?)?.trim() ?? '';
        if (_siretClient.text.trim().isEmpty && siret.isNotEmpty) _siretClient.text = siret;
        final tva = (cprof['numero_tva'] as String?)?.trim() ?? '';
        if (_tvaClient.text.trim().isEmpty && tva.isNotEmpty) _tvaClient.text = tva;
      });
    } catch (_) {}
  }

  Future<void> _pickDate(String field) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      locale: const Locale('fr'),
    );
    if (picked == null) return;
    final formatted = DateFormat('dd/MM/yyyy').format(picked);
    setState(() {
      if (field == 'facture') _dateFacture = formatted;
      if (field == 'prestation') _datePrestation = formatted;
      if (field == 'echeance') _dateEcheance = formatted;
    });
  }

  double get _totalHT => (_lignes.fold<double>(0, (s, l) => s + l.totalHT) * 100).roundToDouble() / 100;
  double get _totalTVA => (_lignes.fold<double>(0, (s, l) => s + l.montantTVA) * 100).roundToDouble() / 100;
  double get _totalTTC => _franchise ? _totalHT : ((_totalHT + _totalTVA) * 100).roundToDouble() / 100;
  double get _totalRemises => (_lignes.fold<double>(0, (s, l) => s + l.montantRemiseHT) * 100).roundToDouble() / 100;

  /// Remise sur toute la facture, sur un animal ou tarif dégressif : remplace
  /// la remise des lignes visées (une seule par ligne, pas de cumul).
  Future<void> _remiseFacture(String mode) async {
    final pctCtrl = TextEditingController(text: '10');
    final pct3Ctrl = TextEditingController(text: '20');
    String? animal = _animauxFacture.length == 1 ? _animauxFacture.first.id : null;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setM) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(mode == 'globale' ? 'Remise sur toute la facture' : mode == 'animal' ? 'Remise sur un animal' : 'Tarif dégressif plusieurs animaux',
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 12),
          if (mode == 'animal') ...[
            DropdownButtonFormField<String>(
              initialValue: animal,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Animal', isDense: true, border: OutlineInputBorder()),
              items: [for (final a in _animauxFacture) DropdownMenuItem(value: a.id, child: Text(a.nom, style: const TextStyle(fontFamily: 'Galey')))],
              onChanged: (v) => setM(() => animal = v),
            ),
            const SizedBox(height: 10),
          ],
          Row(children: [
            Expanded(child: TextField(controller: pctCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: mode == 'degressif' ? '2e animal (%)' : 'Remise (%)', isDense: true, border: const OutlineInputBorder()))),
            if (mode == 'degressif') ...[
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: pct3Ctrl, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: '3e et suivants (%)', isDense: true, border: OutlineInputBorder()))),
            ],
          ]),
          if (mode == 'degressif')
            const Padding(padding: EdgeInsets.only(top: 6), child: Text(
                'Le 1er animal reste au plein tarif ; les prestations communes ne sont pas remisées.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.black45))),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler'))),
            const SizedBox(width: 10),
            Expanded(child: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _teal, foregroundColor: Colors.white),
              onPressed: mode == 'animal' && animal == null ? null : () => Navigator.pop(ctx, true),
              child: const Text('Appliquer'))),
          ]),
        ]),
      )),
    );
    if (ok != true || !mounted) return;
    double lire(TextEditingController c) => (double.tryParse(c.text.replaceAll(',', '.')) ?? 0).clamp(0, 100).toDouble();
    final p = lire(pctCtrl), p3 = lire(pct3Ctrl);
    final ordre = animauxDesLignes(_lignes.map((l) => (animalId: l.animalId, animalNom: l.animalNom, commune: l.commune)));
    int rang(_Ligne l) => l.commune ? -1 : ordre.indexOf(l.animalId ?? l.animalNom ?? '');
    final a = _animauxFacture.where((x) => x.id == animal).firstOrNull;
    double? cible(_Ligne l) => switch (mode) {
      'globale' => p,
      'animal' => !l.commune && l.animalId == a?.id ? p : null,
      _ => rang(l) < 1 ? null : rang(l) == 1 ? p : p3,
    };
    String motif(_Ligne l) => mode == 'globale' ? 'Remise globale' : mode == 'animal' ? 'Remise ${a?.nom ?? ''}'.trim()
        : 'Tarif dégressif — ${rang(l) + 1}e animal';
    final remplacees = _lignes.where((l) { final c = cible(l); return c != null && (l.remise ?? 0) > 0 && l.remise != c; }).length;
    if (remplacees > 0) {
      final go = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        content: Text('$remplacees ligne${remplacees > 1 ? 's ont' : ' a'} déjà une remise : elle sera remplacée (les remises ne se cumulent pas). Continuer ?',
            style: const TextStyle(fontFamily: 'Galey')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continuer')),
        ],
      ));
      if (go != true) return;
    }
    setState(() {
      for (final l in _lignes) {
        final c = cible(l);
        if (c == null) continue;
        l.poserRemise(c, motif(l));
      }
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_lignes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ajoutez au moins une ligne')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final uid = FirebaseAuth.instance.currentUser!.uid;
      final d = _buildData();
      // Le numéro (AAAA-NNNN, séquence sans rupture) est attribué par le serveur.
      final ligneFacture = <String, dynamic>{
        'id':                  _uuid(),
        'uid_eleveur':         uid,
        if (_profileId != null) 'profile_id': _profileId,
        'profil_source':       (User_Info.activeType == 'association' || User_Info.isAssociation)
            ? 'association'
            : (User_Info.isPro && User_Info.catPro.isNotEmpty && User_Info.catPro != 'eleveur')
                ? User_Info.catPro
                : 'eleveur',
        if (widget.typeFacture != null) 'type_facture': widget.typeFacture,
        if (widget.factureParenteId != null) 'facture_parente_id': widget.factureParenteId,
        if (widget.sourceRdvId != null) 'source_rdv_id': widget.sourceRdvId,
        if (widget.sourceAnimalId != null) 'source_animal_id': widget.sourceAnimalId,
        if (widget.sourcePensionEntreeId != null) 'source_pension_entree_id': widget.sourcePensionEntreeId,
        if (widget.clientUid != null) 'client_uid': widget.clientUid,
        if (widget.clientProfileId != null) 'client_profile_id': widget.clientProfileId,
        'date_facture':        _frToIso(d['dateFacture']),
        'date_prestation':     _frToIso(d['datePrestation']),
        'date_echeance':       _frToIso(d['dateEcheance']),
        'lignes':              d['lignes'],
        'total_ht':            d['totalHT'],
        'total_tva':           d['totalTVA'],
        'total_ttc':           d['totalTTC'],
        'regime_tva':          d['regimeTVA'],
        'nom_client':          d['nomClient'],
        'prenom_client':       d['prenomClient'],
        'email_client':        d['emailClient'],
        'telephone_client':    d['telephoneClient'],
        'rue_client':          d['rueClient'],
        'cp_client':           d['cpClient'],
        'ville_client':        d['villeClient'],
        'pays_client':         d['paysClient'],
        'siret_client':        d['siretClient'],
        'tva_client':          d['tvaClient'],
        'nom_emetteur':        d['nomEmetteur'],
        'rue_emetteur':        d['rueEmetteur'],
        'cp_emetteur':         d['cpEmetteur'],
        'ville_emetteur':      d['villeEmetteur'],
        'pays_emetteur':       d['paysEmetteur'],
        'tel_emetteur':        d['telEmetteur'],
        'siret_emetteur':      d['siretEmetteur'],
        'tva_emetteur':        d['tvaEmetteur'],
        'forme_juridique_emetteur': d['formeJuridiqueEmetteur'],
        'capital_emetteur':    d['capitalEmetteur'],
        'rcs_emetteur':        d['rcsEmetteur'],
        'rm_emetteur':         d['rmEmetteur'],
        'email_emetteur':      d['emailEmetteur'],
        'mode_paiement':       d['modePaiement'],
        'delai_paiement':      d['delaiPaiement'],
        'conditions_escompte': d['conditionsEscompte'],
        'note_complementaire': d['noteComplementaire'],
        'statut':              'emise',
        if (widget.acompteRdvId != null) 'acompte_rdv_id': widget.acompteRdvId,
      };
      Map<String, dynamic> inserted;
      try {
        inserted = await Supabase.instance.client.from('factures').insert(ligneFacture)
            .select('id, numero_affichage, numero_facture').single();
      } on PostgrestException catch (e) {
        // migration_garde_acompte_forfaits.sql pas encore passée.
        if (widget.acompteRdvId == null || !e.message.contains('acompte_rdv_id')) rethrow;
        inserted = await Supabase.instance.client.from('factures').insert(ligneFacture..remove('acompte_rdv_id'))
            .select('id, numero_affichage, numero_facture').single();
      }
      final factureId = inserted['id'] as String;
      d['numeroAffichage'] = inserted['numero_affichage'];
      d['numeroFacture'] = inserted['numero_facture'];

      // Réglée à l'émission : passage en « payée » (mode + date de règlement),
      // comme « Marquer Payée » ; le PDF envoyé porte le tampon PAYÉE.
      if (_acquittee && widget.typeFacture != 'avoir') {
        final datePaiement = DateTime.now().toUtc().toIso8601String();
        try {
          await Supabase.instance.client.from('factures').update({
            'statut': 'payee', 'mode_paiement': _modePaiement, 'date_paiement': datePaiement,
          }).eq('id', factureId);
          d['statut'] = 'payee';
          d['datePaiement'] = datePaiement;
        } catch (_) {}
      }

      if (widget.forfaitSouscritId != null) {
        try {
          await Supabase.instance.client.from('forfaits_souscrits')
              .update({'facture_id': factureId}).eq('id', widget.forfaitSouscritId!);
        } catch (_) {}
      }
      if (widget.devisId != null) {
        try {
          await Supabase.instance.client.from('forfaits_souscrits')
              .update({'facture_id': factureId}).eq('devis_id', widget.devisId!);
        } catch (_) {}
      }

      // Marque les RDV couverts (garde de plusieurs jours = N lignes `rdv`).
      final rdvIds = {
        ...widget.sourceRdvIds,
        if (widget.sourceRdvId != null) widget.sourceRdvId!,
      }.where((s) => s.isNotEmpty).toList();
      if (rdvIds.isNotEmpty) {
        try {
          await Supabase.instance.client.from('rdv')
              .update({'facture_id': factureId}).inFilter('id', rdvIds);
        } catch (_) {}
      }

      // PDF figé : généré une fois, archivé (bucket privé) avec son empreinte
      // SHA-256, puis proposé au client par email.
      final bytes = await _buildPdf(d);
      await _archiverEtEnvoyer(factureId, bytes, d);

      // Le PDF est déjà archivé (_archiverEtEnvoyer ci-dessus) et reste
      // accessible à tout moment depuis la fiche facture (bouton Imprimer) —
      // pas besoin d'ouvrir la boîte d'impression système ici. On amène
      // directement sur « Mes Factures » pour retrouver la facture émise.
      if (!mounted) return;
      // Facture d'un RDV (fin de séance / consultation) : retour au RDV en cours.
      if (widget.sourceRdvId != null || widget.sourceRdvIds.isNotEmpty) {
        Navigator.pop(context, true);
        return;
      }
      final wasAssociation = User_Info.activeType == 'association' || User_Info.isAssociation;
      Navigator.pushReplacement(context, MaterialPageRoute(
        builder: (_) => FacturationPage(isAssociation: wasAssociation),
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _archiverEtEnvoyer(String factureId, Uint8List bytes, Map<String, dynamic> d) async {
    final supa = Supabase.instance.client;
    final uid = FirebaseAuth.instance.currentUser?.uid ?? 'inconnu';
    String? pdfUrl;
    try {
      final path = 'factures/$uid/$factureId.pdf';
      // Stockage privé : la facture s'ouvre via un lien temporaire (lien-document)
      await supa.storage.from('documents').uploadBinary(
        path, bytes,
        fileOptions: const FileOptions(contentType: 'application/pdf', upsert: true),
      );
      pdfUrl = supa.storage.from('documents').getPublicUrl(path);
      final hash = sha256.convert(bytes).toString();
      await supa.from('factures').update({
        'pdf_url': pdfUrl,
        'pdf_hash': hash,
        'pdf_emis_le': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', factureId);
      d['pdfUrl'] = pdfUrl;
    } catch (_) {}

    // Envoi au client : email (endpoint site) + notification in-app si compte.
    // Facture d'un RDV (consultation, séance) : envoyée à la fin de la
    // consultation avec le compte rendu et l'ordonnance, pas en double ici.
    if (widget.envoiEnFinDeSeance) return;
    final email = (d['emailClient'] as String?)?.trim() ?? '';
    if (email.isEmpty) return;
    try {
      await http.post(
        Uri.parse('$kSiteBaseUrl/api/facture/notify-email'),
        headers: await siteApiHeaders(),
        body: jsonEncode({
          'email': email,
          'client_nom': '${d['prenomClient'] ?? ''} ${d['nomClient'] ?? ''}'.trim().isEmpty
              ? 'Client' : '${d['prenomClient'] ?? ''} ${d['nomClient'] ?? ''}'.trim(),
          'pro_nom': d['nomEmetteur'] ?? 'Votre prestataire',
          'numero_facture': _numAff(d),
          'total_ttc': d['totalTTC'],
          if (pdfUrl != null) 'pdf_url': pdfUrl,
        }),
      );
    } catch (_) {}
    try {
      final target = await trouverUtilisateurParEmail(email);
      final clientUid = target?['uid'] as String?;
      if (clientUid != null) {
        // Profil destinataire : celui du client de la facture, sinon son profil
        // particulier — jamais son profil principal par défaut.
        String? profilClient = widget.clientProfileId != null && (widget.clientUid == null || widget.clientUid == clientUid)
            ? widget.clientProfileId : null;
        if (profilClient == null) {
          try {
            final pp = await supa.from('user_profiles_complet').select('id')
                .eq('uid', clientUid).eq('profile_type', 'particulier').limit(1).maybeSingle();
            profilClient = pp?['id']?.toString();
          } catch (_) {}
        }
        await supa.from('notifications').insert({
          'uid': clientUid,
          if (profilClient != null) 'profile_id': profilClient,
          'type': 'facture_recue',
          'title': 'Nouvelle facture — ${d['nomEmetteur'] ?? 'votre prestataire'}',
          'body': 'Facture n° ${_numAff(d)} · ${(d['totalTTC'] as num?)?.toStringAsFixed(2) ?? ''} €',
          'data': {'facture_id': factureId, if (pdfUrl != null) 'url': pdfUrl},
          'read': false,
        });
      }
    } catch (_) {}
  }

  Map<String, dynamic> _buildData() => {
    'typeFacture': widget.typeFacture,
    'dateFacture': _dateFacture,
    'datePrestation': _datePrestation,
    'dateEcheance': _dateEcheance,
    'nomEmetteur': _nomEmetteur.text,
    'rueEmetteur': _rueEmetteur.text,
    'cpEmetteur': _cpEmetteur.text,
    'villeEmetteur': _villeEmetteur.text,
    'paysEmetteur': _paysEmetteur.text,
    'telEmetteur': _telEmetteur.text,
    'siretEmetteur': _siretEmetteur.text,
    'tvaEmetteur': _tvaEmetteur.text,
    'formeJuridiqueEmetteur': _formeJuridiqueEmetteur.text,
    'capitalEmetteur': _capitalEmetteur.text,
    'rcsEmetteur': _rcsEmetteur.text,
    'rmEmetteur': _rmEmetteur.text,
    'emailEmetteur': _emailEmetteur.text,
    'conditionsEscompte': _conditionsEscompte.text.trim().isEmpty ? _kEscompteDefaut : _conditionsEscompte.text.trim(),
    'prenomClient': _prenomClient.text,
    'nomClient': _nomClient.text,
    'rueClient': _rueClient.text,
    'cpClient': _cpClient.text,
    'villeClient': _villeClient.text,
    'paysClient': _paysClient.text,
    'emailClient': _emailClient.text,
    'telephoneClient': _telClient.text,
    'siretClient': _siretClient.text,
    'tvaClient': _tvaClient.text,
    'lignes': _lignes.map((l) => l.toMap()).toList(),
    'totalHT': _totalHT,
    'totalTVA': _franchise ? 0.0 : _totalTVA,
    'totalTTC': _totalTTC,
    'modePaiement': _modePaiement,
    'delaiPaiement': _delaiPaiement.text,
    'regimeTVA': _franchise ? 'franchise' : 'normal',
    'noteComplementaire': _noteComplementaire.text,
    'statut': 'emise',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        title: const Text('Nouvelle facture',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18)),
      ),
      body: Form(
        key: _formKey,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 100),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // ── ÉMETTEUR ──
            _SectionTitle('Votre entreprise'),
            _Card(child: Column(children: [
              _Field(ctrl: _nomEmetteur, label: 'Nom / raison sociale', required: true),
              _Field(ctrl: _rueEmetteur, label: 'Rue', required: true),
              Row(children: [
                Expanded(child: _Field(ctrl: _cpEmetteur, label: 'Code postal', keyboard: TextInputType.number)),
                const SizedBox(width: 12),
                Expanded(child: _Field(ctrl: _villeEmetteur, label: 'Ville', required: true)),
              ]),
              _Field(ctrl: _paysEmetteur, label: 'Pays'),
              _Field(ctrl: _telEmetteur, label: 'Téléphone'),
              _Field(ctrl: _emailEmetteur, label: 'Email', keyboard: TextInputType.emailAddress),
              _Field(ctrl: _siretEmetteur, label: 'SIRET', required: true),
              _Field(ctrl: _tvaEmetteur, label: 'N° TVA intracommunautaire'),
              _Field(ctrl: _formeJuridiqueEmetteur, label: 'Forme juridique (EI, EURL, SAS, association…)'),
              _Field(ctrl: _capitalEmetteur, label: 'Capital social (sociétés) — ex. 5 000 €'),
              _Field(ctrl: _rcsEmetteur, label: 'RCS + ville du greffe (commerçant)'),
              _Field(ctrl: _rmEmetteur, label: 'N° au répertoire des métiers (artisan)'),
            ])),
            const SizedBox(height: 16),

            // ── CLIENT ──
            _SectionTitle('Client'),
            _Card(child: Column(children: [
              Row(children: [
                Expanded(child: _Field(ctrl: _prenomClient, label: 'Prénom')),
                const SizedBox(width: 12),
                Expanded(child: _Field(ctrl: _nomClient, label: 'Nom / société', required: true)),
              ]),
              _Field(ctrl: _rueClient, label: 'Rue', required: true),
              Row(children: [
                Expanded(child: _Field(ctrl: _cpClient, label: 'Code postal', keyboard: TextInputType.number)),
                const SizedBox(width: 12),
                Expanded(child: _Field(ctrl: _villeClient, label: 'Ville', required: true)),
              ]),
              _Field(ctrl: _paysClient, label: 'Pays'),
              _Field(ctrl: _emailClient, label: 'Email', keyboard: TextInputType.emailAddress),
              _Field(ctrl: _telClient, label: 'Téléphone'),
              _Field(ctrl: _siretClient, label: 'SIRET (si pro, facultatif)'),
              _Field(ctrl: _tvaClient, label: 'N° TVA client (facultatif)'),
            ])),
            const SizedBox(height: 16),

            // ── DÉTAILS FACTURE ──
            _SectionTitle('Détails de la facture'),
            _Card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('Le numéro (AAAA-NNNN) est attribué automatiquement à l\'émission, dans une séquence continue.',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
              ),
              _DateRow(label: 'Date de facture', value: _dateFacture, onTap: () => _pickDate('facture')),
              _DateRow(label: 'Date de prestation / livraison', value: _datePrestation, onTap: () => _pickDate('prestation')),
              _DateRow(label: 'Date d\'échéance', value: _dateEcheance, onTap: () => _pickDate('echeance')),
              const SizedBox(height: 8),
              _DropdownField(
                label: 'Mode de paiement',
                value: _modePaiement,
                items: const ['Virement bancaire', 'Chèque', 'Espèces', 'Carte bancaire', 'PayPal'],
                onChanged: (v) => setState(() => _modePaiement = v!),
              ),
              if (widget.typeFacture != 'avoir')
                SwitchListTile(
                  value: _acquittee, activeThumbColor: _green, contentPadding: EdgeInsets.zero, dense: true,
                  onChanged: (v) => setState(() => _acquittee = v),
                  title: const Text('Facture acquittée (réglée aujourd\u2019hui)',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600, color: _dark)),
                  subtitle: const Text('Par le mode de paiement ci-dessus ; le client reçoit la facture marquée PAYÉE.',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
                ),
              _Field(ctrl: _delaiPaiement, label: 'Délai de paiement (jours)', keyboard: TextInputType.number),
              _Field(ctrl: _conditionsEscompte, label: 'Conditions d\'escompte'),
            ])),
            const SizedBox(height: 16),

            // ── TVA ──
            _SectionTitle('TVA'),
            _Card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(_franchise
                    ? 'Franchise en base de TVA'
                    : 'TVA applicable',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600, color: _dark))),
                Switch(
                  value: !_franchise,
                  activeColor: _green,
                  onChanged: (v) => setState(() { _franchise = !v; _appliquerPrixTTC(); }),
                ),
              ]),
              if (_franchise)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF3CD),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'Mention ajoutée sur la facture : "TVA non applicable, art. 293 B du CGI"',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFF856404)),
                  ),
                ),
            ])),
            const SizedBox(height: 16),

            // ── LIGNES ──
            _SectionTitle('Lignes de facturation'),
            ..._lignes.asMap().entries.map((e) => _LigneCard(
              index: e.key,
              ligne: e.value,
              franchise: _franchise,
              animaux: _animauxFacture,
              remisable: widget.typeFacture != 'avoir',
              onChanged: () => setState(_appliquerPrixTTC),
              onDelete: () => setState(() => _lignes.removeAt(e.key)),
            )),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              icon: const Icon(Icons.add, color: _green),
              label: const Text('Ajouter une ligne', style: TextStyle(fontFamily: 'Galey', color: _green, fontWeight: FontWeight.w600)),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: _green),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                minimumSize: const Size(double.infinity, 0),
              ),
              onPressed: () => setState(() => _lignes.add(_Ligne())),
            ),
            if (widget.typeFacture != 'avoir' && _lignes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final m in [
                  ('globale', 'Remise sur toute la facture'),
                  if (_animauxFacture.isNotEmpty) ('animal', 'Remise sur un animal'),
                  if (_animauxFacture.length > 1) ('degressif', 'Tarif dégressif plusieurs animaux'),
                ])
                  ActionChip(
                    label: Text(m.$2, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: _teal)),
                    side: const BorderSide(color: _teal),
                    backgroundColor: Colors.white,
                    onPressed: () => _remiseFacture(m.$1),
                  ),
              ]),
            ],
            const SizedBox(height: 16),

            // ── TOTAUX ──
            if (_lignes.isNotEmpty) ...[
              _Card(child: Column(children: [
                if (_totalRemises > 0)
                  _TotalRow(label: 'Dont remises accordées${_franchise ? '' : ' (HT)'}', value: '-${_totalRemises.toStringAsFixed(2)} €'),
                if (!_franchise) ...[
                  _TotalRow(label: 'Total HT', value: '${_totalHT.toStringAsFixed(2)} €'),
                  _TotalRow(label: 'TVA', value: '${_totalTVA.toStringAsFixed(2)} €'),
                ],
                _TotalRow(label: 'Total TTC', value: '${_totalTTC.toStringAsFixed(2)} €', bold: true),
              ])),
              const SizedBox(height: 16),
            ],

            // ── NOTE ──
            _SectionTitle('Note / informations complémentaires'),
            _Card(child: TextFormField(
              controller: _noteComplementaire,
              maxLines: 4,
              style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Conditions particulières, coordonnées bancaires (IBAN/BIC), références commande…',
                hintStyle: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade400),
                border: InputBorder.none,
              ),
            )),
            const SizedBox(height: 16),
            _MentionsLegales(franchise: _franchise, escompte: _conditionsEscompte.text),
            const SizedBox(height: 24),

            // ── BOUTON ──
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                icon: _saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : const Icon(Icons.check, color: Colors.white),
                label: const Text('Enregistrer et imprimer',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16, color: Colors.white)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _green,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: _saving ? null : _save,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// LIGNE MODEL
// ─────────────────────────────────────────────────────────────
class _Ligne {
  final designation = TextEditingController();
  final description = TextEditingController();
  final quantite = TextEditingController(text: '1');
  final prixHT = TextEditingController(text: '0.00');
  double tauxTVA = 20.0;
  /// Prix TTC de référence (prérempli depuis un tarif affiché TTC) ; null
  /// dès que le prix HT est modifié à la main.
  double? prixTTCRef;
  /// Rattachement (sections du PDF) : animal ou prestation commune.
  String? animalId;
  String? animalNom;
  String? animalIdentification;
  /// Animaux couverts par la ligne quand il y en a plusieurs (acompte groupé).
  List<Map<String, dynamic>> animaux = const [];
  bool commune = false;
  /// Remise en % (une seule par ligne, pas de cumul) et son motif.
  double? remise;
  String? remiseMotif;
  final remiseCtrl = TextEditingController();
  /// Séjour de pension facturé par cette ligne (facture groupée).
  String? pensionEntreeId;
  /// Remise posée hors du champ (prérempli, remise globale / animal / dégressif).
  void poserRemise(double? p, String? motif) {
    remise = (p ?? 0) > 0 ? p : null;
    remiseMotif = remise == null ? null : motif;
    remiseCtrl.text = remise == null ? '' : (remise! == remise!.roundToDouble() ? remise!.toStringAsFixed(0) : remise.toString());
  }

  double get _qty => double.tryParse(quantite.text) ?? 1;
  double get _pu => double.tryParse(prixHT.text) ?? 0;
  double get totalHT => htLigneRemisee(_qty, _pu, remise);
  double get montantRemiseHT => montantRemise(_qty, _pu, remise);
  double get montantTVA => totalHT * tauxTVA / 100;
  double get totalTTC => ((totalHT + montantTVA) * 100).roundToDouble() / 100;

  Map<String, dynamic> toMap() => {
    'designation': designation.text,
    'description': description.text,
    'quantite': double.tryParse(quantite.text) ?? 1,
    'prixUnitaireHT': double.tryParse(prixHT.text) ?? 0,
    'tauxTVA': tauxTVA,
    'totalHT': totalHT,
    'montantTVA': montantTVA,
    'totalTTC': totalTTC,
    if ((remise ?? 0) > 0) ...{
      'remisePct': remise, 'remiseMotif': (remiseMotif ?? '').isEmpty ? 'Remise' : remiseMotif, 'montantRemiseHT': montantRemiseHT,
    },
    if ((pensionEntreeId ?? '').isNotEmpty) 'pensionEntreeId': pensionEntreeId,
    if (animaux.isNotEmpty) 'animaux': animaux,
    if (commune) 'commune': true
    else if (animalId != null || animalNom != null) ...{
      'animalId': animalId, 'animalNom': animalNom,
      if ((animalIdentification ?? '').isNotEmpty) 'animalIdentification': animalIdentification,
    },
  };
}

class _LigneCard extends StatefulWidget {
  final int index;
  final _Ligne ligne;
  final bool franchise;
  final VoidCallback onChanged;
  final VoidCallback onDelete;
  /// Animaux de la facture : rattachement de la ligne (animal ou commune).
  final List<({String id, String nom, String identification})> animaux;
  /// Remise par ligne proposée (pas sur un avoir).
  final bool remisable;
  const _LigneCard({required this.index, required this.ligne, required this.franchise, required this.onChanged, required this.onDelete,
    this.animaux = const [], this.remisable = true});

  @override
  State<_LigneCard> createState() => _LigneCardState();
}

class _LigneCardState extends State<_LigneCard> {
  @override
  Widget build(BuildContext context) {
    final l = widget.ligne;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade100),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 4)],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: const Color(0xFFEEF5EA), borderRadius: BorderRadius.circular(6)),
            child: Text('Ligne ${widget.index + 1}',
                style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: _green, fontWeight: FontWeight.w600)),
          ),
          const Spacer(),
          IconButton(icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20), onPressed: widget.onDelete, padding: EdgeInsets.zero),
        ]),
        const SizedBox(height: 8),
        if (widget.animaux.isNotEmpty) ...[
          DropdownButtonFormField<String>(
            key: ValueKey('rat-${widget.index}-${l.commune ? 'commune' : l.animalId ?? ''}'),
            initialValue: l.commune ? 'commune' : (l.animalId ?? ''),
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Rattachement', isDense: true, border: OutlineInputBorder()),
            items: [
              const DropdownMenuItem(value: '', child: Text('Non rattachée', style: TextStyle(fontFamily: 'Galey', fontSize: 13))),
              for (final a in widget.animaux)
                DropdownMenuItem(value: a.id, child: Text('Animal : ${a.nom}', style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
              if (widget.animaux.length > 1)
                const DropdownMenuItem(value: 'commune', child: Text('Prestation commune (tous les animaux)', style: TextStyle(fontFamily: 'Galey', fontSize: 13))),
            ],
            onChanged: (v) => setState(() {
              final a = widget.animaux.where((x) => x.id == v).firstOrNull;
              l.commune = v == 'commune';
              l.animalId = a?.id; l.animalNom = a?.nom; l.animalIdentification = a?.identification;
              l.animaux = const [];
              widget.onChanged();
            }),
          ),
          const SizedBox(height: 8),
        ],
        _Field(ctrl: l.designation, label: 'Désignation (objet de la vente/prestation)', required: true, onChanged: (_) => widget.onChanged()),
        _Field(ctrl: l.description, label: 'Description détaillée (facultatif)', onChanged: (_) => widget.onChanged()),
        Row(children: [
          Expanded(child: _Field(ctrl: l.quantite, label: 'Quantité', keyboard: TextInputType.number, onChanged: (_) { setState(() {}); widget.onChanged(); })),
          const SizedBox(width: 12),
          Expanded(child: _Field(ctrl: l.prixHT, label: 'Prix unitaire HT (€)', keyboard: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) { l.prixTTCRef = null; setState(() {}); widget.onChanged(); })),
        ]),
        if (widget.remisable)
          Row(children: [
            SizedBox(width: 120, child: TextFormField(
              controller: l.remiseCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
              decoration: const InputDecoration(labelText: 'Remise (%)', isDense: true, border: OutlineInputBorder()),
              onChanged: (v) => setState(() {
                final p = (double.tryParse(v.replaceAll(',', '.')) ?? 0).clamp(0, 100).toDouble();
                l.remise = p > 0 ? p : null;
                l.remiseMotif = p > 0 ? ((l.remiseMotif ?? '').isEmpty ? 'Remise' : l.remiseMotif) : null;
                widget.onChanged();
              }),
            )),
            const SizedBox(width: 10),
            if ((l.remise ?? 0) > 0)
              Expanded(child: Text(libelleRemise(l.remise!, l.remiseMotif, l.montantRemiseHT),
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.black54))),
          ]),
        if (!widget.franchise) ...[
          const SizedBox(height: 8),
          Text('Taux TVA : ${l.tauxTVA.toStringAsFixed(0)} %',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: _dark)),
          Wrap(spacing: 6, children: [0.0, 5.5, 10.0, 20.0].map((t) {
            final active = l.tauxTVA == t;
            return ChoiceChip(
              label: Text('${t.toStringAsFixed(t == 5.5 ? 1 : 0)} %'),
              selected: active,
              selectedColor: _green,
              labelStyle: TextStyle(fontFamily: 'Galey', fontSize: 11, color: active ? Colors.white : _dark),
              onSelected: (_) => setState(() { l.tauxTVA = t; widget.onChanged(); }),
            );
          }).toList()),
        ],
        if (l.totalHT > 0) ...[
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            Text(
              widget.franchise
                  ? 'Total : ${l.totalHT.toStringAsFixed(2)} €'
                  : 'HT: ${l.totalHT.toStringAsFixed(2)} €  |  TTC: ${l.totalTTC.toStringAsFixed(2)} €',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: _dark),
            ),
          ]),
        ],
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────
// PDF GENERATION
// ─────────────────────────────────────────────────────────────
String _datePaiementTxt(dynamic iso) {
  final d = DateTime.tryParse(iso?.toString() ?? '')?.toLocal();
  return d == null ? '' : ' le ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

/// PDF d'une facture depuis sa ligne `factures` (mention « ACQUITTÉE » si
/// réglée) — fin de consultation du vétérinaire (compte_rendu_page.dart).
Future<Uint8List> facturePdfDepuisLigne(Map<String, dynamic> row) => _buildPdf(_supaToUi(row));

Future<Uint8List> _buildPdf(Map<String, dynamic> d) async {
  final pdf = pw.Document();
  final font = await PdfGoogleFonts.robotoRegular();
  final bold = await PdfGoogleFonts.robotoBold();
  final lignes = List<Map<String, dynamic>>.from(d['lignes'] ?? []);
  final franchise = d['regimeTVA'] == 'franchise';
  final totalHT = (d['totalHT'] ?? 0.0) as num;
  final totalTVA = (d['totalTVA'] ?? 0.0) as num;
  final totalTTC = (d['totalTTC'] ?? 0.0) as num;
  final tealPdf = PdfColor.fromHex('#0C5C6C');
  final greyLight = PdfColor.fromHex('#F8F8F6');
  final sectionBg = PdfColor.fromHex('#ECF4F5');
  double arrondi(num v) => (v * 100).roundToDouble() / 100;
  String eur(num v) => '${arrondi(v).toStringAsFixed(2)} €';
  double ht(Map<String, dynamic> l) => htLigneRemisee((l['quantite'] as num?) ?? 1, (l['prixUnitaireHT'] as num?) ?? 0, l['remisePct'] as num?);
  double remiseL(Map<String, dynamic> l) => montantRemise((l['quantite'] as num?) ?? 1, (l['prixUnitaireHT'] as num?) ?? 0, l['remisePct'] as num?);
  final totalRemises = arrondi(lignes.fold<double>(0, (a, l) => a + remiseL(l)));
  double ttcL(Map<String, dynamic> l) => (l['totalTTC'] as num?)?.toDouble()
      ?? (franchise ? ht(l) : arrondi(ht(l) * (1 + ((l['tauxTVA'] as num?) ?? 0) / 100)));
  final isAvoir = d['typeFacture'] == 'avoir';
  final payee = d['statut'] == 'payee';
  final dejaRegle = payee ? 0.0 : ((d['montantRegle'] as num?) ?? 0).toDouble();
  // Client professionnel (SIRET / n° de TVA) : pénalités de retard et
  // indemnité de recouvrement ; pas pour un particulier.
  final clientPro = (d['siretClient'] ?? '').toString().trim().isNotEmpty || (d['tvaClient'] ?? '').toString().trim().isNotEmpty;

  // Regroupement : une section par animal (ordre d'apparition), puis les
  // prestations communes ; chaque ligne n'apparaît qu'une fois.
  final sections = <({String cle, String nom, List<Map<String, dynamic>> lignes})>[];
  final communes = <Map<String, dynamic>>[];
  final sansAnimal = <Map<String, dynamic>>[];
  for (final l in lignes) {
    if (l['commune'] == true) { communes.add(l); continue; }
    final cle = (l['animalId'] ?? l['animalNom'] ?? '').toString();
    if (cle.isEmpty) { sansAnimal.add(l); continue; }
    final i = sections.indexWhere((x) => x.cle == cle);
    if (i >= 0) {
      sections[i].lignes.add(l);
    } else {
      sections.add((cle: cle, nom: (l['animalNom'] ?? 'Animal').toString(), lignes: [l]));
    }
  }
  final groupe = sections.length > 1 || (sections.isNotEmpty && (communes.isNotEmpty || sansAnimal.isNotEmpty));
  final colonnes = franchise
      ? {0: const pw.FlexColumnWidth(4), 1: const pw.FlexColumnWidth(1), 2: const pw.FlexColumnWidth(2), 3: const pw.FlexColumnWidth(2)}
      : {0: const pw.FlexColumnWidth(3), 1: const pw.FlexColumnWidth(1), 2: const pw.FlexColumnWidth(1.5), 3: const pw.FlexColumnWidth(1), 4: const pw.FlexColumnWidth(1.5)};
  pw.TableRow ligneRow(Map<String, dynamic> l, int i) => pw.TableRow(
        decoration: pw.BoxDecoration(color: i.isEven ? PdfColors.white : greyLight),
        children: [
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(l['designation'] ?? '', style: pw.TextStyle(font: bold, fontSize: 10)),
              if ((l['description'] ?? '').isNotEmpty)
                pw.Text(l['description'], style: pw.TextStyle(font: font, fontSize: 9, color: PdfColor.fromHex('#666666'))),
              if (((l['remisePct'] as num?) ?? 0) > 0)
                pw.Text(libelleRemise(l['remisePct'] as num, l['remiseMotif']?.toString(), remiseL(l)),
                    style: pw.TextStyle(font: font, fontSize: 8.5, color: PdfColor.fromHex('#555555'))),
            ]),
          ),
          _pdfCell(l['quantite']?.toStringAsFixed(0) ?? '1', font, center: true),
          _pdfCell('${(l['prixUnitaireHT'] ?? 0.0).toStringAsFixed(2)} €', font, center: true),
          if (!franchise) _pdfCell('${(l['tauxTVA'] ?? 0).toStringAsFixed(0)} %', font, center: true),
          _pdfCell(eur(ttcL(l)), bold, center: true),
        ],
      );
  pw.Widget tableLignes(List<Map<String, dynamic>> ls) => pw.Table(
        border: pw.TableBorder(bottom: pw.BorderSide(color: PdfColor.fromHex('#E0E0E0'))),
        columnWidths: colonnes,
        children: [for (var i = 0; i < ls.length; i++) ligneRow(ls[i], i)],
      );
  pw.Widget enteteSection(String titre) => pw.Container(
        width: double.infinity, color: sectionBg,
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: pw.Text(titre, style: pw.TextStyle(font: bold, fontSize: 10, color: tealPdf)),
      );
  pw.Widget sousTotal(String titre, List<Map<String, dynamic>> ls) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.end, children: [
          pw.Text('Sous-total $titre : ', style: pw.TextStyle(font: bold, fontSize: 9.5, color: PdfColor.fromHex('#444444'))),
          pw.Text(eur(ls.fold<double>(0, (a, l) => a + ttcL(l))), style: pw.TextStyle(font: bold, fontSize: 9.5)),
        ]),
      );
  // Tous les animaux de la facture et leur identification, sous « Désignation : ».
  final animaux = animauxDeLaFacture(lignes);
  final blocsLignes = <pw.Widget>[
    if (animaux.isNotEmpty)
      pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(animaux.length == 1 ? '${titreAnimaux(1)} ${libelleAnimalFacture(animaux.first)}' : titreAnimaux(animaux.length),
                style: pw.TextStyle(font: bold, fontSize: 10, color: tealPdf)),
            if (animaux.length > 1)
              for (final a in animaux)
                pw.Text(libelleAnimalFacture(a), style: pw.TextStyle(font: font, fontSize: 9.5)),
          ])),
    if (!groupe) tableLignes(lignes)
    else ...[
      for (final sct in sections) ...[
        enteteSection(sct.nom.toUpperCase()),
        tableLignes(sct.lignes),
        sousTotal(sct.nom, sct.lignes),
      ],
      if (sansAnimal.isNotEmpty) ...[enteteSection('AUTRES PRESTATIONS'), tableLignes(sansAnimal), sousTotal('autres prestations', sansAnimal)],
      if (communes.isNotEmpty) ...[enteteSection('PRESTATIONS COMMUNES'), tableLignes(communes), sousTotal('prestations communes', communes)],
    ],
  ];
  // Récapitulatif de TVA par taux.
  final parTaux = <double, double>{};
  for (final l in lignes) {
    final t = ((l['tauxTVA'] as num?) ?? 0).toDouble();
    parTaux[t] = (parTaux[t] ?? 0) + ht(l);
  }
  final taux = parTaux.entries.toList()..sort((a, b) => b.key.compareTo(a.key));

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(32),
    footer: (ctx) => pw.Align(alignment: pw.Alignment.center, child: pw.Text(
        '${isAvoir ? "Facture d'avoir" : 'Facture'} N° ${_numAff(d)} — page ${ctx.pageNumber} / ${ctx.pagesCount}',
        style: pw.TextStyle(font: font, fontSize: 7.5, color: PdfColor.fromHex('#999999')))),
    build: (ctx) => [
      // Header
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(d['nomEmetteur'] ?? '', style: pw.TextStyle(font: bold, fontSize: 14, color: tealPdf)),
            if ((d['formeJuridiqueEmetteur'] ?? '').toString().isNotEmpty)
              pw.Text(
                '${d['formeJuridiqueEmetteur']}${(d['capitalEmetteur'] ?? '').toString().isNotEmpty ? ' — capital ${d['capitalEmetteur']}' : ''}',
                style: pw.TextStyle(font: font, fontSize: 9)),
            pw.Text('${d['rueEmetteur'] ?? ''}', style: pw.TextStyle(font: font, fontSize: 10)),
            pw.Text('${d['cpEmetteur'] ?? ''} ${d['villeEmetteur'] ?? ''}', style: pw.TextStyle(font: font, fontSize: 10)),
            pw.Text(d['paysEmetteur'] ?? '', style: pw.TextStyle(font: font, fontSize: 10)),
            if ((d['telEmetteur'] ?? '').toString().isNotEmpty)
              pw.Text('Tél. : ${d['telEmetteur']}', style: pw.TextStyle(font: font, fontSize: 9)),
            if ((d['emailEmetteur'] ?? '').toString().isNotEmpty)
              pw.Text(d['emailEmetteur'], style: pw.TextStyle(font: font, fontSize: 9)),
            if ((d['siretEmetteur'] ?? '').toString().isNotEmpty)
              pw.Text('SIRET : ${d['siretEmetteur']}', style: pw.TextStyle(font: font, fontSize: 9)),
            if ((d['tvaEmetteur'] ?? '').toString().isNotEmpty)
              pw.Text('N° TVA : ${d['tvaEmetteur']}', style: pw.TextStyle(font: font, fontSize: 9)),
            if ((d['rcsEmetteur'] ?? '').toString().isNotEmpty)
              pw.Text('${d['rcsEmetteur']}', style: pw.TextStyle(font: font, fontSize: 9)),
            if ((d['rmEmetteur'] ?? '').toString().isNotEmpty)
              pw.Text('RM : ${d['rmEmetteur']}', style: pw.TextStyle(font: font, fontSize: 9)),
          ]),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text(d['typeFacture'] == 'avoir' ? "FACTURE D'AVOIR" : 'FACTURE',
                style: pw.TextStyle(font: bold, fontSize: d['typeFacture'] == 'avoir' ? 18 : 22, color: tealPdf)),
            pw.Text('N° ${_numAff(d)}', style: pw.TextStyle(font: bold, fontSize: 14)),
            pw.SizedBox(height: 6),
            pw.Text('Date : ${d['dateFacture'] ?? ''}', style: pw.TextStyle(font: font, fontSize: 10)),
            pw.Text('Prestation : ${d['datePrestation'] ?? ''}', style: pw.TextStyle(font: font, fontSize: 10)),
            if ((d['dateEcheance'] ?? '').isNotEmpty)
              pw.Text('Échéance : ${d['dateEcheance']}', style: pw.TextStyle(font: bold, fontSize: 10)),
            // Statut du règlement (distinct de l'état du document).
            if (!isAvoir)
              pw.Text('Statut : ${payee ? 'Payée' : dejaRegle > 0 ? 'Partiellement payée' : 'À payer'}', style: pw.TextStyle(font: bold, fontSize: 10)),
          ]),
        ],
      ),
      pw.SizedBox(height: 20),
      // Client block
      pw.Container(
        alignment: pw.Alignment.centerRight,
        child: pw.Container(
          width: 220,
          padding: const pw.EdgeInsets.all(12),
          decoration: pw.BoxDecoration(
            color: greyLight,
            border: pw.Border.all(color: PdfColor.fromHex('#E0E0E0')),
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
          ),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('CLIENT :', style: pw.TextStyle(font: bold, fontSize: 8, color: PdfColor.fromHex('#888888'))),
            pw.SizedBox(height: 4),
            pw.Text('${d['prenomClient'] ?? ''} ${d['nomClient'] ?? ''}'.trim(), style: pw.TextStyle(font: bold, fontSize: 11)),
            pw.Text('${d['rueClient'] ?? ''}', style: pw.TextStyle(font: font, fontSize: 10)),
            pw.Text('${d['cpClient'] ?? ''} ${d['villeClient'] ?? ''}', style: pw.TextStyle(font: font, fontSize: 10)),
            pw.Text(d['paysClient'] ?? '', style: pw.TextStyle(font: font, fontSize: 10)),
            if ((d['emailClient'] ?? '').toString().isNotEmpty)
              pw.Text(d['emailClient'], style: pw.TextStyle(font: font, fontSize: 9)),
            if ((d['siretClient'] ?? '').toString().isNotEmpty)
              pw.Text('SIRET : ${d['siretClient']}', style: pw.TextStyle(font: font, fontSize: 9)),
            if ((d['tvaClient'] ?? '').toString().isNotEmpty)
              pw.Text('N° TVA : ${d['tvaClient']}', style: pw.TextStyle(font: font, fontSize: 9)),
          ]),
        ),
      ),
      pw.SizedBox(height: 20),
      // En-tête des colonnes, puis lignes (sections par animal / communes)
      pw.Table(
        columnWidths: colonnes,
        children: [
          pw.TableRow(
            decoration: pw.BoxDecoration(color: tealPdf),
            children: [
              _pdfCell('Désignation :', bold, white: true),
              _pdfCell('Qté', bold, white: true, center: true),
              _pdfCell('Prix HT', bold, white: true, center: true),
              if (!franchise) _pdfCell('TVA', bold, white: true, center: true),
              _pdfCell('Total TTC', bold, white: true, center: true),
            ],
          ),
        ],
      ),
      ...blocsLignes,
      pw.SizedBox(height: 16),
      // Totaux
      pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Container(
          width: 200,
          child: pw.Column(children: [
            if (totalRemises > 0)
              _pdfTotalRow('Dont remises accordées${franchise ? '' : ' (HT)'}', '-${eur(totalRemises)}', font),
            if (!franchise) ...[
              _pdfTotalRow('Total HT', '${totalHT.toStringAsFixed(2)} €', font),
              if (taux.length > 1 || (taux.length == 1 && taux.first.key == 0)) ...[
                for (final t in taux)
                  _pdfTotalRow(t.key == 0 ? 'Exonéré / 0 % (base ${eur(t.value)})' : 'TVA ${t.key.toStringAsFixed(t.key == t.key.roundToDouble() ? 0 : 1)} % (base ${eur(t.value)})',
                      eur(t.value * t.key / 100), font),
                if (taux.length > 1) _pdfTotalRow('Total TVA', '${totalTVA.toStringAsFixed(2)} €', font),
              ] else
                _pdfTotalRow(taux.isEmpty ? 'TVA' : 'TVA ${taux.first.key.toStringAsFixed(taux.first.key == taux.first.key.roundToDouble() ? 0 : 1)} %',
                    '${totalTVA.toStringAsFixed(2)} €', font),
            ],
            pw.Container(
              color: tealPdf,
              padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
                pw.Text('TOTAL TTC', style: pw.TextStyle(font: bold, fontSize: 11, color: PdfColors.white)),
                pw.Text('${totalTTC.toStringAsFixed(2)} €', style: pw.TextStyle(font: bold, fontSize: 11, color: PdfColors.white)),
              ]),
            ),
            if (!isAvoir && dejaRegle > 0) ...[
              _pdfTotalRow('Déjà réglé', eur(dejaRegle), font),
              _pdfTotalRow('Reste à payer', eur(totalTTC - dejaRegle > 0 ? totalTTC - dejaRegle : 0), bold),
            ],
          ]),
        ),
      ),
      if (d['statut'] == 'payee') ...[
        pw.SizedBox(height: 10),
        // Tampon « PAYÉE » bien visible, détail du règlement dessous.
        pw.Align(alignment: pw.Alignment.centerRight, child: pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColor.fromHex('#2E9E5B'), width: 2),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4))),
          child: pw.Column(mainAxisSize: pw.MainAxisSize.min, children: [
            pw.Text('PAYÉE', style: pw.TextStyle(font: bold, fontSize: 20, color: PdfColor.fromHex('#2E9E5B'))),
            pw.Text(
              'Facture acquittée${_datePaiementTxt(d['datePaiement'])}${(d['modePaiement'] ?? '').toString().isNotEmpty ? ' — ${d['modePaiement']}' : ''}',
              style: pw.TextStyle(font: bold, fontSize: 9, color: PdfColor.fromHex('#2E9E5B'))),
          ]),
        )),
      ],
      pw.SizedBox(height: 16),
      // Paiement
      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(
          color: greyLight,
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
        ),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          // Mode de paiement et délai de règlement en gras.
          pw.Text('Mode de paiement : ${d['modePaiement'] ?? ''}', style: pw.TextStyle(font: bold, fontSize: 10)),
          if ((d['delaiPaiement'] ?? '').toString().isNotEmpty)
            pw.Text('Délai de règlement : ${d['delaiPaiement']} jours à compter de la date d\'émission.', style: pw.TextStyle(font: bold, fontSize: 10)),
          if ((d['noteComplementaire'] ?? '').toString().isNotEmpty)
            pw.Text(d['noteComplementaire'], style: pw.TextStyle(font: font, fontSize: 9)),
        ]),
      ),
      pw.SizedBox(height: 16),
      // Mentions légales
      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColor.fromHex('#CCCCCC'))),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          if (franchise)
            pw.Text('TVA non applicable, art. 293 B du CGI.', style: pw.TextStyle(font: bold, fontSize: 9)),
          pw.Text(
            (d['conditionsEscompte'] ?? _kEscompteDefaut).toString(),
            style: pw.TextStyle(font: font, fontSize: 8, color: PdfColor.fromHex('#555555')),
          ),
          pw.Text(
            clientPro
                ? 'En cas de retard de paiement, pénalités au taux de 3 fois le taux d\'intérêt légal en vigueur (exigibles sans rappel le lendemain de la date d\'échéance) et indemnité forfaitaire de recouvrement de 40 € (art. L441-10 et D441-5 du Code de commerce).'
                : 'Paiement selon les conditions indiquées ci-dessus.',
            style: pw.TextStyle(font: font, fontSize: 8, color: PdfColor.fromHex('#555555')),
          ),
        ]),
      ),
    ],
  ));

  return pdf.save();
}

pw.Widget _pdfCell(String text, pw.Font font, {bool white = false, bool center = false}) => pw.Padding(
  padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
  child: pw.Text(text,
    textAlign: center ? pw.TextAlign.center : pw.TextAlign.left,
    style: pw.TextStyle(font: font, fontSize: 10, color: white ? PdfColors.white : PdfColors.black)),
);

pw.Widget _pdfTotalRow(String label, String value, pw.Font font) => pw.Padding(
  padding: const pw.EdgeInsets.symmetric(vertical: 3, horizontal: 4),
  child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
    pw.Text(label, style: pw.TextStyle(font: font, fontSize: 10)),
    pw.Text(value, style: pw.TextStyle(font: font, fontSize: 10)),
  ]),
);

// ─────────────────────────────────────────────────────────────
// SHARED WIDGETS
// ─────────────────────────────────────────────────────────────
class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(text, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16, color: _teal)),
  );
}

class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6, offset: const Offset(0, 2))],
    ),
    child: child,
  );
}

class _Field extends StatelessWidget {
  final TextEditingController ctrl;
  final String label;
  final bool required;
  final TextInputType keyboard;
  final void Function(String)? onChanged;

  const _Field({
    required this.ctrl,
    required this.label,
    this.required = false,
    this.keyboard = TextInputType.text,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: ctrl,
      keyboardType: keyboard,
      style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
      onChanged: onChanged,
      validator: required ? (v) => (v == null || v.isEmpty) ? 'Champ requis' : null : null,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade500),
        enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade200)),
        focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: _green)),
        isDense: true,
      ),
    ),
  );
}

class _DropdownField extends StatelessWidget {
  final String label;
  final String value;
  final List<String> items;
  final void Function(String?) onChanged;
  const _DropdownField({required this.label, required this.value, required this.items, required this.onChanged});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DropdownButtonFormField<String>(
      value: value,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade500),
        enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.grey.shade200)),
        focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: _green)),
        isDense: true,
      ),
      items: items.map((i) => DropdownMenuItem(value: i, child: Text(i, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)))).toList(),
      onChanged: onChanged,
    ),
  );
}

class _DateRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onTap;
  const _DateRow({required this.label, required this.value, required this.onTap});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: GestureDetector(
      onTap: onTap,
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500)),
          Text(value, style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: _dark)),
        ])),
        const Icon(Icons.calendar_today_outlined, color: _green, size: 18),
      ]),
    ),
  );
}

class _DateChip extends StatelessWidget {
  final String label;
  final String value;
  const _DateChip({required this.label, required this.value});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
    Text(value, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600, color: _dark)),
  ]);
}

class _InfoBlock extends StatelessWidget {
  final String title;
  final List<String> lines;
  const _InfoBlock({required this.title, required this.lines});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 4)],
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w700, color: _teal)),
      const SizedBox(height: 6),
      ...lines.where((l) => l.trim().isNotEmpty).map((l) =>
          Text(l, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: _dark))),
    ]),
  );
}

/// Animaux de la facture et leur identification, sous « Désignation : ».
class _AnimauxFacture extends StatelessWidget {
  final List<AnimalFacture> animaux;
  const _AnimauxFacture(this.animaux);
  @override
  Widget build(BuildContext context) => animaux.isEmpty ? const SizedBox.shrink() : Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(animaux.length == 1 ? '${titreAnimaux(1)} ${libelleAnimalFacture(animaux.first)}' : titreAnimaux(animaux.length),
          style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700, color: _teal)),
      if (animaux.length > 1)
        for (final a in animaux)
          Text(libelleAnimalFacture(a), style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: _dark)),
    ]),
  );
}

class _TableHeader extends StatelessWidget {
  final bool franchise;
  const _TableHeader({required this.franchise});
  @override
  Widget build(BuildContext context) => Container(
    color: const Color(0xFFEEF5EA),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    child: Row(children: [
      const Expanded(flex: 3, child: Text('Désignation :', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700, color: _teal))),
      const _Th('Qté'),
      const _Th('HT'),
      if (!franchise) const _Th('TVA'),
      const _Th('TTC'),
    ]),
  );
}

class _Th extends StatelessWidget {
  final String text;
  const _Th(this.text);
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 52,
    child: Text(text, textAlign: TextAlign.right, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700, color: _teal)),
  );
}

class _TableRow extends StatelessWidget {
  final Map<String, dynamic> ligne;
  final bool franchise;
  const _TableRow({required this.ligne, required this.franchise});
  @override
  Widget build(BuildContext context) {
    final totalTTC = (ligne['totalTTC'] ?? ligne['totalHT'] ?? 0.0) as num;
    final totalHT = (ligne['totalHT'] ?? 0.0) as num;
    final qty = (ligne['quantite'] ?? 1.0) as num;
    final tva = (ligne['tauxTVA'] ?? 20.0) as num;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Colors.grey.shade100))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ligne['designation'] ?? '', style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600, color: _dark)),
          if ((ligne['description'] ?? '').isNotEmpty)
            Text(ligne['description'], style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
          if (((ligne['remisePct'] as num?) ?? 0) > 0)
            Text(libelleRemise(ligne['remisePct'] as num, ligne['remiseMotif']?.toString(),
                montantRemise(qty, (ligne['prixUnitaireHT'] as num?) ?? 0, ligne['remisePct'] as num?)),
                style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade600)),
        ])),
        SizedBox(width: 52, child: Text(qty.toStringAsFixed(0), textAlign: TextAlign.right, style: const TextStyle(fontFamily: 'Galey', fontSize: 12))),
        SizedBox(width: 52, child: Text('${totalHT.toStringAsFixed(2)}', textAlign: TextAlign.right, style: const TextStyle(fontFamily: 'Galey', fontSize: 12))),
        if (!franchise) SizedBox(width: 52, child: Text('${tva.toStringAsFixed(0)}%', textAlign: TextAlign.right, style: const TextStyle(fontFamily: 'Galey', fontSize: 12))),
        SizedBox(width: 52, child: Text('${totalTTC.toStringAsFixed(2)} €', textAlign: TextAlign.right, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: _dark))),
      ]),
    );
  }
}

class _TotalRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  const _TotalRow({required this.label, required this.value, this.bold = false});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: bold ? FontWeight.w700 : FontWeight.normal, color: bold ? _dark : Colors.grey.shade600)),
      Text(value, style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: bold ? FontWeight.w700 : FontWeight.normal, color: bold ? _dark : Colors.grey.shade700)),
    ]),
  );
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  const _DetailRow({required this.label, required this.value});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(children: [
      Text('$label : ', style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade500)),
      Text(value, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600, color: _dark)),
    ]),
  );
}

class _MentionsLegales extends StatelessWidget {
  final bool franchise;
  final String? escompte;
  const _MentionsLegales({required this.franchise, this.escompte});
  @override
  Widget build(BuildContext context) {
    final esc = (escompte == null || escompte!.trim().isEmpty) ? _kEscompteDefaut : escompte!.trim();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F4F8),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Mentions légales obligatoires',
            style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700, color: _teal)),
        const SizedBox(height: 6),
        if (franchise) ...[
          const Text('• TVA non applicable, art. 293 B du CGI',
              style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: _dark)),
          const SizedBox(height: 2),
        ],
        Text('• $esc',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: _dark)),
        const SizedBox(height: 2),
        Text(
          '• Pénalités de retard : 3× le taux d\'intérêt légal en vigueur (${DateTime.now().year}), exigibles sans rappel le lendemain de la date d\'échéance.',
          style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: _dark),
        ),
        const SizedBox(height: 2),
        const Text('• Indemnité forfaitaire de recouvrement en cas de retard : 40 € (art. L441-10 et D441-5 du Code de commerce).',
            style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: _dark)),
      ]),
    );
  }
}

// Règlements d'une facture émise (facture_reglements) : paiements partiels,
// solde, reste à payer ; total réglé et statut recalculés en base.
// Miroir site : components/facturation/ReglementsFacture.tsx.
class _ReglementsFacture extends StatefulWidget {
  final Map<String, dynamic> data;
  final String docId;
  final bool readOnly;
  const _ReglementsFacture({required this.data, required this.docId, this.readOnly = false});
  @override
  State<_ReglementsFacture> createState() => _ReglementsFactureState();
}

class _ReglementsFactureState extends State<_ReglementsFacture> {
  static const _modes = ['Carte bancaire', 'Espèces', 'Chèque', 'Virement'];
  final _supa = Supabase.instance.client;
  List<Map<String, dynamic>> _liste = [];
  bool _enCours = false;

  @override
  void initState() { super.initState(); _charger(); }

  Future<void> _charger() async {
    try {
      final rows = await _supa.from('facture_reglements').select('id, montant, date_reglement, mode, reference')
          .eq('facture_id', widget.docId).order('date_reglement').order('created_at');
      if (mounted) setState(() => _liste = List<Map<String, dynamic>>.from(rows));
    } catch (_) {}
  }

  /// Statut et total réglé à jour dans la fiche (et le PDF).
  Future<void> _rafraichirFacture() async {
    final f = await _supa.from('factures').select('statut, montant_regle, mode_paiement, date_paiement').eq('id', widget.docId).maybeSingle();
    if (f == null || !mounted) return;
    setState(() {
      widget.data['statut'] = f['statut'];
      widget.data['montantRegle'] = f['montant_regle'];
      widget.data['modePaiement'] = f['mode_paiement'];
      widget.data['datePaiement'] = f['date_paiement'];
    });
  }

  double get _total => ((widget.data['totalTTC'] as num?) ?? 0).toDouble();
  double get _regle => widget.data['statut'] == 'payee' && _liste.isEmpty
      ? _total // marquée payée avant les règlements
      : _liste.fold(0.0, (s, r) => s + ((r['montant'] as num?) ?? 0).toDouble());
  double get _reste { final r = ((_total - _regle) * 100).roundToDouble() / 100; return r > 0 ? r : 0; }
  String _eur(num v) => '${v.toStringAsFixed(2).replaceAll('.', ',')} €';
  String _date(Object? v) { final d = DateTime.tryParse(v?.toString() ?? ''); return d == null ? '' : DateFormat('dd/MM/yyyy').format(d); }

  Future<void> _enregistrer(double montant, String mode, DateTime date, String reference) async {
    if (montant <= 0) return;
    setState(() => _enCours = true);
    try {
      await _supa.from('facture_reglements').insert({
        'facture_id': widget.docId, 'uid_eleveur': (widget.data['uidEleveur'] ?? '').toString(),
        'montant': (montant * 100).roundToDouble() / 100, 'mode': mode,
        'date_reglement': DateFormat('yyyy-MM-dd').format(date),
        if (reference.trim().isNotEmpty) 'reference': reference.trim(),
      });
      await _charger();
      await _rafraichirFacture();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Règlement non enregistré : $e')));
    } finally {
      if (mounted) setState(() => _enCours = false);
    }
  }

  Future<void> _supprimer(Map<String, dynamic> r) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Supprimer le règlement', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
      content: Text('Supprimer le règlement de ${_eur((r['montant'] as num?) ?? 0)} du ${_date(r['date_reglement'])} ?',
          style: const TextStyle(fontFamily: 'Galey')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer', style: TextStyle(color: Colors.red))),
      ],
    ));
    if (ok != true) return;
    await _supa.from('facture_reglements').delete().eq('id', r['id']);
    await _charger();
    await _rafraichirFacture();
  }

  Future<void> _formulaire() async {
    final montantCtrl = TextEditingController(text: _reste.toStringAsFixed(2));
    final refCtrl = TextEditingController();
    var mode = _modes.first;
    var date = DateTime.now();
    final valider = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setM) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Enregistrer un règlement', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: TextField(controller: montantCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Montant (€)', isDense: true, border: OutlineInputBorder()))),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton(
              onPressed: () async {
                final d = await showDatePicker(context: ctx, initialDate: date, firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 365)));
                if (d != null) setM(() => date = d);
              },
              child: Text(DateFormat('dd/MM/yyyy').format(date), style: const TextStyle(fontFamily: 'Galey')),
            )),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 6, children: [
            for (final m in _modes)
              ChoiceChip(label: Text(m, style: const TextStyle(fontFamily: 'Galey', fontSize: 12)), selected: mode == m,
                  onSelected: (_) => setM(() => mode = m)),
          ]),
          const SizedBox(height: 10),
          TextField(controller: refCtrl, decoration: const InputDecoration(
              labelText: 'Référence (n° de chèque, virement…) — facultatif', isDense: true, border: OutlineInputBorder())),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler'))),
            const SizedBox(width: 10),
            Expanded(child: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _teal, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer'))),
          ]),
        ]),
      )),
    );
    if (valider == true) {
      await _enregistrer(double.tryParse(montantCtrl.text.replaceAll(',', '.')) ?? 0, mode, date, refCtrl.text);
    }
  }

  Future<void> _solder() async {
    final mode = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const ListTile(title: Text('Réglée par', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700))),
        for (final m in _modes)
          ListTile(title: Text(m, style: const TextStyle(fontFamily: 'Galey')), onTap: () => Navigator.pop(ctx, m)),
      ])),
    );
    if (mode != null) await _enregistrer(_reste, mode, DateTime.now(), '');
  }

  @override
  Widget build(BuildContext context) {
    return _Card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Expanded(child: Text('Règlements', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14))),
        Text('Réglé ${_eur(_regle)}', style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.black54)),
      ]),
      Text('Reste à payer ${_eur(_reste)}', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13)),
      for (final r in _liste)
        Row(children: [
          Expanded(child: Text(
            '${_date(r['date_reglement'])} · ${r['mode'] ?? '—'}${(r['reference'] ?? '').toString().isNotEmpty ? ' · ${r['reference']}' : ''}',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.black87))),
          Text(_eur((r['montant'] as num?) ?? 0), style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600)),
          if (!widget.readOnly)
            IconButton(icon: const Icon(Icons.delete_outline, size: 18, color: Colors.black38), tooltip: 'Supprimer',
                onPressed: () => _supprimer(r)),
        ]),
      if (!widget.readOnly && _reste > 0) ...[
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: _teal, side: const BorderSide(color: _teal)),
            onPressed: _enCours ? null : _formulaire,
            child: const Text('Enregistrer un règlement', textAlign: TextAlign.center, style: TextStyle(fontFamily: 'Galey', fontSize: 12)))),
          const SizedBox(width: 8),
          Expanded(child: ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _green, foregroundColor: Colors.white),
            onPressed: _enCours ? null : _solder,
            child: Text('Solder (${_eur(_reste)})', textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Galey', fontSize: 12)))),
        ]),
      ],
    ]));
  }
}
