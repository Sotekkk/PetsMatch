import 'package:PetsMatch/main.dart';
import 'package:PetsMatch/widgets/contact_canaux.dart';
import 'package:PetsMatch/pages/chatScreen.dart';
import 'package:PetsMatch/pages/annonces/collectes/carte_collecte.dart';
import 'package:PetsMatch/pages/eleveur/post/annonce_detail_page.dart';
import 'package:PetsMatch/utils/collectes.dart';
import 'package:PetsMatch/pages/particulier/social_feed_page.dart' show SocialProfilePage;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:PetsMatch/utils/messaging_helper.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class AssociationDetailPage extends StatefulWidget {
  final String uid;
  final String? profileId;
  final String name;
  final String avatar;
  final String ville;

  const AssociationDetailPage({
    super.key,
    required this.uid,
    this.profileId,
    required this.name,
    required this.avatar,
    required this.ville,
  });

  @override
  State<AssociationDetailPage> createState() => _AssociationDetailPageState();
}

class _AssociationDetailPageState extends State<AssociationDetailPage> {
  static const _teal  = Color(0xFF0C5C6C);
  static const _green = Color(0xFF6E9E57);

  final _supa = Supabase.instance.client;

  String _description  = '';
  String _loadedName   = '';
  String _loadedAvatar = '';
  String _loadedBanner = '';
  String _loadedVille  = '';
  String _phone        = '';
  String _email        = '';
  /// Profil association affiché (conversation avec CE profil).
  String? _assoProfileId;
  String _siteWeb      = '';
  List<Map<String, dynamic>> _animaux   = [];
  List<Map<String, dynamic>> _annonces  = [];
  /// Collectes en cours de l'association (Collectes & solidarité).
  List<Map<String, dynamic>> _collectes = [];
  Set<String> _favorisCollectes = {};
  String _statutPro = '';
  bool _loading = true;
  bool _loadingChat = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _chargerCollectes() async {
    final pid = _assoProfileId;
    if (pid == null || pid.isEmpty) return;
    try {
      final rows = await _supa.from('collectes').select(kSelectCollecte)
          .eq('profile_id', pid).eq('statut', 'publiee').eq('masquee_moderation', false)
          .order('publiee_at', ascending: false);
      final fav = await FavorisCollectes.charger();
      if (mounted) {
        setState(() {
          _collectes = List<Map<String, dynamic>>.from(rows as List).where((c) => estEnCours(c)).toList();
          _favorisCollectes = fav;
        });
      }
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      // 1. Profil association depuis user_profiles
      Map<String, dynamic>? p;
      if (widget.profileId != null) {
        p = await _supa.from('user_profiles_complet')
            .select('id, nom, profile_label, desc_entreprise, description, avatar_url, banner_url, ville, phone, telephone, phone_number, email_contact, site_web, statut_pro')
            .eq('id', widget.profileId!)
            .maybeSingle();
      } else {
        final rows = (await _supa.from('user_profiles_complet')
            .select('id, nom, profile_label, desc_entreprise, description, avatar_url, banner_url, ville, phone, telephone, phone_number, email_contact, site_web, profile_type, statut_pro')
            .eq('uid', widget.uid)) as List;
        p = rows.firstWhere(
          (r) => r['profile_type'] == 'association',
          orElse: () => rows.isNotEmpty ? rows.first : null,
        ) as Map<String, dynamic>?;
      }

      // 2. Annonces de l'association
      final annoncesRes = await _supa.from('annonces')
          .select('id,titre,espece,race,photos,ville_eleveur')
          .eq('uid_eleveur', widget.uid)
          .eq('profil_source', 'association')
          .eq('statut', 'disponible')
          .order('created_at', ascending: false);

      // 3. Animaux via animaux_proprietes (profile_id_proprio = id association dans user_profiles)
      List animaux = [];
      if (widget.profileId != null) {
        final apRows = (await _supa.from('animaux_proprietes')
            .select('animal_id')
            .eq('profile_id_proprio', widget.profileId!)) as List;
        final ids = apRows.map((r) => r['animal_id']?.toString()).whereType<String>().toList();
        if (ids.isNotEmpty) {
          animaux = await _supa.from('animaux')
              .select('id,nom,espece,race,statut,date_naissance,photo_url')
              .inFilter('id', ids)
              .eq('statut', 'disponible');
        }
      }

      if (mounted) {
        setState(() {
          _loadedName   = (p?['nom'] as String?)?.trim().isNotEmpty == true
              ? (p!['nom'] as String).trim()
              : (p?['profile_label'] as String?)?.trim() ?? widget.name;
          _loadedAvatar = (p?['avatar_url'] as String?)?.trim() ?? widget.avatar;
          _loadedBanner = (p?['banner_url'] as String?)?.trim() ?? '';
          _loadedVille  = (p?['ville'] as String?)?.trim() ?? widget.ville;
          _description  = ((p?['desc_entreprise'] ?? p?['description']) as String?)?.trim() ?? '';
          _phone        = (p?['phone_number'] ?? p?['phone'] ?? p?['telephone'])?.toString().trim() ?? '';
          _email        = (p?['email_contact'] ?? '').toString().trim();
          _assoProfileId = widget.profileId ?? p?['id']?.toString();
          _siteWeb      = (p?['site_web'] as String?)?.trim() ?? '';
          _statutPro    = (p?['statut_pro'] ?? '').toString();
          _animaux      = List<Map<String, dynamic>>.from(animaux);
          _annonces     = List<Map<String, dynamic>>.from(annoncesRes);
          _loading      = false;
        });
        _chargerCollectes();
      }
    } catch (e, st) {
      debugPrint('AssociationDetailPage._load error: $e\n$st');
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openChat() async {
    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    if (currentUid == null || currentUid == widget.uid) return;
    setState(() => _loadingChat = true);
    try {
      final convId = await MessagingHelper.openOrCreateConversation(
        otherUid: widget.uid,
        categorie: 'communaute',
        myProfileId: User_Info.activeProfileId.isNotEmpty ? User_Info.activeProfileId : null,
        otherProfileId: _assoProfileId,
      );
      if (!mounted) return;
      Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChatScreen(
          conversationId: convId,
          eleveurId: widget.uid,
        ),
      ));
    } catch (_) {} finally {
      if (mounted) setState(() => _loadingChat = false);
    }
  }

  String _age(dynamic dateNaissance) {
    if (dateNaissance == null) return '';
    try {
      final dn = DateTime.parse(dateNaissance.toString());
      final mois = (DateTime.now().difference(dn).inDays / 30).floor();
      if (mois < 12) return '${mois}m';
      return '${(mois / 12).floor()}a';
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    // Association pas encore validée → visible uniquement par son
    // propriétaire (pour qu'il puisse voir son brouillon).
    final isOwner = User_Info.uid == widget.uid;
    final isActivated = _statutPro == 'actif' || _statutPro == 'validated';
    if (!_loading && !isActivated && !isOwner) {
      return Scaffold(
        backgroundColor: const Color(0xFFF8F8F6),
        appBar: AppBar(
          backgroundColor: _teal,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.hourglass_top_outlined, size: 64, color: Colors.grey.shade300),
              const SizedBox(height: 12),
              const Text('Ce profil est en cours de validation',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 6),
              Text('Il sera visible dès que notre équipe l\'aura approuvé.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade500)),
            ]),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8F8F6),
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 200,
            pinned: true,
            backgroundColor: _teal,
            foregroundColor: Colors.white,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  if (_loadedBanner.isNotEmpty)
                    CachedNetworkImage(
                      imageUrl: _loadedBanner,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Color(0xFF0C5C6C), Color(0xFF6E9E57)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                        ),
                      ),
                    )
                  else
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0xFF0C5C6C), Color(0xFF6E9E57)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                    ),
                  // Overlay sombre pour lisibilité du texte sur la bannière
                  if (_loadedBanner.isNotEmpty)
                    Container(color: Colors.black.withValues(alpha: 0.35)),
                  Positioned(
                    bottom: 20,
                    left: 20,
                    right: 80,
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 34,
                          backgroundColor: Colors.white24,
                          backgroundImage: _loadedAvatar.isNotEmpty
                              ? CachedNetworkImageProvider(_loadedAvatar) as ImageProvider
                              : (widget.avatar.isNotEmpty ? CachedNetworkImageProvider(widget.avatar) as ImageProvider : null),
                          child: (_loadedAvatar.isEmpty && widget.avatar.isEmpty)
                              ? const Icon(Icons.favorite, color: Colors.white, size: 30) : null,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_loadedName.isNotEmpty ? _loadedName : widget.name,
                                  style: const TextStyle(
                                      fontFamily: 'Galey', fontWeight: FontWeight.w700,
                                      fontSize: 18, color: Colors.white),
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                              if ((_loadedVille.isNotEmpty ? _loadedVille : widget.ville).isNotEmpty)
                                Row(children: [
                                  const Icon(Icons.location_on_outlined, size: 13, color: Colors.white70),
                                  const SizedBox(width: 3),
                                  Text(_loadedVille.isNotEmpty ? _loadedVille : widget.ville,
                                      style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.white70)),
                                ]),
                              const SizedBox(height: 4),
                              Wrap(spacing: 6, runSpacing: 6, children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white24,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Text('Association / Refuge',
                                      style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.white)),
                                ),
                                GestureDetector(
                                  onTap: () => Navigator.push(context, MaterialPageRoute(
                                    builder: (_) => SocialProfilePage(
                                      targetUid: widget.uid,
                                      myUid: FirebaseAuth.instance.currentUser?.uid ?? '',
                                      targetProfileId: widget.profileId,
                                    ),
                                  )),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFAD1457).withValues(alpha: 0.35),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                                      Icon(Icons.pets, size: 11, color: Colors.white),
                                      SizedBox(width: 4),
                                      Text('Pets Social',
                                          style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.white)),
                                    ]),
                                  ),
                                ),
                              ]),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: _loading
                ? const Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Boutons de contact
                        Row(children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: _loadingChat ? null : () => showContactSheet(context,
                                  nom: _loadedName.isNotEmpty ? _loadedName : widget.name,
                                  tel: _phone, email: _email, onMessage: _openChat, profileId: _assoProfileId),
                              icon: _loadingChat
                                  ? const SizedBox(width: 16, height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : const Icon(Icons.message_outlined),
                              label: const Text('Message', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _teal,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                            ),
                          ),
                          if (_phone.isNotEmpty) ...[
                            const SizedBox(width: 10),
                            ElevatedButton.icon(
                              onPressed: () => launchUrl(Uri(scheme: 'tel', path: _phone)),
                              icon: const Icon(Icons.phone_outlined),
                              label: const Text('Appeler', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _green,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                            ),
                          ],
                        ]),
                        if (_phone.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Center(
                            child: Text(_phone,
                                style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
                          ),
                        ],
                        // Description
                        if (_description.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          Text('À propos',
                              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                                  fontSize: 16, color: _teal)),
                          const SizedBox(height: 8),
                          Text(_description,
                              style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: Color(0xFF444444), height: 1.5)),
                        ],
                        // Annonces association
                        if (_annonces.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          Text('Annonces d\'adoption',
                              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                                  fontSize: 16, color: _teal)),
                          const SizedBox(height: 12),
                          SizedBox(
                            height: 200,
                            child: ListView.builder(
                              scrollDirection: Axis.horizontal,
                              itemCount: _annonces.length,
                              itemBuilder: (_, i) {
                                final a = _annonces[i];
                                final photos = List<String>.from(a['photos'] ?? []);
                                final photo = photos.isNotEmpty ? photos.first : '';
                                return GestureDetector(
                                  onTap: () => Navigator.push(context, MaterialPageRoute(
                                      builder: (_) => AnnonceDetailPage(annonceId: a['id']?.toString() ?? ''))),
                                  child: Container(
                                    width: 140,
                                    margin: const EdgeInsets.only(right: 10),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(14),
                                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 6)],
                                    ),
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      ClipRRect(
                                        borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
                                        child: SizedBox(
                                          height: 120,
                                          width: double.infinity,
                                          child: photo.isNotEmpty
                                              ? CachedNetworkImage(imageUrl: photo, fit: BoxFit.cover)
                                              : Container(color: const Color(0xFFF0F0EC),
                                                  child: const Icon(Icons.favorite_border, color: Colors.grey, size: 36)),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                          Text(a['titre']?.toString() ?? '',
                                              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 12),
                                              maxLines: 1, overflow: TextOverflow.ellipsis),
                                          Text((a['race'] as String?)?.isNotEmpty == true ? a['race'] as String : (a['espece'] as String? ?? ''),
                                              style: const TextStyle(fontFamily: 'Galey', fontSize: 10, color: Colors.grey),
                                              maxLines: 1, overflow: TextOverflow.ellipsis),
                                        ]),
                                      ),
                                    ]),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],

                        // Collectes en cours
                        if (_collectes.isNotEmpty) ...[
                          const SizedBox(height: 24),
                          Text('Collectes en cours',
                              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                                  fontSize: 16, color: _teal)),
                          const SizedBox(height: 12),
                          for (final c in _collectes)
                            CarteCollecte(
                              c: c,
                              favori: _favorisCollectes.contains(c['id'].toString()),
                              onFavori: FirebaseAuth.instance.currentUser == null ? null : () async {
                                final id = c['id'].toString();
                                final f = await FavorisCollectes.basculer(id, _favorisCollectes.contains(id));
                                if (mounted) setState(() => f ? _favorisCollectes.add(id) : _favorisCollectes.remove(id));
                              },
                              onRetour: _chargerCollectes,
                            ),
                        ],

                        // Animaux disponibles
                        const SizedBox(height: 24),
                        Row(
                          children: [
                            Text('Animaux disponibles à l\'adoption',
                                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                                    fontSize: 16, color: _teal)),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: _green.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text('${_animaux.length}',
                                  style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: _green, fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (_animaux.isEmpty)
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 32),
                              child: Column(mainAxisSize: MainAxisSize.min, children: [
                                Icon(Icons.pets, size: 48, color: Colors.grey.shade300),
                                const SizedBox(height: 8),
                                Text('Aucun animal disponible actuellement',
                                    style: TextStyle(fontFamily: 'Galey', color: Colors.grey.shade400)),
                              ]),
                            ),
                          )
                        else
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 10,
                              mainAxisSpacing: 10,
                              childAspectRatio: 0.85,
                            ),
                            itemCount: _animaux.length,
                            itemBuilder: (_, i) => _AnimalCard(
                              animal: _animaux[i],
                              age: _age(_animaux[i]['date_naissance']),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _AnimalCard extends StatelessWidget {
  final Map<String, dynamic> animal;
  final String age;

  const _AnimalCard({required this.animal, required this.age});

  @override
  Widget build(BuildContext context) {
    final photo  = animal['photo_url']?.toString() ?? '';
    final nom    = animal['nom']?.toString() ?? 'Sans nom';
    final race   = animal['race']?.toString() ?? '';
    final espece = animal['espece']?.toString() ?? '';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
              child: photo.isNotEmpty
                  ? CachedNetworkImage(imageUrl: photo, fit: BoxFit.cover, width: double.infinity,
                      errorWidget: (_, __, ___) => _placeholder())
                  : _placeholder(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(child: Text(nom,
                      style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                          fontSize: 13, color: Color(0xFF1F2A2E)),
                      maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (age.isNotEmpty)
                    Text(age, style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey)),
                ]),
                if (race.isNotEmpty || espece.isNotEmpty)
                  Text(race.isNotEmpty ? race : espece,
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeholder() => Container(
    color: const Color(0xFFF0F0EC),
    child: const Icon(Icons.pets, color: Color(0xFFCCCCCC), size: 40),
  );
}
