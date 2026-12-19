// Collectes & solidarité : appels aux dons des associations (consultation et
// participation pour tous). Onglets « en cours » / « terminées ».
// Miroir site : website/src/app/annonces/collectes/page.tsx.

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/pages/annonces/collectes/carte_collecte.dart';
import 'package:PetsMatch/pages/annonces/collectes/creer_collecte_page.dart';
import 'package:PetsMatch/utils/collectes.dart';
import 'package:PetsMatch/widgets/annonces/gestion_annonces_kit.dart';
import 'package:PetsMatch/widgets/dashboard/dashboard_kit.dart';

class CollectesFeedPage extends StatefulWidget {
  const CollectesFeedPage({super.key});

  @override
  State<CollectesFeedPage> createState() => _CollectesFeedPageState();
}

class _CollectesFeedPageState extends State<CollectesFeedPage> {
  List<Map<String, dynamic>>? _rows;
  Set<String> _favoris = {};
  String _recherche = '';
  String _type = '';
  bool _favorisSeuls = false;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final data = await Supabase.instance.client.from('collectes').select(kSelectCollecte)
          .inFilter('statut', ['publiee', 'cloturee']).eq('masquee_moderation', false)
          .order('publiee_at', ascending: false, nullsFirst: false);
      final fav = await FavorisCollectes.charger();
      if (mounted) setState(() { _rows = List<Map<String, dynamic>>.from(data as List); _favoris = fav; });
    } catch (_) {
      if (mounted) setState(() => _rows = []);
    }
  }

  Future<void> _basculer(String id) async {
    if (User_Info.uid.isEmpty) return;
    final etait = _favoris.contains(id);
    final f = await FavorisCollectes.basculer(id, etait);
    if (mounted) setState(() => f ? _favoris.add(id) : _favoris.remove(id));
  }

  List<Map<String, dynamic>> _filtrer(List<Map<String, dynamic>> l) => l
      .where((c) => _type.isEmpty || c['type_collecte'] == _type)
      .where((c) => !_favorisSeuls || _favoris.contains(c['id']))
      .where((c) => correspondRecherche(_recherche, [
            c['titre']?.toString(), c['nom_association']?.toString(), c['ville']?.toString(), c['description']?.toString()]))
      .toList();

  @override
  Widget build(BuildContext context) {
    final rows = _rows ?? const <Map<String, dynamic>>[];
    final enCours = rows.where((c) => estEnCours(c)).toList();
    final terminees = rows.where((c) => estTerminee(c)).toList()
      ..sort((a, b) => (b['cloturee_at'] ?? b['date_fin'] ?? '').toString().compareTo((a['cloturee_at'] ?? a['date_fin'] ?? '').toString()));
    final association = User_Info.activeType == 'association';

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: kDashFond,
        appBar: AppBar(
          backgroundColor: kDashTeal, foregroundColor: Colors.white, surfaceTintColor: kDashTeal,
          title: const Text('Collectes & solidarité',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18)),
          actions: [
            if (association)
              IconButton(
                tooltip: 'Créer une collecte',
                icon: const Icon(Icons.add),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const CreerCollectePage()));
                  _charger();
                },
              ),
          ],
        ),
        body: Column(children: [
          Container(
            color: Colors.white,
            child: TabBar(
              labelColor: kDashTeal, unselectedLabelColor: kDashMuted, indicatorColor: kDashTeal,
              labelStyle: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14),
              tabs: [
                Tab(text: 'Collectes en cours${_rows == null ? '' : ' (${enCours.length})'}'),
                Tab(text: 'Collectes terminées${_rows == null ? '' : ' (${terminees.length})'}'),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(dashMargeLaterale(context), 12, dashMargeLaterale(context), 4),
            child: Column(children: [
              GestionRecherche(onChanged: (v) => setState(() => _recherche = v)),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final (k, l) in const [('', 'Tous'), ('financiere', 'Dons financiers'), ('materielle', 'Dons matériels')]) ...[
                    ChoiceChip(
                      label: Text(l, style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600,
                          color: _type == k ? Colors.white : kDashInk)),
                      selected: _type == k, showCheckmark: false, selectedColor: kDashTeal, backgroundColor: Colors.white,
                      side: BorderSide(color: _type == k ? kDashTeal : kDashBorder),
                      onSelected: (_) => setState(() => _type = k),
                    ),
                    const SizedBox(width: 8),
                  ],
                  FilterChip(
                    avatar: Icon(Icons.favorite, size: 16, color: _favorisSeuls ? Colors.white : const Color(0xFFE11D48)),
                    label: Text('Mes favoris', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600,
                        color: _favorisSeuls ? Colors.white : kDashInk)),
                    selected: _favorisSeuls, showCheckmark: false, selectedColor: kDashTeal, backgroundColor: Colors.white,
                    side: BorderSide(color: _favorisSeuls ? kDashTeal : kDashBorder),
                    onSelected: (v) => setState(() => _favorisSeuls = v),
                  ),
                ]),
              ),
            ]),
          ),
          Expanded(
            child: _rows == null
                ? const Center(child: CircularProgressIndicator(color: kDashTeal))
                : TabBarView(children: [_liste(_filtrer(enCours), true), _liste(_filtrer(terminees), false)]),
          ),
        ]),
      ),
    );
  }

  Widget _liste(List<Map<String, dynamic>> l, bool enCours) => RefreshIndicator(
        color: kDashTeal,
        onRefresh: _charger,
        child: l.isEmpty
            ? ListView(padding: EdgeInsets.all(dashMargeLaterale(context)), children: [
                GestionVide(icon: Icons.volunteer_activism_outlined,
                    texte: _recherche.trim().isNotEmpty || _type.isNotEmpty || _favorisSeuls
                        ? 'Aucune collecte ne correspond à votre recherche.'
                        : enCours ? 'Aucune collecte en cours pour le moment.' : 'Aucune collecte terminée.'),
              ])
            : ListView.builder(
                padding: EdgeInsets.fromLTRB(dashMargeLaterale(context), 10, dashMargeLaterale(context), 32),
                itemCount: l.length,
                itemBuilder: (_, i) {
                  final c = l[i];
                  final id = c['id'].toString();
                  return CarteCollecte(c: c, favori: _favoris.contains(id),
                      onFavori: User_Info.uid.isEmpty ? null : () => _basculer(id), onRetour: _charger);
                },
              ),
      );
}
