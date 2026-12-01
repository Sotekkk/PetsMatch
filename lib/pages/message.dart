import 'dart:async';
import 'dart:ui';
import 'package:PetsMatch/services/blocages_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:PetsMatch/main.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/utils/messaging_helper.dart';
import 'package:PetsMatch/pages/settings/utilisateurs_bloques_page.dart';
import 'chatScreen.dart';
import 'package:PetsMatch/utils/user_lookup.dart';

class MessagePage extends StatefulWidget {
  const MessagePage({super.key});
  @override
  _MessagePageState createState() => _MessagePageState();
}

// ── Catégories ───────────────────────────────────────────────────────────────

const _catKeys = <String?>[null, '__petfriends__', '__pro__', '__archived__'];
const _catLabels = ['Tous', 'PetFriends', 'Professionnel', 'Archivés'];
const _catEmojis = ['💬', '🐾', '💼', '📦'];

const _petfriendsCategories = {null, 'animaux-perdus', 'communaute'};
const _proCategories = {'annonces', 'contact-elevage', 'service-professionnel'};

const _catBadgeColor = {
  'animaux-perdus':        Color(0xFFFED7AA),
  'annonces':              Color(0xFFDBEAFE),
  'communaute':            Color(0xFFD1FAE5),
  'contact-elevage':       Color(0xFFCCEBF2),
  'service-professionnel': Color(0xFFEDE9FE),
};
const _catBadgeText = {
  'animaux-perdus':        Color(0xFFC2410C),
  'annonces':              Color(0xFF1D4ED8),
  'communaute':            Color(0xFF166534),
  'contact-elevage':       Color(0xFF0C5C6C),
  'service-professionnel': Color(0xFF6B21A8),
};
const _catBadgeLabel = {
  'animaux-perdus':        '🐾 Perdus',
  'annonces':              '📢 Annonces',
  'communaute':            '🌿 Communauté',
  'contact-elevage':       '🏡 Élevage',
  'service-professionnel': '🔧 Service',
};

const _teal   = Color(0xFF0C5C6C);
const _green  = Color(0xFF6E9E57);
const _darkBg = Color(0xFF071C22);
const _bgGrad = LinearGradient(
  begin: Alignment.topCenter, end: Alignment.bottomCenter,
  colors: [Color(0xFF071C22), Color(0xFF0C3535), Color(0xFF0C3520)],
  stops: [0.0, 0.5, 1.0],
);

// ── Page ─────────────────────────────────────────────────────────────────────

class _MessagePageState extends State<MessagePage> {
  static final _supa = Supabase.instance.client;
  String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  final _searchCtrl = TextEditingController();
  String _searchText = '';
  int _catIndex = 0;

  final Map<String, Map<String, String?>> _userCache = {};
  List<String> _blockedUsers = [];
  List<Map<String, dynamic>> _convs = [];
  bool _loading = true;
  RealtimeChannel? _channel;

  String get _currentProfileType {
    if (User_Info.catPro.isNotEmpty) return User_Info.catPro;
    if (User_Info.isAssociation) return 'association';
    if (User_Info.isElevage) return 'eleveur';
    return 'particulier';
  }

  static bool _purgeRanThisSession = false;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(() => setState(() => _searchText = _searchCtrl.text.toLowerCase()));
    _loadBlockedUsers();
    _loadConversations();
    _subscribeRealtime();
    if (!_purgeRanThisSession) {
      _purgeRanThisSession = true;
      _autoPurge();
    }
  }

  @override
  void dispose() {
    _channel?.unsubscribe();
    _searchCtrl.dispose();
    super.dispose();
  }

  // ── Données ─────────────────────────────────────────────────────────────────

  Future<void> _loadBlockedUsers() async {
    final ids = await Blocages.mesBloques();
    if (mounted) setState(() => _blockedUsers = ids.toList());
  }

  // Rechercher un utilisateur PetsMatch pour démarrer une nouvelle
  // conversation (aucune conversation n'existe forcément déjà avec lui) —
  // ouvre/crée la conversation via MessagingHelper puis navigue dessus.
  Future<void> _openNewMessageSheet() async {
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => const _NewMessageSearchSheet(),
    );
    if (result == null || !mounted) return;
    final otherUid = result['uid'] as String;
    try {
      final conversationId = await MessagingHelper.openOrCreateConversation(
        otherUid: otherUid,
        myProfileId: User_Info.activeProfileId.isNotEmpty ? User_Info.activeProfileId : null,
        otherProfileId: result['profileId']?.toString(),
      );
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => ChatScreen(conversationId: conversationId, eleveurId: otherUid),
      ));
      _loadConversations();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur : $e'), backgroundColor: Colors.red));
    }
  }

  Future<void> _loadConversations() async {
    if (_uid.isEmpty) return;
    setState(() => _loading = true);
    try {
      final rows = await _supa
          .from('conversations')
          .select()
          .filter('participants', 'cs', '["$_uid"]')
          .order('updated_at', ascending: false);

      final all = List<Map<String, dynamic>>.from(rows as List);
      // pid vide = profil principal (particulier) actif : voit tout, y compris
      // les conversations sans tag de profil. Un profil secondaire (véto, etc.)
      // ne doit voir QUE ses conversations taguées — les conversations sans tag
      // proviennent du profil principal (contact direct, flux qui ne taguent pas
      // encore le profil) et ne doivent jamais apparaître ailleurs, sinon elles
      // fuitent dans toutes les boîtes de réception du compte (bug constaté :
      // messages du profil particulier visibles dans la messagerie du véto).
      final filtered = all.where(MessagingHelper.visiblePourProfilActif).toList();

      if (mounted) setState(() {
        _convs = filtered;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _subscribeRealtime() {
    final pid = User_Info.activeProfileId;
    _channel = _supa.channel('msg_list_${_uid}_$pid')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'conversations',
          callback: (_) => _loadConversations(),
        )
        .subscribe();
  }

  // ── Actions ──────────────────────────────────────────────────────────────────

  Future<void> _togglePin(String id, bool current) async {
    final pin = Map<String, dynamic>.from(
        await _getJsonb(id, 'pinned_for'));
    pin[_uid] = !current;
    await _supa.from('conversations').update({'pinned_for': pin}).eq('id', id);
    _loadConversations();
  }

  Future<void> _toggleArchive(String id, bool current) async {
    final arc = Map<String, dynamic>.from(await _getJsonb(id, 'archived_for'));
    arc[_uid] = !current;
    await _supa.from('conversations').update({'archived_for': arc}).eq('id', id);
    _loadConversations();
  }

  Future<void> _toggleMute(String id, bool current) async {
    final muted = Map<String, dynamic>.from(await _getJsonb(id, 'muted_for'));
    final until = current ? 0 : DateTime.now().add(const Duration(hours: 8)).millisecondsSinceEpoch;
    muted[_uid] = until;
    await _supa.from('conversations').update({'muted_for': muted}).eq('id', id);
    _loadConversations();
  }

  Future<void> _blockUser(String otherId) async {
    try {
      await Blocages.bloquer(otherId);
      if (!mounted) return;
      setState(() { if (!_blockedUsers.contains(otherId)) _blockedUsers.add(otherId); });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Utilisateur bloqué.')));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Blocage impossible, réessayez.')));
      }
    }
  }

  Future<void> _delete(String id) async {
    final del = Map<String, dynamic>.from(await _getJsonb(id, 'deleted_for'));
    del[_uid] = true;
    await _supa.from('conversations').update({'deleted_for': del}).eq('id', id);
    _loadConversations();
  }

  // Purge automatique via RPC Supabase (SECURITY DEFINER → bypass RLS).
  // Puis nettoyage Storage des images supprimées.
  Future<void> _autoPurge() async {
    if (_uid.isEmpty) return;
    final cutoff = DateTime.now().toUtc().subtract(const Duration(days: 90));
    try {
      // 1. Récupère les image_url à nettoyer avant suppression
      final convRows = await _supa
          .from('conversations')
          .select('id, updated_at')
          .filter('participants', 'cs', '["$_uid"]');

      final expiredIds = <String>[];
      final activeIds  = <String>[];
      for (final conv in convRows as List) {
        // Archive protection : si la colonne archived_for existe dans _convs déjà chargée, on s'en sert
        final cached = _convs.firstWhere(
          (c) => c['id']?.toString() == conv['id']?.toString(),
          orElse: () => {},
        );
        final archivedFor = (cached['archived_for'] as Map?) ?? {};
        if (archivedFor[_uid] == true) continue;

        final updatedAt = DateTime.tryParse(conv['updated_at']?.toString() ?? '')?.toUtc();
        if (updatedAt == null) continue;
        if (updatedAt.isBefore(cutoff)) {
          expiredIds.add(conv['id'].toString());
        } else {
          activeIds.add(conv['id'].toString());
        }
      }

      // 2. Collecte les URLs images avant suppression (pour nettoyage Storage)
      final allTargetIds = [...expiredIds, ...activeIds];
      List imgRows = [];
      if (allTargetIds.isNotEmpty) {
        final q = _supa.from('messages').select('image_url, conversation_id, created_at')
            .inFilter('conversation_id', allTargetIds)
            .eq('msg_type', 'image')
            .not('image_url', 'is', null);
        imgRows = await q;
      }

      // 3. Appel RPC avec les IDs déjà filtrés côté Flutter (pas de référence à archived_for en SQL)
      await _supa.rpc('purge_old_messages', params: {
        'p_expired_conv_ids': expiredIds,
        'p_active_conv_ids':  activeIds,
        'p_cutoff':           cutoff.toIso8601String(),
      });

      // 4. Nettoie Storage : images des conv expirées + vieux msgs des conv actives
      final toCleanUrls = (imgRows).where((r) {
        final convId    = r['conversation_id']?.toString() ?? '';
        final createdAt = DateTime.tryParse(r['created_at']?.toString() ?? '')?.toUtc();
        if (expiredIds.contains(convId)) return true;
        if (activeIds.contains(convId) && createdAt != null && createdAt.isBefore(cutoff)) return true;
        return false;
      }).map((r) => r['image_url'] as String?).whereType<String>().toList();

      await _cleanStorageUrls(toCleanUrls);

      if (mounted) _loadConversations();
    } catch (e) {
      debugPrint('[autoPurge] erreur: $e');
    }
  }

  Future<void> _cleanStorageUrls(List<String> urls) async {
    for (final url in urls) {
      if (url.isEmpty) continue;
      try {
        final segments = Uri.parse(url).pathSegments;
        final idx = segments.indexOf('media');
        if (idx >= 0 && idx < segments.length - 1) {
          await _supa.storage.from('media').remove([segments.sublist(idx + 1).join('/')]);
        }
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> _getJsonb(String convId, String col) async {
    final row = await _supa.from('conversations')
        .select(col).eq('id', convId).maybeSingle();
    return Map<String, dynamic>.from((row?[col] as Map?) ?? {});
  }

  // ── Bottom sheet options ─────────────────────────────────────────────────────

  void _showOptions(BuildContext ctx, String id, String otherId, Map<String, dynamic> data) {
    final isPinned  = (data['pinned_for']  as Map?)?[_uid] == true;
    final isArchived = (data['archived_for'] as Map?)?[_uid] == true;
    final mutedUntil = ((data['muted_for'] as Map?)?[_uid] as int?) ?? 0;
    final isMuted   = mutedUntil > DateTime.now().millisecondsSinceEpoch;

    showModalBottomSheet(
      context: ctx,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 36, height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 12),
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2))),
            _Option(icon: isPinned ? Icons.push_pin : Icons.push_pin_outlined,
              label: isPinned ? 'Désépingler' : 'Épingler', color: _teal,
              onTap: () async { Navigator.pop(ctx); await _togglePin(id, isPinned); }),
            _Option(icon: isArchived ? Icons.unarchive_outlined : Icons.archive_outlined,
              label: isArchived ? 'Désarchiver' : 'Archiver (conserve indéfiniment)', color: Colors.blueGrey,
              onTap: () async { Navigator.pop(ctx); await _toggleArchive(id, isArchived); }),
            _Option(icon: isMuted ? Icons.notifications_outlined : Icons.notifications_off_outlined,
              label: isMuted ? 'Réactiver les notifications' : 'Mettre en sourdine (8h)',
              color: Colors.orange.shade700,
              onTap: () async { Navigator.pop(ctx); await _toggleMute(id, isMuted); }),
            _Option(icon: Icons.block_outlined, label: 'Bloquer cet utilisateur',
              color: Colors.red.shade700,
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await _confirm(ctx, 'Bloquer cet utilisateur', 'Vous ne recevrez plus de messages de cet utilisateur.');
                if (ok) await _blockUser(otherId);
              }),
            const Divider(height: 1, indent: 20, endIndent: 20),
            _Option(icon: Icons.delete_outline, label: 'Supprimer la conversation',
              color: Colors.red,
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await _confirm(ctx, 'Supprimer la conversation',
                    "Cette conversation sera supprimée de votre liste. L'autre participant peut toujours y accéder.\n\nRappel : les conversations non archivées sont supprimées automatiquement après 3 mois.");
                if (ok) await _delete(id);
              }),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Future<bool> _confirm(BuildContext ctx, String title, String body) async {
    return await showDialog<bool>(
      context: ctx,
      builder: (d) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
        content: Text(body, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          TextButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(title.startsWith('Suppr') ? 'Supprimer' : 'Confirmer',
                style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    ) ?? false;
  }

  // ── User info ─────────────────────────────────────────────────────────────────

  /// Nom affiché de l'autre côté d'UNE conversation : mémorisé par
  /// conversation (une même personne peut écrire en particulier et en pro —
  /// chaque conversation garde le nom du profil concerné).
  Future<Map<String, String?>> _userInfo(String uid, {Map<String, dynamic>? cached, String? convId}) async {
    final cle = '${convId ?? ''}:$uid';
    if (_userCache.containsKey(cle)) return _userCache[cle]!;
    if (uid.isEmpty) return {'name': 'Utilisateur inconnu', 'photo': null};
    if (cached != null) {
      final name = (cached['name'] as String?) ?? '';
      _userCache[cle] = {'name': name.isEmpty ? 'Utilisateur' : name, 'photo': cached['photo'] as String?};
      return _userCache[cle]!;
    }
    try {
      final d = await MessagingHelper.getDisplayInfo(uid);
      _userCache[cle] = {'name': d['name'] as String, 'photo': d['photo'] as String?};
    } catch (_) {
      _userCache[cle] = {'name': 'Utilisateur inconnu', 'photo': null};
    }
    return _userCache[cle]!;
  }

  String _fmtIso(String? iso) {
    if (iso == null) return '';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final now = DateTime.now();
    if (dt.day == now.day && dt.month == now.month && dt.year == now.year) return DateFormat('HH:mm').format(dt);
    if (now.difference(dt).inDays < 7) return DateFormat('EEE', 'fr_FR').format(dt);
    return DateFormat('dd/MM').format(dt);
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _darkBg,
      body: Stack(children: [
        // Fond dégradé
        Positioned.fill(child: Container(decoration: const BoxDecoration(gradient: _bgGrad))),

        SafeArea(child: Column(children: [
          // ── Header ───────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
            child: Row(children: [
              const Expanded(
                child: Text('Messages',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                      fontSize: 24, color: Colors.white)),
              ),
              if (_catIndex == 1) ...[
                _glassBtn(Icons.group_add_rounded, _createGroupe),
                const SizedBox(width: 8),
              ],
              _glassBtn(Icons.edit_rounded, _openNewMessageSheet),
            ]),
          ),

          // ── Recherche glass ──────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                  ),
                  child: TextField(
                    controller: _searchCtrl,
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: Colors.white),
                    decoration: InputDecoration(
                      prefixIcon: Icon(Icons.search, color: Colors.white.withValues(alpha: 0.6), size: 20),
                      hintText: 'Rechercher une conversation…',
                      hintStyle: TextStyle(fontFamily: 'Galey', fontSize: 13,
                          color: Colors.white.withValues(alpha: 0.4)),
                      contentPadding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // ── Filtres pills ─────────────────────────────────────────
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _catKeys.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final active = _catIndex == i;
                return GestureDetector(
                  onTap: () => setState(() => _catIndex = i),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(
                          gradient: active
                              ? const LinearGradient(colors: [_teal, _green])
                              : null,
                          color: active ? null : Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                              color: active ? Colors.transparent : Colors.white.withValues(alpha: 0.20)),
                          boxShadow: active
                              ? [BoxShadow(color: _teal.withValues(alpha: 0.4), blurRadius: 10, offset: const Offset(0, 3))]
                              : null,
                        ),
                        child: Text(_catLabels[i],
                          style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                              color: active ? Colors.white : Colors.white.withValues(alpha: 0.65))),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),

          // ── Liste ────────────────────────────────────────────────
          // Conversations masquées parce que l'autre personne est bloquée : signalées,
          // sinon elles semblent avoir disparu (ce profil uniquement).
          if (!_loading && _nbMasquees > 0)
            TextButton(
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const UtilisatesBloquesPage()));
                await _loadBlockedUsers();
                await _loadConversations();
              },
              child: Text('$_nbMasquees conversation${_nbMasquees > 1 ? 's' : ''} masquée${_nbMasquees > 1 ? 's' : ''} (utilisateur bloqué) — Gérer',
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.white70, decoration: TextDecoration.underline, decorationColor: Colors.white70)),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: _green))
                : _buildList(),
          ),
        ])),
      ]),
    );
  }

  Widget _glassBtn(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
            ),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
        ),
      ),
    );
  }

  Future<void> _createGroupe() async {
    final uid = _uid;
    if (uid.isEmpty) return;

    // Amis = follows mutuels (par uid, suffisant pour la création de groupe)
    final results = await Future.wait([
      _supa.from('follows').select('following_uid').eq('follower_uid', uid),
      _supa.from('follows').select('follower_uid').eq('following_uid', uid),
    ]);
    final iFollow  = {for (final r in results[0] as List) r['following_uid'] as String};
    final followMe = {for (final r in results[1] as List) r['follower_uid']  as String};
    final friendUids = iFollow.intersection(followMe).toList();

    List<Map<String, dynamic>> allUsers = [];
    if (friendUids.isNotEmpty) {
      final rows = await _supa.from('user_profiles_complet')
          .select('uid, firstname, lastname, nom, avatar_url, profile_type')
          .inFilter('uid', friendUids).eq('is_main', true);
      allUsers = (rows as List).cast<Map<String, dynamic>>();
    }

    if (!mounted) return;

    final nomCtrl = TextEditingController();
    final searchCtrl = TextEditingController();
    final selectedUids = <String>{};

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final q = searchCtrl.text.trim().toLowerCase();
          final candidates = q.isEmpty
              ? allUsers
              : allUsers.where((u) {
                  final n = '${u['firstname'] ?? ''} ${u['lastname'] ?? ''}'.toLowerCase();
                  return n.contains(q);
                }).toList();
          return DraggableScrollableSheet(
            initialChildSize: 0.75, maxChildSize: 0.95, minChildSize: 0.5, expand: false,
            builder: (_, sc) => Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Center(child: Container(width: 40, height: 4,
                    decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
                const SizedBox(height: 16),
                const Text('Nouveau groupe',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18)),
                const SizedBox(height: 14),
                TextField(
                  controller: nomCtrl,
                  style: const TextStyle(fontFamily: 'Galey'),
                  decoration: InputDecoration(
                    labelText: 'Nom du groupe',
                    labelStyle: const TextStyle(fontFamily: 'Galey'),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                ),
                const SizedBox(height: 14),
                Text('Ajouter des amis (${selectedUids.length})',
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 14)),
                const SizedBox(height: 8),
                TextField(
                  controller: searchCtrl,
                  onChanged: (_) => setModal(() {}),
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Rechercher parmi vos amis…',
                    hintStyle: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey),
                    prefixIcon: const Icon(Icons.search, size: 18, color: _teal),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                ),
                const SizedBox(height: 8),
                if (allUsers.isEmpty)
                  Expanded(child: Center(child: Text('Vous n\'avez pas encore d\'amis.\nSuivez quelqu\'un et attendez qu\'il vous suive en retour.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontFamily: 'Galey', color: Colors.grey.shade600, fontSize: 14))))
                else
                  Expanded(
                    child: candidates.isEmpty
                        ? const Center(child: Text('Aucun résultat', style: TextStyle(fontFamily: 'Galey', color: Colors.grey)))
                        : ListView.builder(
                            controller: sc,
                            itemCount: candidates.length,
                            itemBuilder: (_, i) {
                              final u = candidates[i];
                              final uUid = u['uid'].toString();
                              final sel = selectedUids.contains(uUid);
                              final photo = (u['avatar_url'] as String?) ?? '';
                              final name = '${u['firstname'] ?? ''} ${u['lastname'] ?? ''}'.trim();
                              return CheckboxListTile(
                                value: sel, activeColor: _teal,
                                onChanged: (_) => setModal(() {
                                  if (sel) selectedUids.remove(uUid); else selectedUids.add(uUid);
                                }),
                                title: Text(name.isEmpty ? 'Utilisateur' : name,
                                    style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
                                secondary: CircleAvatar(
                                  radius: 20,
                                  backgroundColor: const Color(0xFFD4E6CD),
                                  backgroundImage: photo.isNotEmpty ? CachedNetworkImageProvider(photo) : null,
                                  child: photo.isEmpty ? const Icon(Icons.person, color: Colors.white, size: 18) : null,
                                ),
                              );
                            },
                          ),
                  ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: _teal,
                        padding: const EdgeInsets.symmetric(vertical: 14)),
                    onPressed: selectedUids.isEmpty ? null : () async {
                      final nom = nomCtrl.text.trim();
                      if (nom.isEmpty) return;
                      final members = [uid, ...selectedUids];
                      final myData = await _supa.from('user_profiles_complet')
                          .select('firstname, lastname').eq('uid', uid).eq('is_main', true).maybeSingle();
                      final myName = '${myData?['firstname'] ?? ''} ${myData?['lastname'] ?? ''}'.trim();
                      final unread = {for (final u in members) u: 0};
                      final Map<String, dynamic> participantsInfo = {
                        uid: {'name': myName.isEmpty ? 'Moi' : myName},
                      };
                      if (selectedUids.isNotEmpty) {
                        final others = await _supa.from('user_profiles_complet')
                            .select('uid, firstname, lastname, avatar_url')
                            .inFilter('uid', selectedUids.toList()).eq('is_main', true);
                        for (final o in others as List) {
                          final oName = '${o['firstname'] ?? ''} ${o['lastname'] ?? ''}'.trim();
                          participantsInfo[o['uid'].toString()] = {
                            'name': oName.isEmpty ? 'Utilisateur' : oName,
                            if ((o['avatar_url'] as String?)?.isNotEmpty == true) 'photo': o['avatar_url'],
                          };
                        }
                      }
                      await _supa.from('conversations').insert({
                        'type': 'groupe',
                        'nom': nom,
                        'participants': members,
                        'participant_ids': members.join(','),
                        'created_by': uid,
                        'participants_info': participantsInfo,
                        'last_message': '',
                        'unread_count': unread,
                        'updated_at': DateTime.now().toUtc().toIso8601String(),
                      });
                      if (ctx.mounted) Navigator.pop(ctx);
                      _loadConversations();
                    },
                    child: const Text('Créer le groupe',
                        style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }

  int get _nbMasquees {
    final uid = _uid;
    return _convs.where((c) =>
        (c['deleted_for'] as Map?)?[uid] != true && (c['archived_for'] as Map?)?[uid] != true
        && (c['participants'] as List? ?? []).any((p) => p != uid && _blockedUsers.contains(p))).length;
  }

  Widget _buildList() {
    final uid = _uid;
    final activeCat = _catKeys[_catIndex];

    var filtered = _convs.where((data) {
      // Supprimé
      if ((data['deleted_for'] as Map?)?[uid] == true) return false;

      final type = data['type']?.toString() ?? 'direct';
      final isGroupe = type == 'groupe';

      // Groupes : seulement dans l'onglet PetFriends
      if (isGroupe && activeCat != '__petfriends__') return false;

      // Filtre profil (V2) — groupes PetFriends passent directement (pas de pro/consumer pid)
      if (!isGroupe && !MessagingHelper.visiblePourProfilActif(data)) return false;

      // Bloqués
      final others = (data['participants'] as List? ?? []).where((p) => p != uid);
      if (others.any((p) => _blockedUsers.contains(p))) return false;

      // Archive
      final isArchived = (data['archived_for'] as Map?)?[uid] == true;
      if (activeCat == '__archived__') return isArchived;
      if (isArchived) return false;

      // Catégorie
      final convCat = data['categorie']?.toString();
      if (activeCat == '__petfriends__') {
        if (!_petfriendsCategories.contains(convCat)) return false;
      } else if (activeCat == '__pro__') {
        if (!_proCategories.contains(convCat)) return false;
      } else if (activeCat != null) {
        if (convCat != activeCat) return false;
      }

      return true;
    }).toList();

    // Tri : épinglées en premier, puis updated_at desc
    filtered.sort((a, b) {
      final ap = (a['pinned_for'] as Map?)?[uid] == true;
      final bp = (b['pinned_for'] as Map?)?[uid] == true;
      if (ap && !bp) return -1;
      if (!ap && bp) return 1;
      final at = DateTime.tryParse(a['updated_at']?.toString() ?? '')?.millisecondsSinceEpoch ?? 0;
      final bt = DateTime.tryParse(b['updated_at']?.toString() ?? '')?.millisecondsSinceEpoch ?? 0;
      return bt.compareTo(at);
    });

    if (filtered.isEmpty) {
      return _EmptyState(emoji: _catEmojis[_catIndex], label: 'Aucune conversation');
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: filtered.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final data = filtered[i];
        final id  = data['id'].toString();
        final cat = data['categorie']?.toString();
        final isPinned   = (data['pinned_for']  as Map?)?[uid] == true;
        final mutedUntil = ((data['muted_for'] as Map?)?[uid] as int?) ?? 0;
        final isMuted    = mutedUntil > DateTime.now().millisecondsSinceEpoch;

        final lastMsg = data['last_message']?.toString() ?? '';
        final updatedAt = data['updated_at']?.toString();
        final unreadMap = data['unread_count'] as Map? ?? {};
        final updatedAtDt = DateTime.tryParse(updatedAt ?? '');
        final daysOld = updatedAtDt != null ? DateTime.now().difference(updatedAtDt).inDays : 0;
        final daysLeft = 90 - daysOld;
        final isExpiringSoon = activeCat != '__archived__' && daysOld >= 60 && daysOld < 90;
        final unread  = (unreadMap[uid] as int?) ?? 0;
        final shown   = isMuted ? 0 : unread;
        final msgStreak = (data['msg_streak_count'] as num?)?.toInt() ?? 0;

        final participants = (data['participants'] as List? ?? [])
            .where((p) => p.toString() != uid).toList();
        if (participants.isEmpty) return const SizedBox.shrink();
        // ── Groupes ────────────────────────────────────────────────────
        final type = data['type']?.toString() ?? 'direct';
        if (type == 'groupe') {
          final groupName = data['nom']?.toString() ?? 'Groupe';
          final memberCount = (data['participants'] as List? ?? []).length;
          if (_searchText.isNotEmpty && !groupName.toLowerCase().contains(_searchText)) {
            return const SizedBox.shrink();
          }
          return GestureDetector(
            onLongPress: () => _showOptions(context, id, uid, data),
            onTap: () {
              Navigator.push(context, MaterialPageRoute(
                builder: (_) => ChatScreen(conversationId: id, eleveurId: uid, groupName: groupName),
              )).then((_) async {
                final unread2 = Map<String, dynamic>.from(unreadMap);
                unread2[uid] = 0;
                await _supa.from('conversations').update({'unread_count': unread2}).eq('id', id);
                MessagingHelper.signalerLecture();
              });
            },
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isPinned ? const Color(0xFFF0F9F5) : Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: isPinned ? Border.all(color: _green.withValues(alpha: 0.35)) : null,
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 8, offset: const Offset(0, 2))],
              ),
              child: Row(children: [
                Stack(children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: const Color(0xFF0C5C6C),
                    child: const Icon(Icons.group_rounded, color: Colors.white, size: 26),
                  ),
                  if (shown > 0)
                    Positioned(right: 0, top: 0,
                      child: Container(width: 14, height: 14,
                        decoration: const BoxDecoration(color: _green, shape: BoxShape.circle))),
                ]),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    if (isPinned) ...[const Icon(Icons.push_pin, size: 12, color: _green), const SizedBox(width: 3)],
                    Expanded(child: Text(groupName, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'Galey',
                          fontWeight: shown > 0 ? FontWeight.w700 : FontWeight.w600,
                          fontSize: 14, color: Colors.black87))),
                    if (updatedAt != null) Text(_fmtIso(updatedAt),
                      style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                          color: shown > 0 ? _teal : Colors.grey.shade500,
                          fontWeight: shown > 0 ? FontWeight.w700 : FontWeight.normal)),
                  ]),
                  const SizedBox(height: 3),
                  Row(children: [
                    Expanded(child: Text(lastMsg.isEmpty ? '$memberCount membres' : lastMsg,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                          color: shown > 0 ? Colors.black87 : Colors.grey.shade500,
                          fontWeight: shown > 0 ? FontWeight.w600 : FontWeight.normal))),
                    if (shown > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(color: _teal, borderRadius: BorderRadius.circular(10)),
                        child: Text(shown > 9 ? '9+' : '$shown',
                          style: const TextStyle(fontFamily: 'Galey', color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                  ]),
                ])),
              ]),
            ),
          );
        }

        final otherId = participants[0].toString();

        final pInfoMap = data['participants_info'] as Map?;
        final cached = pInfoMap?[otherId] as Map<String, dynamic>?;

        if (_searchText.isNotEmpty) {
          final name = (cached?['name'] as String? ?? '').toLowerCase();
          if (!name.contains(_searchText)) return const SizedBox.shrink();
        }

        return FutureBuilder<Map<String, String?>>(
          future: _userInfo(otherId, cached: cached, convId: data['id']?.toString()),
          builder: (context, userSnap) {
            if (!userSnap.hasData) return const SizedBox.shrink();
            final info = userSnap.data!;
            final name = info['name'] ?? 'Inconnu';

            if (_searchText.isNotEmpty && !name.toLowerCase().contains(_searchText)) {
              return const SizedBox.shrink();
            }

            return GestureDetector(
              onLongPress: () => _showOptions(context, id, otherId, data),
              onTap: () {
                Navigator.push(context, MaterialPageRoute(
                  builder: (_) => ChatScreen(conversationId: id, eleveurId: otherId),
                )).then((_) async {
                  final unread2 = Map<String, dynamic>.from(unreadMap);
                  unread2[uid] = 0;
                  await _supa.from('conversations').update({'unread_count': unread2}).eq('id', id);
                MessagingHelper.signalerLecture();
                });
              },
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isPinned ? const Color(0xFFF0F9F5) : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: isPinned ? Border.all(color: _green.withValues(alpha: 0.35)) : null,
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 8, offset: const Offset(0, 2))],
                ),
                child: Row(children: [
                  Stack(children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: const Color(0xFFD4E6CD),
                      backgroundImage: info['photo'] != null ? CachedNetworkImageProvider(info['photo']!) : null,
                      child: info['photo'] == null ? const Icon(Icons.person, color: Colors.white, size: 26) : null,
                    ),
                    if (shown > 0)
                      Positioned(right: 0, top: 0,
                        child: Container(width: 14, height: 14,
                          decoration: const BoxDecoration(color: _green, shape: BoxShape.circle))),
                  ]),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      if (isPinned) ...[
                        const Icon(Icons.push_pin, size: 12, color: _green),
                        const SizedBox(width: 3),
                      ],
                      Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontFamily: 'Galey',
                            fontWeight: shown > 0 ? FontWeight.w700 : FontWeight.w600,
                            fontSize: 14, color: Colors.black87))),
                      if (isMuted) ...[const SizedBox(width: 4), const Icon(Icons.notifications_off, size: 12, color: Colors.grey)],
                      if (updatedAt != null) Text(_fmtIso(updatedAt),
                        style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                            color: shown > 0 ? _teal : Colors.grey.shade500,
                            fontWeight: shown > 0 ? FontWeight.w700 : FontWeight.normal)),
                    ]),
                    const SizedBox(height: 3),
                    Row(children: [
                      Expanded(child: Text(
                        lastMsg,
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                            color: shown > 0 ? Colors.black87 : Colors.grey.shade500,
                            fontWeight: shown > 0 ? FontWeight.w600 : FontWeight.normal))),
                      if (shown > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(color: _teal, borderRadius: BorderRadius.circular(10)),
                          child: Text(shown > 9 ? '9+' : '$shown',
                            style: const TextStyle(fontFamily: 'Galey', color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                        )
                      else if (msgStreak > 0)
                        Text('$msgStreak🔥',
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 12,
                              color: Colors.black87, fontWeight: FontWeight.w600)),
                    ]),
                    if (cat != null && _catBadgeLabel.containsKey(cat)) ...[
                      const SizedBox(height: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(color: _catBadgeColor[cat], borderRadius: BorderRadius.circular(8)),
                        child: Text(_catBadgeLabel[cat]!,
                          style: TextStyle(fontFamily: 'Galey', fontSize: 10,
                              color: _catBadgeText[cat], fontWeight: FontWeight.w600)),
                      ),
                    ],
                    if (isExpiringSoon) ...[
                      const SizedBox(height: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.orange.shade200),
                        ),
                        child: Text(
                          '⏳ Supprimée dans ${daysLeft}j sans activité · Archiver pour conserver',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 10,
                              color: Colors.orange.shade800, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ])),
                ]),
              ),
            );
          },
        );
      },
    );
  }
}

// ── Recherche d'un contact PetsMatch (Nouveau message) ─────────────────────────
// Même logique que la recherche de contact urgence côté particulier
// (animal_fiche_particulier.dart) : nom/prénom/nom d'élevage, suggestions
// live dès 2 caractères.
class _NewMessageSearchSheet extends StatefulWidget {
  const _NewMessageSearchSheet();
  @override
  State<_NewMessageSearchSheet> createState() => _NewMessageSearchSheetState();
}

class _NewMessageSearchSheetState extends State<_NewMessageSearchSheet> {
  final _supa = Supabase.instance.client;
  final _searchCtrl = TextEditingController();
  bool _searching = false;
  bool _searchDone = false;
  List<Map<String, dynamic>> _results = [];
  Timer? _debounce;

  String get _myUid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String q) {
    _debounce?.cancel();
    if (q.trim().length < 2) {
      setState(() { _results = []; _searchDone = false; });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), _search);
  }

  Future<void> _search() async {
    final q = _searchCtrl.text.trim();
    if (q.isEmpty) return;
    setState(() { _searching = true; _searchDone = false; _results = []; });
    try {
      List<Map<String, dynamic>> rows;
      if (q.contains('@')) {
        final userRow = await trouverUtilisateurParEmail(q.toLowerCase());
        if (userRow == null) {
          rows = [];
        } else {
          // Tous les profils de la personne : on choisit celui à qui écrire.
          final cps = await _supa.from('user_profiles_complet')
              .select('id, uid, firstname, lastname, nom, profile_type, avatar_url, is_main')
              .eq('uid', userRow['uid'] as String).order('is_main', ascending: false);
          rows = (cps as List).map((cp) => Map<String, dynamic>.from(cp)).toList();
        }
      } else {
        final cps = await _supa
            .from('user_profiles_complet')
            .select('id, uid, firstname, lastname, nom, profile_type, avatar_url, is_main')
            .or('firstname.ilike.%$q%,lastname.ilike.%$q%,nom.ilike.%$q%')
            .limit(15);
        rows = (cps as List).map((cp) => Map<String, dynamic>.from(cp)).toList();
      }
      final mapped = rows.where((r) => r['uid'] != _myUid).map((r) {
        final type = r['profile_type']?.toString() ?? 'particulier';
        final nomStructure = (r['nom'] as String?)?.trim() ?? '';
        final nom = type != 'particulier' && nomStructure.isNotEmpty
            ? nomStructure
            : '${r['firstname'] ?? ''} ${r['lastname'] ?? ''}'.trim();
        return {...r, 'nom': nom.isEmpty ? 'Utilisateur PetsMatch' : nom, 'type_libelle': _typeProfil[type] ?? 'Profil'};
      }).toList();
      if (mounted) setState(() => _results = mapped);
    } finally {
      if (mounted) setState(() { _searching = false; _searchDone = true; });
    }
  }

  static const _typeProfil = {
    'particulier': 'Particulier', 'eleveur': 'Élevage', 'association': 'Association', 'pension': 'Pension',
    'garde': 'Pet-sitter', 'education': 'Éducateur', 'veterinaire': 'Vétérinaire', 'sante': 'Ostéo / kiné',
    'toilettage': 'Toiletteur', 'photographe': 'Photographe', 'marechal_ferrant': 'Maréchal-ferrant',
    'taxi_animalier': 'Taxi animalier', 'restauration': 'Établissement',
  };

  void _select(Map<String, dynamic> r) {
    Navigator.pop(context, {'uid': r['uid'], 'nom': r['nom'], 'profileId': r['id']});
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: 20, right: 20, top: 24,
          bottom: MediaQuery.of(context).viewInsets.bottom + 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Nouveau message',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(context)),
        ]),
        const SizedBox(height: 4),
        Text('Nom, prénom ou email d\'un utilisateur PetsMatch.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
        const SizedBox(height: 12),
        TextField(
          controller: _searchCtrl,
          autofocus: true,
          onChanged: _onQueryChanged,
          onSubmitted: (_) => _search(),
          decoration: InputDecoration(
            hintText: 'Nom, prénom ou email…',
            hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 13),
            prefixIcon: _searching
                ? const Padding(padding: EdgeInsets.all(14),
                    child: SizedBox(width: 16, height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: _teal)))
                : const Icon(Icons.search, size: 18, color: Colors.grey),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _teal, width: 2)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
        ),
        const SizedBox(height: 12),
        if (_results.isNotEmpty)
          ..._results.map((r) => GestureDetector(
            onTap: () => _select(r),
            child: Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Row(children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: _teal.withOpacity(0.12),
                  backgroundImage: (r['avatar_url'] as String?)?.isNotEmpty == true
                      ? CachedNetworkImageProvider(r['avatar_url'] as String) : null,
                  child: (r['avatar_url'] as String?)?.isNotEmpty == true
                      ? null : const Icon(Icons.person, size: 16, color: _teal),
                ),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r['nom'] as String,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, fontFamily: 'Galey')),
                  Text(r['type_libelle']?.toString() ?? '',
                      style: TextStyle(fontSize: 11.5, fontFamily: 'Galey', color: Colors.grey.shade600)),
                ])),
                const Icon(Icons.chevron_right, size: 16, color: Colors.grey),
              ]),
            ),
          )),
        if (_searchDone && _results.isEmpty)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.grey.shade50, borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade200)),
            child: const Text('Aucun utilisateur trouvé.', style: TextStyle(fontSize: 13, color: Colors.grey)),
          ),
      ]),
    );
  }
}

// ── Widgets helpers ───────────────────────────────────────────────────────────

class _Option extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const _Option({required this.icon, required this.label, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon, color: color, size: 22),
    title: Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 14, color: color, fontWeight: FontWeight.w500)),
    onTap: onTap,
    dense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
  );
}

class _EmptyState extends StatelessWidget {
  final String emoji;
  final String label;
  const _EmptyState({required this.emoji, required this.label});

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(emoji, style: const TextStyle(fontSize: 48)),
        const SizedBox(height: 12),
        Text(label, textAlign: TextAlign.center,
            style: const TextStyle(fontFamily: 'Galey', fontSize: 15, color: Colors.white38)),
      ],
    ),
  );
}
