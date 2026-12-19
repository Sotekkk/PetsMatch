// Collectes & solidarité de l'association active, intégrées à « Mes
// annonces » (troisième catégorie). Brouillon, publication, modification,
// suspension, clôture et historique des collectes terminées.
// Miroir site : website/src/components/annonces/MesCollectes.tsx.

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/pages/annonces/collectes/carte_collecte.dart';
import 'package:PetsMatch/pages/annonces/collectes/collecte_detail_page.dart';
import 'package:PetsMatch/pages/annonces/collectes/creer_collecte_page.dart';
import 'package:PetsMatch/utils/collectes.dart';
import 'package:PetsMatch/widgets/annonces/gestion_annonces_kit.dart';
import 'package:PetsMatch/widgets/dashboard/dashboard_kit.dart';

/// [statut] : filtre commun de « Mes annonces » — 'all', 'actives' (en
/// cours), 'pause' (suspendues), 'terminees'.
class MesCollectesListe extends StatefulWidget {
  final String statut;
  final String recherche;
  final int refreshKey;
  final ValueChanged<int>? onCompte;
  const MesCollectesListe({super.key, this.statut = 'all', this.recherche = '', this.refreshKey = 0, this.onCompte});

  @override
  State<MesCollectesListe> createState() => _MesCollectesListeState();
}

class _MesCollectesListeState extends State<MesCollectesListe> {
  final _supa = Supabase.instance.client;
  final String? _uid = FirebaseAuth.instance.currentUser?.uid;
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MesCollectesListe old) {
    super.didUpdateWidget(old);
    if (old.refreshKey != widget.refreshKey) _load();
  }

  Future<void> _load() async {
    final pid = User_Info.activeProfileId;
    if (_uid == null || pid.isEmpty) { setState(() => _loading = false); widget.onCompte?.call(0); return; }
    try {
      final data = await _supa.from('collectes').select(kSelectCollecte)
          .eq('uid', _uid).eq('profile_id', pid).order('created_at', ascending: false);
      if (mounted) {
        setState(() { _rows = List<Map<String, dynamic>>.from(data as List); _loading = false; });
        widget.onCompte?.call(_rows.length);
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(m, style: const TextStyle(fontFamily: 'Galey'))));

  Future<void> _statut(Map<String, dynamic> c, String s, {String? confirmation}) async {
    if (confirmation != null) {
      final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Clôturer la collecte ?', style: TextStyle(fontFamily: 'Galey')),
        content: Text(confirmation, style: const TextStyle(fontFamily: 'Galey')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clôturer')),
        ],
      ));
      if (ok != true) return;
    }
    try {
      await _supa.from('collectes').update({'statut': s}).eq('id', c['id']);
    } catch (e) {
      _snack(messageErreurCollecte(e));
    }
    _load();
  }

  Future<void> _supprimer(Map<String, dynamic> c) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Supprimer ce brouillon ?', style: TextStyle(fontFamily: 'Galey')),
      content: const Text('Cette action est définitive.', style: TextStyle(fontFamily: 'Galey')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Supprimer', style: TextStyle(color: Colors.red))),
      ],
    ));
    if (ok != true) return;
    try {
      await _supa.from('collectes').delete().eq('id', c['id']);
    } catch (e) {
      _snack(messageErreurCollecte(e));
    }
    _load();
  }

  Future<void> _voir(Map<String, dynamic> c) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => CollecteDetailPage(collecteId: c['id'].toString())));
    _load();
  }

  Future<void> _modifier(Map<String, dynamic> c) async {
    final ok = await Navigator.push(context, MaterialPageRoute(builder: (_) => CreerCollectePage(collecteId: c['id'].toString())));
    if (ok == true) _load();
  }

  bool _garde(Map<String, dynamic> c) {
    switch (widget.statut) {
      case 'actives': return estEnCours(c);
      case 'pause': return c['statut'] == 'suspendue';
      case 'terminees': return estTerminee(c);
      default: return true;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _rows.isEmpty) {
      return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(color: kDashTeal)));
    }
    final liste = _rows.where(_garde).where((c) => correspondRecherche(widget.recherche,
        [c['titre']?.toString(), libelleTypeCollecte(c['type_collecte']?.toString())])).toList();
    if (liste.isEmpty) {
      if (_rows.isEmpty) return const SizedBox.shrink(); // « Aucune annonce » est affiché par la rubrique.
      return GestionVide(icon: Icons.volunteer_activism_outlined,
          texte: widget.recherche.trim().isNotEmpty ? 'Aucune collecte ne correspond à la recherche.' : 'Aucune collecte avec ce statut.');
    }
    return Column(children: liste.map(_carte).toList());
  }

  Widget _carte(Map<String, dynamic> c) {
    final photos = List<String>.from(c['photos'] ?? const []);
    final statut = (c['statut'] ?? '').toString();
    final terminee = estTerminee(c);
    final jauge = jaugeFinanciere(c);
    final besoins = besoinsTries(c);
    double somme(String k) => besoins.fold(0.0, (s, b) => s + ((b[k] as num?)?.toDouble() ?? 0));
    final created = DateTime.tryParse((c['created_at'] ?? '').toString())?.toLocal();
    final dateFin = DateTime.tryParse((c['date_fin'] ?? '').toString());
    final vues = (c['vues'] as num?)?.toInt() ?? 0;
    final teinte = teinteStatutCollecte(c);
    final String? prix = c['type_collecte'] == 'financiere'
        ? (jauge != null ? '${euros(jauge.collecte)} sur ${euros(jauge.objectif)}'
            : c['objectif_montant'] != null ? 'Objectif ${euros(c['objectif_montant'])}' : null)
        : somme('quantite_recherchee') > 0 ? '${nombreCollecte(somme('quantite_recue'))} / ${nombreCollecte(somme('quantite_recherchee'))} reçus' : null;

    return GestionCarteAnnonce(
      onTap: () => _voir(c),
      photo: photos.isNotEmpty
          ? CachedNetworkImage(imageUrl: photos.first, fit: BoxFit.cover, errorWidget: (_, __, ___) => _ph())
          : _ph(),
      titre: (c['titre'] ?? '').toString(),
      sousTitre: libelleTypeCollecte(c['type_collecte']?.toString()),
      etiquettes: [
        puceStatut(libelleStatutCollecte(c), teinte),
        if (c['masquee_moderation'] == true)
          const DashPuce('Masquée (signalements)', fg: Color(0xFFB91C1C), bg: Color(0xFFFEF2F2)),
      ],
      prix: prix,
      indicateurs: [
        (Icons.visibility_outlined, '$vues vue${vues > 1 ? 's' : ''}'),
        if (dateFin != null) (Icons.event_outlined, 'Fin le ${DateFormat('dd/MM/yy').format(dateFin)}'),
        if (created != null) (Icons.calendar_today_outlined, DateFormat('dd/MM/yy').format(created)),
      ],
      principales: [
        GestionAction(statut == 'brouillon' ? 'Aperçu' : 'Voir et gérer', Icons.visibility_outlined, () => _voir(c)),
        if (!terminee) GestionAction('Modifier', Icons.edit_outlined, () => _modifier(c)),
      ],
      menu: [
        if (statut == 'brouillon') ...[
          GestionAction('Publier', Icons.play_arrow_outlined, () => _statut(c, 'publiee')),
          GestionAction('Supprimer', Icons.delete_outline, () => _supprimer(c), danger: true),
        ] else if (statut != 'cloturee') ...[
          statut == 'suspendue'
              ? GestionAction('Reprendre la collecte', Icons.play_arrow_outlined, () => _statut(c, 'publiee'))
              : GestionAction('Suspendre', Icons.pause_outlined, () => _statut(c, 'suspendue')),
          GestionAction('Clôturer', Icons.check_circle_outline, () => _statut(c, 'cloturee',
              confirmation: 'Elle passera dans l\'historique des collectes terminées et ne pourra plus recevoir de dons.')),
        ],
      ],
    );
  }

  Widget _ph() => Container(
        color: kVioletClair,
        child: const Center(child: Icon(Icons.volunteer_activism_outlined, color: kViolet, size: 24)),
      );
}
