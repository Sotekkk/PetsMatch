// Création / modification d'une collecte (association) : choix du type
// (don financier ou matériel), puis formulaire. Enregistrement en brouillon
// ou publication (réservée aux associations vérifiées, contrôlée aussi par
// la base). Miroir site : website/src/app/annonces/collectes/creer/page.tsx.

import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/config.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/pages/annonces/collectes/carte_collecte.dart';
import 'package:PetsMatch/pages/annonces/collectes/collecte_detail_page.dart';
import 'package:PetsMatch/utils/collectes.dart';
import 'package:PetsMatch/utils/site_api.dart';
import 'package:PetsMatch/utils/storage_helper.dart';
import 'package:PetsMatch/widgets/annonces/formulaire_annonce_kit.dart';
import 'package:PetsMatch/widgets/dashboard/dashboard_kit.dart';

const _kMaxVideoOctets = 100 * 1024 * 1024;

class CreerCollectePage extends StatefulWidget {
  /// Collecte à modifier (sinon création).
  final String? collecteId;
  const CreerCollectePage({super.key, this.collecteId});

  @override
  State<CreerCollectePage> createState() => _CreerCollectePageState();
}

class _CreerCollectePageState extends State<CreerCollectePage> {
  final _supa = Supabase.instance.client;
  String? _type;
  final _titre = TextEditingController();
  final _description = TextEditingController();
  final _objectif = TextEditingController();
  final _helloasso = TextEditingController();
  final _modalitesDetails = TextEditingController();
  DateTime? _dateFin;
  final List<BesoinSaisi> _besoins = [BesoinSaisi()];
  final List<String> _besoinsInitiaux = [];
  final List<String> _modalites = [];
  final List<String> _photos = [];
  final List<File> _fichiers = [];
  final List<String> _videos = [];
  final List<File> _fichiersVideo = [];
  String _statutActuel = 'brouillon';
  bool _verifiee = false;
  String _nomAsso = '';
  String _villeAsso = '';
  bool _chargement = true;
  bool _saving = false;
  // Connexion HelloAsso de l'association (lecture des montants collectés).
  bool? _haConnecte;
  List<String> _haOrganisations = [];

  bool get _edition => widget.collecteId != null;

  @override
  void initState() {
    super.initState();
    _helloasso.addListener(() => setState(() {}));
    _charger();
  }

  @override
  void dispose() {
    for (final c in [_titre, _description, _objectif, _helloasso, _modalitesDetails]) { c.dispose(); }
    super.dispose();
  }

  Future<void> _charger() async {
    final pid = User_Info.activeProfileId;
    try {
      if (pid.isNotEmpty) {
        final p = await _supa.from('user_profiles_complet').select('nom, profile_label, ville, profile_type, statut_pro')
            .eq('id', pid).maybeSingle();
        final nom = (p?['nom'] ?? '').toString().trim();
        _nomAsso = nom.isNotEmpty ? nom : ((p?['profile_label'] ?? '').toString().trim().isNotEmpty ? p!['profile_label'].toString().trim() : 'Association');
        _villeAsso = (p?['ville'] ?? '').toString().trim();
        _verifiee = p?['profile_type'] == 'association' && ['actif', 'validated'].contains(p?['statut_pro']);
      }
      if (_edition) {
        final c = await _supa.from('collectes').select(kSelectCollecte).eq('id', widget.collecteId!).maybeSingle();
        if (c != null) {
          _type = c['type_collecte']?.toString();
          _titre.text = (c['titre'] ?? '').toString();
          _description.text = (c['description'] ?? '').toString();
          _objectif.text = c['objectif_montant'] != null ? nombreCollecte(c['objectif_montant']).replaceAll(' ', '') : '';
          _helloasso.text = (c['helloasso_url'] ?? '').toString();
          _dateFin = DateTime.tryParse((c['date_fin'] ?? '').toString());
          final bs = besoinsTries(Map<String, dynamic>.from(c));
          if (bs.isNotEmpty) {
            _besoins
              ..clear()
              ..addAll(bs.map((b) => BesoinSaisi(id: b['id'].toString(), designation: (b['designation'] ?? '').toString(),
                  quantite: nombreCollecte(b['quantite_recherchee']).replaceAll(' ', ''), unite: (b['unite'] ?? '').toString())));
            _besoinsInitiaux.addAll(bs.map((b) => b['id'].toString()));
          }
          _modalites.addAll(List<String>.from(c['modalites'] ?? const []));
          _modalitesDetails.text = (c['modalites_details'] ?? '').toString();
          _photos.addAll(List<String>.from(c['photos'] ?? const []));
          _videos.addAll(List<String>.from(c['videos'] ?? const []));
          _statutActuel = (c['statut'] ?? 'brouillon').toString();
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _chargement = false);
    _etatHelloAsso();
  }

  Future<void> _etatHelloAsso() async {
    final pid = User_Info.activeProfileId;
    if (pid.isEmpty) return;
    try {
      final r = await http.get(Uri.parse('$kSiteBaseUrl/api/collectes/helloasso?profil=$pid'), headers: await siteApiHeaders());
      final j = r.statusCode == 200 ? jsonDecode(r.body) as Map<String, dynamic> : null;
      if (mounted) {
        setState(() {
          _haConnecte = j?['connecte'] == true;
          _haOrganisations = List<String>.from(j?['organisations'] ?? const []);
        });
      }
    } catch (_) {
      if (mounted) setState(() => _haConnecte = false);
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(m, style: const TextStyle(fontFamily: 'Galey'))));

  Future<void> _ajouterPhotos() async {
    final place = kMaxPhotosCollecte - _photos.length - _fichiers.length;
    if (place <= 0) { _snack('$kMaxPhotosCollecte photos maximum.'); return; }
    try {
      final picked = await ImagePicker().pickMultiImage(imageQuality: 88, maxWidth: 1600, requestFullMetadata: false);
      if (picked.isEmpty || !mounted) return;
      setState(() => _fichiers.addAll(picked.take(place).map((x) => File(x.path))));
    } catch (e) {
      if (mounted) _snack('Impossible d\'ouvrir la galerie : $e');
    }
  }

  Future<void> _ajouterVideo() async {
    if (_videos.length + _fichiersVideo.length >= kMaxVideosCollecte) { _snack('$kMaxVideosCollecte vidéos maximum.'); return; }
    final x = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (x == null) return;
    final f = File(x.path);
    if (await f.length() > _kMaxVideoOctets) { _snack('Vidéo trop lourde (100 Mo maximum).'); return; }
    if (mounted) setState(() => _fichiersVideo.add(f));
  }

  Future<void> _connecterHelloAsso() async {
    final id = TextEditingController();
    final secret = TextEditingController();
    String? erreur;
    bool busy = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: SafeArea(top: false, child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            const Text('Connecter HelloAsso', style: TextStyle(fontFamily: 'Galey', fontSize: 19, fontWeight: FontWeight.w700, color: kDashInk)),
            const SizedBox(height: 4),
            const Text('Identifiants de l\'API HelloAsso de votre association (espace HelloAsso, rubrique « Intégrations et API »). '
                'Ils sont chiffrés et gardés sur nos serveurs ; seul le montant collecté est lu.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: kDashMuted, height: 1.35)),
            const SizedBox(height: 14),
            TextField(controller: id, autocorrect: false, decoration: formDeco('Client ID')),
            const SizedBox(height: 8),
            TextField(controller: secret, obscureText: true, autocorrect: false, decoration: formDeco('Client Secret')),
            if (erreur != null) ...[
              const SizedBox(height: 10),
              Text(erreur!, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFFB91C1C))),
            ],
            const SizedBox(height: 14),
            ElevatedButton(
              onPressed: busy ? null : () async {
                set(() { busy = true; erreur = null; });
                try {
                  final r = await http.post(Uri.parse('$kSiteBaseUrl/api/collectes/helloasso'), headers: await siteApiHeaders(),
                      body: jsonEncode({'action': 'connecter', 'profileId': User_Info.activeProfileId,
                          'clientId': id.text.trim(), 'clientSecret': secret.text.trim()}));
                  final j = jsonDecode(r.body) as Map<String, dynamic>;
                  if (r.statusCode != 200) { set(() { busy = false; erreur = (j['error'] ?? 'Connexion impossible.').toString(); }); return; }
                  if (mounted) setState(() { _haConnecte = true; _haOrganisations = List<String>.from(j['organisations'] ?? const []); });
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (_) {
                  set(() { busy = false; erreur = 'Connexion impossible.'; });
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: kDashTeal, foregroundColor: Colors.white, elevation: 0,
                  minimumSize: const Size(0, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              child: Text(busy ? 'Vérification…' : 'Connecter', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            ),
          ]),
        )),
      )),
    );
  }

  Future<void> _deconnecterHelloAsso() async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Déconnecter HelloAsso ?', style: TextStyle(fontFamily: 'Galey')),
      content: const Text('Les montants collectés ne seront plus affichés.', style: TextStyle(fontFamily: 'Galey')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Déconnecter', style: TextStyle(color: Colors.red))),
      ],
    ));
    if (ok != true) return;
    try {
      await http.post(Uri.parse('$kSiteBaseUrl/api/collectes/helloasso'), headers: await siteApiHeaders(),
          body: jsonEncode({'action': 'deconnecter', 'profileId': User_Info.activeProfileId}));
    } catch (_) {}
    if (mounted) setState(() { _haConnecte = false; _haOrganisations = []; });
  }

  Future<void> _enregistrer(bool publier) async {
    final type = _type!;
    final dateFin = _dateFin == null ? '' : aujourdhuiIso(_dateFin);
    final e = erreurFormulaireCollecte(
      type: type, titre: _titre.text, description: _description.text, objectif: _objectif.text,
      helloasso: _helloasso.text, dateFin: dateFin, besoins: _besoins, modalites: _modalites, brouillon: !publier);
    if (e != null) { _snack(e); return; }
    if (publier && !_verifiee) { _snack(messageErreurCollecte('COLLECTE_ASSOCIATION_NON_VERIFIEE')); return; }
    setState(() => _saving = true);
    try {
      final uid = User_Info.uid;
      final pid = User_Info.activeProfileId;
      final base = 'collectes/$uid/${DateTime.now().microsecondsSinceEpoch}';
      final nouvellesPhotos = <String>[];
      for (var i = 0; i < _fichiers.length; i++) {
        nouvellesPhotos.add(await uploadPhoto(_fichiers[i], '${base}_$i.jpg'));
      }
      final nouvellesVideos = <String>[];
      for (var i = 0; i < _fichiersVideo.length; i++) {
        final ext = _fichiersVideo[i].path.split('.').last.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
        nouvellesVideos.add(await uploadRawFile(_fichiersVideo[i], '${base}_video_$i.${ext.isEmpty ? 'mp4' : ext}'));
      }
      final lien = analyserLienHelloAsso(_helloasso.text);
      // Une collecte suspendue reste suspendue tant qu'on ne la reprend pas.
      final statut = publier
          ? (_statutActuel == 'suspendue' ? 'suspendue' : 'publiee')
          : (_edition ? _statutActuel : 'brouillon');
      final ligne = <String, dynamic>{
        'uid': uid,
        'profile_id': pid,
        'nom_association': _nomAsso.isEmpty ? null : _nomAsso,
        'ville': _villeAsso.isEmpty ? null : _villeAsso,
        'type_collecte': type,
        'titre': _titre.text.trim(),
        'description': _description.text.trim().isEmpty ? null : _description.text.trim(),
        'photos': [..._photos, ...nouvellesPhotos],
        'videos': [..._videos, ...nouvellesVideos],
        'objectif_montant': type == 'financiere' ? montantSaisi(_objectif.text) : null,
        'helloasso_url': type == 'financiere' ? lien?.url : null,
        'modalites': type == 'materielle' ? _modalites : <String>[],
        'modalites_details': type == 'materielle' && _modalitesDetails.text.trim().isNotEmpty ? _modalitesDetails.text.trim() : null,
        'date_fin': dateFin.isEmpty ? null : dateFin,
        'statut': statut,
      };
      String id;
      if (_edition) {
        id = widget.collecteId!;
        await _supa.from('collectes').update(ligne).eq('id', id);
      } else {
        final r = await _supa.from('collectes').insert(ligne).select('id').single();
        id = r['id'].toString();
      }
      if (type == 'materielle') {
        final saisis = _besoins.where((b) => b.designation.trim().isNotEmpty).toList();
        // Besoins retirés (leurs participations partent avec eux).
        final gardes = saisis.map((b) => b.id).whereType<String>().toSet();
        final retires = _besoinsInitiaux.where((x) => !gardes.contains(x)).toList();
        if (retires.isNotEmpty) await _supa.from('collecte_besoins').delete().inFilter('id', retires);
        for (var i = 0; i < saisis.length; i++) {
          final b = saisis[i];
          final champs = {
            'designation': b.designation.trim(),
            'quantite_recherchee': montantSaisi(b.quantite) ?? 1,
            'unite': b.unite.trim().isEmpty ? null : b.unite.trim(),
            'ordre': i,
          };
          if (b.id != null) {
            await _supa.from('collecte_besoins').update(champs).eq('id', b.id!);
          } else {
            await _supa.from('collecte_besoins').insert({...champs, 'collecte_id': id});
          }
        }
      }
      if (!mounted) return;
      if (publier && !_edition) {
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => CollecteDetailPage(collecteId: id)));
      } else {
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        _snack(messageErreurCollecte(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kDashFond,
      appBar: AppBar(
        backgroundColor: kDashTeal, foregroundColor: Colors.white, surfaceTintColor: kDashTeal,
        title: Text(_type == null ? 'Collecte & solidarité'
            : _edition ? 'Modifier la collecte' : 'Créer une collecte – ${libelleTypeCollecte(_type)}',
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 17)),
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator(color: kDashTeal))
          : _type == null ? _choixType() : _formulaire(),
      bottomNavigationBar: _chargement || _type == null ? null : _actions(),
    );
  }

  Widget _choixType() => ListView(
        padding: EdgeInsets.fromLTRB(dashMargeLaterale(context), 20, dashMargeLaterale(context), 32),
        children: [
          const Text('Quel type de collecte souhaitez-vous créer ?',
              style: TextStyle(fontFamily: 'Galey', fontSize: 19, fontWeight: FontWeight.w700, color: kDashInk)),
          const SizedBox(height: 14),
          for (final t in kTypesCollecte.entries) ...[
            Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => setState(() => _type = t.key),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: kDashBorder), boxShadow: kDashOmbre),
                  child: Row(children: [
                    Container(width: 44, height: 44,
                        decoration: const BoxDecoration(color: kVioletClair, shape: BoxShape.circle),
                        child: Icon(t.key == 'financiere' ? Icons.euro_rounded : Icons.inventory_2_outlined, color: kViolet, size: 22)),
                    const SizedBox(width: 14),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.value.$1, style: const TextStyle(fontFamily: 'Galey', fontSize: 16, fontWeight: FontWeight.w700, color: kViolet)),
                      const SizedBox(height: 3),
                      Text(t.value.$2, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFF4B5563), height: 1.35)),
                    ])),
                    const Icon(Icons.chevron_right, color: kDashMuted),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 8),
          const Text('Fonctionnalité gratuite. PetsMatch ne prélève aucune commission et n\'encaisse aucun don.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: kDashMuted)),
        ],
      );

  Widget _actions() {
    final publiee = _edition && _statutActuel != 'brouillon';
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: kDashBorder))),
        child: Row(children: [
          if (!publiee) ...[
            Expanded(child: OutlinedButton(
              onPressed: _saving ? null : () => _enregistrer(false),
              style: OutlinedButton.styleFrom(foregroundColor: kDashTeal, side: const BorderSide(color: Color(0x660C5C6C)),
                  minimumSize: const Size(0, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              child: const Text('Brouillon', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            )),
            const SizedBox(width: 10),
          ],
          Expanded(flex: 2, child: ElevatedButton(
            onPressed: _saving ? null : () => _enregistrer(true),
            style: ElevatedButton.styleFrom(backgroundColor: kDashTeal, foregroundColor: Colors.white, elevation: 0,
                minimumSize: const Size(0, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            child: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : Text(publiee ? 'Enregistrer' : 'Publier la collecte',
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
          )),
        ]),
      ),
    );
  }

  Widget _formulaire() {
    final financiere = _type == 'financiere';
    final lien = analyserLienHelloAsso(_helloasso.text);
    final lienInvalide = _helloasso.text.trim().isNotEmpty && lien == null;
    final orgNonAutorisee = _haConnecte == true && lien != null && _haOrganisations.isNotEmpty
        && !_haOrganisations.contains(lien.organisation);
    return ListView(
      padding: EdgeInsets.fromLTRB(dashMargeLaterale(context), 14, dashMargeLaterale(context), 24),
      children: [
        if (!_verifiee)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFFFFBEB), borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFDE68A))),
            child: const Text('La publication est réservée aux associations vérifiées. Votre dossier est en cours de vérification : '
                'vous pouvez préparer la collecte et l\'enregistrer en brouillon.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFF92400E), height: 1.35)),
          ),
        FormSection(titre: 'La collecte', children: [
          FormChamp(label: 'Titre de la collecte', requis: true, child: TextField(controller: _titre, maxLength: 120,
              decoration: formDeco(financiere ? 'Ex : Aidez-nous à financer les soins de Louna' : 'Ex : Collecte de matériel pour l\'hiver')
                  .copyWith(counterText: ''))),
          FormChamp(label: financiere ? 'Description et motif' : 'Description', requis: true,
              child: TextField(controller: _description, maxLines: 5, maxLength: 2000,
                  decoration: formDeco(financiere ? 'Pourquoi cette collecte ? À quoi serviront les dons ?' : 'Pour quels animaux ? Pourquoi ces besoins ?'))),
          FormChamp(label: 'Date de fin', aide: 'Facultative : la collecte passe ensuite dans les collectes terminées.',
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  final d = await showDatePicker(context: context, locale: const Locale('fr', 'FR'),
                      initialDate: _dateFin ?? DateTime.now().add(const Duration(days: 30)),
                      firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 730)));
                  if (d != null) setState(() => _dateFin = d);
                },
                child: InputDecorator(
                  decoration: formDeco('').copyWith(suffixIcon: _dateFin == null ? const Icon(Icons.calendar_today_outlined, size: 18)
                      : IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() => _dateFin = null))),
                  child: Text(_dateFin == null ? 'Aucune' : DateFormat('dd/MM/yyyy').format(_dateFin!),
                      style: TextStyle(fontFamily: 'Galey', fontSize: 14.5, color: _dateFin == null ? const Color(0xFF9CA3AF) : kDashInk)),
                ),
              )),
        ]),

        FormSection(titre: 'Photos et vidéos', description: 'Jusqu\'à $kMaxPhotosCollecte photos et $kMaxVideosCollecte vidéos (100 Mo maximum).', children: [
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (var i = 0; i < _photos.length; i++)
              _vignette(CachedNetworkImage(imageUrl: _photos[i], fit: BoxFit.cover), () => setState(() => _photos.removeAt(i))),
            for (var i = 0; i < _fichiers.length; i++)
              _vignette(Image.file(_fichiers[i], fit: BoxFit.cover), () => setState(() => _fichiers.removeAt(i))),
            if (_photos.length + _fichiers.length < kMaxPhotosCollecte)
              InkWell(
                onTap: _ajouterPhotos,
                borderRadius: BorderRadius.circular(12),
                child: Container(width: 84, height: 84,
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: kDashBorder, width: 1.5)),
                    child: const Icon(Icons.add, color: kDashMuted, size: 28)),
              ),
          ]),
          const SizedBox(height: 12),
          for (var i = 0; i < _videos.length + _fichiersVideo.length; i++)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(color: kDashFond, borderRadius: BorderRadius.circular(12), border: Border.all(color: kDashBorder)),
              child: Row(children: [
                const Icon(Icons.play_circle_outline, color: kDashTeal, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(i < _videos.length ? 'Vidéo ${i + 1}' : _fichiersVideo[i - _videos.length].path.split('/').last,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5))),
                IconButton(icon: const Icon(Icons.delete_outline, color: Color(0xFFB91C1C), size: 20),
                    onPressed: () => setState(() => i < _videos.length ? _videos.removeAt(i) : _fichiersVideo.removeAt(i - _videos.length))),
              ]),
            ),
          if (_videos.length + _fichiersVideo.length < kMaxVideosCollecte)
            Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
              onPressed: _ajouterVideo,
              icon: const Icon(Icons.videocam_outlined, size: 18),
              label: const Text('Ajouter une vidéo', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              style: OutlinedButton.styleFrom(foregroundColor: kDashTeal, side: const BorderSide(color: Color(0x660C5C6C)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            )),
        ]),

        if (financiere)
          FormSection(titre: 'Objectif et lien HelloAsso', children: [
            FormChamp(label: 'Objectif de collecte (€)', requis: true, child: TextField(controller: _objectif,
                keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: formDeco('2 000').copyWith(suffixText: '€'))),
            FormChamp(label: 'Lien de la collecte (HelloAsso)', requis: true,
                aide: lienInvalide ? null : 'Le bouton « Faire un don sur HelloAsso » ouvrira directement cette campagne.',
                child: TextField(controller: _helloasso, keyboardType: TextInputType.url, autocorrect: false,
                    decoration: formDeco('https://www.helloasso.com/associations/…').copyWith(
                        errorText: lienInvalide ? 'Adresse non reconnue : copiez le lien de la campagne depuis HelloAsso.' : null,
                        errorMaxLines: 2))),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: kDashFond, borderRadius: BorderRadius.circular(12), border: Border.all(color: kDashBorder)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Progression automatique', style: TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w700, color: kDashInk)),
                const SizedBox(height: 4),
                Text(_haConnecte == null ? 'Vérification…'
                    : _haConnecte! ? 'HelloAsso est connecté${_haOrganisations.isNotEmpty ? ' (${_haOrganisations.join(', ')})' : ''} : le montant collecté est lu automatiquement et la jauge s\'affiche sur la collecte.'
                    : 'Sans connexion, la collecte est publiée avec son objectif et le bouton de don, sans jauge. '
                        'Pour afficher le montant collecté, autorisez PetsMatch à lire vos campagnes HelloAsso.',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFF4B5563), height: 1.35)),
                if (orgNonAutorisee)
                  const Padding(padding: EdgeInsets.only(top: 6), child: Text(
                      'Cette campagne n\'appartient pas à l\'association connectée : la jauge ne sera pas affichée.',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFFB45309)))),
                if (_haConnecte != null)
                  TextButton(
                    style: TextButton.styleFrom(padding: EdgeInsets.zero),
                    onPressed: _haConnecte! ? _deconnecterHelloAsso : _connecterHelloAsso,
                    child: Text(_haConnecte! ? 'Déconnecter HelloAsso' : 'Connecter HelloAsso',
                        style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                            color: _haConnecte! ? const Color(0xFFB91C1C) : kDashTeal)),
                  ),
              ]),
            ),
          ])
        else ...[
          FormSection(titre: 'Besoins', description: 'Ajoutez chaque article recherché avec la quantité souhaitée. '
              'Les quantités promises et reçues se mettent à jour automatiquement.', children: [
            for (var i = 0; i < _besoins.length; i++) _ligneBesoin(i),
            Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
              onPressed: () => setState(() => _besoins.add(BesoinSaisi())),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Ajouter un besoin', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              style: OutlinedButton.styleFrom(foregroundColor: kDashTeal, side: const BorderSide(color: Color(0x660C5C6C)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            )),
          ]),
          FormSection(titre: 'Modalités', description: 'Comment les donateurs peuvent-ils vous faire parvenir leurs dons ?', children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final m in kModalitesCollecte)
                FilterChip(
                  label: Text(m.$2, style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600,
                      color: _modalites.contains(m.$1) ? Colors.white : kDashInk)),
                  selected: _modalites.contains(m.$1),
                  showCheckmark: false,
                  selectedColor: kDashTeal,
                  backgroundColor: Colors.white,
                  side: BorderSide(color: _modalites.contains(m.$1) ? kDashTeal : kDashBorder),
                  onSelected: (v) => setState(() => v ? _modalites.add(m.$1) : _modalites.remove(m.$1)),
                ),
            ]),
            const SizedBox(height: 12),
            FormChamp(label: 'Précisions', aide: 'Adresse et horaires de dépôt, zone de livraison, adresse d\'envoi…',
                child: TextField(controller: _modalitesDetails, maxLines: 3, decoration: formDeco(''))),
          ]),
        ],
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text('Fonctionnalité gratuite : aucune commission PetsMatch, aucun don encaissé par PetsMatch.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: kDashMuted)),
        ),
      ],
    );
  }

  Widget _ligneBesoin(int i) {
    final b = _besoins[i];
    return Container(
      key: ObjectKey(b),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: kDashFond, borderRadius: BorderRadius.circular(12), border: Border.all(color: kDashBorder)),
      child: Column(children: [
        Row(children: [
          Expanded(child: TextFormField(initialValue: b.designation, onChanged: (v) => b.designation = v,
              decoration: formDeco('Désignation (croquettes, couvertures…)'))),
          IconButton(
            tooltip: 'Retirer ce besoin',
            icon: const Icon(Icons.delete_outline, color: Color(0xFFB91C1C)),
            onPressed: () => setState(() { if (_besoins.length > 1) { _besoins.removeAt(i); } else { _besoins[0] = BesoinSaisi(); } }),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: TextFormField(initialValue: b.quantite, onChanged: (v) => b.quantite = v,
              keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: formDeco('Quantité'))),
          const SizedBox(width: 8),
          Expanded(child: Autocomplete<String>(
            initialValue: TextEditingValue(text: b.unite),
            optionsBuilder: (v) => kUnitesSuggerees.where((u) => u.startsWith(v.text.toLowerCase())),
            onSelected: (v) => b.unite = v,
            fieldViewBuilder: (_, ctrl, focus, __) => TextField(controller: ctrl, focusNode: focus,
                onChanged: (v) => b.unite = v, decoration: formDeco('Unité (kg, sacs…)')),
          )),
        ]),
      ]),
    );
  }

  Widget _vignette(Widget image, VoidCallback retirer) => Stack(children: [
        ClipRRect(borderRadius: BorderRadius.circular(12), child: SizedBox(width: 84, height: 84, child: image)),
        Positioned(top: 4, right: 4, child: InkWell(
          onTap: retirer,
          child: Container(width: 26, height: 26,
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: const Icon(Icons.close, size: 16, color: Color(0xFFB91C1C))),
        )),
      ]);
}
