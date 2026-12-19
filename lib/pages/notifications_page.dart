import 'package:PetsMatch/pages/annonces/collectes/collecte_detail_page.dart';
import 'package:PetsMatch/pages/pro/registre_pension_page.dart' show RegistrePensionPage;
import 'package:PetsMatch/pages/pro/pension_taches_jour_page.dart';
import 'package:PetsMatch/utils/cloisonnement_profils.dart';
import 'package:PetsMatch/utils/messaging_helper.dart';
import 'package:PetsMatch/pages/rdv_consignes_page.dart';
import 'package:PetsMatch/pages/eleveur/animaux/recuperations_page.dart';
import 'package:PetsMatch/pages/pro/photographe_album_page.dart';
import 'package:PetsMatch/pages/particulier/mes_galeries_photo_page.dart';
import 'package:PetsMatch/pages/eleveur/abonnement_page.dart';
import 'package:PetsMatch/pages/pro/photographe_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/toilettage_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/sante_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/vet_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/education_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/pension_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/garde_abonnement_page.dart';
import 'dart:async';
import 'package:PetsMatch/pages/settings/avertissements_page.dart';
import 'package:PetsMatch/pages/nature/mes_contributions_nature_page.dart';
import 'package:flutter/material.dart';
import 'package:PetsMatch/pages/pro/mon_abonnement_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import 'package:PetsMatch/main.dart';
import 'package:PetsMatch/pages/lieux/mes_contributions_lieux_page.dart';
import 'package:PetsMatch/widgets/mention_hashtag.dart' show mentionsToPlainText;
import 'package:PetsMatch/pages/bottom_nav.dart';
import 'package:PetsMatch/services/profile_service.dart';
import 'package:PetsMatch/pages/particulier/animaux_perdus_page.dart';
import 'package:PetsMatch/pages/eleveur/post/annonces_feed_page.dart';
import 'package:PetsMatch/pages/eleveur/animaux/mes_animaux.dart';
import 'package:PetsMatch/pages/eleveur/planning/planning_jour_page.dart';
import 'package:PetsMatch/pages/eleveur/animaux/chaleurs_a_verifier_page.dart';
import 'package:PetsMatch/pages/eleveur/inventaire/inventaire_page.dart';
import 'package:PetsMatch/pages/eleveur/employes/employes_page.dart';
import 'package:PetsMatch/pages/eleveur/cogerance_page.dart';
import 'package:PetsMatch/pages/pro/animal_fiche_pension_page.dart';
import 'package:PetsMatch/pages/pro/pension_journal_page.dart';
import 'package:PetsMatch/pages/pro/pension_dashboard.dart';
import 'package:PetsMatch/pages/pro/pension_reservation_page.dart';
import 'package:PetsMatch/pages/pro/education_rapports_page.dart';
import 'package:PetsMatch/pages/pro/education_planning_page.dart';
import 'package:PetsMatch/pages/pro/pro_clients_page.dart';
import 'package:PetsMatch/pages/animaux/morpho/morpho_detail_page.dart';
import 'package:PetsMatch/pages/pro/education_devis_page.dart';
import 'package:PetsMatch/pages/pro/pro_agenda.dart';
import 'package:PetsMatch/pages/pro/vet_patients_page.dart';
import 'package:PetsMatch/pages/nature/natural_place_detail_page.dart';
import 'package:PetsMatch/pages/services/service_detail_page.dart';
import 'package:PetsMatch/pages/agenda/agenda_page.dart';
import 'package:PetsMatch/pages/eleveur/animaux/animal_fiche.dart';
import 'package:PetsMatch/pages/particulier/animaux_acquis_page.dart';
import 'package:PetsMatch/pages/particulier/animal_fiche_particulier.dart';
import 'package:PetsMatch/utils/contexte_pro.dart';
import 'package:PetsMatch/pages/pro/cr_a_valider_page.dart';
import 'package:PetsMatch/pages/particulier/influencer_request_page.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:PetsMatch/utils/document_prive.dart';
import 'package:PetsMatch/pages/eleveur/admin/contrat_reservation.dart';
import 'package:PetsMatch/pages/eleveur/admin/facturation.dart' show FactureDetailPage;
import 'package:PetsMatch/pages/contrats/contrat_signature_page.dart';
import 'package:PetsMatch/pages/balades_ludiques/balade_ludique_detail_page.dart';
import 'package:PetsMatch/pages/mes_alertes_page.dart';
import 'package:PetsMatch/pages/particulier/mes_contrats_page.dart';
import 'package:PetsMatch/pages/eleveur/post/mes_annonces_page.dart';
import 'package:PetsMatch/pages/eleveur/post/annonce_detail_page.dart';
import 'package:PetsMatch/config.dart';
import 'package:PetsMatch/pages/promenades/promenade_detail_page.dart';
import 'package:PetsMatch/pages/petfriends/public_profile_page.dart';
import 'package:PetsMatch/pages/petfriends/petfriend_chat_page.dart';
import 'package:PetsMatch/pages/particulier/social_feed_page.dart' show openSharedSocialPost, SocialFeedPage;
import 'package:PetsMatch/pages/chatScreen.dart';
import 'package:PetsMatch/pages/communaute/forum_page.dart' show openForumSujet;
import 'package:PetsMatch/pages/communaute/groupe_detail_page.dart' show openGroupeById;

// YYYY-MM-DD → DD/MM/YYYY
String _isoToFrFacture(dynamic v) {
  if (v == null) return '';
  final s = v.toString();
  if (s.length < 10) return s;
  final p = s.substring(0, 10).split('-');
  return p.length == 3 ? '${p[2]}/${p[1]}/${p[0]}' : s;
}

// Même correspondance snake_case → camelCase que facturation.dart _supaToUi
// — symbole privé à ce fichier, dupliqué ici pour ouvrir FactureDetailPage
// depuis le tap d'une notif « facture_recue ».
Map<String, dynamic> _factureToUi(Map<String, dynamic> r) => {
  'id':                 r['id'],
  'numeroFacture':      r['numero_facture'],
  'numeroAffichage':    r['numero_affichage'],
  'typeFacture':        r['type_facture'],
  'pdfUrl':             r['pdf_url'],
  'dateFacture':        _isoToFrFacture(r['date_facture']),
  'datePrestation':     _isoToFrFacture(r['date_prestation']),
  'dateEcheance':       _isoToFrFacture(r['date_echeance']),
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
};

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  static const _teal = Color(0xFF0C5C6C);
  static const _orange = Color(0xFFE65100);

  final _supa = Supabase.instance.client;
  final _uid = FirebaseAuth.instance.currentUser?.uid ?? '';

  List<Map<String, dynamic>> _notifs = [];
  // Non lues destinées à mes autres profils : id du profil → nombre.
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  /// uid réel du gérant principal si le profil actif est emprunté via une
  /// cogérance (elevage_cogerants) — les notifications de l'élevage (rappels
  /// Cloud Functions, cessions, etc.) sont taguées avec CET uid, jamais celui
  /// du cogérant connecté. Sans ça, un cogérant ne verrait jamais aucune
  /// notification de l'élevage qu'il co-gère.
  Future<String> _resolveOwnerUid() async {
    final activeProfileId = User_Info.activeProfileId;
    if (activeProfileId.isEmpty) return _uid;
    try {
      final row = await _supa.from('user_profiles_complet').select('uid').eq('id', activeProfileId).maybeSingle();
      return (row?['uid'] as String?) ?? _uid;
    } catch (_) {
      return _uid;
    }
  }

  Future<void> _fetch() async {
    if (_uid.isEmpty) return;
    try {
      final ownerUid = await _resolveOwnerUid();
      final data = await _supa
          .from('notifications')
          .select()
          .or(ownerUid != _uid ? 'uid.eq.$_uid,uid.eq.$ownerUid' : 'uid.eq.$_uid')
          .order('created_at', ascending: false)
          .limit(200);
      final currentType = _currentProfileType;
      final activeProfileId = User_Info.activeProfileId;
      final filtered = (data as List).where((n) {
        // Likes/mentions Pets Social : affichés dans le cœur (bulle rouge du
        // fil Pets Social), pas ici, pour éviter le doublon — plus logique
        // pour l'utilisateur (demande explicite).
        final type = n['type'] as String? ?? '';
        if (type == 'social_like' || type == 'social_mention' || type == 'story_like') return false;
        // profile_id est la source la plus fiable (multi-profil) — s'il est
        // renseigné, il prime sur profile_type (souvent absent à la création).
        final pid = (n['profile_id'] as String?) ?? '';
        if (pid.isNotEmpty) return pid == activeProfileId;
        final pt = (n['profile_type'] as String?) ?? '';
        return pt.isEmpty || pt == currentType;
      }).toList();
      // Cloisonnement : un ancien rappel sans profil destinataire qui
      // concerne un animal d'un autre profil du compte n'est pas affiché ici.
      final propres = await notifsSansAutresProfils(List<Map<String, dynamic>>.from(filtered), activeProfileId);
      if (mounted) setState(() {
        _notifs = propres;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _deleteNotif(Map<String, dynamic> notif) async {
    try {
      await _supa.from('notifications').delete().eq('id', notif['id']);
      if (mounted) setState(() => _notifs.removeWhere((n) => n['id'] == notif['id']));
    } catch (_) {}
  }

  Future<void> _deleteAll() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Supprimer toutes les notifications ?', style: TextStyle(fontFamily: 'Galey')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Supprimer', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      final ids = _notifs.map((n) => n['id']).toList();
      if (ids.isNotEmpty) {
        await _supa.from('notifications').delete().inFilter('id', ids);
      }
      if (mounted) setState(() => _notifs.clear());
    } catch (_) {}
  }

  Future<void> _markRead(Map<String, dynamic> notif) async {
    if (notif['read'] == true) return;
    try {
      await _supa.from('notifications').update({'read': true}).eq('id', notif['id']);
      if (mounted) setState(() {
        final idx = _notifs.indexWhere((n) => n['id'] == notif['id']);
        if (idx != -1) _notifs[idx] = {..._notifs[idx], 'read': true};
      });
      // Si plus aucune notif non lue, clear le badge iOS
      final anyUnread = _notifs.any((n) => n['read'] != true);
      if (!anyUnread) clearAppBadge();
    } catch (_) {}
  }

  /// Extrait le token d'une URL `…/signer-contrat/<token>` ou
  /// `…/signer-cession/<token>` pour ouvrir la signature DANS l'appli.
  String? _tokenFromUrl(String? url) {
    if (url == null) return null;
    final m = RegExp(r'/signer-(?:contrat|cession)/([A-Za-z0-9_-]+)').firstMatch(url);
    return m?.group(1);
  }

  /// Animal reçu par cession : repris par une asso / un élevage (fiche à son
  /// nom) → fiche pro modifiable ; reçu par un particulier → fiche particulier.
  Future<void> _ouvrirAnimalRecu(String animalId) async {
    Map<String, dynamic>? a;
    try {
      a = await Supabase.instance.client.from('animaux')
          .select('uid_eleveur, is_association').eq('id', animalId).maybeSingle();
    } catch (_) {}
    if (!mounted) return;
    final repris = a != null && a['uid_eleveur'] == FirebaseAuth.instance.currentUser?.uid;
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => repris
          ? AnimalFichePage(animalId: animalId, readOnly: false,
              isAssociation: a?['is_association'] == true)
          : AnimalFicheParticulierPage(animalId: animalId),
    ));
  }

  /// Fiche d'un animal (onglet Repro pour les chaleurs) ; animal d'un employeur
  /// ouvert en son nom, comme le rappel « chaleur » simple.
  Future<void> _ouvrirAnimalNotif(String animalId, {bool repro = false}) async {
    String? eleveurUidOverride;
    try {
      final animal = await Supabase.instance.client.from('animaux').select('uid_eleveur').eq('id', animalId).maybeSingle();
      final ownerUid = animal?['uid_eleveur'] as String?;
      final currentUid = FirebaseAuth.instance.currentUser?.uid;
      if (ownerUid != null && currentUid != null && ownerUid != currentUid) eleveurUidOverride = ownerUid;
    } catch (_) {}
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => AnimalFichePage(
        animalId: animalId, readOnly: true, showReproTab: repro,
        initialTabIndex: repro ? 2 : 0, eleveurUidOverride: eleveurUidOverride,
      ),
    ));
  }

  Future<void> _ouvrirGroupe(Map<String, dynamic> notif, String type, Map<String, dynamic> data) async {
    const teal = Color(0xFF0C5C6C);
    final sections = [for (final s in (data['sections'] as List?) ?? const []) if (s is Map) Map<String, dynamic>.from(s)];
    final chaleurs = type == 'chaleurs_groupe';
    final source = data['profil_source']?.toString() ?? 'eleveur';
    final planning = !chaleurs && (source == 'eleveur' || source == 'association');
    final pension = !chaleurs && source == 'pension';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 16, 16, 12), children: [
          Text(notif['title']?.toString() ?? '', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 16, color: teal)),
          const SizedBox(height: 4),
          Text(chaleurs ? 'Touchez une femelle pour ouvrir son suivi des chaleurs.' : "Touchez un animal pour ouvrir sa fiche.",
              style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade600)),
          for (final s in sections) ...[
            if ((s['titre']?.toString() ?? '').isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 14, bottom: 2),
                  child: Text(s['titre'].toString(), style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 14))),
            for (final it in [for (final i in (s['items'] as List?) ?? const []) if (i is Map) i])
              ListTile(
                dense: true, contentPadding: EdgeInsets.zero,
                title: Text(it['nom']?.toString() ?? '', style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: (it['detail']?.toString() ?? '').isEmpty ? null
                    : Text(it['detail'].toString(), style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
                trailing: it['animalId'] == null ? null : const Icon(Icons.chevron_right, color: teal),
                onTap: it['animalId'] == null ? null : () {
                  Navigator.pop(ctx);
                  _ouvrirAnimalNotif(it['animalId'].toString(), repro: chaleurs);
                },
              ),
          ],
          if (pension) ...[
            const SizedBox(height: 10),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => const PensionTachesJourPage()));
              },
              style: FilledButton.styleFrom(backgroundColor: teal),
              child: const Text('Valider / attribuer les tâches', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            ),
          ],
          if (planning) ...[
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => PlanningJourPage(isAssociation: source == 'association')));
              },
              style: OutlinedButton.styleFrom(foregroundColor: teal),
              child: const Text('Voir le planning du jour', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            ),
          ],
        ]),
      )),
    );
  }

  /// Rappel santé regroupé : liste des animaux, chacun → son carnet (vaccins,
  /// vermifuges ou antiparasitaires).
  Future<void> _ouvrirSoinGroupe(Map<String, dynamic> notif, Map<String, dynamic> data, List<String> ids, String table,
      ({String label, IconData icon, Color color}) cat) async {
    const teal = Color(0xFF0C5C6C);
    // Noms dans la notif ; anciennes notifs (sans noms) : lus sur les fiches.
    final animaux = <Map<String, dynamic>>[
      for (final a in (data['animaux'] as List?) ?? const []) if (a is Map) Map<String, dynamic>.from(a),
    ];
    if (animaux.isEmpty) {
      try {
        final rows = await _supa.from('animaux').select('id, nom').inFilter('id', ids);
        final noms = {for (final r in rows) r['id'].toString(): r['nom']?.toString() ?? ''};
        animaux.addAll([for (final id in ids) {'id': id, 'nom': noms[id] ?? 'Animal'}]);
      } catch (_) {
        animaux.addAll([for (final id in ids) {'id': id, 'nom': 'Animal'}]);
      }
    }
    if (!mounted) return;
    final produit = data['produit']?.toString() ?? '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 16, 16, 12), children: [
          Text(notif['title']?.toString() ?? '', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 16, color: teal)),
          if (produit.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(produit, style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5, fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 4),
          Text('Touchez un animal pour ouvrir ses ${cat.label.toLowerCase()} dans son carnet.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade600)),
          const SizedBox(height: 6),
          for (final a in animaux)
            ListTile(
              dense: true, contentPadding: EdgeInsets.zero,
              leading: Icon(cat.icon, color: cat.color),
              title: Text(a['nom']?.toString() ?? '', style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600)),
              subtitle: (a['detail']?.toString() ?? '').isEmpty ? null
                  : Text(a['detail'].toString(), style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
              trailing: const Icon(Icons.chevron_right, color: teal),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => SanteDetailPage(
                  animalId: a['id'].toString(), collection: table,
                  label: cat.label, icon: cat.icon, color: cat.color,
                )));
              },
            ),
        ]),
      )),
    );
  }

  Future<void> _handleTap(Map<String, dynamic> notif) async {
    await _markRead(notif);

    // Vérifier si la notif appartient à un profil différent du profil actif
    final notifProfileType = notif['profile_type'] as String?;
    if (notifProfileType != null && notifProfileType.isNotEmpty &&
        notifProfileType != _currentProfileType) {
      final ok = await _confirmProfileSwitch(notifProfileType);
      if (ok) await _switchToProfileType(notifProfileType);
      return; // after switch, user starts fresh from BottomNav home
    }

    final type = notif['type'] as String?;
    final data = notif['data'];
    String? alerteId;
    String? annonceId;
    int?    bebeIndex;
    if (data is Map) {
      alerteId  = data['alerteId']  as String?;
      annonceId = data['annonceId'] as String?;
      final raw = data['bebeIndex'];
      bebeIndex = raw is int ? raw : (raw is num ? raw.toInt() : null);
    }

    if (!mounted) return;
    // Rappels regroupés (protocoles du jour, chaleurs de plusieurs femelles) :
    // la liste s'ouvre, on choisit l'animal.
    // Chaleurs de plusieurs femelles : page dédiée (chaque femelle, sa photo,
    // son échéance ; appui → son suivi des chaleurs).
    if (type == 'chaleurs_groupe') {
      final items = data is Map
          ? [for (final sct in (data['sections'] as List?) ?? const []) for (final i in ((sct as Map)['items'] as List?) ?? const []) Map<String, dynamic>.from(i as Map)]
          : null;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ChaleursAVerifierPage(items: items)));
      return;
    }
    if ((type == 'protocoles_jour' || type == 'chaleurs_groupe') && data is Map) {
      await _ouvrirGroupe(notif, type!, Map<String, dynamic>.from(data));
      return;
    }

    // Message de chat → ouvre directement la conversation plutôt que de
    // rester sur la liste des notifications. Un groupe PetFriends n'a pas
    // « un seul autre participant » — ChatScreen (conçu pour du 1-1) n'a pas
    // sa place ici, direction PetFriendChatPage comme depuis l'onglet
    // Conversations.
    if (type == 'message') {
      final conversationId = data is Map ? data['conversation_id'] as String? : null;
      if (conversationId != null && conversationId.isNotEmpty) {
        try {
          final conv = await _supa.from('conversations')
              .select('type, nom').eq('id', conversationId).maybeSingle();
          if (conv != null && conv['type'] == 'groupe') {
            if (mounted) {
              await Navigator.push(context, MaterialPageRoute(
                builder: (_) => PetFriendChatPage(
                  conversationId: conversationId,
                  convNom: conv['nom']?.toString() ?? 'Groupe',
                  isGroupe: true,
                ),
              ));
            }
            return;
          }
        } catch (_) {}
        final otherUid = await resolveConversationOtherUid(conversationId);
        if (otherUid != null && mounted) {
          await Navigator.push(context, MaterialPageRoute(
            builder: (_) => ChatScreen(conversationId: conversationId, eleveurId: otherUid),
          ));
        }
      }
      return;
    }

    // Nouvelle facture reçue → ouvre directement la liseuse (FactureDetailPage)
    // plutôt que de rester sur la liste des notifications.
    if (type == 'facture_recue') {
      final factureId = data is Map ? data['facture_id']?.toString() : null;
      if (factureId != null && factureId.isNotEmpty) {
        try {
          final row = await _supa.from('factures').select().eq('id', factureId).maybeSingle();
          if (row != null && mounted) {
            await Navigator.push(context, MaterialPageRoute(
              builder: (_) => FactureDetailPage(data: _factureToUi(row), docId: factureId, readOnly: true),
            ));
          }
        } catch (_) {}
      }
      return;
    }

    // Collectes & solidarité : participation (association) ou don reçu (donateur) → fiche de la collecte.
    if (type == 'collecte_participation' || type == 'collecte_reception') {
      final collecteId = data is Map ? data['collecte_id']?.toString() : null;
      if (collecteId != null && collecteId.isNotEmpty) {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => CollecteDetailPage(collecteId: collecteId)));
      }
      return;
    }

    // RDV notifications → pages agenda
    if (type == 'rdv_demande' || type == 'rdv_annule_client' || type == 'rdv_contre_proposition') {
      // Employé de clinique (praticien / ASV) : agenda AU NOM de la clinique.
      final d = notif['data'];
      final cliniqueUid = d is Map ? d['clinique_uid']?.toString() : null;
      final cliniquePid = d is Map ? d['clinique_profile_id']?.toString() : null;
      if (cliniqueUid != null && cliniquePid != null && cliniqueUid != FirebaseAuth.instance.currentUser?.uid) {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => ProAgendaPage(initialTabIndex: 0,
            employeur: (uid: cliniqueUid, profileId: cliniquePid, catPro: 'veterinaire'))));
        return;
      }
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProAgendaPage(initialTabIndex: 0)));
      return;
    }
    // Consignes avant un rendez-vous : le client les remplit ; le pro voit le rdv.
    if (type == 'rdv_consignes') {
      final rdvId = data is Map ? data['rdv_id']?.toString() : null;
      if (rdvId != null) await Navigator.push(context, MaterialPageRoute(builder: (_) => RdvConsignesPage(rdvId: rdvId)));
      return;
    }
    // Séjours en pension : la pension voit ses demandes sur son accueil ; le client sa liste.
    if (type == 'pension_demande_sejour' || type == 'pension_demande_annulee') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(
        backgroundColor: const Color(0xFFF6F7F5),
        appBar: AppBar(title: const Text('Accueil pension', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700))),
        body: const SingleChildScrollView(padding: EdgeInsets.all(16), child: PensionDashboard()),
      )));
      return;
    }
    // Sortie de pension en retard : le registre, pour enregistrer la sortie.
    if (type == 'pension_sortie') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const RegistrePensionPage()));
      return;
    }
    if (type == 'pension_sejour_accepte' || type == 'pension_sejour_refuse' || type == 'pension_rappel_passage') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const MesSejoursPensionPage()));
      return;
    }
    if (type == 'rdv_consignes_recues') {
      final rdvId = data is Map ? data['rdv_id']?.toString() : null;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ProAgendaPage(initialTabIndex: 1, focusRdvId: rdvId)));
      return;
    }
    // Intervention : la fiche du RDV (consignes, récupération) s'ouvre directement.
    if (type == 'rdv_consignes_preop' || type == 'intervention_suivi') {
      final rdvId = data is Map ? data['rdv_id']?.toString() : null;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => AgendaPage(ouvrirRdvId: rdvId)));
      return;
    }
    if (type == 'rdv_confirme' || type == 'rdv_refuse' || type == 'rdv_annule' || type == 'rdv_modifie') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const AgendaPage()));
      return;
    }
    if (type == 'rdv_rappel') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => User_Info.isPro ? const ProAgendaPage() : const AgendaPage(),
      ));
      return;
    }
    if (type == 'cours_collectif_rappel' || type == 'cours_collectif_place_liberee' ||
        type == 'cours_collectif_confirme' || type == 'cours_collectif_refuse') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => User_Info.catPro == 'education' ? const ProAgendaPage(ongletAgenda: true) : const AgendaPage(),
      ));
      return;
    }

    if (type == 'vet_access_demande') {
      final vetId     = data is Map ? data['vet_id']    as String? : null;
      final vetNom    = data is Map ? (data['vet_nom']  as String? ?? '') : '';
      final isClinic  = data is Map ? (data['is_clinic'] as bool? ?? false) : false;
      final animalId  = data is Map ? data['animal_id'] as String? : null;
      final animalNom = data is Map ? (data['animal_nom'] as String? ?? 'votre animal') : 'votre animal';
      final proProfileId = data is Map ? data['pro_profile_id'] as String? : null;
      if (vetId != null && animalId != null) {
        await _showVetAccesDialog(
          vetId: vetId,
          vetNom: vetNom,
          isClinic: isClinic,
          animalId: animalId,
          animalNom: animalNom,
          proProfileId: proProfileId,
        );
      }
      return;
    }
    // Rappel santé (vaccin/vermifuge/antiparasitaire) → ouvre directement la
    // liste du carnet correspondante (pas juste l'onglet Santé général).
    if (type == 'sante') {
      final animalId = data is Map ? data['animalId'] as String? : null;
      final table    = data is Map ? data['table'] as String? : null;
      const cats = {
        'vaccinations':     (label: 'Vaccins', icon: Icons.vaccines_outlined, color: Color(0xFF0C5C6C)),
        'vermifuges':       (label: 'Vermifuges', icon: Icons.bug_report_outlined, color: Color(0xFF6E9E57)),
        'antiparasitaires': (label: 'Antiparasitaires', icon: Icons.pest_control_outlined, color: Color(0xFF5B8648)),
        'traitements':      (label: 'Traitements', icon: Icons.medication_outlined, color: Color(0xFF8D6E63)),
      };
      if (animalId == null) return;
      final cat = table != null ? cats[table] : null;
      // Rappel regroupé (même soin pour plusieurs animaux) : la liste, chaque
      // nom ouvre le carnet de l'animal sur ce soin.
      final ids = data is Map ? [for (final i in (data['animalIds'] as List?) ?? const []) i.toString()] : <String>[];
      if (cat != null && ids.length > 1) {
        await _ouvrirSoinGroupe(notif, Map<String, dynamic>.from(data as Map), ids, table!, cat);
        return;
      }
      if (cat != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => SanteDetailPage(
            animalId: animalId, collection: table!,
            label: cat.label, icon: cat.icon, color: cat.color,
          ),
        ));
      } else {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnimalFichePage(animalId: animalId, readOnly: true, initialTabIndex: 2),
        ));
      }
      return;
    }
    // Chirurgie prévue : vétérinaire → sa fiche patient ; propriétaire → santé.
    if (type == 'sante_vet' || type == 'chirurgie_prevue') {
      final animalId = data is Map ? (data['animalId'] as String?) : null;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnimalFichePage(
            animalId: animalId,
            readOnly: true,
            initialTabIndex: 2, // Santé tab in owner mode (0=Identité, 1=Repro, 2=Santé)
          ),
        ));
      }
      return;
    }
    if (type == 'vet_access_reponse') {
      final approved = data is Map ? data['approved'] as bool? : null;
      if (approved == true) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => const VetPatientsPage(),
        ));
      }
      return;
    }
    if (type == 'pension_acces') {
      final pensionUid = data is Map ? data['pensionUid'] as String? : null;
      final pensionNom = data is Map ? data['pensionNom'] as String? : null;
      final animalId   = data is Map ? data['animalId']   as String? : null;
      final animalNom  = data is Map ? data['animalNom']  as String? : null;
      if (pensionUid != null && animalId != null) {
        await _showPensionAccesDialog(
          pensionUid: pensionUid,
          pensionNom: pensionNom ?? 'La pension',
          animalId: animalId,
          animalNom: animalNom ?? 'votre animal',
        );
      }
      return;
    }
    if (type == 'pension_acces_reponse') {
      final animalId  = data is Map ? data['animalId']  as String? : null;
      final animalNom = data is Map ? data['animalNom'] as String? : null;
      final approved  = data is Map ? data['approved']  as bool?   : null;
      if (approved == true && animalId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnimalFichePensionPage(
            animalId: animalId,
            animalNom: animalNom,
          ),
        ));
      }
      return;
    }
    // Document de la fiche bientôt expiré → onglet Documents (fiche
    // particulier), ou fiche pro si l'animal est à l'élevage / l'asso.
    if (type == 'document_expiration') {
      final animalId = data is Map ? data['animalId'] as String? : null;
      if (animalId != null) {
        Map<String, dynamic>? a;
        try {
          a = await Supabase.instance.client.from('animaux')
              .select('uid_eleveur, is_association').eq('id', animalId).maybeSingle();
        } catch (_) {}
        if (!mounted) return;
        final pro = a != null && a['uid_eleveur'] == FirebaseAuth.instance.currentUser?.uid;
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => pro
              ? AnimalFichePage(animalId: animalId, readOnly: false, isAssociation: a?['is_association'] == true)
              : AnimalFicheParticulierPage(animalId: animalId, initialTab: 3),
        ));
      }
      return;
    }
    // Compte rendu / ordonnance ajouté par un pro → onglet Documents de la
    // fiche animal (particulier).
    if (type == 'compte_rendu_recu') {
      final animalId = data is Map ? data['animalId'] as String? : null;
      final crId = data is Map ? data['crId']?.toString() : null;
      if (animalId != null) {
        // Onglet Consultations, compte rendu concerné mis en avant.
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnimalFicheParticulierPage(animalId: animalId, initialTabLabel: 'Consultations', crCible: crId),
        ));
      }
      return;
    }
    // Saisie du vétérinaire dans le carnet (vaccin, traitement, visite…) —
    // notifyOwnerVetEntry, type « vet_<acte> » → onglet Carnet de santé.
    if ((type ?? '').startsWith('vet_') && !(type ?? '').startsWith('vet_access')) {
      final animalId = data is Map ? (data['animal_id'] ?? data['animalId'])?.toString() : null;
      if (animalId != null && animalId.isNotEmpty) {
        Map<String, dynamic>? a;
        try {
          a = await Supabase.instance.client.from('animaux')
              .select('uid_eleveur, is_association').eq('id', animalId).maybeSingle();
        } catch (_) {}
        if (!mounted) return;
        final pro = a != null && a['uid_eleveur'] == FirebaseAuth.instance.currentUser?.uid;
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => pro
              ? AnimalFichePage(animalId: animalId, readOnly: false, isAssociation: a?['is_association'] == true)
              : AnimalFicheParticulierPage(animalId: animalId, initialTabLabel: 'Carnet de santé'),
        ));
      }
      return;
    }
    // Fin d'abonnement / d'essai gratuit (functions/abonnements.js) → page
    // d'abonnement du métier concerné.
    // Pause, résiliation, prélèvement refusé, rappel de renouvellement
    // (lib/abonnement-gestion.ts côté site) → « Mon abonnement ».
    if (type == 'abonnement_gestion') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const MonAbonnementPage()));
      return;
    }
    if (type == 'abonnement_expiration') {
      final profil = (data is Map ? data['profilType']?.toString() : null) ?? User_Info.catPro;
      final Widget page = switch (profil) {
        'garde' => const GardeAbonnementPage(),
        'pension' => const PensionAbonnementPage(),
        'education' => const EducationAbonnementPage(),
        'veterinaire' => const VetAbonnementPage(),
        'sante' || 'marechal_ferrant' => SanteAbonnementPage(profilType: profil),
        'toilettage' => const ToilettageAbonnementPage(),
        'photographe' => const PhotographeAbonnementPage(),
        _ => const AbonnementPage(),
      };
      await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
      return;
    }
    // Rapport de garde / visite / promenade — nouvelle reçue par le
    // propriétaire (module garde / pet-sitting). Contenu dans pension_updates.
    // Toilettage terminé (prévenu par le salon) → fiche de l'animal.
    // Compte rendu de toilettage partagé → onglet Consultations de l'animal.
    // Récupération d'animal : demande reçue (élevage) / réponse / fiche récupérée.
    if (type == 'animal_recuperation') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const RecuperationsPage()));
      return;
    }
    if (type == 'animal_recuperation_reponse' || type == 'animal_recupere') {
      final animalId = data is Map ? data['animalId']?.toString() : null;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => type == 'animal_recupere'
            ? AnimalFichePage(animalId: animalId)
            : AnimalFicheParticulierPage(animalId: animalId)));
      }
      return;
    }
    // Galerie photo partagée par un photographe → galerie privée.
    // Sélection confirmée (photographe) / livraison prête ou bientôt expirée.
    if (type == 'galerie_selection_recue' || type == 'galerie_livree' || type == 'galerie_expiration') {
      final albumId = data is Map ? data['albumId'] as String? : null;
      if (albumId != null) {
        final pro = type == 'galerie_selection_recue' || (type == 'galerie_expiration' && User_Info.catPro == 'photographe');
        await Navigator.push(context, MaterialPageRoute(builder: (_) =>
            pro ? PhotographeAlbumPage(albumId: albumId) : GalerieClientPage(albumId: albumId)));
      }
      return;
    }
    if (type == 'galerie_disponible') {
      final albumId = data is Map ? data['albumId'] as String? : null;
      await Navigator.push(context, MaterialPageRoute(builder: (_) =>
          albumId != null ? GalerieClientPage(albumId: albumId) : const MesGaleriesPhotoPage()));
      return;
    }
    if (type == 'toilettage_cr') {
      final animalId = data is Map ? data['animalId'] as String? : null;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => AnimalFicheParticulierPage(animalId: animalId, initialTab: 3)));
      }
      return;
    }
    if (type == 'toilettage_pret') {
      final animalId = data is Map ? data['animalId'] as String? : null;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => AnimalFicheParticulierPage(animalId: animalId)));
      }
      return;
    }
    if (type == 'visite_rapport' || type == 'garde_journal') {
      final animalId  = data is Map ? data['animalId'] as String? : null;
      final animalNom = data is Map ? data['animalNom'] as String? : null;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => PensionJournalPage(
            animalId: animalId,
            animalNom: animalNom ?? 'Animal',
            readOnly: true,
          ),
        ));
      }
      return;
    }
    // Journal de séjour — nouvelle reçue par le propriétaire (lecture seule)
    if (type == 'pension_journal') {
      final animalId  = data is Map ? data['animalId']  as String? : null;
      final animalNom = data is Map ? data['animalNom'] as String? : null;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => PensionJournalPage(
            animalId: animalId,
            animalNom: animalNom ?? 'Animal',
            readOnly: true,
          ),
        ));
      }
      return;
    }
    // Journal de séjour — like/réponse du propriétaire reçu par la pension
    if (type == 'pension_journal_reply') {
      final animalId  = data is Map ? data['animalId']  as String? : null;
      final animalNom = data is Map ? data['animalNom'] as String? : null;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => PensionJournalPage(
            animalId: animalId,
            animalNom: animalNom ?? 'Animal',
          ),
        ));
      }
      return;
    }
    // Facture de pension reçue par le propriétaire — ouvre la facture
    // (PDF Firebase ou page /facture-pension/<token> du site).
    if (type == 'facture_pension') {
      var url = data is Map ? data['url'] as String? : null;
      if (url != null && url.startsWith('/')) url = '$kSiteBaseUrl$url';
      if (url != null) await ouvrirDocument(context, url);
      return;
    }
    // Exercices attribués / rappels → onglet Éducation de la fiche, là où la
    // famille les voit et les marque faits (pas la liste des comptes rendus).
    if (type == 'education_exercice_assigne' || type == 'education_exercice_rappel') {
      final animalId = data is Map ? data['animalId']?.toString() : null;
      if (animalId != null && animalId.isNotEmpty) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnimalFicheParticulierPage(animalId: animalId, initialTabLabel: 'Éducation'),
        ));
      }
      return;
    }
    // Suivi éducatif (rapport de séance, objectif atteint, bilan) — propriétaire
    if (type == 'education_rapport' || type == 'education_objectif_acquis' ||
        type == 'education_bilan' || type == 'education_forfait_bas' ||
        type == 'education_attestation') {
      final animalId  = data is Map ? data['animalId']  as String? : null;
      final animalNom = data is Map ? data['animalNom'] as String? : null;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => EducationRapportsPage(
            animalId: animalId,
            animalNom: animalNom ?? 'Animal',
          ),
        ));
      }
      return;
    }
    // « Donnez votre avis » après une séance terminée — ouvre la vitrine
    // publique du pro (section avis en bas de page).
    // Nouvel avis / avis modifié (reçu par le pro) : ses avis, sur sa vitrine.
    if (type == 'avis_demande' || type == 'new_avis_pro') {
      final proUid = data is Map ? data['pro_uid'] as String? : null;
      final proProfileId = data is Map ? data['pro_profile_id'] as String? : null;
      final proNom = data is Map ? data['pro_nom'] as String? : null;
      if (proUid != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => ServiceDetailPage(
            proUid: proUid,
            profileTableId: (proProfileId != null && proProfileId.isNotEmpty) ? proProfileId : null,
            categoryLabel: proNom ?? 'Professionnel',
            categoryColor: _teal,
          ),
        ));
      }
      return;
    }
    // Inscription d'un client à un cours collectif — reçu par l'éducateur.
    // Ouvre directement la fiche du cours (là où confirmer/refuser se fait)
    // plutôt que la liste générale — sans ça il fallait retrouver le bon
    // cours à la main avant de pouvoir valider la demande.
    if (type == 'cours_collectif_inscription') {
      final coursId = data is Map ? data['coursId'] as String? : null;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => coursId != null && coursId.isNotEmpty
            ? CoursCollectifDetailPage(coursId: coursId)
            : const ProAgendaPage(ongletAgenda: true),
      ));
      return;
    }
    // Retour d'une famille sur un exercice — reçu par l'éducateur
    if (type == 'education_retour_exercice') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => const ProClientsPage(),
      ));
      return;
    }
    // Devis reçu par le client. Nouveau : le devis est un contrat signable
    // (documents_animaux) → ouvre la signature dans l'appli. Ancien lien
    // /devis/<token> → navigateur (compat).
    if (type == 'devis_recu') {
      final token = data is Map ? data['token'] as String? : null;
      final urlStr = data is Map ? data['url'] as String? : null;
      if (urlStr != null && urlStr.contains('/signer-contrat/')) {
        final tok = _tokenFromUrl(urlStr) ?? token;
        if (tok != null) {
          await Navigator.push(context, MaterialPageRoute(
            builder: (_) => ContratSignaturePage(token: tok),
          ));
        }
      } else if (token != null) {
        await launchUrl(Uri.parse('$kSiteBaseUrl/devis/$token'), mode: LaunchMode.externalApplication);
      }
      return;
    }
    // Devis accepté/refusé par le client — reçu par le pro
    if (type == 'devis_accepte' || type == 'devis_refuse') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => const DevisPage(),
      ));
      return;
    }
    // Côté ÉMETTEUR (association, élevage, pro…) : « contrat signé » ouvre
    // directement le contrat — avant : « Mes contrats » du particulier
    // (contrat_signe_complet est envoyé aux deux parties) ou les contrats de
    // l'élevage même pour une association.
    if (type == 'contrat_signe_complet' || type == 'contrat_signe_acquereur') {
      final token = (data is Map ? data['token'] as String? : null)
          ?? _tokenFromUrl(data is Map ? data['url'] as String? : null)
          ?? _tokenFromUrl(data is Map ? data['signingUrl'] as String? : null);
      final docId = data is Map ? data['documentId'] as String? : null;
      final myUid = FirebaseAuth.instance.currentUser?.uid;
      try {
        final supa = Supabase.instance.client;
        Map<String, dynamic>? doc;
        if (token != null) {
          doc = await supa.from('documents_animaux').select('id, token, uid_eleveur')
              .eq('token', token).setHeader('x-pm-token', token).maybeSingle();
        }
        // Notifs créées par le site : `token` contient l'id du document.
        final idRecherche = docId ?? (doc == null ? token : null);
        if (doc == null && idRecherche != null) {
          try {
            doc = await supa.from('documents_animaux').select('id, token, uid_eleveur')
                .eq('id', idRecherche).maybeSingle();
          } catch (_) {}
        }
        if (doc != null && doc['uid_eleveur'] == myUid) {
          if (!mounted) return;
          await Navigator.push(context, MaterialPageRoute(
            builder: (_) => ContratSignaturePage(token: doc!['token'] as String?, documentId: doc['id']?.toString()),
          ));
          return;
        }
      } catch (_) {}
    }
    // Notifications contrats reçues par l'ACQUÉREUR → sa page « Mes contrats »
    // (le contrat concerné y est mis en avant « À signer »), jamais le lien web.
    if (type == 'contrat_signe_eleveur' ||
        type == 'contrat_signe_complet' ||
        type == 'contrat_invite' ||
        type == 'contrat_a_signer') {
      final token = data is Map ? data['token'] as String? : null;
      final docId = data is Map ? data['documentId'] as String? : null;
      final urlTok = _tokenFromUrl(data is Map ? data['url'] as String? : null)
          ?? _tokenFromUrl(data is Map ? data['signingUrl'] as String? : null);
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => MesContratsParticulierPage(highlightToken: token ?? urlTok, highlightDocId: docId),
      ));
      return;
    }
    // L'acquéreur a signé → le vendeur (éleveur) atterrit sur « Mes contrats »
    // (Administratif), le contrat concerné surligné et ouvert pour confirmer.
    if (type == 'contrat_signe_acquereur') {
      final token = data is Map ? data['token'] as String? : null;
      final docId = data is Map ? data['documentId'] as String? : null;
      final urlTok = _tokenFromUrl(data is Map ? data['url'] as String? : null)
          ?? _tokenFromUrl(data is Map ? data['signingUrl'] as String? : null);
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => ContratReservationPage(
          highlightDocId: docId,
          highlightToken: token ?? urlTok,
        ),
      ));
      return;
    }
    // Balades ludiques : nouvel avis (créateur) ou parcours terminé (joueur)
    // → fiche du parcours.
    // Animal en co-propriété déclaré perdu → Mes alertes.
    // Clinique : brouillon d'ASV à valider → liste des CR à valider.
    if (type == 'cr_a_valider') {
      // Praticien employé : ouvrir au nom de la clinique (pas son profil).
      final cUid = data is Map ? data['cliniqueUid']?.toString() : null;
      final cPid = data is Map ? data['cliniqueProfileId']?.toString() : null;
      final pourClinique = cUid != null && cPid != null && cUid != FirebaseAuth.instance.currentUser?.uid;
      if (pourClinique) AgendaContexte.ouvrir(uid: cUid, profileId: cPid, catPro: 'veterinaire');
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const CrAValiderPage()));
      if (pourClinique) AgendaContexte.fermer();
      return;
    }
    // Badge influenceur accordé / refusé / retiré (admin du site) → page de
    // la demande, qui affiche le statut.
    if (type == 'influenceur_approuve' || type == 'influenceur_refuse' ||
        type == 'influenceur_revoque') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => const InfluencerRequestPage(),
      ));
      return;
    }
    if (type == 'alerte_perdu_copro') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const MesAlertesPage()));
      return;
    }
    if (type == 'balade_ludique_avis' || type == 'balade_ludique_xp') {
      final baladeId = data is Map ? data['balade_id']?.toString() : null;
      if (baladeId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => BaladeLudiqueDetailPage(baladeId: baladeId),
        ));
      }
      return;
    }
    if (type == 'contrat_saillie_invite') {
      final token = data is Map ? data['token'] as String? : null;
      final docId = data is Map ? data['documentId'] as String? : null;
      final urlTok = _tokenFromUrl(data is Map ? data['url'] as String? : null)
          ?? _tokenFromUrl(data is Map ? data['signingUrl'] as String? : null);
      if (token != null || docId != null || urlTok != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => ContratSignaturePage(token: token ?? urlTok, documentId: docId),
        ));
      }
      return;
    }
    // Alerte de stock bas → inventaire, fiche de l'article ouverte
    if (type == 'inventaire_alerte') {
      final itemId = data is Map ? data['itemId']?.toString() : null;
      // Notif reçue en tant qu'employé (catégorie « Stock bas ») : c'est
      // l'inventaire de l'éleveur qu'il faut ouvrir, en lecture seule — la
      // modification reste accessible via Mes Employeurs selon ses droits.
      final eleveurUid = data is Map ? data['eleveurUid']?.toString() : null;
      final isEmploye = eleveurUid != null && eleveurUid != FirebaseAuth.instance.currentUser?.uid;
      final profId = isEmploye
          ? (data['eleveurProfileId']?.toString())
          : notif['profile_id'] as String?;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => InventairePage(
          eleveurProfileIdOverride: profId,
          eleveurUidOverride: isEmploye ? eleveurUid : null,
          readOnly: isEmploye,
          focusItemId: itemId,
        ),
      ));
      return;
    }
    // Nouveau bilan morphologique réalisé par un professionnel → ouvre le
    // compte rendu en lecture seule (accessible depuis l'onglet Morphologie
    // de la fiche animal, mais on évite au propriétaire d'avoir à le rouvrir).
    if (type == 'morpho_bilan') {
      final suiviId = data is Map ? data['suiviId']?.toString() : null;
      final espece = data is Map ? data['espece']?.toString() : null;
      if (suiviId != null) {
        try {
          final suivi = await Supabase.instance.client.from('suivis_morpho').select().eq('id', suiviId).maybeSingle();
          if (suivi != null && mounted) {
            await Navigator.push(context, MaterialPageRoute(
              builder: (_) => MorphoDetailPage(suivi: suivi, espece: espece ?? 'chien', readOnly: true),
            ));
          }
        } catch (_) {}
      }
      return;
    }
    if (type == 'contrat_refuse' || type == 'contrat_expire') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => const ContratReservationPage(),
      ));
      return;
    }
    // Certificat d'engagement — à signer (acquéreur) OU signé (cédant)
    if (type == 'certificat_a_signer' || type == 'certificat_signe') {
      final tok = (data is Map ? data['token'] as String? : null)
          ?? _tokenFromUrl(data is Map ? data['url'] as String? : null);
      if (tok != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => ContratSignaturePage(certificatEngagementToken: tok),
        ));
      }
      return;
    }
    // Cession — signature demandée à l'acquéreur → signer le récap DANS l'appli
    if (type == 'cession_signature_demandee') {
      final token = data is Map ? data['token'] as String? : null;
      final docId = data is Map ? data['documentId'] as String? : null;
      final urlTok = _tokenFromUrl(data is Map ? data['url'] as String? : null)
          ?? _tokenFromUrl(data is Map ? data['signingUrl'] as String? : null);
      if (docId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => ContratSignaturePage(documentId: docId, token: token),
        ));
      } else if (token != null || urlTok != null) {
        // token de cessions → récap ; token via URL /signer-contrat → contrat
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => ContratSignaturePage(cessionToken: token ?? urlTok),
        ));
      } else {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => const MesContratsParticulierPage(),
        ));
      }
      return;
    }
    // Cession confirmée côté acquéreur → ouvrir la fiche de l'animal reçu
    if (type == 'cession_confirmee') {
      final animalId = data is Map ? data['animalId'] as String? : null;
      if (!mounted) return;
      if (animalId != null) {
        await _ouvrirAnimalRecu(animalId);
      } else {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => const AnimauxAcquisPage(),
        ));
      }
      return;
    }
    // Cession signée par l'acquéreur → le cédant doit confirmer → ouvrir la fiche
    if (type == 'cession_signee_acquereur') {
      final animalId = data is Map ? data['animalId'] as String? : null;
      if (!mounted) return;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnimalFichePage(animalId: animalId, readOnly: false),
        ));
      }
      return;
    }
    // Cession révoquée → juste marquer lue (déjà fait)
    if (type == 'cession_revoquee') return;
    // Co-propriétaires d'un animal → ouvre la fiche particulier (invitation,
    // transfert de propriété principal, retrait…). La fiche affiche le bandeau
    // d'invitation ou le sheet « Propriétaires » selon le cas.
    if (type == 'coproprio_invitation' ||
        type == 'coproprio_invitation_acceptee' ||
        type == 'coproprio_invitation_refusee' ||
        type == 'coproprio_retire' ||
        type == 'coproprio_quitte' ||
        type == 'coproprio_transfert_propose' ||
        type == 'coproprio_transfert_accepte') {
      final animalId = data is Map ? data['animal_id'] as String? : null;
      if (!mounted) return;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnimalFicheParticulierPage(animalId: animalId),
        ));
      }
      return;
    }
    // Suivi stérilisation / anniversaires côté éleveur → onglet « Suivi »
    if (type == 'sterilisation_declaree' || type == 'sterilisation_a_valider' ||
        type == 'sterilisation_rappel' || type == 'cession_anniversaire') {
      // Anniversaire : fenêtre « Envoyer mes vœux » ouverte pour CET animal.
      final voeux = type == 'cession_anniversaire' && data is Map ? data['animalId']?.toString() : null;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => MesAnimauxPage(initialTab: 2, voeuxAnimalId: voeux),
      ));
      return;
    }
    // Stérilisation : validée / relance famille (côté acquéreur) → fiche animal
    if (type == 'sterilisation_validee' || type == 'sterilisation_relance') {
      final animalId = data is Map ? data['animalId'] as String? : null;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnimalFicheParticulierPage(animalId: animalId),
        ));
      }
      return;
    }
    // Animal reçu par l'acquéreur (cession simple sans signature)
    if (type == 'cession_animal') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => const AnimauxAcquisPage(),
      ));
      return;
    }
    // Rappel vaccin → fiche santé de l'animal
    if (type == 'rappel_vaccin') {
      final animalId = data is Map ? data['animalId'] as String? : null;
      if (animalId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnimalFichePage(animalId: animalId, readOnly: false, initialTabIndex: 2),
        ));
      } else {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => const MesAnimauxPage(),
        ));
      }
      return;
    }
    // Profil validé / en attente → rester sur BottomNav (pas de page profil dédiée)
    if (type == 'profil_en_attente' || type == 'profil_valide') return;
    // Refus (lieu, photo, équipement) : Mes contributions, avec le motif et,
    // pour un lieu, « Modifier et renvoyer » / « Supprimer ».
    if (type == 'lieu_naturel_refuse' || type == 'amenity_refuse' || type == 'photo_lieu_refusee'
        || type == 'lieu_naturel_retrait') {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const MesContributionsNaturePage()));
      return;
    }
    if (type == 'lieu_naturel_valide' || type == 'amenity_valide' || type == 'photo_lieu_validee') {
      final lieuId = data is Map ? data['lieuId'] as String? : null;
      if (lieuId != null) {
        final supa = Supabase.instance.client;
        final res = await supa.from('natural_places').select().eq('id', lieuId).maybeSingle();
        if (mounted && res != null) {
          await Navigator.push(context, MaterialPageRoute(
            builder: (_) => NaturalPlaceDetailPage(place: Map<String, dynamic>.from(res)),
          ));
        }
      }
      return;
    }
    if (type == 'annonce_expiration' && annonceId != null) {
      final supa = Supabase.instance.client;
      final res = await supa.from('annonces').select().eq('id', annonceId).maybeSingle();
      if (!mounted || res == null) return;
      final annonceData = Map<String, dynamic>.from(res);
      final titre = (annonceData['titre'] as String?)?.trim();
      final label = (titre != null && titre.isNotEmpty) ? titre : 'Cette annonce';
      // Renouvellement en un tap directement depuis la notif, sans rouvrir
      // tout le formulaire d'édition — l'utilisateur peut quand même choisir
      // de voir l'annonce d'abord.
      final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Annonce bientôt expirée',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          content: Text('$label va bientôt expirer. La renouveler pour 30 jours de plus ?',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 13)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'voir'),
              child: const Text('Voir l\'annonce', style: TextStyle(color: Colors.grey, fontFamily: 'Galey')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'renouveler'),
              child: const Text('Renouveler',
                  style: TextStyle(color: Color(0xFF0C5C6C), fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (action == 'renouveler') {
        try {
          final ouvert = await renewAnnonceListing(context, annonceId);
          if (ouvert && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text("Paiement ouvert : l'annonce sera prolongée dès le paiement.", style: TextStyle(fontFamily: 'Galey')),
                backgroundColor: Color(0xFF6E9E57)));
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
                backgroundColor: Colors.redAccent));
          }
        }
      } else if (action == 'voir') {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnnonceDetailPage(annonceId: annonceId!, initialData: annonceData),
        ));
      }
      return;
    }
    if (type == 'alerte_perdu') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => AnimauxPerdusPage(initialAlertId: alerteId),
      ));
    } else if (type == 'like' && annonceId != null) {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => AnnoncesFeedPage(
          initialAnnonceId: annonceId,
          initialBebeIndex: bebeIndex,
        ),
      ));
    } else if (type == 'chaleur') {
      // Ouvre directement la fiche de l'animal, onglet Repro → sous-onglet
      // Chaleurs (1re position pour une femelle), pas la liste générique —
      // l'éleveur comme l'employé à qui le suivi a été confié tombent
      // directement dessus.
      final animalId = data is Map ? data['animalId'] as String? : null;
      if (animalId != null) {
        String? eleveurUidOverride;
        try {
          final animal = await Supabase.instance.client
              .from('animaux').select('uid_eleveur').eq('id', animalId).maybeSingle();
          final ownerUid = animal?['uid_eleveur'] as String?;
          final currentUid = FirebaseAuth.instance.currentUser?.uid;
          if (ownerUid != null && currentUid != null && ownerUid != currentUid) {
            eleveurUidOverride = ownerUid;
          }
        } catch (_) {}
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => AnimalFichePage(
            animalId: animalId,
            readOnly: true,
            showReproTab: true,
            initialTabIndex: 2, // 0=Identité, 1=Santé, 2=Repro (mode éleveur/showReproTab)
            eleveurUidOverride: eleveurUidOverride,
          ),
        ));
      }
    } else if (type == 'animal_evolution') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => const MesAnimauxPage(),
      ));
    } else if (type == 'promenade_join' || type == 'promenade_accepte' || type == 'promenade_refuse'
        || type == 'promenade_annulee' || type == 'promenade_modifiee' || type == 'promenade_invite') {
      final promenadeId = data is Map ? data['promenadeId'] as String? : null;
      if (promenadeId != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => PromenadeDetailPage(promenadeId: promenadeId),
        ));
      }
    } else if (type == 'petfriend_request' || type == 'petfriend_accepted') {
      // Sans le profil précis (émetteur + moi), on retombait sur le profil
      // is_main de l'émetteur et sur MON profil actif du moment — ce qui
      // pouvait afficher une tout autre relation (ex. ma propre demande
      // envoyée à un autre de ses profils) au lieu de celle de la notif.
      final fromUid = data is Map ? data['fromUid'] as String? : null;
      final fromProfileId = data is Map ? data['fromProfileId'] as String? : null;
      final myTargetedProfileId = notif['profile_id'] as String?;
      if (fromUid != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => PublicProfilePage(
            targetUid: fromUid,
            targetProfileId: fromProfileId,
            myProfileIdOverride: myTargetedProfileId,
          ),
        ));
      }
    } else if (type == 'social_like' || type == 'social_comment' || type == 'social_mention') {
      // "a aimé votre post" / "a commenté votre post" / "vous a mentionné"
      // (Pets Social) — ouvre le post, et pour un commentaire, scrolle
      // jusqu'à lui et le surligne.
      final postId = data is Map ? data['post_id'] as String? : null;
      final commentId = data is Map ? data['comment_id'] as String? : null;
      if (postId != null) {
        await openSharedSocialPost(context, postId,
            highlightCommentId: type == 'social_comment' ? commentId : null);
      }
    } else if (type == 'story_like') {
      // La story elle-même est éphémère (24h) — pas de lien direct fiable,
      // on ramène sur le fil Pets Social où vit le bandeau de stories.
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const SocialFeedPage()));
    } else if (type == 'forum_mention' || type == 'forum_reponse') {
      final sujetId = data is Map ? data['sujetId'] as String? : null;
      if (sujetId != null) await openForumSujet(context, sujetId);
    } else if (type == 'groupe_mention') {
      final groupeId = data is Map ? data['groupeId'] as String? : null;
      if (groupeId != null) await openGroupeById(context, groupeId);
    } else if (type == 'groupe_demande' || type == 'groupe_accepte' || type == 'groupe_refuse'
        || type == 'groupe_post_attente' || type == 'groupe_post_publie' || type == 'groupe_post_refuse' || type == 'groupe_signalement') {
      // Demande d'adhésion (admin : onglet Demandes du groupe) / réponse à ma demande.
      final groupeId = data is Map ? data['groupe_id']?.toString() : null;
      if (groupeId != null) await openGroupeById(context, groupeId);
    } else if (type == 'moderation') {
      // Avertissement / suspension / contenu retiré : Paramètres → Connexion et sécurité → Avertissements.
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const AvertissementsPage()));
    } else if (type == 'lieu_moderation') {
      // Lieu publié / à compléter / refusé, correction, revendication.
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const MesContributionsLieuxPage()));
    } else if (type == 'social_follow') {
      final actorUid = data is Map ? data['actor_uid'] as String? : null;
      if (actorUid != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => PublicProfilePage(targetUid: actorUid),
        ));
      }
    } else if (type == 'cogerance_invitation' || type == 'cogerance_acceptee'
        || type == 'cogerance_refusee' || type == 'cogerance_resiliee') {
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => const CogerancePage(),
      ));
    } else if (type == 'conge_demande') {
      // Employeur : ouvre directement l'onglet Congés du bon profil (pas
      // forcément éleveur — profileType vient de la relation exacte qui a
      // reçu la demande, cf. _DemanderCongeSheet).
      final profileType = data is Map ? data['profileType'] as String? : null;
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => EmployesPage(
          isAssociation: profileType == 'association',
          profileType: (profileType == 'eleveur' || profileType == 'association') ? null : profileType,
          initialTab: 2,
        ),
      ));
    } else if (type == 'conge_reponse') {
      // Employé : sa demande vit dans le sheet "Demander un congé" du bon
      // employeur, pas de deep-link direct — Mes Employeurs reste le point
      // d'entrée le plus fiable.
      await Navigator.push(context, MaterialPageRoute(
        builder: (_) => const MesEmployeursPage(),
      ));
    } else if (type == 'employee_invite') {
      final eleveurUid = data is Map ? data['eleveurUid'] as String? : null;
      final eleveurNom = data is Map ? (data['eleveurNom'] as String? ?? 'Mon employeur') : 'Mon employeur';
      if (eleveurUid != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => EmployeurDetailPage(
            eleveurUid: eleveurUid,
            eleveurNom: eleveurNom,
          ),
        ));
      }
    } else if (type == 'tache') {
      final eleveurUid = data is Map ? data['eleveurUid'] as String? : null;
      if (eleveurUid != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => EmployeurDetailPage(
            eleveurUid: eleveurUid,
            eleveurNom: 'Mon employeur',
          ),
        ));
      } else {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => const MesEmployeursPage(),
        ));
      }
    } else if (type == 'tache_assignee') {
      final tacheId = data is Map ? data['tacheId'] : null;
      Map<String, dynamic>? tache;
      if (tacheId != null) {
        try {
          tache = await Supabase.instance.client
              .from('taches_elevage')
              .select()
              .eq('id', tacheId)
              .maybeSingle();
        } catch (_) {}
      }
      if (!mounted) return;
      if (tache != null) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => TacheDetailPage(tache: tache!),
        ));
      } else {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => const MesEmployeursPage(),
        ));
      }
    }
  }

  // ── Helpers profil ────────────────────────────────────────────────────────

  static String _profileTypeLabel(String type) => switch (type) {
    'particulier'      => 'Particulier',
    'eleveur'          => 'Éleveur',
    'veterinaire'      => 'Vétérinaire',
    'sante'            => 'Santé animale',
    'education'        => 'Éducation',
    'garde'            => 'Garde',
    'pension'          => 'Pension',
    'toilettage'       => 'Toilettage',
    'photographe'      => 'Photographe',
    'marechal_ferrant' => 'Maréchal-ferrant',
    'taxi_animalier'   => 'Taxi animalier',
    _                  => type,
  };

  static String _profileTypeEmoji(String type) => switch (type) {
    'particulier'      => '👤',
    'eleveur'          => '🐾',
    'veterinaire'      => '🏥',
    'sante'            => '💆',
    'education'        => '🧠',
    'garde'            => '🏠',
    'pension'          => '🏨',
    'toilettage'       => '✂️',
    'photographe'      => '📷',
    'marechal_ferrant' => '🔨',
    'taxi_animalier'   => '🚕',
    _                  => '👤',
  };

  Widget _profileBadge(String type) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: _teal.withAlpha(18),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: _teal.withAlpha(38)),
    ),
    child: Text(
      '${_profileTypeEmoji(type)} ${_profileTypeLabel(type)}',
      style: const TextStyle(
        fontFamily: 'Galey', fontSize: 10, color: _teal, fontWeight: FontWeight.w600),
    ),
  );

  String get _currentProfileType {
    if (User_Info.catPro.isNotEmpty) return User_Info.catPro;
    if (User_Info.isAssociation) return 'association';
    if (User_Info.isElevage) return 'eleveur';
    return 'particulier';
  }

  Future<void> _switchToProfileType(String profileType) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    // Toujours passer par applyProfile (même pour le profil principal) : il
    // renseigne activeProfileId correctement. L'ancien repli sur
    // updateUserInfo() pour le profil principal remettait activeProfileId à
    // '' sans jamais le réappliquer — les notifications scopées par
    // profile_id (le cas normal) n'étaient alors plus jamais comptées comme
    // lues pour ce profil après un aller-retour, elles réapparaissaient
    // comme non lues.
    final profiles = await ProfileService.loadProfiles(uid);
    final match = profiles.firstWhere(
      (p) => p['profile_type'] == profileType,
      orElse: () => {},
    );
    if (match.isNotEmpty) User_Info.applyProfile(match);

    if (mounted) {
      navigatorKey.currentState?.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => BottomNav()), (_) => false);
    }
  }

  Future<bool> _confirmProfileSwitch(String profileType) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(children: [
              Text(_profileTypeEmoji(profileType), style: const TextStyle(fontSize: 20)),
              const SizedBox(width: 8),
              const Expanded(child: Text('Changer de profil ?',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16))),
            ]),
            content: Text(
              'Cette notification concerne votre profil ${_profileTypeLabel(profileType)}.\n\nBasculer vers ce profil ?',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 14, height: 1.5)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey'))),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                style: FilledButton.styleFrom(
                  backgroundColor: _teal,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                child: Text('Basculer — ${_profileTypeLabel(profileType)}',
                    style: const TextStyle(fontFamily: 'Galey'))),
            ],
          ),
        ) ??
        false;
  }

  String _timeAgo(String? isoDate) {
    if (isoDate == null) return '';
    final dt = DateTime.tryParse(isoDate)?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'À l\'instant';
    if (diff.inMinutes < 60) return 'Il y a ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'Il y a ${diff.inHours} h';
    if (diff.inDays < 7) return 'Il y a ${diff.inDays} j';
    return DateFormat('dd/MM/yyyy', 'fr').format(dt);
  }

  IconData _iconFor(String? type) {
    switch (type) {
      case 'alerte_perdu':  return Icons.location_searching;
      case 'coproprio_invitation':
      case 'coproprio_transfert_propose':   return Icons.people_alt_outlined;
      case 'coproprio_invitation_acceptee':
      case 'coproprio_transfert_accepte':   return Icons.check_circle_outline;
      case 'coproprio_invitation_refusee':
      case 'coproprio_retire':
      case 'coproprio_quitte':              return Icons.person_remove_outlined;
      case 'message':       return Icons.chat_bubble_outline;
      case 'like':          return Icons.favorite;
      case 'social_like':    return Icons.favorite_outline;
      case 'social_comment': return Icons.mode_comment_outlined;
      case 'social_follow':  return Icons.person_add_alt_outlined;
      case 'social_mention':
      case 'forum_mention':
      case 'groupe_mention': return Icons.alternate_email;
      case 'forum_reponse':  return Icons.forum_outlined;
      case 'groupe_demande': return Icons.group_add_outlined;
      case 'groupe_accepte': return Icons.how_to_reg_outlined;
      case 'groupe_refuse': return Icons.group_off_outlined;
      case 'groupe_post_attente': return Icons.hourglass_top;
      case 'groupe_post_publie': return Icons.check_circle_outline;
      case 'groupe_post_refuse': return Icons.cancel_outlined;
      case 'groupe_signalement': return Icons.flag_outlined;
      case 'chaleur':
      case 'chaleurs_groupe': return Icons.spa;
      case 'protocoles_jour': return Icons.checklist_rounded;
      case 'animal_evolution': return Icons.auto_awesome;
      case 'rappel_vaccin': return Icons.vaccines_outlined;
      case 'document_expiration': return Icons.description_outlined;
      case 'chirurgie_prevue': return Icons.local_hospital_outlined;
      case 'tache':         return Icons.task_alt;
      case 'employee_invite': return Icons.handshake_outlined;
      case 'annonce_expiration': return Icons.warning_amber_outlined;
      case 'vet_access_demande':  return Icons.medical_services_outlined;
      case 'vet_access_reponse':  return Icons.check_circle_outline;
      case 'sante_vet':           return Icons.medical_services_outlined;
      case 'pension_acces':         return Icons.home_work_outlined;
      case 'pension_acces_reponse': return Icons.check_circle_outline;
      case 'pension_journal':
      case 'pension_journal_reply':
      case 'visite_rapport':
      case 'garde_journal':         return Icons.photo_camera_back_outlined;
      case 'compte_rendu_recu':     return Icons.description_outlined;
      case 'morpho_bilan':          return Icons.accessibility_new;
      case 'education_rapport':     return Icons.school_outlined;
      case 'education_objectif_acquis': return Icons.flag_outlined;
      case 'education_exercice_assigne': return Icons.fitness_center_outlined;
      case 'education_retour_exercice': return Icons.forum_outlined;
      case 'education_exercice_rappel': return Icons.alarm_outlined;
      case 'education_bilan': return Icons.assignment_outlined;
      case 'education_forfait_bas': return Icons.confirmation_number_outlined;
      case 'education_attestation': return Icons.workspace_premium_outlined;
      case 'avis_demande':          return Icons.star_outline;
      case 'cours_collectif_inscription': return Icons.groups_outlined;
      case 'devis_recu':             return Icons.request_quote_outlined;
      case 'devis_accepte':          return Icons.check_circle_outline;
      case 'devis_refuse':           return Icons.cancel_outlined;
      case 'rdv_demande':            return Icons.event_note_outlined;
      case 'rdv_confirme':           return Icons.event_available_outlined;
      case 'rdv_modifie':            return Icons.edit_calendar_outlined;
      case 'rdv_rappel':             return Icons.alarm_outlined;
      case 'cours_collectif_rappel': return Icons.alarm_outlined;
      case 'cours_collectif_place_liberee': return Icons.event_seat_outlined;
      case 'cours_collectif_confirme': return Icons.check_circle_outline;
      case 'cours_collectif_refuse': return Icons.cancel_outlined;
      case 'rdv_refuse':             return Icons.event_busy_outlined;
      case 'rdv_annule':
      case 'rdv_annule_client':      return Icons.cancel_outlined;
      case 'rdv_contre_proposition': return Icons.edit_calendar_outlined;
      case 'contrat_saillie_invite':
      case 'contrat_signe_acquereur':
      case 'contrat_signe_eleveur':
      case 'contrat_signe_complet':
      case 'contrat_refuse':
      case 'contrat_expire':         return Icons.description_outlined;
      case 'cession_animal':
      case 'cession_confirmee':      return Icons.pets;
      case 'cession_signee_acquereur':
      case 'cession_signe_acquereur': return Icons.pets;
      case 'cession_signature_demandee': return Icons.draw_outlined;
      case 'cession_revoquee':       return Icons.cancel_outlined;
      case 'sterilisation_declaree':
      case 'sterilisation_a_valider':
      case 'sterilisation_rappel':
      case 'sterilisation_relance':
      case 'sterilisation_validee':  return Icons.content_cut;
      case 'cession_anniversaire':   return Icons.cake_outlined;
      case 'inventaire_alerte':      return Icons.inventory_2_outlined;
      case 'moderation':             return Icons.warning_amber_rounded;
      case 'profil_en_attente':      return Icons.hourglass_empty_outlined;
      case 'profil_valide':          return Icons.verified_outlined;
      case 'lieu_naturel_valide':
      case 'amenity_valide':
      case 'photo_lieu_validee':     return Icons.forest_outlined;
      case 'lieu_naturel_refuse':
      case 'lieu_naturel_retrait':
      case 'amenity_refuse':
      case 'photo_lieu_refusee':     return Icons.forest_outlined;
      default:                       return Icons.notifications_outlined;
    }
  }

  Color _colorFor(String? type) {
    switch (type) {
      case 'alerte_perdu':  return _orange;
      case 'message':       return _teal;
      case 'like':          return Colors.redAccent;
      case 'social_like':    return Colors.redAccent;
      case 'social_comment': return _teal;
      case 'social_follow':  return const Color(0xFF7B5EA7);
      case 'social_mention':
      case 'forum_mention':
      case 'groupe_mention': return const Color(0xFF1565C0);
      case 'forum_reponse':  return const Color(0xFF00ACC1);
      case 'chaleur':
      case 'chaleurs_groupe': return const Color(0xFFE91E8C);
      case 'protocoles_jour': return const Color(0xFF6E9E57);
      case 'rappel_vaccin': return const Color(0xFF26A69A);
      case 'document_expiration': return const Color(0xFFD97706);
      case 'chirurgie_prevue': return const Color(0xFF7B5EA7);
      case 'tache':         return const Color(0xFF6E9E57);
      case 'employee_invite': return const Color(0xFF0C5C6C);
      case 'annonce_expiration': return Colors.orange;
      case 'vet_access_demande':  return const Color(0xFF26A69A);
      case 'vet_access_reponse':  return const Color(0xFF6E9E57);
      case 'sante_vet':           return const Color(0xFF26A69A);
      case 'pension_acces':         return const Color(0xFF7B5EA7);
      case 'pension_acces_reponse': return const Color(0xFF6E9E57);
      case 'pension_journal':
      case 'pension_journal_reply':
      case 'visite_rapport':
      case 'garde_journal':         return const Color(0xFF6E9E57);
      case 'compte_rendu_recu':     return const Color(0xFF26A69A);
      case 'morpho_bilan':          return const Color(0xFF0C5C6C);
      case 'education_rapport':     return const Color(0xFF7B5EA7);
      case 'education_objectif_acquis': return const Color(0xFF6E9E57);
      case 'education_exercice_assigne': return const Color(0xFFEF6C00);
      case 'education_retour_exercice': return const Color(0xFFEF6C00);
      case 'education_exercice_rappel': return const Color(0xFFEF6C00);
      case 'education_bilan': return const Color(0xFFEF6C00);
      case 'education_forfait_bas': return const Color(0xFFEF6C00);
      case 'education_attestation': return const Color(0xFF6E9E57);
      case 'avis_demande':          return const Color(0xFFF5A623);
      case 'cours_collectif_inscription': return const Color(0xFF7B5EA7);
      case 'devis_recu':             return const Color(0xFF0C5C6C);
      case 'devis_accepte':          return const Color(0xFF6E9E57);
      case 'devis_refuse':           return Colors.redAccent;
      case 'rdv_demande':
      case 'rdv_contre_proposition': return _teal;
      case 'rdv_confirme':           return const Color(0xFF6E9E57);
      case 'rdv_modifie':            return const Color(0xFF0C5C6C);
      case 'rdv_rappel':             return const Color(0xFFFF9800);
      case 'cours_collectif_rappel': return const Color(0xFF7B5EA7);
      case 'cours_collectif_place_liberee': return const Color(0xFF6E9E57);
      case 'cours_collectif_confirme': return const Color(0xFF6E9E57);
      case 'cours_collectif_refuse': return Colors.redAccent;
      case 'rdv_refuse':
      case 'rdv_annule':
      case 'rdv_annule_client':      return Colors.redAccent;
      case 'contrat_saillie_invite':
      case 'contrat_signe_acquereur':
      case 'contrat_signe_eleveur':
      case 'contrat_signe_complet':
      case 'contrat_refuse':
      case 'contrat_expire':         return const Color(0xFF7B5EA7);
      case 'cession_animal':
      case 'cession_confirmee':      return const Color(0xFF6E9E57);
      case 'cession_signee_acquereur':
      case 'cession_signe_acquereur':
      case 'cession_signature_demandee': return Color(0xFFB45309);
      case 'cession_revoquee':       return Colors.redAccent;
      case 'inventaire_alerte':      return const Color(0xFFD97706);
      case 'moderation':             return const Color(0xFFD97706);
      case 'profil_en_attente':      return Colors.orange;
      case 'profil_valide':          return const Color(0xFF6E9E57);
      case 'lieu_naturel_valide':
      case 'amenity_valide':
      case 'photo_lieu_validee':     return const Color(0xFF6E9E57);
      case 'lieu_naturel_refuse':
      case 'lieu_naturel_retrait':
      case 'amenity_refuse':
      case 'photo_lieu_refusee':     return Colors.grey;
      default:                       return Colors.grey;
    }
  }

  Future<void> _showPensionAccesDialog({
    required String pensionUid,
    required String pensionNom,
    required String animalId,
    required String animalNom,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Accès accordé à la fiche de $animalNom',
          style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
        content: Text(
          '$pensionNom a été admis à consulter la fiche de $animalNom (santé, alimentation, comportement) en lecture seule. Vous pouvez révoquer l\'accès si besoin.',
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14, height: 1.5)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Révoquer l\'accès', style: TextStyle(fontFamily: 'Galey', color: Colors.red)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF0C5C6C),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('OK', style: TextStyle(fontFamily: 'Galey')),
          ),
        ],
      ),
    );

    if (result == null || !mounted) return;

    try {
      // Résoudre tous les profils du compte pension — la demande a pu être
      // envoyée depuis un profil secondaire (pas forcément is_main).
      final proProfiles = await _supa.from('user_profiles_complet')
          .select('id').eq('uid', pensionUid);
      final proProfileIds = (proProfiles as List).map((p) => p['id'] as String).toList();

      String? requestingProfileId;
      if (proProfileIds.isNotEmpty) {
        await _supa.from('animal_access')
            .update({
              'statut': result ? 'active' : 'revoked',
              if (result) 'granted_at': DateTime.now().toUtc().toIso8601String(),
              if (!result) 'revoked_at': DateTime.now().toUtc().toIso8601String(),
            })
            .inFilter('pro_profile_id', proProfileIds)
            .eq('animal_id', animalId);
        // Le profil précis qui avait fait la demande — pour scoper la
        // notification retour au bon profil pension (pas forcément is_main).
        final accessRow = await _supa.from('animal_access')
            .select('pro_profile_id')
            .inFilter('pro_profile_id', proProfileIds)
            .eq('animal_id', animalId)
            .maybeSingle();
        requestingProfileId = accessRow?['pro_profile_id'] as String?;
      }

      // Notification retour à la pension
      await _supa.from('notifications').insert({
        'uid':   pensionUid,
        'type':  'pension_acces_reponse',
        'title': result
            ? 'Accès accordé pour $animalNom'
            : 'Demande refusée pour $animalNom',
        'body': result
            ? 'Le propriétaire vous a autorisé à consulter la fiche de $animalNom.'
            : 'Le propriétaire a refusé votre demande pour $animalNom.',
        if (requestingProfileId != null) 'profile_id': requestingProfileId,
        'data':  {'animalId': animalId, 'animalNom': animalNom, 'approved': result},
        'read':  false,
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(result
              ? 'Accès accordé à $pensionNom'
              : 'Demande refusée'),
          backgroundColor: result ? const Color(0xFF6E9E57) : Colors.red,
        ));
      }
    } catch (_) {}
  }

  Future<void> _showVetAccesDialog({
    required String vetId,
    required String vetNom,
    required bool isClinic,
    required String animalId,
    required String animalNom,
    String? proProfileId,
  }) async {
    final displayNom = vetNom.isNotEmpty
        ? (isClinic ? vetNom : 'Dr. $vetNom')
        : 'Un vétérinaire';
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(children: [
          const Icon(Icons.medical_services_outlined, color: Color(0xFF26A69A), size: 22),
          const SizedBox(width: 8),
          const Expanded(child: Text('Demande d\'accès vétérinaire',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15))),
        ]),
        content: Text(
          '$displayNom souhaite accéder au carnet de santé de $animalNom '
          '(identité, santé, repro) en lecture seule.',
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14, height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Refuser', style: TextStyle(fontFamily: 'Galey', color: Colors.red)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF26A69A),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Autoriser', style: TextStyle(fontFamily: 'Galey')),
          ),
        ],
      ),
    );

    if (result == null || !mounted) return;
    try {
      // Résoudre tous les profils du compte vet — la demande a pu être
      // envoyée depuis un profil secondaire (pas forcément is_main).
      // Profil demandeur transmis dans la notification (récent) : on ne
      // touche QUE sa demande. Sinon (anciennes notifications) : les profils
      // du compte, mais uniquement les demandes EN ATTENTE — jamais réactiver
      // un accès qu'on avait révoqué à un autre profil du même pro.
      List<String> vetProfileIds;
      if (proProfileId != null && proProfileId.isNotEmpty) {
        vetProfileIds = [proProfileId];
      } else {
        final vetProfiles = await _supa.from('user_profiles_complet')
            .select('id').eq('uid', vetId);
        vetProfileIds = (vetProfiles as List).map((p) => p['id'] as String).toList();
      }
      String? requestingProfileId;
      if (vetProfileIds.isNotEmpty) {
        final demandes = await _supa.from('animal_access')
            .select('pro_profile_id')
            .inFilter('pro_profile_id', vetProfileIds)
            .eq('animal_id', animalId)
            .eq('statut', 'pending');
        final ids = (demandes as List).map((d) => d['pro_profile_id'] as String).toList();
        if (ids.isNotEmpty) {
          await _supa.from('animal_access').update({
            'statut': result ? 'active' : 'revoked',
            if (result) 'granted_at': DateTime.now().toUtc().toIso8601String(),
            if (!result) 'revoked_at': DateTime.now().toUtc().toIso8601String(),
          }).inFilter('pro_profile_id', ids).eq('animal_id', animalId).eq('statut', 'pending');
          requestingProfileId = ids.first;
        }
      }

      // Notification retour au vétérinaire
      await _supa.from('notifications').insert({
        'uid':   vetId,
        'type':  'vet_access_reponse',
        'title': result ? 'Accès accordé — $animalNom' : 'Demande refusée — $animalNom',
        'body':  result
            ? 'Le propriétaire vous a autorisé à consulter la fiche de $animalNom.'
            : 'Le propriétaire a refusé votre demande pour $animalNom.',
        if (requestingProfileId != null) 'profile_id': requestingProfileId,
        'data':  <String, dynamic>{'animal_id': animalId, 'animal_nom': animalNom, 'approved': result},
        'read':  false,
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(result ? 'Accès accordé à $displayNom' : 'Demande refusée',
              style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: result ? const Color(0xFF26A69A) : Colors.redAccent,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F0),
      appBar: AppBar(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        title: const Text('Notifications',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        actions: [
          if (_notifs.isNotEmpty)
            TextButton(
              onPressed: _deleteAll,
              child: const Text('Tout supprimer',
                  style: TextStyle(fontFamily: 'Galey', color: Colors.white70, fontSize: 13)),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _teal))
          : Column(children: [
            Expanded(child: RefreshIndicator(
              onRefresh: _fetch,
              color: _teal,
              child: _notifs.isEmpty
                  ? ListView(
                      children: [
                        SizedBox(
                          height: MediaQuery.of(context).size.height * 0.6,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.notifications_none, size: 72, color: Colors.grey.shade300),
                              const SizedBox(height: 16),
                              Text('Aucune notification',
                                  style: TextStyle(
                                      fontFamily: 'Galey', fontSize: 16, color: Colors.grey.shade500)),
                            ],
                          ),
                        ),
                      ],
                    )
                  : ListView.separated(
                      itemCount: _notifs.length,
                      separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
                      itemBuilder: (context, i) {
                        final n = _notifs[i];
                        final isRead = n['read'] == true;
                        final type = n['type'] as String?;

                        return Dismissible(
                          key: ValueKey(n['id']),
                          direction: DismissDirection.endToStart,
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 20),
                            color: Colors.red.shade400,
                            child: const Icon(Icons.delete_outline, color: Colors.white),
                          ),
                          onDismissed: (_) => _deleteNotif(n),
                          child: InkWell(
                          onTap: () => _handleTap(n),
                          child: Container(
                            color: isRead ? Colors.transparent : _teal.withAlpha(12),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: _colorFor(type).withAlpha(20),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(_iconFor(type), color: _colorFor(type), size: 22),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(n['title'] as String? ?? '',
                                          style: TextStyle(
                                              fontFamily: 'Galey',
                                              fontWeight: isRead ? FontWeight.w500 : FontWeight.w700,
                                              fontSize: 14)),
                                      const SizedBox(height: 2),
                                      // @[Nom](id) → @Nom (y compris notifs déjà reçues)
                                      Text(mentionsToPlainText(n['body'] as String? ?? ''),
                                          style: TextStyle(
                                              fontFamily: 'Galey',
                                              fontSize: 13,
                                              color: Colors.grey.shade600),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis),
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(_timeAgo(n['created_at'] as String?),
                                                style: TextStyle(
                                                    fontFamily: 'Galey',
                                                    fontSize: 11,
                                                    color: Colors.grey.shade400)),
                                          ),
                                          if ((n['profile_type'] as String?)?.isNotEmpty == true) ...[
                                            const SizedBox(width: 6),
                                            _profileBadge(n['profile_type'] as String),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                if (!isRead)
                                  Container(
                                    width: 8,
                                    height: 8,
                                    margin: const EdgeInsets.only(top: 6, left: 6),
                                    decoration: const BoxDecoration(
                                      color: _teal,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ));
                      },
                    ),
            ),)]),
    );
  }
}

/// Badge non-lu pour l'icône Messages (conversations Supabase)
class MsgBadge extends StatefulWidget {
  final IconData icon;
  final IconData activeIcon;
  final bool active;
  final VoidCallback onTap;

  const MsgBadge({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.active,
    required this.onTap,
  });

  @override
  State<MsgBadge> createState() => _MsgBadgeState();
}

class _MsgBadgeState extends State<MsgBadge> with WidgetsBindingObserver {
  static const _green = Color(0xFF6E9E57);
  final _supa = Supabase.instance.client;
  final _uid = FirebaseAuth.instance.currentUser?.uid ?? '';
  int _unread = 0;
  RealtimeChannel? _channel;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    MessagingHelper.nonLusModifies.addListener(_fetchUnread);
    _fetchUnread();
    _subscribe();
  }

  @override
  void dispose() {
    MessagingHelper.nonLusModifies.removeListener(_fetchUnread);
    WidgetsBinding.instance.removeObserver(this);
    _channel?.unsubscribe();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _fetchUnread();
  }

  Future<void> _fetchUnread() async {
    if (_uid.isEmpty) return;
    try {
      final rows = await _supa
          .from('conversations')
          .select('unread_count, pro_profile_id, consumer_profile_id, deleted_for, archived_for, muted_for')
          .filter('participants', 'cs', '["$_uid"]')
          .eq('type', 'direct');
      // Même filtrage que la liste de messagerie (message.dart _buildList) —
      // sinon la bulle compte des conversations d'un AUTRE profil (compte
      // multi-profils), supprimées, archivées ou mises en sourdine — toutes
      // invisibles dans la vue par défaut : bulle affichée mais aucun
      // message non lu visible.
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      int total = 0;
      for (final row in rows as List) {
        final deletedFor = row['deleted_for'];
        if (deletedFor is Map && deletedFor[_uid] == true) continue;
        final archivedFor = row['archived_for'];
        if (archivedFor is Map && archivedFor[_uid] == true) continue;
        final mutedFor = row['muted_for'];
        if (mutedFor is Map && (mutedFor[_uid] as int? ?? 0) > nowMs) continue;
        // Même règle que la liste (MessagingHelper.visiblePourProfilActif).
        if (!MessagingHelper.visiblePourProfilActif(row)) continue;
        final m = row['unread_count'];
        if (m is Map && m[_uid] is int) total += m[_uid] as int;
      }
      if (mounted) setState(() => _unread = total);
    } catch (_) {}
  }

  void _subscribe() {
    if (_uid.isEmpty) return;
    _channel = _supa
        .channel('msg_badge_${_uid}_$hashCode')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'conversations',
          callback: (_) => _fetchUnread(),
        )
        .subscribe();
  }

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: widget.onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  widget.active ? widget.activeIcon : widget.icon,
                  color: widget.active ? _green : Colors.grey,
                  size: 24,
                ),
                if (_unread > 0)
                  Positioned(
                    right: -6, top: -4,
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                      decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                      child: Text(
                        _unread > 99 ? '99+' : '$_unread',
                        style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              'Messages',
              style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'Galey',
                  color: widget.active ? _green : Colors.grey,
                  fontWeight: widget.active ? FontWeight.w600 : FontWeight.normal),
            ),
          ],
        ),
      ),
    );
  }
}

/// Streams the unread notification count from Supabase for the badge.
class NotifBadge extends StatefulWidget {
  final IconData icon;
  final IconData activeIcon;
  final bool active;
  final VoidCallback onTap;

  const NotifBadge({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.active,
    required this.onTap,
  });

  @override
  State<NotifBadge> createState() => _NotifBadgeState();
}

class _NotifBadgeState extends State<NotifBadge> with WidgetsBindingObserver {
  static const _green = Color(0xFF6E9E57);
  final _supa = Supabase.instance.client;
  final _uid = FirebaseAuth.instance.currentUser?.uid ?? '';
  int _unread = 0;
  RealtimeChannel? _channel;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fetchUnread();
    _subscribe();
    User_Info.profileNotifier.addListener(_onProfileChange);
    _pollTimer = Timer.periodic(const Duration(seconds: 20), (_) => _fetchUnread());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    User_Info.profileNotifier.removeListener(_onProfileChange);
    _pollTimer?.cancel();
    _channel?.unsubscribe();
    super.dispose();
  }

  void _onProfileChange() => _fetchUnread();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _fetchUnread();
  }

  String get _currentBadgeProfileType {
    if (User_Info.catPro.isNotEmpty) return User_Info.catPro;
    if (User_Info.isAssociation) return 'association';
    if (User_Info.isElevage) return 'eleveur';
    return 'particulier';
  }

  /// Miroir de _NotificationsPageState._resolveOwnerUid — un cogérant doit
  /// voir le badge non-lu des notifications de l'élevage, taguées avec l'uid
  /// du gérant principal, pas le sien.
  Future<String> _resolveOwnerUid() async {
    final activeProfileId = User_Info.activeProfileId;
    if (activeProfileId.isEmpty) return _uid;
    try {
      final row = await _supa.from('user_profiles_complet').select('uid').eq('id', activeProfileId).maybeSingle();
      return (row?['uid'] as String?) ?? _uid;
    } catch (_) {
      return _uid;
    }
  }

  Future<void> _fetchUnread() async {
    if (_uid.isEmpty) return;
    try {
      final ownerUid = await _resolveOwnerUid();
      final data = await _supa
          .from('notifications')
          .select('id, profile_id, profile_type, type, data')
          .or(ownerUid != _uid ? 'uid.eq.$_uid,uid.eq.$ownerUid' : 'uid.eq.$_uid')
          .eq('read', false);
      final currentType = _currentBadgeProfileType;
      final activeProfileId = User_Info.activeProfileId;
      // Même priorité que la liste de notifications (_fetch()) : profile_id
      // prime s'il est renseigné, sinon repli sur profile_type. Likes/
      // mentions Pets Social exclus : affichés dans le cœur, pas ici (cf.
      // _fetch()).
      final visibles = (data as List).where((n) {
        final type = n['type'] as String? ?? '';
        if (type == 'social_like' || type == 'social_mention' || type == 'story_like') return false;
        final pid = (n['profile_id'] as String?) ?? '';
        if (pid.isNotEmpty) return pid == activeProfileId;
        final pt = (n['profile_type'] as String?) ?? '';
        return pt.isEmpty || pt == currentType;
      }).map((n) => Map<String, dynamic>.from(n)).toList();
      final count = (await notifsSansAutresProfils(visibles, activeProfileId)).length;
      if (mounted) setState(() => _unread = count);
    } catch (_) {}
  }

  void _subscribe() {
    if (_uid.isEmpty) return;
    // Sans filtre : les DELETE ne transmettent pas uid sans REPLICA IDENTITY FULL.
    // On re-fetch à chaque changement ; _fetchUnread() filtre déjà par uid.
    _channel = _supa
        .channel('notif_badge_$_uid')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          callback: (_) => _fetchUnread(),
        )
        .subscribe();
  }

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: widget.onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  widget.active ? widget.activeIcon : widget.icon,
                  color: widget.active ? _green : Colors.grey,
                  size: 24,
                ),
                if (_unread > 0)
                  Positioned(
                    right: -6,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                      decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                      child: Text(
                        _unread > 99 ? '99+' : '$_unread',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              'Alertes',
              style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'Galey',
                  color: widget.active ? _green : Colors.grey,
                  fontWeight: widget.active ? FontWeight.w600 : FontWeight.normal),
            ),
          ],
        ),
      ),
    );
  }
}
