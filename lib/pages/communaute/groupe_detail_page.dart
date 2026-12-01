import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/pages/chatScreen.dart';
import 'package:PetsMatch/pages/particulier/social_feed_page.dart'
    show SocialProfilePage, resolveActiveAuthorProfileId, openMentionedProfile;
import 'package:PetsMatch/utils/messaging_helper.dart';
import 'package:PetsMatch/utils/storage_helper.dart' as storage;
import 'package:PetsMatch/widgets/mention_hashtag.dart';

const _tealC = Color(0xFF7ED69D);
const _darkC = Color(0xFF071C22);
const _greyC = Color(0xFF6F767B);
const _bgGrad = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0xFF071C22), Color(0xFF0C3535), Color(0xFF0C3520)],
  stops: [0.0, 0.5, 1.0],
);

// ─────────────────────────────────────────────────────────────────────────────
// Helpers profil utilisateur
// ─────────────────────────────────────────────────────────────────────────────

String _profileName(Map<String, dynamic>? p, {bool isMe = false}) {
  if (isMe) return 'Moi';
  if (p == null) return 'Membre';
  if (p['is_elevage'] == true) {
    final ne = (p['name_elevage'] ?? '').toString();
    if (ne.isNotEmpty) return ne;
  }
  final n = '${p['firstname'] ?? ''} ${p['lastname'] ?? ''}'.trim();
  return n.isNotEmpty ? n : 'Membre';
}

String? _profilePhoto(Map<String, dynamic>? p) =>
    p?['profile_picture_url']?.toString();

const _proTypes = {
  'veterinaire', 'sante', 'education', 'garde',
  'pension', 'toilettage', 'photographe', 'marechal_ferrant',
  'restauration', 'taxi_animalier',
};

Map<String, dynamic> _toProfileMap(Map<String, dynamic> cp) => {
  'uid': cp['uid'],
  'firstname': cp['firstname'],
  'lastname': cp['lastname'],
  'profile_picture_url': cp['avatar_url'],
  'is_elevage': cp['profile_type'] == 'eleveur',
  'is_pro': _proTypes.contains(cp['profile_type']),
  'name_elevage': cp['nom'],
};

// ─────────────────────────────────────────────────────────────────────────────
// Modération du contenu
// ─────────────────────────────────────────────────────────────────────────────

/// Règle ajoutée d'office sur TOUS les groupes (non modifiable).
const kRegleNoVente =
    '🚫 Pas de vente, ni petites annonces. Les cessions et ventes d\'animaux '
    'passent exclusivement par les annonces officielles de PetsMatch. Tout post '
    'commercial est bloqué et peut être signalé.';

class _Moderator {
  static const _grosMotsFR = [
    'merde', 'putain', 'connard', 'connasse', 'salope', 'pute', 'enculé',
    'enculer', 'fdp', 'nique', 'niquer', 'ntm', 'bâtard', 'batard',
    'chier', 'bite ', 'branleur', 'branler',
  ];

  static const _commerceKw = [
    'prix :', 'prix:', 'prix ferme', 'tarif ', 'tarif:', '€', ' eur ', ' euro',
    'euros', 'paypal', 'lydia', 'paylib', 'virement', 'especes', 'espèces',
    'la main à la main', 'paiement', 'payable', 'acompte', 'arrhes',
    'vend ', 'vends ', 'vend,', 'vends,', 'à vendre', 'a vendre', 'mise en vente',
    'en vente', 'à céder contre', 'a ceder contre', 'contre bons soins payants',
    'achète ', 'achete ', 'achat', 'rachète', 'reprise payante',
    'solde', 'promo ', 'réduction', 'livraison gratuite', 'port offert',
    'négociable', 'negociable', 'premier arrivé premier servi',
    'mp pour prix', 'mp pour le prix', 'dm pour prix', 'prix en mp',
  ];

  static const _adoptionKw = [
    'adoption', 'adopter', 'à donner', 'a donner',
    'cherche preneur', 'cession', 'céder', 'ceder',
  ];

  static const _transactionKw = [
    'contrat de vente', 'contrat de cession', 'bon de commande',
  ];

  /// null = OK, sinon message d'erreur à afficher.
  static String? validate(String content, {bool isPro = false}) {
    final low = content.toLowerCase();
    for (final w in _grosMotsFR) {
      if (low.contains(w)) return 'Votre message contient un langage inapproprié.';
    }
    if (!isPro) {
      for (final kw in _commerceKw) {
        if (low.contains(kw)) {
          return 'Prix et transactions non autorisés dans les groupes communautaires.\nSeuls les professionnels peuvent publier des tarifs.';
        }
      }
      for (final kw in _adoptionKw) {
        if (low.contains(kw)) {
          return 'Les propositions d\'adoption ou de cession ne sont pas autorisées ici.';
        }
      }
      for (final kw in _transactionKw) {
        if (low.contains(kw)) {
          return 'Les transactions commerciales ne sont pas autorisées dans les groupes communautaires.';
        }
      }
    }
    return null;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Page de détail d'un groupe
// ─────────────────────────────────────────────────────────────────────────────

class GroupeDetailPage extends StatefulWidget {
  final Map<String, dynamic> groupe;
  const GroupeDetailPage({super.key, required this.groupe});

  @override
  State<GroupeDetailPage> createState() => _GroupeDetailPageState();
}

/// Ouvre un groupe par son id — utilisé par les notifications de @mention
/// (on ne connaît que l'id, pas la ligne complète du groupe à l'appel).
Future<void> openGroupeById(BuildContext context, String groupeId) async {
  try {
    final row = await Supabase.instance.client.from('groupes').select().eq('id', groupeId).maybeSingle();
    if (row == null || !context.mounted) return;
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => GroupeDetailPage(groupe: Map<String, dynamic>.from(row)),
    ));
  } catch (_) {}
}

class _GroupeDetailPageState extends State<GroupeDetailPage> {
  final _supa = Supabase.instance.client;
  static String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  late Map<String, dynamic> _groupe;
  List<Map<String, dynamic>> _posts = [];
  Map<String, dynamic>? _myMembership; // {role, statut}
  Set<String> _myLikes = {};
  List<String> _friendsInGroup = [];
  bool _loading = true;
  int _membresCount = 0;
  List<Map<String, dynamic>> _membres = []; // {user_uid, role} triés
  Map<String, Map<String, dynamic>> _userProfiles = {};
  bool _currentUserIsPro = false;
  String? _profileId;

  @override
  void initState() {
    super.initState();
    _groupe = Map<String, dynamic>.from(widget.groupe);
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      // 1. Rafraîchir les données du groupe
      final gData = await _supa.from('groupes').select().eq('id', _groupe['id']).single();
      _groupe = Map<String, dynamic>.from(gData);

      // 2. Mon appartenance
      Map<String, dynamic>? myMem;
      if (_uid.isNotEmpty) {
        if (_profileId == null) {
          final profRow = await _supa.from('user_profiles_complet')
              .select('id').eq('uid', _uid).eq('is_main', true).maybeSingle();
          _profileId = profRow?['id'] as String?;
        }
        final memData = _profileId != null
            ? await _supa.from('groupes_membres').select('role, statut')
                .eq('groupe_id', _groupe['id']).eq('profile_id', _profileId!).maybeSingle()
            : await _supa.from('groupes_membres').select('role, statut')
                .eq('groupe_id', _groupe['id']).eq('user_uid', _uid).maybeSingle();
        myMem = memData != null ? Map<String, dynamic>.from(memData) : null;
      }

      // 3. Membres actifs (avec rôle) — pour la liste + le compteur
      final membresData = await _supa
          .from('groupes_membres')
          .select('user_uid, role, rejoint_at')
          .eq('groupe_id', _groupe['id'])
          .eq('statut', 'active')
          .order('rejoint_at');
      final membresRows = List<Map<String, dynamic>>.from(membresData as List);
      final membresUids = membresRows.map((e) => e['user_uid'].toString()).toList();

      // 4. Mes amis dans le groupe — scopés au profil actif (chaque profil a
      // sa propre liste de PetFriends, cf. demandeur_profile_id/recepteur_profile_id).
      // User_Info.activeProfileId reste '' tant qu'on n'a pas explicitement
      // changé de profil actif (cas courant) — resolveActiveAuthorProfileId
      // retombe alors sur le profil particulier, jamais vide pour un compte
      // existant. Sans ce repli, « X amis dans ce groupe » restait à 0.
      List<String> friendsInGroup = [];
      final myProfileId = _uid.isNotEmpty ? await resolveActiveAuthorProfileId(_uid) : null;
      if (_uid.isNotEmpty && myProfileId != null) {
        final friendsData = await _supa
            .from('petfriends')
            .select('uid_demandeur, uid_recepteur')
            .or('demandeur_profile_id.eq.$myProfileId,recepteur_profile_id.eq.$myProfileId')
            .eq('statut', 'accepte');
        final friendUids = <String>[];
        for (final f in friendsData) {
          final other = f['uid_demandeur'] == _uid ? f['uid_recepteur'] : f['uid_demandeur'];
          friendUids.add(other.toString());
        }
        friendsInGroup = friendUids.where((u) => membresUids.contains(u)).toList();
      }

      // 5. Posts (épinglés en premier)
      final postsData = await _supa
          .from('groupe_posts')
          .select()
          .eq('groupe_id', _groupe['id'])
          .order('epingle', ascending: false)
          .order('created_at', ascending: false)
          .limit(30);

      // 6. Mes likes
      Set<String> likes = {};
      if (_uid.isNotEmpty && (postsData as List).isNotEmpty) {
        final postIds = postsData.map((p) => p['id'].toString()).toList();
        final likesQuery = _profileId != null
            ? _supa.from('groupe_post_likes').select('post_id')
                .eq('profile_id', _profileId!).inFilter('post_id', postIds)
            : _supa.from('groupe_post_likes').select('post_id')
                .eq('user_uid', _uid).inFilter('post_id', postIds);
        final likesData = await likesQuery;
        likes = Set<String>.from((likesData as List).map((l) => l['post_id'].toString()));
      }

      // 7. Profils des auteurs + membres + profil courant (pour modération)
      final allUids = <String>{
        if (_uid.isNotEmpty) _uid,
        for (final p in (postsData as List)) p['auteur_uid'].toString(),
        ...membresUids,
      }.toList();
      final profilesMap = <String, Map<String, dynamic>>{};
      bool currentIsPro = false;
      if (allUids.isNotEmpty) {
        final profilesData = await _supa
            .from('user_profiles_complet')
            .select('uid, firstname, lastname, avatar_url, profile_type, nom')
            .inFilter('uid', allUids).eq('is_main', true);
        for (final p in (profilesData as List)) {
          profilesMap[p['uid'].toString()] = _toProfileMap(Map<String, dynamic>.from(p));
        }
        if (_uid.isNotEmpty && profilesMap.containsKey(_uid)) {
          final me = profilesMap[_uid]!;
          currentIsPro = me['is_elevage'] == true || me['is_pro'] == true;
        }
      }

      // Liste des membres triée : admins → modérateurs → membres
      const roleRank = {'admin': 0, 'moderateur': 1, 'membre': 2};
      membresRows.sort((a, b) {
        final ra = roleRank[a['role']?.toString()] ?? 2;
        final rb = roleRank[b['role']?.toString()] ?? 2;
        return ra != rb ? ra.compareTo(rb) : 0;
      });

      if (mounted) {
        setState(() {
          _myMembership = myMem;
          _membresCount = membresUids.length;
          _membres = membresRows;
          _friendsInGroup = friendsInGroup;
          _posts = List<Map<String, dynamic>>.from(postsData);
          _myLikes = likes;
          _userProfiles = profilesMap;
          _currentUserIsPro = currentIsPro;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool get _isMember => _myMembership?['statut'] == 'active';
  bool get _isAdmin => _myMembership?['role'] == 'admin' && _isMember;
  bool get _isModerator => _myMembership?['role'] == 'moderateur' && _isMember;
  /// Admin OU modérateur : peut épingler / supprimer / traiter les signalements.
  bool get _canModerate => _isAdmin || _isModerator;
  bool get _isPending => _myMembership?['statut'] == 'pending';
  bool get _isPrive => _groupe['prive'] == true;
  // Adhésion validée par l'admin : groupe privé, ou public avec validation (par défaut).
  bool get _validationRequise => _isPrive || _groupe['validation_adhesion'] != false;

  Future<void> _joinOrLeave() async {
    if (_uid.isEmpty) return;
    if (_isMember || _isPending) {
      // Quitter
      await _supa
          .from('groupes_membres')
          .delete()
          .eq('groupe_id', _groupe['id'])
          .eq('user_uid', _uid);
      setState(() => _myMembership = null);
    } else {
      // Rejoindre
      final statut = _validationRequise ? 'pending' : 'active';
      await _supa.from('groupes_membres').insert({
        'groupe_id': _groupe['id'],
        'user_uid': _uid,
        if (_profileId != null) 'profile_id': _profileId,
        'role': 'membre',
        'statut': statut,
        'rejoint_at': DateTime.now().toUtc().toIso8601String(),
      });
      setState(() => _myMembership = {'role': 'membre', 'statut': statut});
      if (!_validationRequise) setState(() => _membresCount++);
      if (_validationRequise && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text("Demande envoyée : vous pourrez publier dès qu'un admin l'aura acceptée.")));
      }
    }
  }

  /// Publication en attente de validation : l'auteur le voit, l'équipe la publie ou la refuse.
  Widget _bandeauAttente(Map<String, dynamic> post) {
    final id = post['id'].toString();
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: const Color(0xFFFFB74D).withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        const Icon(Icons.hourglass_top, size: 16, color: Color(0xFFFFB74D)),
        const SizedBox(width: 8),
        Expanded(child: Text(_canModerate ? 'Publication à valider' : 'En attente de validation par un admin',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFFFB74D)))),
        if (_canModerate) ...[
          TextButton(onPressed: () => _refuserPost(id),
              child: const Text('Refuser', style: TextStyle(fontFamily: 'Galey', color: Colors.white70))),
          FilledButton(onPressed: () => _publierPost(id),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2E7D5E), visualDensity: VisualDensity.compact),
              child: const Text('Publier', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700))),
        ],
      ]),
    );
  }

  Future<void> _publierPost(String postId) async {
    try {
      await _supa.from('groupe_posts').update({'statut': 'publie'}).eq('id', postId);
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erreur : $e')));
    }
  }

  Future<void> _refuserPost(String postId) async {
    try {
      await _supa.from('groupe_posts').delete().eq('id', postId);
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erreur : $e')));
    }
  }

  Future<void> _toggleLike(String postId) async {
    if (_uid.isEmpty || !_isMember) return;
    final liked = _myLikes.contains(postId);
    setState(() {
      if (liked) {
        _myLikes.remove(postId);
      } else {
        _myLikes.add(postId);
      }
      final idx = _posts.indexWhere((p) => p['id'] == postId);
      if (idx != -1) {
        _posts[idx] = Map<String, dynamic>.from(_posts[idx])
          ..['like_count'] = (_posts[idx]['like_count'] ?? 0) + (liked ? -1 : 1);
      }
    });
    try {
      if (liked) {
        await _supa.from('groupe_post_likes').delete()
            .eq('post_id', postId).eq('user_uid', _uid);
        await _supa.from('groupe_posts').update({'like_count': (_posts.firstWhere((p) => p['id'] == postId)['like_count'] ?? 0)}).eq('id', postId);
      } else {
        await _supa.from('groupe_post_likes').insert({
          'post_id': postId,
          'user_uid': _uid,
          if (_profileId != null) 'profile_id': _profileId,
        });
        await _supa.from('groupe_posts').update({'like_count': (_posts.firstWhere((p) => p['id'] == postId)['like_count'] ?? 0)}).eq('id', postId);
      }
    } catch (_) {}
  }

  Future<void> _togglePin(String postId, bool currentPin) async {
    if (!_canModerate) return;
    await _supa.from('groupe_posts').update({'epingle': !currentPin}).eq('id', postId);
    final idx = _posts.indexWhere((p) => p['id'] == postId);
    if (idx != -1) {
      setState(() {
        _posts[idx] = Map<String, dynamic>.from(_posts[idx])..['epingle'] = !currentPin;
        _posts.sort((a, b) {
          if (b['epingle'] == a['epingle']) return 0;
          return (b['epingle'] == true) ? 1 : -1;
        });
      });
    }
  }

  Future<void> _deletePost(String postId) async {
    final myUid = _uid;
    final post = _posts.firstWhere((p) => p['id'] == postId, orElse: () => {});
    if (post.isEmpty) return;
    if (post['auteur_uid'] != myUid && !_canModerate) return;
    await _supa.from('groupe_posts').delete().eq('id', postId);
    setState(() => _posts.removeWhere((p) => p['id'] == postId));
  }

  // ── Signalement d'un post ──────────────────────────────────────────────────
  Future<void> _signalerPost(Map<String, dynamic> post) async {
    if (_uid.isEmpty) return;
    String motif = 'vente_interdite';
    final detailCtrl = TextEditingController();
    final envoye = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Container(
          decoration: const BoxDecoration(
              color: Color(0xFF0E2A30), borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
          padding: EdgeInsets.only(
              left: 20, right: 20, top: 16, bottom: MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(
                child: Container(width: 40, height: 4,
                    decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)))),
            const SizedBox(height: 16),
            const Text('Signaler cette publication',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                    fontSize: 16, color: Colors.white)),
            const SizedBox(height: 12),
            ...{
              'vente_interdite': 'Vente / petite annonce (interdit)',
              'spam': 'Spam ou publicité',
              'contenu_inapproprie': 'Contenu inapproprié',
              'maltraitance': 'Maltraitance animale',
              'autre': 'Autre',
            }.entries.map((e) => InkWell(
                  onTap: () => setSheet(() => motif = e.key),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Icon(
                        motif == e.key ? Icons.radio_button_checked : Icons.radio_button_off,
                        size: 20,
                        color: motif == e.key ? _tealC : Colors.white60,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(e.value,
                            style: TextStyle(
                                fontFamily: 'Galey', fontSize: 13,
                                color: Colors.white.withValues(alpha: 0.9))),
                      ),
                    ]),
                  ),
                )),
            const SizedBox(height: 8),
            TextField(
              controller: detailCtrl,
              maxLines: 2,
              style: const TextStyle(fontFamily: 'Galey', color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Précisions (facultatif)',
                hintStyle: TextStyle(fontFamily: 'Galey',
                    color: Colors.white.withValues(alpha: 0.4), fontSize: 13),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.18))),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.18))),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: _tealC, width: 1.5)),
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.08),
                contentPadding: const EdgeInsets.all(12),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFD32F2F), padding: const EdgeInsets.symmetric(vertical: 13)),
                child: const Text('Envoyer le signalement',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ),
      ),
    );
    if (envoye != true) return;
    try {
      await _supa.from('signalements').insert({
        'reporter_uid': _uid,
        'target_type': 'groupe_post',
        'target_id': post['id'].toString(),
        'groupe_id': _groupe['id'],
        'raison': motif,
        if (detailCtrl.text.trim().isNotEmpty) 'description': detailCtrl.text.trim(),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Merci, le signalement a été transmis aux modérateurs.')));
      }
    } catch (e) {
      if (mounted) {
        final already = e.toString().contains('duplicate') || e.toString().contains('23505');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(already ? 'Vous avez déjà signalé cette publication.' : 'Erreur : $e')));
      }
    }
  }

  Future<void> _openCreatePost() async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CreatePostSheet(
        groupeId: _groupe['id'].toString(),
        isProOrElevage: _currentUserIsPro,
      ),
    );
    if (created == true) {
      if (_groupe['validation_publications'] == true && !_canModerate && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Publication envoyée : elle sera visible après validation par un admin.')));
      }
      _load();
    }
  }

  Future<void> _showLikes(String postId) async {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _LikesSheet(postId: postId, userProfiles: _userProfiles),
    );
  }

  Future<void> _openComments(Map<String, dynamic> post) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CommentsSheet(
        post: post,
        isMember: _isMember,
        isProOrElevage: _currentUserIsPro,
        userProfiles: _userProfiles,
      ),
    );
    _load();
  }

  void _openAdmin() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AdminSheet(
        groupe: _groupe,
        isFullAdmin: _isAdmin,
        userProfiles: _userProfiles,
        onUpdated: () {
          Navigator.pop(context);
          _load();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nom = _groupe['nom']?.toString() ?? '';
    final desc = _groupe['description']?.toString() ?? '';
    final type = _groupe['type']?.toString() ?? 'autre';
    final typeLabel = {'race': 'Race', 'region': 'Région', 'loisir': 'Loisir', 'autre': 'Autre'}[type] ?? type;
    final regles = (_groupe['regles'] as List?)?.cast<dynamic>() ?? [];

    final bannerUrl = _groupe['photo_cover_url']?.toString();
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: _darkC,
      body: Stack(
        children: [
          Container(
            decoration: const BoxDecoration(gradient: _bgGrad),
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: _tealC))
                : CustomScrollView(
                    slivers: [
                      // Header
                      SliverAppBar(
                        expandedHeight: 220,
                        pinned: true,
                        backgroundColor: _darkC,
                        automaticallyImplyLeading: false,
                        leading: GestureDetector(
                          onTap: () => Navigator.pop(context),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                              child: Container(
                                margin: const EdgeInsets.all(8),
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
                                ),
                                child: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 18),
                              ),
                            ),
                          ),
                        ),
                        actions: [
                          if (_canModerate)
                            GestureDetector(
                              onTap: _openAdmin,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: BackdropFilter(
                                  filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                                  child: Container(
                                    margin: const EdgeInsets.all(8),
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
                                    ),
                                    child: const Icon(Icons.settings_outlined, color: Colors.white, size: 18),
                                  ),
                                ),
                              ),
                            ),
                        ],
                        flexibleSpace: FlexibleSpaceBar(
                          background: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (bannerUrl != null)
                                Image.network(bannerUrl, fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) =>
                                        Container(decoration: const BoxDecoration(gradient: _bgGrad)))
                              else
                                Container(
                                  decoration: const BoxDecoration(gradient: _bgGrad),
                                  child: Center(
                                    child: Icon(Icons.group_rounded,
                                        size: 60, color: Colors.white.withValues(alpha: 0.2)),
                                  ),
                                ),
                              Positioned(
                                bottom: 0, left: 0, right: 0,
                                child: Container(
                                  height: 100,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.bottomCenter,
                                      end: Alignment.topCenter,
                                      colors: [_darkC, Colors.transparent],
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                bottom: 16, left: 16,
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(nom,
                                      style: const TextStyle(
                                          fontFamily: 'Galey', fontWeight: FontWeight.w700,
                                          fontSize: 20, color: Colors.white,
                                          shadows: [Shadow(color: Colors.black38, blurRadius: 6)])),
                                  const SizedBox(height: 4),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Text('$_membresCount membre${_membresCount > 1 ? 's' : ''}',
                                        style: const TextStyle(
                                            fontFamily: 'Galey', fontSize: 12, color: Colors.white)),
                                  ),
                                ]),
                              ),
                            ],
                          ),
                        ),
                      ),

                      SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Info
                            Container(
                              margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.07),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    _badge(typeLabel),
                                    if (_isPrive) ...[
                                      const SizedBox(width: 8),
                                      _badge('🔒 Privé',
                                          color: Colors.purple.withValues(alpha: 0.2),
                                          textColor: const Color(0xFFCE93D8)),
                                    ],
                                  ]),
                                  if (desc.isNotEmpty) ...[
                                    const SizedBox(height: 10),
                                    Text(desc,
                                        style: TextStyle(
                                            fontFamily: 'Galey', fontSize: 14,
                                            color: Colors.white.withValues(alpha: 0.85))),
                                  ],
                                  if (_friendsInGroup.isNotEmpty) ...[
                                    const SizedBox(height: 12),
                                    Row(children: [
                                      const Icon(Icons.people_outline, size: 16, color: _tealC),
                                      const SizedBox(width: 6),
                                      Text(
                                        _friendsInGroup.length == 1
                                            ? '1 ami est dans ce groupe'
                                            : '${_friendsInGroup.length} amis sont dans ce groupe',
                                        style: const TextStyle(
                                            fontFamily: 'Galey', fontSize: 13,
                                            color: _tealC, fontWeight: FontWeight.w600),
                                      ),
                                    ]),
                                  ],
                                ],
                              ),
                            ),

                            // Règles
                            _buildRegles(regles),

                            // Membres
                            _buildMembresSection(),

                            const SizedBox(height: 8),

                            // En-tête posts
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                              child: Row(children: [
                                const Text('Publications',
                                    style: TextStyle(
                                        fontFamily: 'Galey', fontWeight: FontWeight.w700,
                                        fontSize: 15, color: Colors.white)),
                                const Spacer(),
                                if (_isMember)
                                  GestureDetector(
                                    onTap: _openCreatePost,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      decoration: BoxDecoration(
                                          color: _tealC, borderRadius: BorderRadius.circular(20)),
                                      child: const Row(mainAxisSize: MainAxisSize.min, children: [
                                        Icon(Icons.add, size: 16, color: Color(0xFF071C22)),
                                        SizedBox(width: 4),
                                        Text('Publier',
                                            style: TextStyle(
                                                fontFamily: 'Galey', fontSize: 13,
                                                fontWeight: FontWeight.w700, color: Color(0xFF071C22))),
                                      ]),
                                    ),
                                  ),
                              ]),
                            ),
                          ],
                        ),
                      ),

                      // Posts
                      _posts.isEmpty
                          ? SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 40),
                                child: Column(mainAxisSize: MainAxisSize.min, children: [
                                  Icon(Icons.article_outlined, size: 56,
                                      color: Colors.white.withValues(alpha: 0.2)),
                                  const SizedBox(height: 12),
                                  Text(
                                    _isMember
                                        ? 'Soyez le premier à publier !'
                                        : 'Rejoignez le groupe pour voir les publications',
                                    style: TextStyle(
                                        fontFamily: 'Galey', fontSize: 14,
                                        color: Colors.white.withValues(alpha: 0.4)),
                                  ),
                                ]),
                              ),
                            )
                          : SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (_, i) => Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                  if (_posts[i]['statut'] == 'en_attente') _bandeauAttente(_posts[i]),
                                  _PostCard(
                                    post: _posts[i],
                                    isLiked: _myLikes.contains(_posts[i]['id']?.toString()),
                                    isAdmin: _canModerate,
                                    canReport: _uid.isNotEmpty &&
                                        _posts[i]['auteur_uid']?.toString() != _uid,
                                    myUid: _uid,
                                    userProfiles: _userProfiles,
                                    onLike: () => _toggleLike(_posts[i]['id'].toString()),
                                    onComment: () => _openComments(_posts[i]),
                                    onPin: () => _togglePin(
                                        _posts[i]['id'].toString(), _posts[i]['epingle'] == true),
                                    onDelete: () => _deletePost(_posts[i]['id'].toString()),
                                    onReport: () => _signalerPost(_posts[i]),
                                    onShowLikes: () => _showLikes(_posts[i]['id'].toString()),
                                  ),
                                  ]),
                                ),
                                childCount: _posts.length,
                              ),
                            ),

                      const SliverToBoxAdapter(child: SizedBox(height: 100)),
                    ],
                  ),
          ),
          if (!_loading && _uid.isNotEmpty)
            _buildFloatingJoinButton(bottomPad),
        ],
      ),
    );
  }

  Widget _buildFloatingJoinButton(double bottomPad) {
    String label;
    Color bgColor;
    Color fgColor;
    VoidCallback? onTap;

    if (_canModerate) {
      label = _isAdmin ? 'Admin ★' : 'Modérateur ★';
      bgColor = _tealC;
      fgColor = _darkC;
      onTap = _openAdmin;
    } else if (_isMember) {
      label = 'Quitter le groupe';
      bgColor = Colors.white.withValues(alpha: 0.12);
      fgColor = Colors.white;
      onTap = () async {
        final confirm = await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Quitter le groupe ?', style: TextStyle(fontFamily: 'Galey')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
              TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Quitter', style: TextStyle(color: Colors.red))),
            ],
          ),
        );
        if (confirm == true) _joinOrLeave();
      };
    } else if (_isPending) {
      label = 'Demande en attente…';
      bgColor = Colors.white.withValues(alpha: 0.12);
      fgColor = const Color(0xFFFFB74D);
      onTap = () async {
        final cancel = await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Annuler la demande ?', style: TextStyle(fontFamily: 'Galey')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Non')),
              TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Annuler', style: TextStyle(color: Colors.red))),
            ],
          ),
        );
        if (cancel == true) _joinOrLeave();
      };
    } else {
      label = _validationRequise ? 'Demander à rejoindre' : 'Rejoindre le groupe';
      bgColor = _tealC;
      fgColor = _darkC;
      onTap = _joinOrLeave;
    }

    return Positioned(
      bottom: 0, left: 0, right: 0,
      child: Container(
        padding: EdgeInsets.fromLTRB(16, 16, 16, bottomPad + 16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_darkC.withValues(alpha: 0), _darkC],
          ),
        ),
        child: SizedBox(
          height: 52,
          child: ElevatedButton(
            onPressed: onTap,
            style: ElevatedButton.styleFrom(
              backgroundColor: bgColor,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
            ),
            child: Text(label,
                style: TextStyle(
                    fontFamily: 'Galey', fontWeight: FontWeight.w700,
                    fontSize: 15, color: fgColor)),
          ),
        ),
      ),
    );
  }

  Widget _buildRegles(List regles) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12))),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          iconColor: Colors.white60,
          collapsedIconColor: Colors.white60,
          title: const Row(children: [
            Icon(Icons.rule_outlined, size: 18, color: _tealC),
            SizedBox(width: 8),
            Text('Règles du groupe',
                style: TextStyle(
                    fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14, color: Colors.white)),
          ]),
          children: [
            // Règle imposée par PetsMatch (non modifiable)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFDECEC).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFF5B5B5).withValues(alpha: 0.3)),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.gavel_rounded, size: 16, color: Color(0xFFEF9A9A)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(kRegleNoVente,
                      style: TextStyle(
                          fontFamily: 'Galey', fontSize: 12.5, color: Color(0xFFEF9A9A),
                          fontWeight: FontWeight.w600, height: 1.3)),
                ),
              ]),
            ),
            ...regles.asMap().entries.map((e) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(color: _tealC, shape: BoxShape.circle),
                      child: Center(
                        child: Text('${e.key + 1}',
                            style: const TextStyle(
                                color: Color(0xFF071C22), fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(e.value.toString(),
                          style: TextStyle(
                              fontFamily: 'Galey', fontSize: 13,
                              color: Colors.white.withValues(alpha: 0.85))),
                    ),
                  ]),
                )),
          ],
        ),
      ),
    );
  }

  // Ouvre (ou crée) une conversation privée avec un membre du groupe,
  // puis navigue vers l'écran de messagerie.
  Future<void> _openMessageWithMember(String memberUid) async {
    if (_uid.isEmpty || memberUid == _uid) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator(color: _tealC)),
    );
    try {
      final convId = await MessagingHelper.openOrCreateConversation(otherUid: memberUid);
      if (!mounted) return;
      Navigator.pop(context); // ferme le loader
      Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChatScreen(conversationId: convId, eleveurId: memberUid),
      ));
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Impossible d\'ouvrir la messagerie : $e'),
        backgroundColor: Colors.red,
      ));
    }
  }

  // ── Section membres / équipe ───────────────────────────────────────────────
  Widget _buildMembresSection() {
    // Sur un groupe privé, un non-membre ne voit que l'équipe (admins + modérateurs).
    final restreint = _isPrive && !_isMember;
    final visibles = restreint
        ? _membres.where((m) {
            final r = m['role']?.toString();
            return r == 'admin' || r == 'moderateur';
          }).toList()
        : _membres;

    if (visibles.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12))),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: restreint,
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          iconColor: Colors.white60,
          collapsedIconColor: Colors.white60,
          title: Row(children: [
            const Icon(Icons.groups_2_outlined, size: 18, color: _tealC),
            const SizedBox(width: 8),
            Text(
              restreint
                  ? 'Équipe du groupe'
                  : 'Membres ($_membresCount)',
              style: const TextStyle(
                  fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14, color: Colors.white),
            ),
          ]),
          children: [
            if (restreint)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Groupe privé — rejoignez-le pour voir tous les membres.',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.white60),
                ),
              ),
            ...visibles.map((m) {
              final uid = m['user_uid'].toString();
              final role = m['role']?.toString() ?? 'membre';
              final prof = _userProfiles[uid];
              final isMe = uid == _uid;
              final name = _profileName(prof, isMe: isMe);
              final photo = _profilePhoto(prof);
              final isFriend = !isMe && _friendsInGroup.contains(uid);
              return InkWell(
                onTap: isMe ? null : () => Navigator.push(context, MaterialPageRoute(
                    builder: (_) => SocialProfilePage(targetUid: uid, myUid: _uid))),
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: _tealC.withValues(alpha: 0.2),
                      backgroundImage: photo != null ? NetworkImage(photo) : null,
                      child: photo == null
                          ? const Icon(Icons.person_outline, size: 18, color: _tealC)
                          : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(name,
                          style: const TextStyle(
                              fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600,
                              color: Colors.white),
                          overflow: TextOverflow.ellipsis),
                    ),
                    if (isFriend) ...[
                      const Icon(Icons.favorite, size: 13, color: Color(0xFFAD1457)),
                      const SizedBox(width: 6),
                    ],
                    if (role == 'admin') _roleBadge('Admin', _tealC),
                    if (role == 'moderateur') _roleBadge('Modérateur', const Color(0xFFCE93D8)),
                    if (!isMe) ...[
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () => _openMessageWithMember(uid),
                        child: Icon(Icons.chat_bubble_outline_rounded,
                            size: 18, color: Colors.white.withValues(alpha: 0.6)),
                      ),
                    ],
                  ]),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _roleBadge(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
        child: Text(label,
            style: TextStyle(
                fontFamily: 'Galey', fontSize: 10.5, fontWeight: FontWeight.w700, color: color)),
      );

  Widget _badge(String label, {Color? color, Color? textColor}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
          color: color ?? _tealC.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: (textColor ?? _tealC).withValues(alpha: 0.35))),
      child: Text(label,
          style: TextStyle(
              fontFamily: 'Galey',
              fontSize: 11,
              color: textColor ?? _tealC,
              fontWeight: FontWeight.w600)),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Card post
// ─────────────────────────────────────────────────────────────────────────────

class _PostCard extends StatefulWidget {
  final Map<String, dynamic> post;
  final bool isLiked;
  final bool isAdmin;
  final bool canReport;
  final String myUid;
  final Map<String, Map<String, dynamic>> userProfiles;
  final VoidCallback onLike;
  final VoidCallback onComment;
  final VoidCallback onPin;
  final VoidCallback onDelete;
  final VoidCallback onReport;
  final VoidCallback onShowLikes;

  const _PostCard({
    required this.post,
    required this.isLiked,
    required this.isAdmin,
    required this.canReport,
    required this.myUid,
    required this.userProfiles,
    required this.onLike,
    required this.onComment,
    required this.onPin,
    required this.onDelete,
    required this.onReport,
    required this.onShowLikes,
  });

  @override
  State<_PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<_PostCard> {
  void _showFullImage(BuildContext ctx, String url) {
    showDialog(
      context: ctx,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.zero,
        child: GestureDetector(
          onTap: () => Navigator.pop(ctx),
          child: InteractiveViewer(
            child: Image.network(url, fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }

  static String _fmtDate(String iso) {
    try {
      final dt = DateTime.parse(iso).toLocal();
      final now = DateTime.now();
      final diff = now.difference(dt);
      if (diff.inMinutes < 1) return 'À l\'instant';
      if (diff.inHours < 1) return 'Il y a ${diff.inMinutes} min';
      if (diff.inDays < 1) return 'Il y a ${diff.inHours}h';
      if (diff.inDays < 7) return 'Il y a ${diff.inDays}j';
      return DateFormat('dd/MM/yyyy').format(dt);
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final contenu = widget.post['contenu']?.toString() ?? '';
    final epingle = widget.post['epingle'] == true;
    final likeCount = widget.post['like_count'] ?? 0;
    final commentCount = widget.post['comment_count'] ?? 0;
    final date = widget.post['created_at']?.toString() ?? '';
    final auteurUid = widget.post['auteur_uid']?.toString() ?? '';
    final isMyPost = auteurUid == widget.myUid;
    final canDelete = isMyPost || widget.isAdmin;
    final canPin = widget.isAdmin;
    final profile = widget.userProfiles[auteurUid];
    final displayName = _profileName(profile, isMe: isMyPost);
    final photoUrl = _profilePhoto(profile);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: epingle
                ? _tealC.withValues(alpha: 0.5)
                : Colors.white.withValues(alpha: 0.12)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Header
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 0),
          child: Row(children: [
            GestureDetector(
              onTap: isMyPost ? null : () => Navigator.push(context, MaterialPageRoute(
                  builder: (_) => SocialProfilePage(targetUid: auteurUid, myUid: widget.myUid))),
              child: Row(children: [
                CircleAvatar(
                  radius: 18,
                  backgroundImage: photoUrl != null ? NetworkImage(photoUrl) : null,
                  backgroundColor: _tealC.withValues(alpha: 0.2),
                  child: photoUrl == null
                      ? const Icon(Icons.person_outline, size: 20, color: _tealC)
                      : null,
                ),
                const SizedBox(width: 10),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(displayName,
                      style: const TextStyle(
                          fontFamily: 'Galey', fontWeight: FontWeight.w700,
                          fontSize: 13, color: Colors.white)),
                  Text(_fmtDate(date),
                      style: TextStyle(
                          fontFamily: 'Galey', fontSize: 11,
                          color: Colors.white.withValues(alpha: 0.5))),
                ]),
              ]),
            ),
            const Spacer(),
            if (epingle)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(Icons.push_pin, size: 16, color: _tealC),
              ),
            if (canDelete || canPin || widget.canReport)
              PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz, color: Colors.white.withValues(alpha: 0.6), size: 20),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                onSelected: (val) {
                  if (val == 'copy') {
                    Clipboard.setData(ClipboardData(text: contenu));
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('Copié !')));
                  } else if (val == 'pin') {
                    widget.onPin();
                  } else if (val == 'delete') {
                    widget.onDelete();
                  } else if (val == 'report') {
                    widget.onReport();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'copy', child: Row(children: [Icon(Icons.copy, size: 16), SizedBox(width: 8), Text('Copier')])),
                  if (canPin)
                    PopupMenuItem(
                        value: 'pin',
                        child: Row(children: [
                          Icon(epingle ? Icons.push_pin_outlined : Icons.push_pin, size: 16),
                          const SizedBox(width: 8),
                          Text(epingle ? 'Désépingler' : 'Épingler'),
                        ])),
                  if (widget.canReport)
                    const PopupMenuItem(
                        value: 'report',
                        child: Row(children: [
                          Icon(Icons.flag_outlined, size: 16, color: Color(0xFFEF6C00)),
                          SizedBox(width: 8),
                          Text('Signaler'),
                        ])),
                  if (canDelete)
                    const PopupMenuItem(
                        value: 'delete',
                        child: Row(children: [
                          Icon(Icons.delete_outline, size: 16, color: Colors.red),
                          SizedBox(width: 8),
                          Text('Supprimer', style: TextStyle(color: Colors.red)),
                        ])),
                ],
              ),
          ]),
        ),
        // Contenu texte
        if (contenu.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: MentionHashtagText(
              text: contenu,
              enableHashtags: false,
              style: TextStyle(
                  fontFamily: 'Galey', fontSize: 14,
                  color: Colors.white.withValues(alpha: 0.85)),
              onMentionTap: (pid) => openMentionedProfile(context, widget.myUid, pid),
            ),
          ),
        // Photo du post
        if (widget.post['image_url'] != null) ...[
          if (contenu.isEmpty) const SizedBox(height: 10),
          ClipRRect(
            borderRadius: const BorderRadius.only(
                bottomLeft: Radius.circular(0), bottomRight: Radius.circular(0)),
            child: GestureDetector(
              onTap: () => _showFullImage(context, widget.post['image_url'].toString()),
              child: Image.network(
                widget.post['image_url'].toString(),
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ),
          const SizedBox(height: 2),
        ],
        // Actions
        Divider(height: 1, thickness: 0.5, color: Colors.white.withValues(alpha: 0.08)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(children: [
            _actionBtn(
              icon: widget.isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              label: 'J\'aime',
              color: widget.isLiked ? Colors.red : Colors.white.withValues(alpha: 0.6),
              onTap: widget.onLike,
              badge: likeCount > 0
                  ? GestureDetector(
                      onTap: widget.onShowLikes,
                      child: Text('$likeCount',
                          style: TextStyle(
                              fontFamily: 'Galey',
                              fontSize: 12,
                              color: widget.isLiked ? Colors.red : Colors.white.withValues(alpha: 0.6),
                              fontWeight: FontWeight.w600)),
                    )
                  : null,
            ),
            const SizedBox(width: 4),
            _actionBtn(
              icon: Icons.chat_bubble_outline_rounded,
              label: commentCount > 0 ? '$commentCount' : 'Commenter',
              color: Colors.white.withValues(alpha: 0.6),
              onTap: widget.onComment,
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _actionBtn({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
    Widget? badge,
  }) {
    return Expanded(
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        TextButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 18, color: color),
          label: Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: color)),
          style: TextButton.styleFrom(
            foregroundColor: color,
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
          ),
        ),
        if (badge != null) ...[const SizedBox(width: 2), badge],
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sheet commentaires
// ─────────────────────────────────────────────────────────────────────────────

class _CommentsSheet extends StatefulWidget {
  final Map<String, dynamic> post;
  final bool isMember;
  final bool isProOrElevage;
  final Map<String, Map<String, dynamic>> userProfiles;
  const _CommentsSheet({
    required this.post,
    required this.isMember,
    required this.isProOrElevage,
    required this.userProfiles,
  });

  @override
  State<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<_CommentsSheet> {
  final _supa = Supabase.instance.client;
  static String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';
  final _ctrl = MentionTextEditingController();
  MentionController? _mentionCtrl;
  List<MentionSuggestion>? _mentionSuggestions;
  List<Map<String, dynamic>> _comments = [];
  Map<String, Map<String, dynamic>> _profiles = {};
  Set<String> _myCommentLikes = {};
  String? _profileId;
  File? _imageFile;
  bool _loading = true;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _mentionCtrl = MentionController(
      textController: _ctrl,
      excludeUid: _uid,
      onSuggestionsChanged: (s) { if (mounted) setState(() => _mentionSuggestions = s); },
    );
    _load();
  }

  @override
  void dispose() {
    _mentionCtrl?.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // Résolution profile_id une seule fois
    if (_profileId == null && _uid.isNotEmpty) {
      final profRow = await _supa.from('user_profiles_complet')
          .select('id').eq('uid', _uid).eq('is_main', true).maybeSingle();
      _profileId = profRow?['id'] as String?;
    }

    final data = await _supa
        .from('groupe_post_commentaires')
        .select()
        .eq('post_id', widget.post['id'])
        .order('created_at');
    final comments = List<Map<String, dynamic>>.from(data);

    // Charger les profils manquants des commentateurs
    final existingProfiles = Map<String, Map<String, dynamic>>.from(widget.userProfiles);
    final missingUids = comments
        .map((c) => c['auteur_uid'].toString())
        .where((uid) => !existingProfiles.containsKey(uid))
        .toSet()
        .toList();
    if (missingUids.isNotEmpty) {
      final pd = await _supa
          .from('user_profiles_complet')
          .select('uid, firstname, lastname, avatar_url, profile_type, nom')
          .inFilter('uid', missingUids).eq('is_main', true);
      for (final p in (pd as List)) {
        existingProfiles[p['uid'].toString()] = _toProfileMap(Map<String, dynamic>.from(p));
      }
    }

    // Mes likes sur les commentaires
    Set<String> myLikes = {};
    if (_uid.isNotEmpty && comments.isNotEmpty) {
      final commentIds = comments.map((c) => c['id'].toString()).toList();
      final likesQuery = _profileId != null
          ? _supa.from('groupe_commentaire_likes').select('comment_id')
              .eq('profile_id', _profileId!).inFilter('comment_id', commentIds)
          : _supa.from('groupe_commentaire_likes').select('comment_id')
              .eq('user_uid', _uid).inFilter('comment_id', commentIds);
      final likesData = await likesQuery;
      myLikes = Set<String>.from((likesData as List).map((l) => l['comment_id'].toString()));
    }

    if (mounted) {
      setState(() {
        _comments = comments;
        _profiles = existingProfiles;
        _myCommentLikes = myLikes;
        _loading = false;
      });
    }
  }

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery, imageQuality: 82, maxWidth: 1200);
    if (picked != null) setState(() => _imageFile = File(picked.path));
  }

  Future<void> _toggleCommentLike(String commentId) async {
    if (_uid.isEmpty) return;
    final liked = _myCommentLikes.contains(commentId);
    setState(() {
      if (liked) {
        _myCommentLikes.remove(commentId);
      } else {
        _myCommentLikes.add(commentId);
      }
      final idx = _comments.indexWhere((c) => c['id'] == commentId);
      if (idx != -1) {
        final cur = (_comments[idx]['like_count'] ?? 0) as int;
        _comments[idx] = Map<String, dynamic>.from(_comments[idx])
          ..['like_count'] = cur + (liked ? -1 : 1);
      }
    });
    try {
      if (liked) {
        await _supa.from('groupe_commentaire_likes').delete()
            .eq('comment_id', commentId).eq('user_uid', _uid);
      } else {
        await _supa.from('groupe_commentaire_likes').insert({
          'comment_id': commentId,
          'user_uid': _uid,
          if (_profileId != null) 'profile_id': _profileId,
        });
      }
      final updated = _comments.firstWhere((c) => c['id'] == commentId, orElse: () => {});
      if (updated.isNotEmpty) {
        await _supa.from('groupe_post_commentaires')
            .update({'like_count': updated['like_count'] ?? 0}).eq('id', commentId);
      }
    } catch (_) {}
  }

  void _showFullImage(String url) {
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.zero,
        child: GestureDetector(
          onTap: () => Navigator.pop(context),
          child: InteractiveViewer(child: Image.network(url, fit: BoxFit.contain)),
        ),
      ),
    );
  }

  Future<void> _send() async {
    final text = _ctrl.resolveMarkup().trim();
    if (text.isEmpty && _imageFile == null) return;
    if (_uid.isEmpty) return;

    final moderationError = _Moderator.validate(text, isPro: widget.isProOrElevage);
    if (moderationError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(moderationError, style: const TextStyle(fontFamily: 'Galey')),
            backgroundColor: const Color(0xFFD32F2F)),
      );
      return;
    }

    setState(() => _sending = true);
    try {
      String? imageUrl;
      if (_imageFile != null) {
        final path = 'groupes/comments/${widget.post['id']}/${_uid}_${DateTime.now().millisecondsSinceEpoch}.jpg';
        imageUrl = await storage.uploadPhoto(_imageFile!, path, quality: 82);
      }
      final inserted = await _supa.from('groupe_post_commentaires').insert({
        'post_id': widget.post['id'],
        'auteur_uid': _uid,
        if (_profileId != null) 'auteur_profile_id': _profileId,
        'contenu': text,
        if (imageUrl != null) 'image_url': imageUrl,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      }).select().single();
      await _supa.from('groupe_posts').update({
        'comment_count': (_comments.length + 1),
      }).eq('id', widget.post['id']);
      if (mounted) {
        setState(() {
          _comments.add(Map<String, dynamic>.from(inserted));
          _ctrl.clear();
          _imageFile = null;
          _sending = false;
        });
      }
      final pidForNotif = _profileId;
      unawaited(() async {
        final me = pidForNotif != null ? await _supa.from('user_profiles_complet').select('firstname, lastname, nom, profile_type, social_pseudo').eq('id', pidForNotif).maybeSingle() : null;
        final actorName = me != null ? _profileName(_toProfileMap(Map<String, dynamic>.from(me))) : 'Quelqu\'un';
        await notifyMentions(
          text: text,
          actorUid: _uid,
          notifType: 'groupe_mention',
          title: '📣 Tu as été mentionné(e)',
          body: '$actorName t\'a mentionné(e) dans un commentaire de groupe',
          data: {'groupeId': widget.post['groupe_id']},
        );
      }());
    } catch (_) {
      if (mounted) setState(() => _sending = false);
    }
  }

  static String _fmtDate(String iso) {
    try {
      return DateFormat('dd/MM · HH:mm').format(DateTime.parse(iso).toLocal());
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final bottomInset = mq.viewInsets.bottom;
    // Le clavier Android recouvrait la zone de saisie : on remonte la feuille
    // au-dessus du clavier et on réduit sa hauteur d'autant pour ne pas déborder.
    final sheetH = (mq.size.height * 0.75)
        .clamp(0.0, mq.size.height - mq.padding.top - bottomInset - 12.0);
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
      height: sheetH,
      decoration: const BoxDecoration(
          color: Color(0xFF0E2A30), borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: Column(children: [
        const SizedBox(height: 10),
        Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 12),
        const Text('Commentaires',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16, color: Colors.white)),
        Divider(height: 20, color: Colors.white.withValues(alpha: 0.1)),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: _tealC))
              : _comments.isEmpty
                  ? Center(child: Text('Aucun commentaire', style: TextStyle(fontFamily: 'Galey', color: Colors.white60)))
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: _comments.length,
                      itemBuilder: (_, i) {
                        final c = _comments[i];
                        final commentId = c['id']?.toString() ?? '';
                        final authorUid = c['auteur_uid']?.toString() ?? '';
                        final isMe = authorUid == _uid;
                        final profile = _profiles[authorUid];
                        final photoUrl = _profilePhoto(profile);
                        final name = _profileName(profile, isMe: isMe);
                        final contenu = c['contenu']?.toString() ?? '';
                        final imageUrl = c['image_url']?.toString();
                        final likeCount = (c['like_count'] ?? 0) as int;
                        final liked = _myCommentLikes.contains(commentId);
                        final maxW = MediaQuery.of(context).size.width * 0.68;
                        final bubbleRadius = BorderRadius.only(
                          topLeft: const Radius.circular(16),
                          topRight: const Radius.circular(16),
                          bottomLeft: Radius.circular(isMe ? 16 : 4),
                          bottomRight: Radius.circular(isMe ? 4 : 16),
                        );

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
                            children: [
                              if (!isMe) ...[
                                CircleAvatar(
                                  radius: 16,
                                  backgroundImage: photoUrl != null ? NetworkImage(photoUrl) : null,
                                  backgroundColor: _tealC.withValues(alpha: 0.2),
                                  child: photoUrl == null
                                      ? const Icon(Icons.person_outline, size: 16, color: _tealC)
                                      : null,
                                ),
                                const SizedBox(width: 8),
                              ],
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                                  children: [
                                    if (!isMe)
                                      Padding(
                                        padding: const EdgeInsets.only(bottom: 2, left: 2),
                                        child: Text(name,
                                            style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                                                color: Colors.white.withValues(alpha: 0.6),
                                                fontWeight: FontWeight.w600)),
                                      ),
                                    // Bulle texte
                                    if (contenu.isNotEmpty)
                                      Container(
                                        constraints: BoxConstraints(maxWidth: maxW),
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: isMe
                                              ? _tealC.withValues(alpha: 0.25)
                                              : Colors.white.withValues(alpha: 0.1),
                                          borderRadius: imageUrl != null
                                              ? const BorderRadius.all(Radius.circular(16))
                                              : bubbleRadius,
                                        ),
                                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                          MentionHashtagText(
                                            text: contenu,
                                            enableHashtags: false,
                                            style: TextStyle(
                                                fontFamily: 'Galey', fontSize: 13,
                                                color: Colors.white.withValues(alpha: 0.9)),
                                            onMentionTap: (pid) => openMentionedProfile(context, _uid, pid),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(_fmtDate(c['created_at'] ?? ''),
                                              style: TextStyle(
                                                  fontFamily: 'Galey', fontSize: 10,
                                                  color: Colors.white.withValues(alpha: 0.4))),
                                        ]),
                                      ),
                                    // Photo du commentaire
                                    if (imageUrl != null) ...[
                                      if (contenu.isNotEmpty) const SizedBox(height: 4),
                                      GestureDetector(
                                        onTap: () => _showFullImage(imageUrl),
                                        child: ClipRRect(
                                          borderRadius: contenu.isEmpty ? bubbleRadius : BorderRadius.circular(12),
                                          child: ConstrainedBox(
                                            constraints: BoxConstraints(maxWidth: maxW),
                                            child: Image.network(imageUrl, fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                                          ),
                                        ),
                                      ),
                                    ],
                                    // Bouton like
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4, left: 2, right: 2),
                                      child: GestureDetector(
                                        onTap: () => _toggleCommentLike(commentId),
                                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                                          Icon(
                                            liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                            size: 14,
                                            color: liked ? Colors.red : _greyC,
                                          ),
                                          if (likeCount > 0) ...[
                                            const SizedBox(width: 3),
                                            Text('$likeCount',
                                                style: TextStyle(
                                                    fontFamily: 'Galey', fontSize: 11,
                                                    color: liked ? Colors.red : _greyC,
                                                    fontWeight: FontWeight.w600)),
                                          ],
                                        ]),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isMe) const SizedBox(width: 4),
                            ],
                          ),
                        );
                      },
                    ),
        ),
        if (widget.isMember && _uid.isNotEmpty)
          Container(
            padding: EdgeInsets.only(
                left: 12,
                right: 12,
                top: 10,
                bottom: bottomInset > 0 ? 12 : mq.padding.bottom + 10),
            decoration: BoxDecoration(
                border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.1)))),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              // Prévisualisation image
              if (_imageFile != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Stack(children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(_imageFile!, height: 100, width: double.infinity, fit: BoxFit.cover),
                    ),
                    Positioned(
                      top: 4, right: 4,
                      child: GestureDetector(
                        onTap: () => setState(() => _imageFile = null),
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                          child: const Icon(Icons.close, color: Colors.white, size: 14),
                        ),
                      ),
                    ),
                  ]),
                ),
              Row(children: [
                GestureDetector(
                  onTap: _pickImage,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(Icons.photo_outlined, size: 26, color: _tealC),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    style: const TextStyle(fontFamily: 'Galey', color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'Votre commentaire…',
                      hintStyle: TextStyle(fontFamily: 'Galey', color: Colors.white.withValues(alpha: 0.4)),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.18))),
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.18))),
                      focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: const BorderSide(color: _tealC, width: 1.5)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.08),
                    ),
                    maxLines: null,
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: _sending ? null : _send,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(color: _tealC, shape: BoxShape.circle),
                    child: _sending
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: CircularProgressIndicator(color: Color(0xFF071C22), strokeWidth: 2))
                        : const Icon(Icons.send_rounded, color: Color(0xFF071C22), size: 20),
                  ),
                ),
              ]),
              if (_mentionSuggestions != null)
                MentionSuggestionsBar(
                  suggestions: _mentionSuggestions!,
                  onSelect: (s) { _mentionCtrl?.select(s); setState(() => _mentionSuggestions = null); },
                ),
            ]),
          ),
      ]),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sheet créer un post
// ─────────────────────────────────────────────────────────────────────────────

class _CreatePostSheet extends StatefulWidget {
  final String groupeId;
  final bool isProOrElevage;
  const _CreatePostSheet({required this.groupeId, required this.isProOrElevage});

  @override
  State<_CreatePostSheet> createState() => _CreatePostSheetState();
}

class _CreatePostSheetState extends State<_CreatePostSheet> {
  final _supa = Supabase.instance.client;
  static String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';
  final _ctrl = MentionTextEditingController();
  MentionController? _mentionCtrl;
  List<MentionSuggestion>? _mentionSuggestions;
  File? _imageFile;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _mentionCtrl = MentionController(
      textController: _ctrl,
      excludeUid: _uid,
      onSuggestionsChanged: (s) { if (mounted) setState(() => _mentionSuggestions = s); },
    );
  }

  @override
  void dispose() {
    _mentionCtrl?.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
      maxWidth: 1200,
    );
    if (picked != null) setState(() => _imageFile = File(picked.path));
  }

  Future<void> _publish() async {
    final text = _ctrl.resolveMarkup().trim();
    if (text.isEmpty && _imageFile == null) return;
    if (_uid.isEmpty) return;

    if (text.isNotEmpty) {
      final err = _Moderator.validate(text, isPro: widget.isProOrElevage);
      if (err != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err, style: const TextStyle(fontFamily: 'Galey')),
              backgroundColor: const Color(0xFFD32F2F)),
        );
        return;
      }
    }

    setState(() => _saving = true);
    try {
      String? imageUrl;
      if (_imageFile != null) {
        final path = 'groupes/posts/${widget.groupeId}/${_uid}_${DateTime.now().millisecondsSinceEpoch}.jpg';
        imageUrl = await storage.uploadPhoto(_imageFile!, path, quality: 82);
      }
      final profRow = await _supa.from('user_profiles_complet')
          .select('id').eq('uid', _uid).eq('is_main', true).maybeSingle();
      final profileId = profRow?['id'] as String?;

      await _supa.from('groupe_posts').insert({
        'groupe_id': widget.groupeId,
        'auteur_uid': _uid,
        if (profileId != null) 'auteur_profile_id': profileId,
        'contenu': text,
        if (imageUrl != null) 'image_url': imageUrl,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
      if (text.isNotEmpty) {
        unawaited(() async {
          final me = profileId != null ? await _supa.from('user_profiles_complet').select('firstname, lastname, nom, profile_type, social_pseudo').eq('id', profileId).maybeSingle() : null;
          final actorName = me != null ? _profileName(_toProfileMap(Map<String, dynamic>.from(me))) : 'Quelqu\'un';
          await notifyMentions(
            text: text,
            actorUid: _uid,
            notifType: 'groupe_mention',
            title: '📣 Tu as été mentionné(e)',
            body: '$actorName t\'a mentionné(e) dans une publication de groupe',
            data: {'groupeId': widget.groupeId},
          );
        }());
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erreur : $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
          color: Color(0xFF0E2A30), borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      padding: EdgeInsets.only(
          left: 20, right: 20, top: 12, bottom: MediaQuery.of(context).viewInsets.bottom + 28),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 16),
          Row(children: [
            const Expanded(
                child: Text('Nouvelle publication',
                    style: TextStyle(
                        fontFamily: 'Galey', fontWeight: FontWeight.w700,
                        fontSize: 18, color: Colors.white))),
            IconButton(
                icon: Icon(Icons.close, size: 22, color: Colors.white.withValues(alpha: 0.6)),
                onPressed: () => Navigator.pop(context),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints()),
          ]),
          const SizedBox(height: 16),
          TextField(
            controller: _ctrl,
            autofocus: _imageFile == null,
            maxLines: 5,
            style: const TextStyle(fontFamily: 'Galey', color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Partagez quelque chose avec le groupe… (@ pour mentionner)',
              hintStyle: TextStyle(fontFamily: 'Galey', color: Colors.white.withValues(alpha: 0.4)),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.18))),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.18))),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _tealC, width: 1.5)),
              contentPadding: const EdgeInsets.all(14),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          if (_mentionSuggestions != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: MentionSuggestionsBar(
                suggestions: _mentionSuggestions!,
                onSelect: (s) { _mentionCtrl?.select(s); setState(() => _mentionSuggestions = null); },
              ),
            ),
          // Prévisualisation image sélectionnée
          if (_imageFile != null) ...[
            const SizedBox(height: 12),
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(_imageFile!, width: double.infinity, height: 200, fit: BoxFit.cover),
                ),
                Positioned(
                  top: 8, right: 8,
                  child: GestureDetector(
                    onTap: () => setState(() => _imageFile = null),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                      child: const Icon(Icons.close, color: Colors.white, size: 18),
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          // Barre d'actions (photo)
          Row(children: [
            GestureDetector(
              onTap: _pickImage,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.18))),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.photo_outlined, size: 20, color: _tealC),
                  SizedBox(width: 6),
                  Text('Photo',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                          color: _tealC, fontWeight: FontWeight.w600)),
                ]),
              ),
            ),
            const Spacer(),
            SizedBox(
              child: FilledButton(
                onPressed: _saving ? null : _publish,
                style: FilledButton.styleFrom(
                    backgroundColor: _tealC,
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12)),
                child: _saving
                    ? const SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(color: Color(0xFF071C22), strokeWidth: 2))
                    : const Text('Publier',
                        style: TextStyle(
                            fontFamily: 'Galey', fontWeight: FontWeight.w700,
                            fontSize: 15, color: Color(0xFF071C22))),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sheet : qui a liké
// ─────────────────────────────────────────────────────────────────────────────

class _LikesSheet extends StatefulWidget {
  final String postId;
  final Map<String, Map<String, dynamic>> userProfiles;
  const _LikesSheet({required this.postId, required this.userProfiles});

  @override
  State<_LikesSheet> createState() => _LikesSheetState();
}

class _LikesSheetState extends State<_LikesSheet> {
  final _supa = Supabase.instance.client;
  List<Map<String, dynamic>> _likers = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final likes = await _supa
        .from('groupe_post_likes')
        .select('user_uid')
        .eq('post_id', widget.postId);
    final uids = (likes as List).map((l) => l['user_uid'].toString()).toList();
    if (uids.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    final profiles = Map<String, Map<String, dynamic>>.from(widget.userProfiles);
    final missingUids = uids.where((u) => !profiles.containsKey(u)).toList();
    if (missingUids.isNotEmpty) {
      final pd = await _supa
          .from('user_profiles_complet')
          .select('uid, firstname, lastname, avatar_url, profile_type, nom')
          .inFilter('uid', missingUids).eq('is_main', true);
      for (final p in (pd as List)) {
        profiles[p['uid'].toString()] = _toProfileMap(Map<String, dynamic>.from(p));
      }
    }

    if (mounted) {
      setState(() {
        _likers = uids.map((uid) => {'uid': uid, ...?profiles[uid]}).toList();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.5,
      decoration: const BoxDecoration(
          color: Color(0xFF0E2A30), borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: Column(children: [
        const SizedBox(height: 10),
        Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 12),
        const Text('❤️ Personnes qui aiment',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                fontSize: 16, color: Colors.white)),
        Divider(height: 20, color: Colors.white.withValues(alpha: 0.1)),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: _tealC))
              : _likers.isEmpty
                  ? Center(
                      child: Text('Personne n\'a encore aimé',
                          style: TextStyle(fontFamily: 'Galey', color: Colors.white60)))
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: _likers.length,
                      itemBuilder: (_, i) {
                        final liker = _likers[i];
                        final name = _profileName(liker.isEmpty ? null : liker);
                        final photoUrl = _profilePhoto(liker.isEmpty ? null : liker);
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(children: [
                            CircleAvatar(
                              radius: 22,
                              backgroundImage: photoUrl != null ? NetworkImage(photoUrl) : null,
                              backgroundColor: _tealC.withValues(alpha: 0.2),
                              child: photoUrl == null
                                  ? const Icon(Icons.person_outline, color: _tealC, size: 22)
                                  : null,
                            ),
                            const SizedBox(width: 12),
                            Text(name,
                                style: const TextStyle(
                                    fontFamily: 'Galey', fontWeight: FontWeight.w600,
                                    fontSize: 14, color: Colors.white)),
                          ]),
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sheet admin
// ─────────────────────────────────────────────────────────────────────────────

class _AdminSheet extends StatefulWidget {
  final Map<String, dynamic> groupe;
  final bool isFullAdmin; // true = admin ; false = modérateur (droits réduits)
  final Map<String, Map<String, dynamic>> userProfiles;
  final VoidCallback onUpdated;
  const _AdminSheet({
    required this.groupe,
    required this.isFullAdmin,
    required this.userProfiles,
    required this.onUpdated,
  });

  @override
  State<_AdminSheet> createState() => _AdminSheetState();
}

class _AdminSheetState extends State<_AdminSheet> with TickerProviderStateMixin {
  final _supa = Supabase.instance.client;
  late TabController _tabCtrl;

  // Règles
  List<String> _regles = [];
  final _regleCtrl = TextEditingController();

  // Membres
  List<Map<String, dynamic>> _membres = [];
  Map<String, Map<String, dynamic>> _profils = {};
  bool _loadingMembres = true;

  // Signalements
  List<Map<String, dynamic>> _signalements = [];
  final Map<String, Map<String, dynamic>> _postsSignales = {};

  void _voirPublication(Map<String, dynamic> post) {
    showDialog(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF0E2A30),
      title: const Text('Publication signalée', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, color: Colors.white)),
      content: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if ((post['image_url']?.toString() ?? '').isNotEmpty)
          ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(post['image_url'].toString(), fit: BoxFit.cover)),
        const SizedBox(height: 10),
        Text(post['contenu']?.toString() ?? '', style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: Colors.white)),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))],
    ));
  }
  bool _loadingSignalements = true;

  // Infos groupe
  File? _avatarFile;
  File? _bannerFile;
  bool _uploadingAvatar = false;
  bool _uploadingBanner = false;

  // Onglets : Membres, Demandes, Signalements toujours présents ;
  // Règles + Photos réservés aux admins.
  int get _tabCount => widget.isFullAdmin ? 5 : 3;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: _tabCount, vsync: this);
    _profils = Map<String, Map<String, dynamic>>.from(widget.userProfiles);
    final reglesRaw = widget.groupe['regles'] as List? ?? [];
    _regles = reglesRaw.map((r) => r.toString()).toList();
    _loadMembres();
    _loadSignalements();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _regleCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAndUpload({required bool isAvatar}) async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
      maxWidth: isAvatar ? 400 : 1200,
    );
    if (picked == null) return;
    final file = File(picked.path);
    final groupeId = widget.groupe['id'].toString();
    if (isAvatar) {
      setState(() => _uploadingAvatar = true);
      try {
        // Nom unique : un autre modérateur ne peut pas écraser le fichier
        // déposé par un autre (policies Storage), et le cache image se rafraîchit.
        final url = await storage.uploadPhoto(file, 'groupes/$groupeId/avatar_${DateTime.now().millisecondsSinceEpoch}.jpg', quality: 88);
        await _supa.from('groupes').update({'avatar_url': url}).eq('id', groupeId);
        if (mounted) {
          setState(() { _avatarFile = file; _uploadingAvatar = false; });
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Photo de profil mise à jour !')));
        }
      } catch (e) {
        if (mounted) setState(() => _uploadingAvatar = false);
      }
    } else {
      setState(() => _uploadingBanner = true);
      try {
        final url = await storage.uploadPhoto(file, 'groupes/$groupeId/banner_${DateTime.now().millisecondsSinceEpoch}.jpg', quality: 82, maxDim: 1200);
        await _supa.from('groupes').update({'photo_cover_url': url}).eq('id', groupeId);
        if (mounted) {
          setState(() { _bannerFile = file; _uploadingBanner = false; });
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bannière mise à jour !')));
        }
      } catch (e) {
        if (mounted) setState(() => _uploadingBanner = false);
      }
    }
  }

  Future<void> _loadMembres() async {
    final data = await _supa
        .from('groupes_membres')
        .select('user_uid, role, statut, rejoint_at')
        .eq('groupe_id', widget.groupe['id'])
        .order('rejoint_at');
    final rows = List<Map<String, dynamic>>.from(data);

    // Compléter les profils manquants (membres non-auteurs de posts)
    final missing = rows
        .map((m) => m['user_uid'].toString())
        .where((u) => !_profils.containsKey(u))
        .toSet()
        .toList();
    if (missing.isNotEmpty) {
      final pd = await _supa
          .from('user_profiles_complet')
          .select('uid, firstname, lastname, avatar_url, profile_type, nom')
          .inFilter('uid', missing).eq('is_main', true);
      for (final p in (pd as List)) {
        _profils[p['uid'].toString()] = _toProfileMap(Map<String, dynamic>.from(p));
      }
    }

    if (mounted) {
      setState(() {
        _membres = rows;
        _loadingMembres = false;
      });
    }
  }

  Future<void> _loadSignalements() async {
    try {
      final data = await _supa
          .from('signalements')
          .select('id, reporter_uid, target_id, target_type, raison, description, statut, created_at')
          .eq('groupe_id', widget.groupe['id'])
          .eq('statut', 'en_attente')
          .order('created_at', ascending: false);
      final rows = List<Map<String, dynamic>>.from(data as List);

      final missing = rows
          .map((s) => s['reporter_uid'].toString())
          .where((u) => !_profils.containsKey(u))
          .toSet()
          .toList();
      if (missing.isNotEmpty) {
        final pd = await _supa
            .from('user_profiles_complet')
            .select('uid, firstname, lastname, avatar_url, profile_type, nom')
            .inFilter('uid', missing).eq('is_main', true);
        for (final p in (pd as List)) {
          _profils[p['uid'].toString()] = _toProfileMap(Map<String, dynamic>.from(p));
        }
      }
      // Publications signalées (texte, photo, auteur) pour juger sur pièce.
      final ids = rows.where((r) => r['target_type'] == 'groupe_post').map((r) => r['target_id'].toString()).toSet().toList();
      if (ids.isNotEmpty) {
        try {
          final ps = await _supa.from('groupe_posts').select('id, contenu, image_url, auteur_uid, created_at').inFilter('id', ids);
          for (final p in (ps as List)) { _postsSignales[p['id'].toString()] = Map<String, dynamic>.from(p); }
        } catch (_) {}
      }
      if (mounted) setState(() { _signalements = rows; _loadingSignalements = false; });
    } catch (_) {
      if (mounted) setState(() => _loadingSignalements = false);
    }
  }

  Future<void> _traiterSignalement(String id, {bool supprimerPost = false, String? postId}) async {
    try {
      if (supprimerPost && postId != null) {
        await _supa.from('groupe_posts').delete().eq('id', postId);
        // les autres signalements du même post deviennent traités
        await _supa.from('signalements').update({
          'statut': 'traite',
          'handled_at': DateTime.now().toUtc().toIso8601String(),
          'handled_by': FirebaseAuth.instance.currentUser?.uid,
        }).eq('target_type', 'groupe_post').eq('target_id', postId);
      } else {
        await _supa.from('signalements').update({
          'statut': 'rejete',
          'handled_at': DateTime.now().toUtc().toIso8601String(),
          'handled_by': FirebaseAuth.instance.currentUser?.uid,
        }).eq('id', id);
      }
      await _loadSignalements();
      widget.onUpdated();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erreur : $e')));
      }
    }
  }

  Future<void> _saveRegles() async {
    await _supa.from('groupes').update({'regles': _regles}).eq('id', widget.groupe['id']);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Règles sauvegardées !')));
    }
  }

  Future<void> _updateMembre(String userUid, String action) async {
    switch (action) {
      case 'approve':
        await _supa.from('groupes_membres').update({'statut': 'active'})
            .eq('groupe_id', widget.groupe['id']).eq('user_uid', userUid);
        break;
      case 'promote_mod':
        await _supa.from('groupes_membres').update({'role': 'moderateur'})
            .eq('groupe_id', widget.groupe['id']).eq('user_uid', userUid);
        break;
      case 'promote_admin':
        if (!widget.isFullAdmin) return;
        await _supa.from('groupes_membres').update({'role': 'admin'})
            .eq('groupe_id', widget.groupe['id']).eq('user_uid', userUid);
        break;
      case 'demote':
        await _supa.from('groupes_membres').update({'role': 'membre'})
            .eq('groupe_id', widget.groupe['id']).eq('user_uid', userUid);
        break;
      case 'ban':
        await _supa.from('groupes_membres').update({'statut': 'banned'})
            .eq('groupe_id', widget.groupe['id']).eq('user_uid', userUid);
        break;
      case 'remove':
        await _supa.from('groupes_membres').delete()
            .eq('groupe_id', widget.groupe['id']).eq('user_uid', userUid);
        break;
    }
    await _loadMembres();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: const BoxDecoration(
          color: Color(0xFF0E2A30), borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: Column(children: [
        const SizedBox(height: 10),
        Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 12),
        const Text('Gestion du groupe',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                fontSize: 17, color: Colors.white)),
        const SizedBox(height: 8),
        TabBar(
          controller: _tabCtrl,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          indicatorColor: _tealC,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelStyle: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13),
          tabs: [
            const Tab(text: 'Membres'),
            const Tab(text: 'Demandes'),
            Tab(text: _signalements.isEmpty ? 'Signalements' : 'Signalements (${_signalements.length})'),
            if (widget.isFullAdmin) const Tab(text: 'Règles'),
            if (widget.isFullAdmin) const Tab(text: 'Photos'),
          ],
        ),
        Divider(height: 1, color: Colors.white.withValues(alpha: 0.1)),
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              _buildMembresList(actifOnly: true),
              _buildMembresList(pendingOnly: true),
              _buildSignalementsTab(),
              if (widget.isFullAdmin) _buildReglesTab(),
              if (widget.isFullAdmin) _buildPhotosTab(),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _buildSignalementsTab() {
    if (_loadingSignalements) {
      return const Center(child: CircularProgressIndicator(color: _tealC));
    }
    if (_signalements.isEmpty) {
      return Center(
        child: Text('Aucun signalement en attente',
            style: TextStyle(fontFamily: 'Galey', color: Colors.white60)),
      );
    }
    const raisonLabels = {
      'vente_interdite': '🚫 Vente / petite annonce',
      'spam': 'Spam ou publicité',
      'contenu_inapproprie': 'Contenu inapproprié',
      'maltraitance': 'Maltraitance animale',
      'faux_profil': 'Faux profil',
      'autre': 'Autre',
    };
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: _signalements.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final s = _signalements[i];
        final reporter = _profils[s['reporter_uid'].toString()];
        final postId = s['target_id'].toString();
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFEF9A9A).withValues(alpha: 0.3)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(raisonLabels[s['raison']?.toString()] ?? s['raison'].toString(),
                style: const TextStyle(
                    fontFamily: 'Galey', fontWeight: FontWeight.w700,
                    fontSize: 13, color: Color(0xFFEF9A9A))),
            if ((s['description']?.toString() ?? '').isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(s['description'].toString(),
                  style: TextStyle(
                      fontFamily: 'Galey', fontSize: 12.5,
                      color: Colors.white.withValues(alpha: 0.85))),
            ],
            if (_postsSignales[postId] != null) ...[
              const SizedBox(height: 8),
              InkWell(
                onTap: () => _voirPublication(_postsSignales[postId]!),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(10)),
                  child: Row(children: [
                    if ((_postsSignales[postId]!['image_url']?.toString() ?? '').isNotEmpty) ...[
                      ClipRRect(borderRadius: BorderRadius.circular(6),
                          child: Image.network(_postsSignales[postId]!['image_url'].toString(), width: 44, height: 44, fit: BoxFit.cover)),
                      const SizedBox(width: 10),
                    ],
                    Expanded(child: Text(
                        (_postsSignales[postId]!['contenu']?.toString() ?? '').trim().isEmpty ? 'Photo' : _postsSignales[postId]!['contenu'].toString(),
                        maxLines: 3, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.white))),
                    const SizedBox(width: 6),
                    const Text('Voir', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, color: _tealC)),
                  ]),
                ),
              ),
            ] else ...[
              const SizedBox(height: 6),
              Text('Publication déjà supprimée', style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.white.withValues(alpha: 0.5))),
            ],
            const SizedBox(height: 4),
            Text('Signalé par ${_profileName(reporter)}',
                style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.white60)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _traiterSignalement(s['id'].toString()),
                  style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: _greyC),
                      padding: const EdgeInsets.symmetric(vertical: 8)),
                  child: const Text('Ignorer',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: _greyC)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: () => _traiterSignalement(s['id'].toString(),
                      supprimerPost: true, postId: postId),
                  style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFD32F2F),
                      padding: const EdgeInsets.symmetric(vertical: 8)),
                  child: const Text('Supprimer le post',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700)),
                ),
              ),
            ]),
          ]),
        );
      },
    );
  }

  Widget _buildMembresList({bool actifOnly = false, bool pendingOnly = false}) {
    if (_loadingMembres) return const Center(child: CircularProgressIndicator(color: _tealC));
    List<Map<String, dynamic>> list;
    if (pendingOnly) {
      list = _membres.where((m) => m['statut'] == 'pending').toList();
    } else if (actifOnly) {
      list = _membres.where((m) => m['statut'] == 'active').toList();
    } else {
      list = _membres;
    }
    if (list.isEmpty) {
      return Center(child: Text(
        pendingOnly ? 'Aucune demande en attente' : 'Aucun membre',
        style: TextStyle(fontFamily: 'Galey', color: Colors.white60),
      ));
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: list.length,
      itemBuilder: (_, i) {
        final m = list[i];
        final uid = m['user_uid'].toString();
        final role = m['role'].toString();
        final statut = m['statut']?.toString() ?? 'active';
        final prof = _profils[uid];
        final photo = _profilePhoto(prof);
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
          leading: CircleAvatar(
            backgroundColor: _tealC.withValues(alpha: 0.2),
            backgroundImage: photo != null ? NetworkImage(photo) : null,
            child: photo == null
                ? const Icon(Icons.person_outline, color: _tealC, size: 20)
                : null,
          ),
          title: Text(
            _profileName(prof),
            style: const TextStyle(
                fontFamily: 'Galey', fontWeight: FontWeight.w600,
                fontSize: 13, color: Colors.white),
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Row(mainAxisSize: MainAxisSize.min, children: [
            if (role == 'admin')
              _miniBadge('Admin', _tealC),
            if (role == 'moderateur')
              _miniBadge('Modérateur', const Color(0xFFCE93D8)),
            if (statut == 'banned')
              _miniBadge('Banni', Colors.red),
          ]),
          trailing: PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, size: 18, color: Colors.white.withValues(alpha: 0.6)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            onSelected: (val) => _updateMembre(uid, val),
            itemBuilder: (_) {
              // Un modérateur ne peut pas agir sur un admin.
              final protege = role == 'admin' && !widget.isFullAdmin;
              return [
                if (statut == 'pending')
                  const PopupMenuItem(value: 'approve', child: Row(children: [Icon(Icons.check_circle_outline, size: 16, color: Colors.green), SizedBox(width: 8), Text('Approuver')])),
                if (statut == 'active' && role == 'membre')
                  const PopupMenuItem(value: 'promote_mod', child: Row(children: [Icon(Icons.shield_outlined, size: 16, color: Color(0xFF8E24AA)), SizedBox(width: 8), Text('Passer modérateur')])),
                if (statut == 'active' && role == 'moderateur' && widget.isFullAdmin)
                  const PopupMenuItem(value: 'promote_admin', child: Row(children: [Icon(Icons.star_outline, size: 16, color: Color(0xFF00838F)), SizedBox(width: 8), Text('Passer admin')])),
                if (statut == 'active' && role != 'membre' && !protege)
                  const PopupMenuItem(value: 'demote', child: Row(children: [Icon(Icons.star_border, size: 16), SizedBox(width: 8), Text('Retirer le rôle')])),
                if (!protege)
                  const PopupMenuItem(value: 'ban', child: Row(children: [Icon(Icons.block, size: 16, color: Colors.orange), SizedBox(width: 8), Text('Bannir')])),
                if (!protege)
                  const PopupMenuItem(value: 'remove', child: Row(children: [Icon(Icons.person_remove_outlined, size: 16, color: Colors.red), SizedBox(width: 8), Text('Retirer', style: TextStyle(color: Colors.red))])),
              ];
            },
          ),
        );
      },
    );
  }

  Widget _miniBadge(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        margin: const EdgeInsets.only(right: 6),
        decoration: BoxDecoration(
            color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(10)),
        child: Text(label,
            style: TextStyle(fontFamily: 'Galey', fontSize: 10, color: color, fontWeight: FontWeight.w700)),
      );

  late bool _valAdhesion = widget.groupe['validation_adhesion'] != false;
  late bool _valPublications = widget.groupe['validation_publications'] == true;

  Future<void> _majReglage(String col, bool v) async {
    try {
      await _supa.from('groupes').update({col: v}).eq('id', widget.groupe['id']);
      widget.groupe[col] = v;
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erreur : $e')));
    }
  }

  Widget _reglagesGroupe() {
    final prive = widget.groupe['prive'] == true;
    Widget ligne(String titre, String sous, bool v, ValueChanged<bool>? onChanged) => SwitchListTile.adaptive(
          value: v, onChanged: onChanged, activeColor: _tealC, dense: true,
          title: Text(titre, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13.5, color: Colors.white)),
          subtitle: Text(sous, style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.white.withValues(alpha: 0.6))),
        );
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12)),
      child: Column(children: [
        ligne('Valider les nouveaux membres',
            prive ? 'Toujours actif pour un groupe privé' : 'Tout le monde peut lire ; publier demande votre accord',
            prive || _valAdhesion,
            prive ? null : (v) { setState(() => _valAdhesion = v); _majReglage('validation_adhesion', v); }),
        ligne('Valider chaque publication', "Les publications des membres attendent votre accord avant d'être visibles",
            _valPublications, (v) { setState(() => _valPublications = v); _majReglage('validation_publications', v); }),
      ]),
    );
  }

  Widget _buildReglesTab() {
    return Column(children: [
      _reglagesGroupe(),
      Expanded(
        child: _regles.isEmpty
            ? Center(child: Text('Aucune règle définie',
                style: TextStyle(fontFamily: 'Galey', color: Colors.white60)))
            : ReorderableListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                itemCount: _regles.length,
                onReorderItem: (oldIdx, newIdx) {
                  setState(() {
                    final item = _regles.removeAt(oldIdx);
                    _regles.insert(newIdx, item);
                  });
                },
                itemBuilder: (_, i) => ListTile(
                  key: ValueKey(i),
                  leading: Container(
                    width: 28,
                    height: 28,
                    decoration: const BoxDecoration(color: _tealC, shape: BoxShape.circle),
                    child: Center(
                      child: Text('${i + 1}',
                          style: const TextStyle(
                              color: Color(0xFF071C22), fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  title: Text(_regles[i],
                      style: const TextStyle(
                          fontFamily: 'Galey', fontSize: 13, color: Colors.white)),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                    onPressed: () => setState(() => _regles.removeAt(i)),
                  ),
                ),
              ),
      ),
      // Ajouter une règle
      Container(
        padding: EdgeInsets.only(
            left: 16, right: 16, top: 8, bottom: MediaQuery.of(context).padding.bottom + 8),
        decoration: BoxDecoration(
            border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.1)))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(
              child: TextField(
                controller: _regleCtrl,
                style: const TextStyle(fontFamily: 'Galey', color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Ajouter une règle…',
                  hintStyle: TextStyle(fontFamily: 'Galey', color: Colors.white.withValues(alpha: 0.4)),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.18))),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.18))),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: _tealC, width: 1.5)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.08),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.add_circle, color: _tealC, size: 30),
              onPressed: () {
                final text = _regleCtrl.text.trim();
                if (text.isNotEmpty) {
                  setState(() {
                    _regles.add(text);
                    _regleCtrl.clear();
                  });
                }
              },
            ),
          ]),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saveRegles,
              style: FilledButton.styleFrom(
                  backgroundColor: _tealC,
                  padding: const EdgeInsets.symmetric(vertical: 12)),
              child: const Text('Sauvegarder les règles',
                  style: TextStyle(
                      fontFamily: 'Galey', fontWeight: FontWeight.w700,
                      color: Color(0xFF071C22))),
            ),
          ),
        ]),
      ),
    ]);
  }

  Widget _buildPhotosTab() {
    final currentAvatar = widget.groupe['avatar_url']?.toString();
    final currentBanner = widget.groupe['photo_cover_url']?.toString();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Photo de profil du groupe
        const Text('Photo de profil',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                fontSize: 14, color: Colors.white)),
        const SizedBox(height: 12),
        Row(children: [
          // Avatar actuel ou sélectionné
          CircleAvatar(
            radius: 40,
            backgroundColor: _tealC.withValues(alpha: 0.2),
            backgroundImage: _avatarFile != null
                ? FileImage(_avatarFile!) as ImageProvider
                : (currentAvatar != null ? NetworkImage(currentAvatar) : null),
            child: (_avatarFile == null && currentAvatar == null)
                ? const Icon(Icons.group_rounded, size: 36, color: _tealC)
                : null,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Photo carrée, visible sur la carte du groupe',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.white60)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _uploadingAvatar ? null : () => _pickAndUpload(isAvatar: true),
                icon: _uploadingAvatar
                    ? const SizedBox(width: 14, height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: _tealC))
                    : const Icon(Icons.photo_camera_outlined, size: 18, color: _tealC),
                label: Text(_uploadingAvatar ? 'Upload…' : 'Changer la photo',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: _tealC)),
                style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: _tealC),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8)),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: 28),

        // Bannière
        const Text('Bannière',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                fontSize: 14, color: Colors.white)),
        const SizedBox(height: 12),
        GestureDetector(
          onTap: _uploadingBanner ? null : () => _pickAndUpload(isAvatar: false),
          child: Container(
            height: 130,
            width: double.infinity,
            decoration: BoxDecoration(
              color: _tealC.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _tealC.withValues(alpha: 0.35), width: 1.5),
            ),
            clipBehavior: Clip.hardEdge,
            child: _uploadingBanner
                ? const Center(child: CircularProgressIndicator(color: _tealC))
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      if (_bannerFile != null)
                        Image.file(_bannerFile!, fit: BoxFit.cover)
                      else if (currentBanner != null)
                        Image.network(currentBanner, fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          decoration: BoxDecoration(
                              color: Colors.black38, borderRadius: BorderRadius.circular(20)),
                          child: const Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.photo_outlined, color: Colors.white, size: 18),
                            SizedBox(width: 6),
                            Text('Changer la bannière',
                                style: TextStyle(fontFamily: 'Galey', color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
                          ]),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Text('Image panoramique affichée en haut de la page du groupe',
            style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.white60)),
      ]),
    );
  }
}
