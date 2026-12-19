// Fiche d'une collecte : association, photos et vidéos, titre et
// description, type, objectif et progression (quand les données sont
// disponibles), participation (don HelloAsso ou « Je participe »), partage,
// favori, signalement. L'association y gère sa collecte (statut, réception
// des dons). Miroir site : website/src/app/annonces/collectes/[id]/page.tsx.

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:PetsMatch/config.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/pages/annonces/collectes/carte_collecte.dart';
import 'package:PetsMatch/pages/annonces/collectes/creer_collecte_page.dart';
import 'package:PetsMatch/pages/association/association_detail_page.dart';
import 'package:PetsMatch/utils/collectes.dart';
import 'package:PetsMatch/widgets/annonces/formulaire_annonce_kit.dart';
import 'package:PetsMatch/widgets/annonces/gestion_annonces_kit.dart';
import 'package:PetsMatch/widgets/dashboard/dashboard_kit.dart';

class CollecteDetailPage extends StatefulWidget {
  final String collecteId;
  /// Ouvre directement « Je participe » (bouton de la carte).
  final bool participer;
  const CollecteDetailPage({super.key, required this.collecteId, this.participer = false});

  @override
  State<CollecteDetailPage> createState() => _CollecteDetailPageState();
}

class _CollecteDetailPageState extends State<CollecteDetailPage> {
  final _supa = Supabase.instance.client;
  final String? _uid = FirebaseAuth.instance.currentUser?.uid;
  Map<String, dynamic>? _c;
  bool _introuvable = false;
  List<Map<String, dynamic>> _participations = [];
  bool _favori = false;
  bool _busy = false;
  int _media = 0;
  bool _participationOuverte = false;

  @override
  void initState() {
    super.initState();
    _charger().then((_) {
      if (widget.participer && mounted && _c != null && estEnCours(_c!) && !_proprio) _ouvrirParticipation();
    });
    FavorisCollectes.charger().then((f) { if (mounted) setState(() => _favori = f.contains(widget.collecteId)); });
    _supa.rpc('pm_collecte_vue', params: {'p_id': widget.collecteId}).catchError((_) => null);
    synchroniserCollecte(widget.collecteId).then((maj) { if (maj && mounted) _charger(); });
  }

  bool get _proprio => _c != null && _uid != null && _c!['uid'] == _uid;

  Future<void> _charger() async {
    try {
      final c = await _supa.from('collectes').select(kSelectCollecte).eq('id', widget.collecteId).maybeSingle();
      if (c == null) { if (mounted) setState(() => _introuvable = true); return; }
      List<Map<String, dynamic>> parts = [];
      if (_uid != null) {
        final p = await _supa.from('collecte_participations').select().eq('collecte_id', widget.collecteId)
            .order('created_at', ascending: false);
        parts = List<Map<String, dynamic>>.from(p as List);
      }
      if (mounted) setState(() { _c = Map<String, dynamic>.from(c); _participations = parts; });
    } catch (_) {
      if (mounted && _c == null) setState(() => _introuvable = true);
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(m, style: const TextStyle(fontFamily: 'Galey'))));

  Future<bool> _confirmer(String titre, String texte, String action, {bool danger = false}) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(titre, style: const TextStyle(fontFamily: 'Galey')),
          content: Text(texte, style: const TextStyle(fontFamily: 'Galey')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            TextButton(onPressed: () => Navigator.pop(ctx, true),
                child: Text(action, style: TextStyle(color: danger ? Colors.red : kDashTeal))),
          ],
        ),
      ) == true;

  Future<void> _changerStatut(String s, {String? confirmation}) async {
    if (confirmation != null && !await _confirmer('Clôturer la collecte ?', confirmation, 'Clôturer')) return;
    setState(() => _busy = true);
    try {
      await _supa.from('collectes').update({'statut': s}).eq('id', widget.collecteId);
      await _charger();
    } catch (e) {
      _snack(messageErreurCollecte(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _basculerFavori() async {
    if (_uid == null) { _snack('Connectez-vous pour ajouter aux favoris.'); return; }
    final f = await FavorisCollectes.basculer(widget.collecteId, _favori);
    if (mounted) setState(() => _favori = f);
  }

  void _partager() {
    final c = _c!;
    final asso = (c['nom_association'] ?? '').toString();
    Share.share('${c['titre']}${asso.isNotEmpty ? ' — $asso' : ''}\n$kSiteBaseUrl/annonces/collectes/${widget.collecteId}');
  }

  Future<void> _actualiserMontant() async {
    setState(() => _busy = true);
    await synchroniserCollecte(widget.collecteId);
    await _charger();
    if (!mounted) return;
    setState(() => _busy = false);
    _snack(jaugeFinanciere(_c!) != null ? 'Montant actualisé depuis HelloAsso.'
        : 'Montant non disponible : connectez HelloAsso depuis « Modifier » (identifiants de l\'API) pour afficher la progression.');
  }

  // ── Participation (donateur) ───────────────────────────────────────────
  Future<void> _ouvrirParticipation() async {
    if (_uid == null) { _snack('Connectez-vous pour participer.'); return; }
    if (_participationOuverte) return;
    _participationOuverte = true;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ParticipationSheet(collecte: _c!),
    );
    _participationOuverte = false;
    if (ok == true) {
      await _charger();
      _snack('Merci ! Votre participation est enregistrée. Organisez le dépôt ou l\'envoi selon les modalités indiquées.');
    }
  }

  Future<void> _annulerParticipation(Map<String, dynamic> p) async {
    if (!await _confirmer('Annuler cette participation ?', 'L\'association sera prévenue.', 'Annuler la participation', danger: true)) return;
    try {
      await _supa.from('collecte_participations').update({'statut': 'annulee'}).eq('id', p['id']);
    } catch (e) {
      _snack(messageErreurCollecte(e));
    }
    _charger();
  }

  // ── Réception (association) ────────────────────────────────────────────
  Future<void> _confirmerReception(Map<String, dynamic> p) async {
    final ctrl = TextEditingController(text: nombreCollecte(p['quantite']));
    final saisie = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirmer la réception', style: TextStyle(fontFamily: 'Galey')),
        content: TextField(controller: ctrl, keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: formDeco('Quantité reçue')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Confirmer')),
        ],
      ),
    );
    if (saisie == null) return;
    final q = montantSaisi(saisie);
    if (q == null) { _snack('Quantité reçue invalide.'); return; }
    try {
      await _supa.from('collecte_participations').update({'statut': 'recue', 'quantite_recue': q}).eq('id', p['id']);
    } catch (e) {
      _snack(messageErreurCollecte(e));
    }
    _charger();
  }

  Future<void> _annulerReception(Map<String, dynamic> p) async {
    if (!await _confirmer('Annuler la réception ?', 'La progression du besoin sera mise à jour.', 'Annuler la réception', danger: true)) return;
    try {
      // Don saisi par l'association elle-même (hors PetsMatch) : retiré ;
      // sinon la promesse du donateur redevient « promise ».
      if (p['donateur_uid'] == _c!['uid']) {
        await _supa.from('collecte_participations').delete().eq('id', p['id']);
      } else {
        await _supa.from('collecte_participations').update({'statut': 'promise'}).eq('id', p['id']);
      }
    } catch (e) {
      _snack(messageErreurCollecte(e));
    }
    _charger();
  }

  Future<void> _ajouterHorsPetsMatch() async {
    final besoins = besoinsTries(_c!);
    final res = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _HorsPetsMatchSheet(collecteId: widget.collecteId, besoins: besoins),
    );
    if (res == true) _charger();
  }

  // ── Signalement ────────────────────────────────────────────────────────
  Future<void> _signaler() async {
    if (_uid == null) { _snack('Connectez-vous pour signaler une collecte.'); return; }
    String raison = kRaisonsSignalementCollecte.first.$1;
    final desc = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
        title: const Text('Signaler la collecte', style: TextStyle(fontFamily: 'Galey')),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          RadioGroup<String>(
            groupValue: raison,
            onChanged: (v) => set(() => raison = v ?? raison),
            child: Column(children: [
              for (final r in kRaisonsSignalementCollecte)
                RadioListTile<String>(value: r.$1, dense: true, contentPadding: EdgeInsets.zero,
                    title: Text(r.$2, style: const TextStyle(fontFamily: 'Galey'))),
            ]),
          ),
          TextField(controller: desc, maxLines: 3, decoration: formDeco('Précisions (facultatif)')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Envoyer', style: TextStyle(color: Colors.red))),
        ],
      )),
    );
    if (ok != true) return;
    try {
      await _supa.from('signalements').insert({
        'reporter_uid': _uid, 'target_type': 'collecte', 'target_id': widget.collecteId,
        'raison': raison, 'description': desc.text.trim().isEmpty ? null : desc.text.trim(),
      });
      _snack('Merci, votre signalement a été transmis à l\'équipe PetsMatch.');
    } on PostgrestException catch (e) {
      _snack(e.code == '23505' ? 'Vous avez déjà signalé cette collecte.' : e.message);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _modifier() async {
    final ok = await Navigator.push(context, MaterialPageRoute(
        builder: (_) => CreerCollectePage(collecteId: widget.collecteId)));
    if (ok == true) _charger();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kDashFond,
      appBar: AppBar(
        backgroundColor: kDashTeal, foregroundColor: Colors.white, surfaceTintColor: kDashTeal,
        title: const Text('Collecte & solidarité',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18)),
        actions: _c == null ? null : [
          IconButton(tooltip: _favori ? 'Retirer des favoris' : 'Ajouter aux favoris', onPressed: _basculerFavori,
              icon: Icon(_favori ? Icons.favorite : Icons.favorite_border)),
          IconButton(tooltip: 'Partager', onPressed: _partager, icon: const Icon(Icons.ios_share_rounded)),
          if (!_proprio)
            IconButton(tooltip: 'Signaler', onPressed: _signaler, icon: const Icon(Icons.flag_outlined)),
        ],
      ),
      body: _introuvable
          ? const Center(child: Text('Collecte introuvable.', style: TextStyle(fontFamily: 'Galey', color: kDashMuted)))
          : _c == null
              ? const Center(child: CircularProgressIndicator(color: kDashTeal))
              : RefreshIndicator(color: kDashTeal, onRefresh: _charger, child: _contenu()),
    );
  }

  Widget _contenu() {
    final c = _c!;
    final type = (c['type_collecte'] ?? '').toString();
    final enCours = estEnCours(c);
    final terminee = estTerminee(c);
    final statut = (c['statut'] ?? '').toString();
    final teinte = kTeintesStatut[teinteStatutCollecte(c)] ?? kTeintesStatut['gris']!;
    final asso = (c['nom_association'] ?? 'Association').toString();
    final ville = (c['ville'] ?? '').toString();
    final dateFin = DateTime.tryParse((c['date_fin'] ?? '').toString());
    final description = (c['description'] ?? '').toString();
    final marge = dashMargeLaterale(context);
    final mesParts = _proprio ? <Map<String, dynamic>>[] : _participations.where((p) => p['donateur_uid'] == _uid).toList();

    return ListView(
      padding: EdgeInsets.fromLTRB(marge, 14, marge, 40),
      children: [
        _medias(c),
        const SizedBox(height: 14),
        Wrap(spacing: 6, runSpacing: 6, children: [
          PuceTypeCollecte(type),
          DashPuce(libelleStatutCollecte(c), fg: teinte.$1, bg: teinte.$2, point: true),
          if (c['masquee_moderation'] == true)
            const DashPuce('Masquée après signalements', fg: Color(0xFFB91C1C), bg: Color(0xFFFEF2F2)),
        ]),
        const SizedBox(height: 8),
        Text((c['titre'] ?? '').toString(),
            style: const TextStyle(fontFamily: 'Galey', fontSize: 24, fontWeight: FontWeight.w700, color: kDashInk, height: 1.2)),
        const SizedBox(height: 4),
        InkWell(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AssociationDetailPage(
              uid: c['uid'].toString(), profileId: c['profile_id']?.toString(), name: asso, avatar: '', ville: ville))),
          child: Text.rich(TextSpan(children: [
            TextSpan(text: asso, style: const TextStyle(fontWeight: FontWeight.w700, color: kDashTeal)),
            if (ville.isNotEmpty) TextSpan(text: ' · $ville', style: const TextStyle(color: kDashMuted)),
          ]), style: const TextStyle(fontFamily: 'Galey', fontSize: 15)),
        ),
        if (dateFin != null)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text('${terminee ? 'Terminée le' : 'Jusqu\'au'} ${DateFormat('dd/MM/yyyy').format(dateFin)}',
                style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: kDashMuted)),
          ),
        const SizedBox(height: 14),

        if (type == 'financiere') _financiere(c, enCours) else _materielle(c, enCours),

        if (description.isNotEmpty)
          FormSection(titre: 'Description', children: [
            Text(description, style: const TextStyle(fontFamily: 'Galey', fontSize: 14.5, color: Color(0xFF41525A), height: 1.45)),
          ]),

        if (mesParts.isNotEmpty)
          FormSection(titre: 'Mes participations', children: [
            for (final p in mesParts) _ligneMaParticipation(p),
          ]),

        if (_proprio) _gestion(c, statut, terminee),
      ],
    );
  }

  Widget _medias(Map<String, dynamic> c) {
    final photos = List<String>.from(c['photos'] ?? const []);
    final videos = List<String>.from(c['videos'] ?? const []);
    if (photos.isEmpty && videos.isEmpty) {
      return AspectRatio(aspectRatio: 4 / 3, child: Container(
        decoration: BoxDecoration(color: kVioletClair, borderRadius: BorderRadius.circular(16)),
        child: const Center(child: Icon(Icons.volunteer_activism_outlined, color: kViolet, size: 60)),
      ));
    }
    return Column(children: [
      if (photos.isNotEmpty)
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: Stack(children: [
              PageView.builder(
                itemCount: photos.length,
                onPageChanged: (i) => setState(() => _media = i),
                itemBuilder: (_, i) => Container(color: const Color(0xFFEEF1EF),
                    child: CachedNetworkImage(imageUrl: photos[i], fit: BoxFit.contain)),
              ),
              if (photos.length > 1)
                Positioned(bottom: 8, left: 0, right: 0, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var i = 0; i < photos.length; i++)
                    Container(width: 7, height: 7, margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(shape: BoxShape.circle,
                            color: i == _media ? Colors.white : Colors.white.withValues(alpha: 0.5))),
                ])),
            ]),
          ),
        ),
      for (var i = 0; i < videos.length; i++)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Material(
            color: Colors.white, borderRadius: BorderRadius.circular(12),
            child: ListTile(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: kDashBorder)),
              leading: const Icon(Icons.play_circle_outline, color: kDashTeal),
              title: Text('Vidéo ${i + 1}', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
              onTap: () => launchUrl(Uri.parse(videos[i]), mode: LaunchMode.externalApplication),
            ),
          ),
        ),
    ]);
  }

  Widget _financiere(Map<String, dynamic> c, bool enCours) {
    final jauge = jaugeFinanciere(c);
    final helloasso = (c['helloasso_url'] ?? '').toString();
    return FormSection(titre: 'Collecte de fonds', children: [
      if (jauge != null) ...[
        Row(children: [
          Expanded(child: Text.rich(TextSpan(children: [
            TextSpan(text: euros(jauge.collecte), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: kDashInk)),
            TextSpan(text: ' sur ${euros(jauge.objectif)}', style: const TextStyle(color: kDashMuted)),
          ]), style: const TextStyle(fontFamily: 'Galey', fontSize: 15))),
          Text('${jauge.pourcentage} %', style: const TextStyle(fontFamily: 'Galey', fontSize: 17, fontWeight: FontWeight.w700, color: kViolet)),
        ]),
        const SizedBox(height: 8),
        BarreCollecte(recu: jauge.pourcentage / 100, couleur: kViolet),
        const SizedBox(height: 6),
        Text('Montant lu sur HelloAsso le ${DateFormat('dd/MM/yyyy à HH:mm').format(jauge.synchroAt)}.',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: kDashMuted)),
        const SizedBox(height: 12),
      ] else if (c['objectif_montant'] != null) ...[
        Text('Objectif de collecte : ${euros(c['objectif_montant'])}',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 16, fontWeight: FontWeight.w700, color: kDashInk)),
        const SizedBox(height: 12),
      ],
      if (enCours && helloasso.isNotEmpty) BoutonDonHelloAsso(helloasso),
      const SizedBox(height: 10),
      const Text('Le don se fait sur HelloAsso, directement auprès de l\'association. Aucun paiement ne transite par PetsMatch, aucune commission n\'est prélevée.',
          style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: kDashMuted, height: 1.35)),
      if (_proprio && c['statut'] != 'brouillon')
        Align(alignment: Alignment.centerLeft, child: TextButton(
          onPressed: _busy ? null : _actualiserMontant,
          child: const Text('Actualiser le montant', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, color: kDashTeal)),
        )),
    ]);
  }

  Widget _materielle(Map<String, dynamic> c, bool enCours) {
    final besoins = besoinsTries(c);
    final modalites = List<String>.from(c['modalites'] ?? const []);
    final details = (c['modalites_details'] ?? '').toString();
    return FormSection(titre: 'Besoins', children: [
      for (final b in besoins) ...[
        Row(children: [
          Expanded(child: Text((b['designation'] ?? '').toString(),
              style: const TextStyle(fontFamily: 'Galey', fontSize: 14.5, fontWeight: FontWeight.w700, color: kDashInk))),
          Text('${nombreCollecte(b['quantite_recue'])} / ${quantiteAvecUnite(b['quantite_recherchee'], b['unite']?.toString())} reçus',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFF4B5563))),
        ]),
        const SizedBox(height: 6),
        Builder(builder: (_) {
          final (recu, promis) = progressionBesoin(b);
          return BarreCollecte(recu: recu, promis: promis, couleur: kVertCollecte);
        }),
        const SizedBox(height: 4),
        Text('${nombreCollecte(b['quantite_promise'])} promis · reste à trouver ${quantiteAvecUnite(resteAPromettre(b), b['unite']?.toString())}',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: kDashMuted)),
        const SizedBox(height: 12),
      ],
      if (modalites.isNotEmpty || details.isNotEmpty) ...[
        const Divider(color: kDashBorder),
        const Text('Modalités', style: TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w700, color: kDashInk)),
        if (modalites.isNotEmpty)
          Text(kModalitesCollecte.where((m) => modalites.contains(m.$1)).map((m) => m.$2).join(' · '),
              style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5, color: Color(0xFF4B5563))),
        if (details.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 3), child: Text(details,
              style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5, color: Color(0xFF4B5563), height: 1.35))),
        const SizedBox(height: 8),
      ],
      if (enCours && !_proprio)
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _ouvrirParticipation,
            style: ElevatedButton.styleFrom(backgroundColor: kVertCollecte, foregroundColor: Colors.white, elevation: 0,
                minimumSize: const Size(0, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            icon: const Icon(Icons.check_circle_outline, size: 19),
            label: Text(_uid == null ? 'Se connecter pour participer' : 'Je participe',
                style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
          ),
        ),
    ]);
  }

  Map<String, dynamic>? _besoin(String? id) {
    for (final b in besoinsTries(_c!)) { if (b['id'] == id) return b; }
    return null;
  }

  Widget _ligneMaParticipation(Map<String, dynamic> p) {
    final b = _besoin(p['besoin_id']?.toString());
    final s = (p['statut'] ?? '').toString();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        Expanded(child: Text('${quantiteAvecUnite(p['quantite'], b?['unite']?.toString())} · ${b?['designation'] ?? 'Article'}',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: kDashInk))),
        s == 'recue'
            ? const DashPuce('Reçu', fg: kVertCollecte, bg: kVertCollecteClair)
            : s == 'annulee'
                ? const DashPuce('Annulée', fg: Color(0xFF6B7280), bg: Color(0xFFF3F4F6))
                : const DashPuce('Promis', fg: Color(0xFFB45309), bg: Color(0xFFFEF3C7)),
        if (s == 'promise')
          TextButton(onPressed: () => _annulerParticipation(p),
              child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey', color: Colors.red))),
      ]),
    );
  }

  Widget _gestion(Map<String, dynamic> c, String statut, bool terminee) {
    final materielle = c['type_collecte'] == 'materielle';
    Widget bouton(String label, IconData icon, VoidCallback? onTap, {bool plein = false}) => plein
        ? ElevatedButton.icon(onPressed: _busy ? null : onTap, icon: Icon(icon, size: 18),
            label: Text(label, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            style: ElevatedButton.styleFrom(backgroundColor: kDashTeal, foregroundColor: Colors.white, elevation: 0,
                minimumSize: const Size(0, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))))
        : OutlinedButton.icon(onPressed: _busy ? null : onTap, icon: Icon(icon, size: 18),
            label: Text(label, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            style: OutlinedButton.styleFrom(foregroundColor: kDashInk, side: const BorderSide(color: kDashBorder),
                minimumSize: const Size(0, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))));

    return FormSection(titre: 'Gérer la collecte', children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (!terminee) bouton('Modifier', Icons.edit_outlined, _modifier, plein: true),
        if (statut == 'brouillon') bouton('Publier', Icons.play_arrow_outlined, () => _changerStatut('publiee')),
        if (statut == 'publiee') bouton('Suspendre', Icons.pause_outlined, () => _changerStatut('suspendue')),
        if (statut == 'suspendue') bouton('Reprendre la collecte', Icons.play_arrow_outlined, () => _changerStatut('publiee')),
        if (statut == 'publiee' || statut == 'suspendue')
          bouton('Clôturer', Icons.check_circle_outline, () => _changerStatut('cloturee',
              confirmation: 'Elle passera dans l\'historique des collectes terminées et ne pourra plus recevoir de dons.')),
      ]),
      if (materielle) ...[
        const SizedBox(height: 18),
        const Text('Participations', style: TextStyle(fontFamily: 'Galey', fontSize: 15, fontWeight: FontWeight.w700, color: kDashInk)),
        const SizedBox(height: 6),
        if (_participations.isEmpty)
          const Text('Aucune participation pour le moment.', style: TextStyle(fontFamily: 'Galey', fontSize: 13.5, color: kDashMuted))
        else
          for (final p in _participations) _ligneParticipation(p),
        if (!terminee) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _ajouterHorsPetsMatch,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Ajouter un don reçu hors PetsMatch', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            style: OutlinedButton.styleFrom(foregroundColor: kDashTeal, side: const BorderSide(color: Color(0x660C5C6C)),
                minimumSize: const Size(0, 44), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
          ),
        ],
      ],
    ]);
  }

  Widget _ligneParticipation(Map<String, dynamic> p) {
    final b = _besoin(p['besoin_id']?.toString());
    final s = (p['statut'] ?? '').toString();
    final unite = b?['unite']?.toString();
    final date = DateTime.tryParse((p['created_at'] ?? '').toString())?.toLocal();
    final contact = (p['donateur_contact'] ?? '').toString();
    final message = (p['message'] ?? '').toString();
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: kDashBorder))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${quantiteAvecUnite(p['quantite'], unite)} · ${b?['designation'] ?? 'Article'}',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w700, color: kDashInk)),
        Text([
          (p['donateur_nom'] ?? 'Donateur').toString(),
          if (contact.isNotEmpty) contact,
          if (date != null) DateFormat('dd/MM/yyyy').format(date),
        ].join(' · '), style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFF4B5563))),
        if (message.isNotEmpty)
          Text('« $message »', style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: kDashMuted)),
        if (s == 'recue')
          Text('Reçu : ${quantiteAvecUnite(p['quantite_recue'], unite)}',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: kVertCollecte)),
        const SizedBox(height: 4),
        if (s == 'promise')
          ElevatedButton(
            onPressed: () => _confirmerReception(p),
            style: ElevatedButton.styleFrom(backgroundColor: kVertCollecte, foregroundColor: Colors.white, elevation: 0,
                minimumSize: const Size(0, 40), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
            child: const Text('Confirmer la réception', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
          )
        else if (s == 'recue')
          TextButton(onPressed: () => _annulerReception(p),
              child: const Text('Annuler la réception', style: TextStyle(fontFamily: 'Galey', color: kDashMuted)))
        else
          const DashPuce('Annulée par le donateur', fg: Color(0xFF6B7280), bg: Color(0xFFF3F4F6)),
      ]),
    );
  }
}

/// « Je participe » : articles et quantités, nom, contact, message.
class _ParticipationSheet extends StatefulWidget {
  final Map<String, dynamic> collecte;
  const _ParticipationSheet({required this.collecte});

  @override
  State<_ParticipationSheet> createState() => _ParticipationSheetState();
}

class _ParticipationSheetState extends State<_ParticipationSheet> {
  final _quantites = <String, TextEditingController>{};
  final _nom = TextEditingController(
      text: [User_Info.firstname, User_Info.lastname].where((s) => s.isNotEmpty && s != 'none').join(' '));
  final _contact = TextEditingController(text: FirebaseAuth.instance.currentUser?.email ?? '');
  final _message = TextEditingController();
  bool _envoi = false;
  String? _erreur;

  late final List<Map<String, dynamic>> _besoins = besoinsTries(widget.collecte);

  @override
  void dispose() {
    for (final c in _quantites.values) { c.dispose(); }
    _nom.dispose(); _contact.dispose(); _message.dispose();
    super.dispose();
  }

  Future<void> _envoyer() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final lignes = <(Map<String, dynamic>, double)>[];
    for (final b in _besoins) {
      final q = montantSaisi(_quantites[b['id']]?.text ?? '');
      if (q != null) lignes.add((b, q));
    }
    if (lignes.isEmpty) { setState(() => _erreur = 'Indiquez la quantité que vous souhaitez apporter pour au moins un article.'); return; }
    for (final (b, q) in lignes) {
      if (q > resteAPromettre(b)) {
        setState(() => _erreur = '« ${b['designation']} » : il reste ${quantiteAvecUnite(resteAPromettre(b), b['unite']?.toString())} à trouver.');
        return;
      }
    }
    setState(() { _envoi = true; _erreur = null; });
    try {
      await Supabase.instance.client.from('collecte_participations').insert([
        for (final (b, q) in lignes) {
          'collecte_id': widget.collecte['id'], 'besoin_id': b['id'], 'donateur_uid': uid,
          if (User_Info.activeProfileId.isNotEmpty) 'donateur_profile_id': User_Info.activeProfileId,
          'donateur_nom': _nom.text.trim().isEmpty ? null : _nom.text.trim(),
          'donateur_contact': _contact.text.trim().isEmpty ? null : _contact.text.trim(),
          'message': _message.text.trim().isEmpty ? null : _message.text.trim(),
          'quantite': q,
        },
      ]);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _envoi = false; _erreur = messageErreurCollecte(e); });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            const Text('Je participe', style: TextStyle(fontFamily: 'Galey', fontSize: 19, fontWeight: FontWeight.w700, color: kDashInk)),
            const SizedBox(height: 2),
            const Text('Indiquez ce que vous apportez : l\'association est prévenue et confirmera la réception.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: kDashMuted)),
            const SizedBox(height: 14),
            for (final b in _besoins) _ligne(b),
            const SizedBox(height: 6),
            TextField(controller: _nom, decoration: formDeco('Votre nom')),
            const SizedBox(height: 8),
            TextField(controller: _contact, decoration: formDeco('E-mail ou téléphone')),
            const SizedBox(height: 8),
            TextField(controller: _message, maxLines: 2, decoration: formDeco('Message pour l\'association (facultatif)')),
            if (_erreur != null) ...[
              const SizedBox(height: 10),
              Text(_erreur!, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFFB91C1C))),
            ],
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: _envoi ? null : _envoyer,
              style: ElevatedButton.styleFrom(backgroundColor: kVertCollecte, foregroundColor: Colors.white, elevation: 0,
                  minimumSize: const Size(0, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              icon: _envoi
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.check_circle_outline, size: 19),
              label: const Text('Je participe', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _ligne(Map<String, dynamic> b) {
    final reste = resteAPromettre(b);
    final ctrl = _quantites.putIfAbsent(b['id'].toString(), () => TextEditingController());
    final unite = (b['unite'] ?? '').toString().trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text((b['designation'] ?? '').toString(),
              style: const TextStyle(fontFamily: 'Galey', fontSize: 14.5, fontWeight: FontWeight.w700, color: kDashInk)),
          Text(reste > 0 ? 'Reste à trouver : ${quantiteAvecUnite(reste, unite)}' : 'Besoin couvert',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: kDashMuted)),
        ])),
        const SizedBox(width: 10),
        SizedBox(width: 110, child: TextField(
          controller: ctrl, enabled: reste > 0,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: formDeco(unite.isNotEmpty ? unite : 'Quantité'),
        )),
      ]),
    );
  }
}

/// Don déposé directement auprès de l'association (hors PetsMatch).
class _HorsPetsMatchSheet extends StatefulWidget {
  final String collecteId;
  final List<Map<String, dynamic>> besoins;
  const _HorsPetsMatchSheet({required this.collecteId, required this.besoins});

  @override
  State<_HorsPetsMatchSheet> createState() => _HorsPetsMatchSheetState();
}

class _HorsPetsMatchSheetState extends State<_HorsPetsMatchSheet> {
  String? _besoin;
  final _qte = TextEditingController();
  final _nom = TextEditingController();
  bool _envoi = false;
  String? _erreur;

  @override
  void dispose() { _qte.dispose(); _nom.dispose(); super.dispose(); }

  Future<void> _ajouter() async {
    final q = montantSaisi(_qte.text);
    if (_besoin == null || q == null) { setState(() => _erreur = 'Choisissez l\'article et la quantité reçue.'); return; }
    setState(() { _envoi = true; _erreur = null; });
    try {
      await Supabase.instance.client.from('collecte_participations').insert({
        'collecte_id': widget.collecteId, 'besoin_id': _besoin,
        'donateur_uid': FirebaseAuth.instance.currentUser?.uid,
        if (User_Info.activeProfileId.isNotEmpty) 'donateur_profile_id': User_Info.activeProfileId,
        'donateur_nom': _nom.text.trim().isEmpty ? 'Don reçu hors PetsMatch' : _nom.text.trim(),
        'quantite': q, 'quantite_recue': q, 'statut': 'recue',
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _envoi = false; _erreur = messageErreurCollecte(e); });
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              const Text('Don reçu hors PetsMatch', style: TextStyle(fontFamily: 'Galey', fontSize: 19, fontWeight: FontWeight.w700, color: kDashInk)),
              const SizedBox(height: 2),
              const Text('Ajoutez un don déposé directement pour tenir la progression à jour.',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: kDashMuted)),
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                initialValue: _besoin,
                decoration: formDeco('Article'),
                items: [for (final b in widget.besoins)
                  DropdownMenuItem(value: b['id'].toString(), child: Text((b['designation'] ?? '').toString(), style: const TextStyle(fontFamily: 'Galey')))],
                onChanged: (v) => setState(() => _besoin = v),
              ),
              const SizedBox(height: 8),
              TextField(controller: _qte, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: formDeco('Quantité reçue')),
              const SizedBox(height: 8),
              TextField(controller: _nom, decoration: formDeco('Donateur (facultatif)')),
              if (_erreur != null) ...[
                const SizedBox(height: 10),
                Text(_erreur!, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFFB91C1C))),
              ],
              const SizedBox(height: 14),
              ElevatedButton(
                onPressed: _envoi ? null : _ajouter,
                style: ElevatedButton.styleFrom(backgroundColor: kDashTeal, foregroundColor: Colors.white, elevation: 0,
                    minimumSize: const Size(0, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                child: const Text('Ajouter', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ),
      );
}
