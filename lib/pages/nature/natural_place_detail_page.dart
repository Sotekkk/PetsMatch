import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:PetsMatch/config.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:image_picker/image_picker.dart';
import 'package:PetsMatch/utils/image_pick.dart';
import 'package:PetsMatch/utils/storage_helper.dart';
import 'package:PetsMatch/widgets/map_point_picker.dart';
import 'package:PetsMatch/widgets/demande_retrait_lieu.dart';

// ─── Constantes ───────────────────────────────────────────────────────────────

const _teal  = Color(0xFF0C5C6C);
const _green = Color(0xFF6E9E57);

const _catEmoji = {
  'foret':   '🌲',
  'plage':   '🏖️',
  'parc':    '🌿',
  'lac':     '💧',
  'riviere': '🏞️',
};

const _catLabel = {
  'foret':   'Forêt',
  'plage':   'Plage',
  'parc':    'Parc',
  'lac':     'Lac',
  'riviere': 'Rivière',
};

const _catColor = {
  'foret':   Color(0xFF2E7D32),
  'plage':   Color(0xFF1565C0),
  'parc':    Color(0xFF558B2F),
  'lac':     Color(0xFF00838F),
  'riviere': Color(0xFF0277BD),
};

const _catPhoto = {
  'foret':   'https://images.unsplash.com/photo-1448375240586-882707db888b?w=800&q=80&fit=crop',
  'plage':   'https://images.unsplash.com/photo-1507525428034-b723cf961d3e?w=800&q=80&fit=crop',
  'parc':    'https://images.unsplash.com/photo-1519331379826-f10be5486c6f?w=800&q=80&fit=crop',
  'lac':     'https://images.unsplash.com/photo-1501854140801-50d01698950b?w=800&q=80&fit=crop',
  'riviere': 'https://images.unsplash.com/photo-1544198365-f5d60b6d8190?w=800&q=80&fit=crop',
};

// ─── Page ─────────────────────────────────────────────────────────────────────

class NaturalPlaceDetailPage extends StatefulWidget {
  final Map<String, dynamic> place;
  const NaturalPlaceDetailPage({super.key, required this.place});

  @override
  State<NaturalPlaceDetailPage> createState() => _NaturalPlaceDetailPageState();
}

class _NaturalPlaceDetailPageState extends State<NaturalPlaceDetailPage> {
  final _supa = Supabase.instance.client;
  String get _uid => User_Info.activeProfileId;

  late Map<String, dynamic> _place;
  List<Map<String, dynamic>> _reviews = [];
  bool _loadingReviews = true;
  bool _savingReview   = false;
  Set<String> _pendingAmenityFields = {};

  // Pour le formulaire d'avis
  int    _myNote    = 0;
  String _myComment = '';
  final  _commentCtrl = TextEditingController();
  final  List<File> _reviewPhotos = [];
  List<String> _myReviewPhotoUrls = []; // photos déjà publiées (édition d'avis)

  @override
  void initState() {
    super.initState();
    _place = Map<String, dynamic>.from(widget.place);
    _loadReviews();
    _loadPendingAmenitySuggestions();
  }

  Future<void> _loadPendingAmenitySuggestions() async {
    try {
      final id = _place['id']?.toString();
      if (id == null) return;
      final data = await _supa
          .from('natural_place_amenity_suggestions')
          .select('field')
          .eq('place_id', id)
          .eq('statut', 'en_attente');
      if (mounted) {
        setState(() => _pendingAmenityFields =
            (data as List).map((r) => r['field'] as String).toSet());
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadReviews() async {
    setState(() => _loadingReviews = true);
    try {
      final id = _place['id']?.toString();
      if (id == null) return;

      final data = await _supa
          .from('natural_place_reviews')
          .select()
          .eq('place_id', id)
          .order('created_at', ascending: false);

      if (mounted) {
        setState(() {
          _reviews = List<Map<String, dynamic>>.from(data as List);
          _loadingReviews = false;
        });

        // Pré-remplir si l'user a déjà un avis
        final myReview = _reviews.firstWhere(
          (r) => r['profile_id']?.toString() == _uid,
          orElse: () => {},
        );
        if (myReview.isNotEmpty) {
          setState(() {
            _myNote    = (myReview['note'] as int?) ?? 0;
            _myComment = myReview['commentaire'] as String? ?? '';
            _commentCtrl.text = _myComment;
            _myReviewPhotoUrls = List<String>.from((myReview['photos'] as List?) ?? const []);
          });
        }
      }
    } catch (e) {
      debugPrint('[NaturalDetail] reviews error: $e');
      if (mounted) setState(() => _loadingReviews = false);
    }
  }

  Future<void> _refreshPlace() async {
    try {
      final id = _place['id']?.toString();
      if (id == null) return;
      final data = await _supa.from('natural_places').select().eq('id', id).single();
      if (mounted) setState(() => _place = Map<String, dynamic>.from(data as Map));
    } catch (_) {}
  }

  Future<void> _pickReviewPhotos() async {
    final picked = await ImagePicker().pickMultiImage(imageQuality: 85);
    if (picked.isEmpty || !mounted) return;
    setState(() {
      for (final x in picked) {
        if (_reviewPhotos.length + _myReviewPhotoUrls.length >= 6) break;
        _reviewPhotos.add(File(x.path));
      }
    });
  }

  Future<void> _submitReview() async {
    if (_myNote == 0 || _uid.isEmpty) return;
    setState(() => _savingReview = true);
    try {
      final id = _place['id']?.toString();
      if (id == null) return;

      final photos = List<String>.from(_myReviewPhotoUrls);
      for (var i = 0; i < _reviewPhotos.length; i++) {
        final path = 'natural_places/reviews/${id}_${DateTime.now().millisecondsSinceEpoch}_${i}_${User_Info.uid}.jpg';
        photos.add(await uploadPhoto(_reviewPhotos[i], path));
      }

      await _supa.from('natural_place_reviews').upsert({
        'place_id':    id,
        'profile_id':    _uid,
        'note':        _myNote,
        'commentaire': _commentCtrl.text.trim(),
        // 'photos' seulement si présentes → les avis sans photo restent
        // possibles même si la migration natural_place_review_photos n'est
        // pas encore passée.
        if (photos.isNotEmpty || _myReviewPhotoUrls.isNotEmpty) 'photos': photos,
      }, onConflict: 'place_id,profile_id');

      if (mounted) setState(() => _reviewPhotos.clear());

      // Recalcul note moyenne + nb_avis côté client approximatif
      await _recalcStats(id);
      await _loadReviews();
      await _refreshPlace();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Avis publié !',
              style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: _green,
        ));
      }
    } catch (e) {
      debugPrint('[NaturalDetail] review error: $e');
    } finally {
      if (mounted) setState(() => _savingReview = false);
    }
  }

  Future<void> _recalcStats(String placeId) async {
    try {
      final rows = await _supa
          .from('natural_place_reviews')
          .select('note')
          .eq('place_id', placeId);
      final notes = (rows as List).map((r) => (r['note'] as int?) ?? 0).toList();
      if (notes.isEmpty) return;
      final avg = notes.reduce((a, b) => a + b) / notes.length;
      await _supa.from('natural_places').update({
        'nb_avis':       notes.length,
        'note_moyenne':  avg,
      }).eq('id', placeId);
    } catch (_) {}
  }

  /// Signalement / confirmation d'une alerte cyanobactéries : mini-carte pour
  /// poser le point sur la zone d'eau + statut suspecté / confirmé (photo
  /// obligatoire pour « confirmé »).
  Future<void> _openCyanoSheet({bool forceConfirme = false}) async {
    final id = _place['id']?.toString();
    if (id == null || _uid.isEmpty) return;

    final placeLat = (_place['lat'] as num?)?.toDouble() ?? 46.6;
    final placeLng = (_place['lng'] as num?)?.toDouble() ?? 1.9;
    var point = LatLng(
      (_place['alerte_cyano_lat'] as num?)?.toDouble() ?? placeLat,
      (_place['alerte_cyano_lng'] as num?)?.toDouble() ?? placeLng,
    );
    var statut = forceConfirme
        ? 'confirme'
        : (_place['alerte_cyano_statut'] as String?) ?? 'suspecte';
    File? photo;
    var saving = false;

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.only(
            left: 18, right: 18, top: 14,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: Container(width: 40, height: 4, margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
              const Text('Alerte cyanobactéries',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 16, color: Color(0xFF1F2A2E))),
              const SizedBox(height: 4),
              Text('Placez le point sur la zone d\'eau concernée.',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
              const SizedBox(height: 10),
              MapPointPicker(
                position: point,
                zoom: 15,
                onChanged: (p) => setSheet(() => point = p),
              ),
              const SizedBox(height: 14),
              const Text('Statut', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13)),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'suspecte', label: Text('Suspecté'), icon: Icon(Icons.help_outline, size: 16)),
                  ButtonSegment(value: 'confirme', label: Text('Confirmé'), icon: Icon(Icons.verified_outlined, size: 16)),
                ],
                selected: {statut},
                onSelectionChanged: (s) => setSheet(() => statut = s.first),
              ),
              if (statut == 'confirme') ...[
                const SizedBox(height: 10),
                Text('Une photo est obligatoire pour confirmer.',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade600)),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: () async {
                    final f = await pickAndCropBanner();
                    if (f != null) setSheet(() => photo = f);
                  },
                  icon: Icon(photo != null ? Icons.check_circle : Icons.add_a_photo_outlined, size: 18),
                  label: Text(photo != null ? 'Photo jointe — changer' : 'Joindre une photo',
                      style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 12)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: photo != null ? _green : Colors.red.shade600,
                    side: BorderSide(color: photo != null ? _green : Colors.red.shade600),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: saving || (statut == 'confirme' && photo == null)
                      ? null
                      : () async {
                          setSheet(() => saving = true);
                          String? photoUrl = (_place['alerte_cyano_photo_url'] as String?);
                          if (photo != null) {
                            try {
                              photoUrl = await uploadPhoto(photo!,
                                  'natural_places/cyano_${DateTime.now().millisecondsSinceEpoch}_${User_Info.uid}.jpg');
                            } catch (_) {}
                          }
                          try {
                            await _supa.from('natural_places').update({
                              'alerte_cyano':            true,
                              'alerte_cyano_statut':     statut,
                              'alerte_cyano_lat':        point.latitude,
                              'alerte_cyano_lng':        point.longitude,
                              'alerte_cyano_date':       DateTime.now().toIso8601String(),
                              'alerte_cyano_profile_id': _uid,
                              if (statut == 'confirme') 'alerte_cyano_photo_url': photoUrl,
                            }).eq('id', id);
                          } catch (_) {}
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade600, foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: saving
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text(statut == 'confirme' ? 'Confirmer l\'alerte' : 'Signaler l\'alerte',
                          style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
    if (ok == true) {
      await _refreshPlace();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Merci ! Alerte enregistrée.', style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
        ));
      }
    }
  }

  /// Auteur de l'alerte : seul à pouvoir la lever tant que l'équipe PetsMatch
  /// ne l'a pas vérifiée (règle appliquée aussi en base, pm_natural_places_garde).
  bool get _estAuteurCyano {
    final auteur = _place['alerte_cyano_uid']?.toString();
    if (auteur != null && auteur.isNotEmpty) return auteur == User_Info.uid;
    return _uid.isNotEmpty && _place['alerte_cyano_profile_id']?.toString() == _uid;
  }

  Widget _cyanoBanner() {
    final statut = (_place['alerte_cyano_statut'] as String?) ?? 'suspecte';
    final confirme = statut == 'confirme';
    final validee = _place['alerte_cyano_validee'] == true;
    final photoUrl = _place['alerte_cyano_photo_url'] as String?;
    final dateRaw = _place['alerte_cyano_date'] as String?;
    final date = dateRaw != null ? DateTime.tryParse(dateRaw)?.toLocal() : null;
    final dateStr = date != null
        ? '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}'
        : '';
    final bg = confirme ? Colors.red.shade700 : const Color(0xFFF59E0B);

    return Container(
      width: double.infinity,
      color: bg,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.warning_amber_rounded, color: Colors.white),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              confirme
                  ? 'Cyanobactéries CONFIRMÉES — baignade et contact avec l\'eau interdits.'
                  : 'Cyanobactéries suspectées — prudence, contact avec l\'eau déconseillé.',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600),
            ),
          ),
          if (_estAuteurCyano && !validee)
            TextButton(
              onPressed: _removeCyano,
              child: const Text('Lever', style: TextStyle(color: Colors.white, fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            ),
        ]),
        if (dateStr.isNotEmpty || confirme)
          Padding(
            padding: const EdgeInsets.only(left: 32),
            child: Text(
              [
                if (dateStr.isNotEmpty) 'Signalée le $dateStr',
                if (confirme) validee ? 'photo vérifiée par l\'équipe PetsMatch' : 'photo en cours de vérification',
              ].join(' · '),
              style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.white70)),
          ),
        if (photoUrl != null && photoUrl.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: CachedNetworkImage(imageUrl: photoUrl, height: 90, width: 140, fit: BoxFit.cover),
            ),
          ),
        if (!confirme && !validee && _uid.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 24, top: 4),
            child: TextButton.icon(
              onPressed: () => _openCyanoSheet(forceConfirme: true),
              icon: const Icon(Icons.verified_outlined, size: 15, color: Colors.white),
              label: const Text('Confirmer l\'alerte (avec photo)',
                  style: TextStyle(color: Colors.white, fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 12)),
            ),
          ),
      ]),
    );
  }

  Future<void> _removeCyano() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Lever l\'alerte ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800)),
        content: const Text('L\'alerte cyanobactéries ne sera plus affichée sur ce lieu ni sur la carte.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(c, true),
              child: const Text('Lever', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final id = _place['id']?.toString();
      if (id == null) return;
      await _supa.from('natural_places').update({
        'alerte_cyano':            false,
        'alerte_cyano_date':       null,
        'alerte_cyano_profile_id': null,
        'alerte_cyano_statut':     null,
        'alerte_cyano_lat':        null,
        'alerte_cyano_lng':        null,
        'alerte_cyano_photo_url':  null,
      }).eq('id', id);
      await _refreshPlace();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Impossible de lever cette alerte : seul son auteur (ou l\'équipe PetsMatch une fois vérifiée) le peut.'),
          backgroundColor: Colors.red,
        ));
      }
    }
  }

  bool _uploadingPhoto = false;

  Future<void> _addPhoto() async {
    final file = await pickAndCropBanner();
    if (file == null) return;
    setState(() => _uploadingPhoto = true);
    try {
      final id = _place['id']?.toString();
      if (id == null) return;
      final path = 'natural_places/${DateTime.now().millisecondsSinceEpoch}_${User_Info.uid}.jpg';
      final url = await uploadPhoto(file, path);
      await _supa.from('natural_place_photo_suggestions').insert({
        'place_id':                 id,
        'photo_url':                url,
        'submitted_by_uid':         User_Info.uid,
        'submitted_by_profile_id':  _uid.isNotEmpty ? _uid : null,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Merci ! Ta photo sera visible après validation par un admin.',
              style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: _green,
        ));
      }
    } catch (e) {
      debugPrint('[NaturalDetail] add photo error: $e');
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  Future<void> _suggestAmenity(String field, bool value) async {
    final id = _place['id']?.toString();
    if (id == null) return;

    // Explication avant la photo : elle sert de preuve à l'équipe PetsMatch,
    // qui valide le signalement avant de mettre la fiche à jour.
    final label = _AmenitiesGrid._items.firstWhere((i) => i.$1 == field, orElse: () => (field, Icons.check, field)).$3;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(value ? 'Ajouter « $label »' : 'Signaler « $label » absent',
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 18)),
        content: Text(
          "${value ? "Envoie une photo de l'élément sur place (par exemple : ${label.toLowerCase()})." : "Envoie une photo de l'endroit qui montre que « $label » n'est plus disponible."}\n\n"
          "L'équipe PetsMatch vérifie la photo avant de mettre la fiche à jour. Tu suis la demande dans « Mes contributions ».",
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14, height: 1.4)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: _teal, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Choisir la photo'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final file = await pickAndCropBanner();
    if (file == null) return;

    setState(() => _pendingAmenityFields = {..._pendingAmenityFields, field});
    try {
      final path = 'natural_places/amenity_${DateTime.now().millisecondsSinceEpoch}_${User_Info.uid}.jpg';
      final url = await uploadPhoto(file, path);
      await _supa.from('natural_place_amenity_suggestions').insert({
        'place_id':                 id,
        'field':                    field,
        'value':                    value,
        'photo_url':                url,
        'submitted_by_uid':         User_Info.uid,
        'submitted_by_profile_id':  _uid.isNotEmpty ? _uid : null,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Merci ! Signalement envoyé pour validation avec ta photo.',
              style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: _green,
        ));
      }
    } catch (e) {
      debugPrint('[NaturalDetail] suggest amenity error: $e');
      if (mounted) {
        setState(() => _pendingAmenityFields = {..._pendingAmenityFields}..remove(field));
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Envoi impossible, réessaie.', style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
        ));
      }
    }
  }

  /// Laisse choisir l'appli de navigation (Google Maps, Waze, Plans, ou toute
  /// autre appli GPS installée via l'intent générique `geo:`).
  Future<void> _openNavigation() async {
    final lat = (_place['lat'] as num?)?.toDouble();
    final lng = (_place['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return;
    final nom = _place['nom'] as String? ?? 'Destination';

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(child: Container(width: 40, height: 4, margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
            const Text('Ouvrir l\'itinéraire avec',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 6),
            _navOption('Google Maps', Icons.map_outlined, const Color(0xFF4285F4),
                () => _launchNav(Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng'))),
            _navOption('Waze', Icons.navigation_outlined, const Color(0xFF33CCFF),
                () => _launchNav(Uri.parse('https://waze.com/ul?ll=$lat,$lng&navigate=yes'))),
            if (Platform.isIOS)
              _navOption('Plans', Icons.map_outlined, Colors.grey.shade700,
                  () => _launchNav(Uri.parse('https://maps.apple.com/?daddr=$lat,$lng&dirflg=d'))),
            _navOption('Autre application GPS', Icons.apps, Colors.grey.shade600,
                () => _launchNav(Uri.parse('geo:$lat,$lng?q=$lat,$lng(${Uri.encodeComponent(nom)})'))),
          ]),
        ),
      ),
    );
  }

  Widget _navOption(String label, IconData icon, Color color, VoidCallback onTap) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(backgroundColor: color.withValues(alpha: 0.12), child: Icon(icon, color: color)),
      title: Text(label, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 14)),
      onTap: () { Navigator.pop(context); onTap(); },
    );
  }

  Future<void> _launchNav(Uri uri) async {
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Impossible d\'ouvrir cette application.', style: TextStyle(fontFamily: 'Galey'))));
    }
  }

  /// Partage le lieu — ouvre le sélecteur natif (WhatsApp, SMS, Email et
  /// toute autre appli installée capable de recevoir du texte).
  Future<void> _partagerLieu() async {
    final id = _place['id']?.toString();
    final nom = _place['nom'] as String? ?? 'ce lieu';
    final desc = (_place['description'] as String? ?? '').trim();
    final lignes = <String>[
      '📍 $nom',
      if (desc.isNotEmpty) desc,
      if (id != null) '$kSiteBaseUrl/lieux-naturels/$id',
    ];
    await Share.share(lignes.join('\n\n'), subject: nom);
  }

  @override
  Widget build(BuildContext context) {
    final nom   = _place['nom']      as String? ?? '';
    final cat   = _place['categorie'] as String? ?? '';
    final desc  = _place['description'] as String? ?? '';
    final cyano = _place['alerte_cyano'] == true;
    final color = _catColor[cat] ?? _teal;
    final photoUrl = (_place['photo_url'] as String?)?.isNotEmpty == true
        ? _place['photo_url'] as String
        : _catPhoto[cat];

    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F0),
      body: CustomScrollView(
        slivers: [
          // ── SliverAppBar avec photo ───────────────────────────────────
          SliverAppBar(
            expandedHeight: 260,
            pinned: true,
            backgroundColor: color,
            foregroundColor: Colors.white,
            actions: [
              IconButton(
                icon: const Icon(Icons.ios_share_rounded),
                tooltip: 'Partager',
                onPressed: _partagerLieu,
              ),
            ],
            flexibleSpace: FlexibleSpaceBar(
              title: Text(nom,
                  style: const TextStyle(
                      fontFamily: 'Galey', fontWeight: FontWeight.w700,
                      fontSize: 16, shadows: [Shadow(color: Colors.black54, blurRadius: 4)])),
              background: Stack(children: [
                photoUrl != null
                    ? CachedNetworkImage(
                        imageUrl: photoUrl,
                        width: double.infinity, height: double.infinity,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => Container(color: color),
                      )
                    : Container(color: color),
                Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Color(0xCC000000)],
                      stops: [0.4, 1.0],
                    ),
                  ),
                ),
              ]),
            ),
          ),

          SliverToBoxAdapter(
            child: Column(children: [
              // ── Alerte cyano ──────────────────────────────────────────
              if (cyano) _cyanoBanner(),

              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  // ── Header info ────────────────────────────────────────
                  Row(children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: color.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        '${_catEmoji[cat] ?? ''} ${_catLabel[cat] ?? cat}',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                            fontWeight: FontWeight.w600, color: color),
                      ),
                    ),
                    const Spacer(),
                    // Note globale
                    if ((_place['nb_avis'] as int? ?? 0) > 0)
                      Row(children: [
                        const Icon(Icons.star, size: 16, color: Color(0xFFFDD835)),
                        const SizedBox(width: 3),
                        Text(
                          '${(_place['note_moyenne'] as num? ?? 0).toStringAsFixed(1)} '
                          '(${_place['nb_avis']} avis)',
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 13,
                              color: Colors.black87),
                        ),
                      ]),
                  ]),

                  if ((_place['distance'] as String?)?.isNotEmpty == true ||
                      (_place['duree'] as String?)?.isNotEmpty == true) ...[
                    const SizedBox(height: 10),
                    Row(children: [
                      if ((_place['distance'] as String?)?.isNotEmpty == true) ...[
                        const Icon(Icons.route_outlined, size: 15, color: Colors.black54),
                        const SizedBox(width: 4),
                        Text(_place['distance'] as String,
                            style: const TextStyle(fontFamily: 'Galey', fontSize: 13,
                                fontWeight: FontWeight.w600, color: Colors.black87)),
                      ],
                      if ((_place['distance'] as String?)?.isNotEmpty == true &&
                          (_place['duree'] as String?)?.isNotEmpty == true)
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: Text('·', style: TextStyle(color: Colors.black38)),
                        ),
                      if ((_place['duree'] as String?)?.isNotEmpty == true) ...[
                        const Icon(Icons.schedule_outlined, size: 15, color: Colors.black54),
                        const SizedBox(width: 4),
                        Text(_place['duree'] as String,
                            style: const TextStyle(fontFamily: 'Galey', fontSize: 13,
                                fontWeight: FontWeight.w600, color: Colors.black87)),
                      ],
                    ]),
                  ],

                  if (desc.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(desc, style: const TextStyle(fontFamily: 'Galey', fontSize: 14,
                        color: Colors.black87, height: 1.5)),
                  ],

                  const SizedBox(height: 16),

                  // ── Boutons actions ────────────────────────────────────
                  Row(children: [
                    Expanded(
                      child: _ActionButton(
                        icon: Icons.directions_outlined,
                        label: 'Itinéraire',
                        color: _teal,
                        onTap: _openNavigation,
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (!cyano)
                      Expanded(
                        child: _ActionButton(
                          icon: Icons.warning_amber_outlined,
                          label: 'Signaler cyano',
                          color: Colors.red.shade600,
                          onTap: _uid.isEmpty ? null : () => _openCyanoSheet(),
                        ),
                      ),
                  ]),

                  const SizedBox(height: 20),

                  // ── Équipements ────────────────────────────────────────
                  _SectionTitle(title: 'Équipements & caractéristiques'),
                  if (_uid.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Touche un équipement pour signaler qu\'il existe (ou qu\'il n\'existe plus) : '
                        'une photo prise sur place est demandée pour la validation.',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
                    ),
                  const SizedBox(height: 10),
                  _AmenitiesGrid(
                    place: _place,
                    pendingFields: _pendingAmenityFields,
                    onChanged: _uid.isNotEmpty ? _suggestAmenity : null,
                  ),

                  const SizedBox(height: 20),

                  // ── Niveau difficulté ──────────────────────────────────
                  _SectionTitle(title: 'Difficulté'),
                  const SizedBox(height: 8),
                  _DifficultyPicker(
                    current: _place['niveau_difficulte'] as String? ?? '',
                    onChanged: _uid.isEmpty ? null : (val) async {
                      try {
                        final id = _place['id']?.toString();
                        if (id == null) return;
                        await _supa.from('natural_places')
                            .update({'niveau_difficulte': val}).eq('id', id);
                        setState(() => _place['niveau_difficulte'] = val);
                      } catch (_) {}
                    },
                  ),

                  const SizedBox(height: 20),

                  // ── Photos ──────────────────────────────────────────────
                  Row(children: [
                    _SectionTitle(title: 'Photos'),
                    const Spacer(),
                    if (_uid.isNotEmpty)
                      TextButton.icon(
                        onPressed: _uploadingPhoto ? null : _addPhoto,
                        icon: _uploadingPhoto
                            ? const SizedBox(width: 14, height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2, color: _teal))
                            : const Icon(Icons.add_a_photo_outlined, size: 16, color: _teal),
                        label: const Text('Ajouter', style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: _teal)),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  _PhotosGallery(photos: List<String>.from((_place['photos'] as List?) ?? const [])),

                  const SizedBox(height: 20),

                  // ── Avis ──────────────────────────────────────────────
                  _SectionTitle(title: 'Avis'),
                  const SizedBox(height: 12),

                  if (_uid.isNotEmpty) ...[
                    _ReviewForm(
                      myNote:      _myNote,
                      controller:  _commentCtrl,
                      saving:      _savingReview,
                      newPhotos:   _reviewPhotos,
                      existingPhotoUrls: _myReviewPhotoUrls,
                      onNoteChange: (n) => setState(() => _myNote = n),
                      onAddPhotos: _pickReviewPhotos,
                      onRemoveNew: (i) => setState(() => _reviewPhotos.removeAt(i)),
                      onRemoveExisting: (i) => setState(() => _myReviewPhotoUrls.removeAt(i)),
                      onSubmit:    _submitReview,
                    ),
                    const SizedBox(height: 16),
                    const Divider(),
                    const SizedBox(height: 8),
                  ],

                  if (_loadingReviews)
                    const Center(child: CircularProgressIndicator(color: _teal))
                  else if (_reviews.isEmpty)
                    const Text('Aucun avis pour le moment. Soyez le premier !',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey))
                  else
                    ..._reviews.map((r) => _ReviewTile(review: r)),

                  // Lieu fermé, inexistant, doublon… : demande à l'équipe PetsMatch.
                  if (_place['statut'] == 'valide' && _place['id'] != null) ...[
                    const SizedBox(height: 20),
                    Container(
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
                          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 8)]),
                      child: BoutonDemandeRetraitLieu(nature: 'naturel', placeId: _place['id'].toString(),
                          placeNom: (_place['nom'] ?? '').toString()),
                    ),
                  ],
                ]),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

// ─── Galerie photos ───────────────────────────────────────────────────────────

class _PhotosGallery extends StatefulWidget {
  final List<String> photos;
  const _PhotosGallery({required this.photos});

  @override
  State<_PhotosGallery> createState() => _PhotosGalleryState();
}

class _PhotosGalleryState extends State<_PhotosGallery> {
  final _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _openFullscreen(int startIndex) {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(12),
        child: SizedBox(
          height: 400,
          child: PageView.builder(
            controller: PageController(initialPage: startIndex),
            itemCount: widget.photos.length,
            itemBuilder: (_, i) => CachedNetworkImage(imageUrl: widget.photos[i], fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.photos;
    if (photos.isEmpty) {
      return Container(
        height: 70,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.grey.shade50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Text('Aucune photo pour le moment',
            style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500)),
      );
    }
    return SizedBox(
      height: 200,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Stack(children: [
          PageView.builder(
            controller: _controller,
            itemCount: photos.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (_, i) => GestureDetector(
              onTap: () => _openFullscreen(i),
              child: CachedNetworkImage(
                imageUrl: photos[i],
                fit: BoxFit.cover,
                width: double.infinity,
                placeholder: (_, __) => Container(color: Colors.grey.shade100),
                errorWidget: (_, __, ___) => Container(color: Colors.grey.shade100,
                    child: const Icon(Icons.broken_image_outlined, color: Colors.grey)),
              ),
            ),
          ),
          if (photos.length > 1)
            Positioned(
              bottom: 10, left: 0, right: 0,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(photos.length, (i) => Container(
                  width: 6, height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: i == _index ? 0.95 : 0.5),
                  ),
                )),
              ),
            ),
        ]),
      ),
    );
  }
}

// ─── Grille équipements ───────────────────────────────────────────────────────

class _AmenitiesGrid extends StatelessWidget {
  final Map<String, dynamic> place;
  final Set<String> pendingFields;
  final void Function(String field, bool value)? onChanged;

  const _AmenitiesGrid({required this.place, this.pendingFields = const {}, this.onChanged});

  static const _items = [
    ('has_eau',          Icons.water_drop_outlined,    'Eau potable'),
    ('has_parking',      Icons.local_parking_outlined, 'Parking'),
    ('has_fontaine',     Icons.local_drink_outlined,   'Fontaine'),
    ('has_poubelle',     Icons.delete_outline,         'Poubelles'),
    ('parcours_ombre',   Icons.wb_shade,               'Parcours ombragé'),
    ('baignade_possible',Icons.pool_outlined,           'Baignade'),
  ];

  @override
  Widget build(BuildContext context) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 3.5,
      crossAxisSpacing: 8,
      mainAxisSpacing: 8,
      children: _items.map((item) {
        final (field, icon, label) = item;
        final active  = place[field] == true;
        final pending = pendingFields.contains(field);
        return GestureDetector(
          onTap: (onChanged != null && !pending)
              ? () => onChanged!(field, !active)
              : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: pending
                  ? Colors.orange.withValues(alpha: 0.10)
                  : active ? _green.withValues(alpha: 0.12) : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: pending
                    ? Colors.orange.withValues(alpha: 0.5)
                    : active ? _green.withValues(alpha: 0.5) : Colors.grey.shade200,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(children: [
              Icon(icon, size: 16,
                  color: pending ? Colors.orange.shade700 : active ? _green : Colors.grey.shade400),
              const SizedBox(width: 6),
              Expanded(child: Text(label,
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                      color: pending ? Colors.orange.shade900 : active ? Colors.black87 : Colors.grey.shade500,
                      fontWeight: (active || pending) ? FontWeight.w600 : FontWeight.normal),
                  overflow: TextOverflow.ellipsis)),
              if (pending)
                Icon(Icons.hourglass_top_rounded, size: 13, color: Colors.orange.shade700)
              else if (onChanged != null)
                Icon(
                  active ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: 14,
                  color: active ? _green : Colors.grey.shade300,
                ),
            ]),
          ),
        );
      }).toList(),
    );
  }
}

// ─── Difficulté ───────────────────────────────────────────────────────────────

class _DifficultyPicker extends StatelessWidget {
  final String current;
  final void Function(String)? onChanged;
  const _DifficultyPicker({required this.current, this.onChanged});

  @override
  Widget build(BuildContext context) {
    const options = [
      ('facile',    '🟢 Facile',    Colors.green),
      ('moyen',     '🟡 Moyen',     Colors.orange),
      ('difficile', '🔴 Difficile', Colors.red),
    ];
    return Row(children: options.map((o) {
      final (val, label, color) = o;
      final active = current == val;
      return Expanded(
        child: GestureDetector(
          onTap: onChanged != null ? () => onChanged!(val) : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            margin: const EdgeInsets.only(right: 8),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: active ? (color as Color).withValues(alpha: 0.15) : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: active ? (color as Color) : Colors.grey.shade200,
              ),
            ),
            child: Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                    fontWeight: active ? FontWeight.w700 : FontWeight.normal,
                    color: active ? (color as Color) : Colors.grey.shade500)),
          ),
        ),
      );
    }).toList());
  }
}

// ─── Formulaire avis ─────────────────────────────────────────────────────────

Widget _reviewThumb({required Widget child, required VoidCallback onRemove}) {
  return Stack(children: [
    ClipRRect(borderRadius: BorderRadius.circular(10), child: child),
    Positioned(
      top: 3, right: 3,
      child: GestureDetector(
        onTap: onRemove,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
          child: const Icon(Icons.close, color: Colors.white, size: 12),
        ),
      ),
    ),
  ]);
}

class _ReviewForm extends StatelessWidget {
  final int myNote;
  final TextEditingController controller;
  final bool saving;
  final List<File> newPhotos;
  final List<String> existingPhotoUrls;
  final void Function(int) onNoteChange;
  final VoidCallback onAddPhotos;
  final void Function(int) onRemoveNew;
  final void Function(int) onRemoveExisting;
  final VoidCallback onSubmit;

  const _ReviewForm({
    required this.myNote,
    required this.controller,
    required this.saving,
    required this.newPhotos,
    required this.existingPhotoUrls,
    required this.onNoteChange,
    required this.onAddPhotos,
    required this.onRemoveNew,
    required this.onRemoveExisting,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Votre avis', style: TextStyle(
            fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
        const SizedBox(height: 10),

        // Étoiles
        Row(children: List.generate(5, (i) => GestureDetector(
          onTap: () => onNoteChange(i + 1),
          child: Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(
              i < myNote ? Icons.star : Icons.star_border,
              color: const Color(0xFFFDD835),
              size: 28,
            ),
          ),
        ))),
        const SizedBox(height: 10),

        // Commentaire
        TextField(
          controller: controller,
          maxLines: 3,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
          decoration: InputDecoration(
            hintText: 'Partagez votre expérience...',
            hintStyle: const TextStyle(fontFamily: 'Galey', fontSize: 13,
                color: Colors.grey),
            contentPadding: const EdgeInsets.all(12),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFE5E7EB))),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0xFFE5E7EB))),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: _teal)),
            filled: true, fillColor: const Color(0xFFF8F9FA),
          ),
        ),
        const SizedBox(height: 10),

        // Photos
        Wrap(spacing: 8, runSpacing: 8, children: [
          ...existingPhotoUrls.asMap().entries.map((e) => _reviewThumb(
                child: CachedNetworkImage(imageUrl: e.value, height: 72, width: 72, fit: BoxFit.cover),
                onRemove: () => onRemoveExisting(e.key),
              )),
          ...newPhotos.asMap().entries.map((e) => _reviewThumb(
                child: Image.file(e.value, height: 72, width: 72, fit: BoxFit.cover),
                onRemove: () => onRemoveNew(e.key),
              )),
          if (existingPhotoUrls.length + newPhotos.length < 6)
            GestureDetector(
              onTap: onAddPhotos,
              child: Container(
                height: 72, width: 72,
                decoration: BoxDecoration(
                  color: const Color(0xFFF8F9FA),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Icon(Icons.add_a_photo_outlined, size: 20, color: Colors.grey.shade400),
              ),
            ),
        ]),
        const SizedBox(height: 10),

        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: (saving || myNote == 0) ? null : onSubmit,
            style: ElevatedButton.styleFrom(
              backgroundColor: _teal, foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              elevation: 0,
            ),
            child: saving
                ? const SizedBox(width: 18, height: 18,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : const Text('Publier mon avis',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
          ),
        ),
      ]),
    );
  }
}

// ─── Tile avis ────────────────────────────────────────────────────────────────

class _ReviewTile extends StatelessWidget {
  final Map<String, dynamic> review;
  const _ReviewTile({required this.review});

  @override
  Widget build(BuildContext context) {
    final note      = (review['note'] as int?) ?? 0;
    final comment   = review['commentaire'] as String? ?? '';
    final photos    = List<String>.from((review['photos'] as List?) ?? const []);
    final createdAt = review['created_at'] as String? ?? '';
    DateTime? dt;
    try { dt = DateTime.parse(createdAt).toLocal(); } catch (_) {}
    final dateStr = dt != null
        ? '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}'
        : '';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6, offset: const Offset(0, 2))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Row(children: List.generate(5, (i) => Icon(
            i < note ? Icons.star : Icons.star_border,
            size: 14,
            color: const Color(0xFFFDD835),
          ))),
          const Spacer(),
          Text(dateStr, style: const TextStyle(fontFamily: 'Galey', fontSize: 11,
              color: Colors.grey)),
        ]),
        if (comment.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(comment, style: const TextStyle(fontFamily: 'Galey', fontSize: 13,
              color: Colors.black87)),
        ],
        if (photos.isNotEmpty) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 88,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: photos.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, i) => GestureDetector(
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => Dialog(
                    backgroundColor: Colors.transparent,
                    insetPadding: const EdgeInsets.all(12),
                    child: GestureDetector(
                      onTap: () => Navigator.pop(context),
                      child: InteractiveViewer(
                        child: CachedNetworkImage(imageUrl: photos[i], fit: BoxFit.contain),
                      ),
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: CachedNetworkImage(
                    imageUrl: photos[i], height: 88, width: 88, fit: BoxFit.cover),
                ),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

// ─── Widgets utilitaires ──────────────────────────────────────────────────────

class _SectionTitle extends StatelessWidget {
  final String title;
  const _SectionTitle({required this.title});

  @override
  Widget build(BuildContext context) => Text(title,
      style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
          fontSize: 16, color: Color(0xFF1F2A2E)));
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  const _ActionButton({
    required this.icon, required this.label,
    required this.color, this.onTap,
  });

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 13,
            fontWeight: FontWeight.w600, color: color)),
      ]),
    ),
  );
}
