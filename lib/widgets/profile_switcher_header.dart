import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/main.dart';
import 'package:PetsMatch/pages/bottom_nav.dart';
import 'package:PetsMatch/pages/profile/add_profile_page.dart';
import 'package:PetsMatch/services/profile_service.dart';

class ProfileSwitcherHeader extends StatefulWidget {
  final VoidCallback? onEditTap;
  final VoidCallback? onClose;

  const ProfileSwitcherHeader({super.key, this.onEditTap, this.onClose});

  @override
  State<ProfileSwitcherHeader> createState() => _ProfileSwitcherHeaderState();
}

class _ProfileSwitcherHeaderState extends State<ProfileSwitcherHeader> {
  static const _teal = Color(0xFF0C5C6C);

  List<Map<String, dynamic>> _profiles = [];
  bool _loading = true;
  Map<String, int> _unreadByProfile = {};

  @override
  void initState() {
    super.initState();
    _loadProfiles();
  }

  Future<void> _loadProfiles({bool forceRefresh = false}) async {
    // Peinture immédiate depuis le cache…
    if (User_Info.availableProfiles.isNotEmpty && _profiles.isEmpty) {
      _profiles = User_Info.availableProfiles;
      _loading = false;
    }
    // …puis TOUJOURS un rafraîchissement DB : l'avatar du bandeau doit refléter
    // user_profiles.avatar_url (édité depuis « Mon Profil »), pas un cache figé
    // au login.
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final rows = await ProfileService.loadProfiles(uid);
      User_Info.availableProfiles = rows;

      // Synchronise l'avatar caché du profil actif (menu ↔ profil public).
      final active = User_Info.activeProfileId.isEmpty
          ? rows.firstWhere((r) => r['is_main'] == true, orElse: () => <String, dynamic>{})
          : rows.firstWhere((r) => r['id']?.toString() == User_Info.activeProfileId,
              orElse: () => <String, dynamic>{});
      final da = _displayAvatar(active);
      if (da.isNotEmpty) {
        User_Info.profilePictureUrl = da;
        User_Info.profilePictureUrlElevage = da;
        if (User_Info.activeProfileId.isEmpty) User_Info.primaryAvatar = da;
      }

      await _loadUnreadCounts(uid, rows);
      if (mounted) setState(() { _profiles = rows; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Notifs non lues par profil — même logique de scoping que
  /// notifications_page.dart (profile_id en priorité, repli profile_type).
  /// Une seule requête groupée plutôt qu'une par profil.
  Future<void> _loadUnreadCounts(String uid, List<Map<String, dynamic>> profiles) async {
    try {
      final rows = await Supabase.instance.client
          .from('notifications')
          .select('type, profile_id, profile_type')
          .eq('uid', uid)
          .eq('read', false);
      final counts = <String, int>{};
      for (final n in (rows as List)) {
        // Likes/mentions Pets Social : exclus de la cloche (bulle rouge du
        // fil Pets Social à la place, cf. notifications_page.dart._fetch) —
        // oublié ici jusqu'ici, ce qui gonflait ce badge au-delà du nombre
        // réellement visible dans la cloche.
        final type = n['type'] as String? ?? '';
        if (type == 'social_like' || type == 'social_mention' || type == 'story_like') continue;
        final pid = (n['profile_id'] as String?) ?? '';
        final pt = (n['profile_type'] as String?) ?? '';
        if (pid.isNotEmpty) {
          counts[pid] = (counts[pid] ?? 0) + 1;
        } else if (pt.isNotEmpty) {
          for (final p in profiles) {
            if (p['profile_type']?.toString() == pt) {
              final id = p['id']?.toString() ?? '';
              if (id.isNotEmpty) counts[id] = (counts[id] ?? 0) + 1;
            }
          }
        }
        // Notif totalement non scopée (ni profile_id ni profile_type) :
        // déjà visible sur tous les profils côté cloche, pas comptée ici
        // pour ne pas gonfler artificiellement chaque badge.
      }
      if (mounted) setState(() => _unreadByProfile = counts);
    } catch (_) {}
  }

  /// Avatar affiché pour une ligne user_profiles : particulier → photo perso
  /// (avatar_url). Profil principal pro / éleveur → photo pro
  /// (profile_picture_url_pro). Profil secondaire (association, autre
  /// activité) → avatar_url, où ses écrans d'édition enregistrent son logo
  /// (son profile_picture_url_pro peut être une copie du logo de l'élevage).
  /// Même règle que User_Info.applyProfile ; repli sur l'autre champ.
  static String _displayAvatar(Map<String, dynamic> p) {
    final perso = p['avatar_url']?.toString() ?? '';
    final pro = p['profile_picture_url_pro']?.toString() ?? '';
    final type = p['profile_type']?.toString() ?? '';
    if (type == 'particulier' || p['is_main'] != true) return perso.isNotEmpty ? perso : pro;
    return pro.isNotEmpty ? pro : perso;
  }

  String get _currentName {
    if (User_Info.activeProfileId.isEmpty) return User_Info.primaryLabel;
    final p = _profiles.firstWhere(
      (r) => r['id']?.toString() == User_Info.activeProfileId,
      orElse: () => {},
    );
    return p['nom']?.toString() ?? p['profile_label']?.toString() ?? User_Info.primaryLabel;
  }

  String get _currentAvatar {
    final p = User_Info.activeProfileId.isEmpty
        ? _profiles.firstWhere((r) => r['is_main'] == true, orElse: () => <String, dynamic>{})
        : _profiles.firstWhere(
            (r) => r['id']?.toString() == User_Info.activeProfileId,
            orElse: () => <String, dynamic>{},
          );
    final a = _displayAvatar(p);
    // Profil secondaire sans photo : vide, jamais la photo du profil principal.
    if (User_Info.activeProfileId.isNotEmpty && p['is_main'] != true) return a;
    return a.isNotEmpty ? a : User_Info.primaryAvatar;
  }

  String get _currentRoleLabel {
    final type = User_Info.activeProfileId.isEmpty
        ? User_Info.primaryType
        : (_profiles.firstWhere(
            (r) => r['id']?.toString() == User_Info.activeProfileId,
            orElse: () => {},
          )['profile_type']?.toString() ?? User_Info.primaryType);
    return _typeLabel(type);
  }

  static String _typeLabel(String type) => switch (type) {
    'particulier'      => 'Particulier',
    'eleveur'          => 'Éleveur',
    'association'      => 'Association',
    'restauration'     => 'Hébergement / Restauration',
    'veterinaire'      => 'Vétérinaire',
    'para_medical'     => 'Para-médical',
    'sante'            => 'Santé',
    'education'        => 'Éducation',
    'garde'            => 'Garde',
    'petsitter'        => 'Pet-sitter',
    'pension'          => 'Pension',
    'toilettage'       => 'Toilettage',
    'promeneur'        => 'Promeneur',
    'photographe'      => 'Photographe',
    'marechal_ferrant' => 'Maréchal-ferrant',
    'taxi_animalier'   => 'Taxi animalier',
    'petfriendly'      => 'Lieu Pet-Friendly',
    'partenaire'       => 'Partenaire',
    _                  => 'Profil',
  };

  static IconData _typeIcon(String type) => switch (type) {
    'particulier'      => Icons.person_outline,
    'eleveur'          => Icons.pets,
    'association'      => Icons.favorite_outline,
    'restauration'     => Icons.restaurant_outlined,
    'veterinaire'      => Icons.local_hospital_outlined,
    'para_medical'     => Icons.self_improvement_outlined,
    'sante'            => Icons.self_improvement_outlined,
    'education'        => Icons.psychology_outlined,
    'garde'            => Icons.home_outlined,
    'petsitter'        => Icons.home_outlined,
    'pension'          => Icons.hotel_outlined,
    'toilettage'       => Icons.content_cut,
    'promeneur'        => Icons.directions_walk_outlined,
    'photographe'      => Icons.camera_alt_outlined,
    'marechal_ferrant' => Icons.handyman_outlined,
    'taxi_animalier'   => Icons.local_taxi_outlined,
    'petfriendly'      => Icons.place_outlined,
    'partenaire'       => Icons.handshake_outlined,
    _                  => Icons.account_circle_outlined,
  };

  Future<void> _switchToProfile(Map<String, dynamic> profile) async {
    final type = profile['profile_type']?.toString() ?? '';
    final statutPro = profile['statut_pro']?.toString() ?? '';
    final verif = profile['verification_status']?.toString() ?? '';
    final needsValidation = const {'restauration'}.contains(type);
    final isApproved = statutPro == 'actif' || verif == 'approved';
    if (needsValidation && !isApproved) {
      Navigator.pop(context);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Ce profil est en attente de validation par notre équipe (sous 48h).',
              style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: Color(0xFFFFA726),
          duration: Duration(seconds: 4),
        ));
      }
      return;
    }
    final id = profile['id']?.toString() ?? '';
    if (User_Info.activeProfileId == id) return;
    // Ferme le bottom sheet
    if (Navigator.canPop(context)) Navigator.pop(context);
    User_Info.applyProfile(profile);
    // Réinitialise drawerKey pour que le nouveau Scaffold parte avec un drawer fermé
    // (sans ça, le GlobalKey transfère l'état "drawer ouvert" et freeze l'interface)
    drawerKey = GlobalKey<ScaffoldState>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => BottomNav()),
        (_) => false,
      );
    });
  }

  Future<void> _openSwitcherSheet() async {
    await _loadProfiles(forceRefresh: true);
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _SwitcherSheet(
        profiles: _profiles,
        loading: _loading,
        activeProfileId: User_Info.activeProfileId,
        unreadByProfile: _unreadByProfile,
        onSelect: _switchToProfile,
        onAddProfile: () {
          Navigator.pop(context);
          Navigator.push(context, MaterialPageRoute(
            builder: (_) => const AddProfilePage(),
          )).then((_) => _loadProfiles(forceRefresh: true));
        },
        onDelete: (id) async {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Supprimer ce profil ?',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              content: const Text('Ses animaux, tâches, rappels et notifications seront supprimés avec lui. Cette action est irréversible.',
                  style: TextStyle(fontFamily: 'Galey')),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Annuler', style: TextStyle(color: Colors.grey)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Supprimer', style: TextStyle(color: Colors.white, fontFamily: 'Galey')),
                ),
              ],
            ),
          );
          if (confirmed != true) return;
          await ProfileService.deleteProfile(id);
          User_Info.availableProfiles = [];
          await _loadProfiles(forceRefresh: true);
        },
        typeLabel: _typeLabel,
        typeIcon: _typeIcon,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final avatarUrl = _currentAvatar;
    const dark = Color(0xFF1F2A2E);
    final initiale = _currentName.trim().isNotEmpty ? _currentName.trim()[0].toUpperCase() : '?';

    return Container(
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(20, MediaQuery.of(context).padding.top + 10, 8, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Logo PetsMatch + fermer
        Row(children: [
          const Expanded(child: Text.rich(TextSpan(children: [
            TextSpan(text: 'Pets', style: TextStyle(color: _teal)),
            TextSpan(text: 'Match', style: TextStyle(color: dark)),
          ]), style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 22))),
          IconButton(
            icon: const Icon(Icons.close_rounded, color: dark, size: 24),
            tooltip: 'Fermer',
            onPressed: widget.onClose,
          ),
        ]),
        const SizedBox(height: 8),
        // Photo / logo du professionnel → édition du profil ; nom → changement de profil
        Row(children: [
          GestureDetector(
            onTap: widget.onEditTap,
            child: CircleAvatar(
              radius: 26,
              backgroundColor: const Color(0xFFE8F4F6),
              backgroundImage: avatarUrl.isNotEmpty
                  ? CachedNetworkImageProvider(avatarUrl) as ImageProvider
                  : null,
              child: avatarUrl.isEmpty
                  ? Text(initiale, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18, color: _teal))
                  : null,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: InkWell(
              onTap: _openSwitcherSheet,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_currentName, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: dark, fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16, height: 1.25)),
                  const SizedBox(height: 2),
                  Text(_currentRoleLabel, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.grey.shade600, fontSize: 13, fontFamily: 'Galey')),
                ]),
              ),
            ),
          ),
          IconButton(
            icon: Icon(Icons.keyboard_arrow_down_rounded, color: Colors.grey.shade600, size: 26),
            tooltip: 'Changer de profil',
            onPressed: _openSwitcherSheet,
          ),
        ]),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Divider(height: 1, thickness: 1, indent: 0, endIndent: 0, color: Colors.grey.shade200),
        ),
        const SizedBox(height: 6),
      ]),
    );
  }
}

// ── Bottom sheet ───────────────────────────────────────────────────────────────

class _SwitcherSheet extends StatelessWidget {
  final List<Map<String, dynamic>> profiles;
  final bool loading;
  final String activeProfileId;
  final Map<String, int> unreadByProfile;
  final void Function(Map<String, dynamic>) onSelect;
  final VoidCallback onAddProfile;
  final void Function(String id) onDelete;
  final String Function(String) typeLabel;
  final IconData Function(String) typeIcon;

  const _SwitcherSheet({
    required this.profiles,
    required this.loading,
    required this.activeProfileId,
    required this.unreadByProfile,
    required this.onSelect,
    required this.onAddProfile,
    required this.onDelete,
    required this.typeLabel,
    required this.typeIcon,
  });

  @override
  Widget build(BuildContext context) {
    // Beaucoup de profils : la liste défile (sinon les derniers sortaient de
    // l'écran et ne se touchaient plus), hauteur limitée sous la barre d'état.
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Poignée
            Center(
              child: Container(
                width: 36, height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            const Text('Mes profils',
                style: TextStyle(
                  fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18)),
            const SizedBox(height: 12),

            if (loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              ...profiles.map((p) {
                final id = p['id']?.toString() ?? '';
                final type = p['profile_type']?.toString() ?? '';
                final isMain = p['is_main'] == true;
                final isCogerance = p['_is_cogerance'] == true;
                // Clinique où l'on est employé : espace employé (pas supprimable).
                final isEmploi = p['_is_employe_clinique'] == true;
                return _ProfileRow(
                  label: p['nom']?.toString() ?? p['profile_label']?.toString() ?? typeLabel(type),
                  sublabel: typeLabel(type),
                  icon: typeIcon(type),
                  avatarUrl: _ProfileSwitcherHeaderState._displayAvatar(p),
                  isActive: activeProfileId == id || (activeProfileId.isEmpty && isMain),
                  isMain: isMain,
                  isCogerance: isCogerance || isEmploi,
                  badge: isEmploi ? (p['_role_pro'] == 'asv' ? 'Employé · ASV' : 'Employé · vétérinaire') : null,
                  unreadCount: unreadByProfile[id] ?? 0,
                  onTap: () => onSelect(p),
                  onDelete: (isMain || isCogerance || isEmploi) ? null : () => onDelete(id),
                );
              }),

            const Divider(height: 24),

            // Ajouter un profil
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                width: 44, height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFEEF5EA),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const Icon(Icons.add, color: Color(0xFF6E9E57)),
              ),
              title: const Text('Ajouter un profil',
                  style: TextStyle(
                    fontFamily: 'Galey', fontWeight: FontWeight.w600,
                    color: Color(0xFF6E9E57),
                  )),
              onTap: onAddProfile,
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _ProfileRow extends StatelessWidget {
  final String label;
  final String sublabel;
  final IconData icon;
  final String avatarUrl;
  final bool isActive;
  final bool isMain;
  final bool isCogerance;
  /// Libellé du badge (par défaut « Cogérance ») : « Employé · … » pour une clinique.
  final String? badge;
  final int unreadCount;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  const _ProfileRow({
    required this.label,
    required this.sublabel,
    required this.icon,
    required this.avatarUrl,
    required this.isActive,
    this.isMain = false,
    this.isCogerance = false,
    this.badge,
    this.unreadCount = 0,
    required this.onTap,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Stack(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: const Color(0xFFDCEDD5),
            backgroundImage: avatarUrl.isNotEmpty
                ? CachedNetworkImageProvider(avatarUrl) as ImageProvider
                : null,
            child: avatarUrl.isEmpty ? Icon(icon, color: const Color(0xFF6E9E57), size: 20) : null,
          ),
          if (isActive)
            Positioned(
              right: 0, bottom: 0,
              child: Container(
                width: 14, height: 14,
                decoration: const BoxDecoration(
                  color: Color(0xFF6E9E57),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check, color: Colors.white, size: 10),
              ),
            ),
          if (unreadCount > 0)
            Positioned(
              right: -2, top: -2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                decoration: BoxDecoration(
                  color: Colors.red,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                alignment: Alignment.center,
                child: Text(
                  unreadCount > 9 ? '9+' : '$unreadCount',
                  style: const TextStyle(color: Colors.white, fontSize: 9,
                      fontFamily: 'Galey', fontWeight: FontWeight.w700, height: 1),
                ),
              ),
            ),
        ],
      ),
      title: Row(children: [
        Flexible(child: Text(label,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'Galey',
            fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
          ))),
        if (isMain) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: const Color(0xFFEEF5EA),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text('Principal',
              style: TextStyle(fontSize: 10, color: Color(0xFF6E9E57), fontFamily: 'Galey')),
          ),
        ],
        if (isCogerance) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: const Color(0xFFE3F2FD),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(badge ?? 'Cogérance',
              style: const TextStyle(fontSize: 10, color: Color(0xFF0C5C6C), fontFamily: 'Galey')),
          ),
        ],
      ]),
      subtitle: Text(sublabel,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
      trailing: onDelete != null
          ? IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.grey, size: 20),
              tooltip: 'Supprimer ce profil',
              onPressed: onDelete,
            )
          : isActive
              ? const Icon(Icons.check_circle, color: Color(0xFF6E9E57), size: 20)
              : null,
      onTap: isActive ? null : onTap,
    );
  }
}
