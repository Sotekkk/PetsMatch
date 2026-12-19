// Agenda & RDV : plusieurs intervenants sur une même tâche / un même RDV
// (taches_elevage). Une seule tâche, la liste dans assignes_a ; assigne_a /
// assigne_profile_id gardent le premier pour la compatibilité
// (supabase/migration_taches_intervenants.sql). Seules des colonnes
// existantes sont écrites.
// Miroir site : website/src/lib/intervenants.ts + components/agenda/ChampIntervenants.tsx.

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/widgets/dashboard/dashboard_kit.dart';

/// Intervenants d'une tâche (liste, sinon l'intervenant unique des anciennes tâches).
List<String> intervenantsDe(Map<String, dynamic> t) {
  final l = t['assignes_a'];
  if (l is List && l.isNotEmpty) return [for (final u in l) if (u != null && '$u'.isNotEmpty) '$u'];
  final a = t['assigne_a']?.toString();
  return a == null || a.isEmpty ? const [] : [a];
}

/// Profils (particulier) des intervenants, par uid. La personne connectée
/// prend son profil actif ([moi]).
Future<Map<String, String>> profilsIntervenants(List<String> uids, {String? moi}) async {
  final res = <String, String>{};
  final autres = uids.where((u) => u != moi).toList();
  if (moi != null && uids.contains(moi) && User_Info.activeProfileId.isNotEmpty) {
    res[moi] = User_Info.activeProfileId;
  }
  if (autres.isEmpty) return res;
  try {
    final rows = await Supabase.instance.client.from('user_profiles_complet')
        .select('id, uid').inFilter('uid', autres).eq('profile_type', 'particulier');
    for (final r in rows as List) {
      final u = r['uid']?.toString();
      if (u != null && !res.containsKey(u)) res[u] = r['id'].toString();
    }
  } catch (_) {}
  return res;
}

/// Colonnes à écrire sur la tâche pour ces intervenants.
Map<String, dynamic> champsIntervenants(List<String> uids, Map<String, String> profils) => {
      'assigne_a': uids.isEmpty ? null : uids.first,
      'assignes_a': uids,
      'assigne_profile_id': uids.isEmpty ? null : profils[uids.first],
    };

/// Filtre PostgREST « tâches de cette personne » : intervenant principal
/// (par profil, sinon par uid), ou intervenant supplémentaire de la liste.
String filtreIntervenant({required String uid, String? profileId}) => (profileId ?? '').isNotEmpty
    ? 'assigne_profile_id.eq.$profileId,and(assigne_a.neq.$uid,assignes_a.cs.{$uid})'
    : 'assigne_a.eq.$uid,assignes_a.cs.{$uid}';

/// « Candice Hollard, Le Domaine de Négan » d'après la liste {'uid', 'nom'}.
String nomsIntervenants(List<String> uids, List<Map<String, dynamic>> personnes) => [
      for (final u in uids)
        (personnes.firstWhere((p) => p['uid'] == u, orElse: () => const {})['nom'] ?? 'Intervenant').toString(),
    ].join(', ');

/// Une notification par intervenant nouvellement attribué (jamais à soi-même).
Future<void> notifierIntervenants({
  required List<String> uids,
  required Map<String, String> profils,
  required String? moi,
  required String titre,
  required String corps,
  required Map<String, dynamic> data,
}) async {
  final supa = Supabase.instance.client;
  for (final u in uids.where((u) => u != moi)) {
    try {
      await supa.from('notifications').insert({
        'uid': u, 'type': 'tache_assignee', 'title': titre, 'body': corps,
        if ((profils[u] ?? '').isNotEmpty) 'profile_id': profils[u],
        'data': data, 'read': false,
      });
    } catch (_) {}
  }
}

/// Champ « Intervenants » : noms sélectionnés, bouton ouvrant la sélection
/// multiple (cases à cocher + « Valider la sélection »).
class ChampIntervenants extends StatelessWidget {
  /// Personnes autorisées : {'uid', 'nom'}.
  final List<Map<String, dynamic>> personnes;
  final List<String> selection;
  final ValueChanged<List<String>> onChanged;
  final InputDecoration? decoration;
  const ChampIntervenants({super.key, required this.personnes, required this.selection, required this.onChanged, this.decoration});

  Future<void> _ouvrir(BuildContext context) async {
    final res = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _SelectionIntervenants(personnes: personnes, initiale: selection),
    );
    if (res != null) onChanged(res);
  }

  @override
  Widget build(BuildContext context) {
    final choisis = [for (final u in selection) if (personnes.any((p) => p['uid'] == u)) u];
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _ouvrir(context),
      child: InputDecorator(
        decoration: (decoration ?? InputDecoration(
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        )).copyWith(suffixIcon: const Icon(Icons.expand_more, color: kDashMuted)),
        child: choisis.isEmpty
            ? Text('Aucun intervenant', style: TextStyle(fontFamily: 'Galey', fontSize: 14, color: Colors.grey.shade500))
            : Wrap(spacing: 6, runSpacing: 6, children: [
                for (final u in choisis)
                  DashPuce(nomsIntervenants([u], personnes), fg: kDashTeal, bg: const Color(0xFFE8F4F6)),
              ]),
      ),
    );
  }
}

class _SelectionIntervenants extends StatefulWidget {
  final List<Map<String, dynamic>> personnes;
  final List<String> initiale;
  const _SelectionIntervenants({required this.personnes, required this.initiale});

  @override
  State<_SelectionIntervenants> createState() => _SelectionIntervenantsState();
}

class _SelectionIntervenantsState extends State<_SelectionIntervenants> {
  late final List<String> _sel = [...widget.initiale];

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 12, 4),
            child: Row(children: [
              const Expanded(child: Text('Intervenants',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 19, fontWeight: FontWeight.w700, color: kDashInk))),
              if (_sel.isNotEmpty)
                TextButton(onPressed: () => setState(_sel.clear),
                    child: const Text('Tout décocher', style: TextStyle(fontFamily: 'Galey', color: kDashMuted))),
            ]),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Text('Sélectionnez une ou plusieurs personnes.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: kDashMuted)),
          ),
          const SizedBox(height: 6),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final p in widget.personnes)
                CheckboxListTile(
                  value: _sel.contains(p['uid']),
                  activeColor: kDashTeal,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text((p['nom'] ?? '').toString(), style: const TextStyle(fontFamily: 'Galey', fontSize: 15)),
                  onChanged: (v) => setState(() {
                    final u = p['uid'].toString();
                    v == true ? _sel.add(u) : _sel.remove(u);
                  }),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
            child: ElevatedButton(
              onPressed: () => Navigator.pop(context, [
                // Ordre de la liste (le premier reste l'intervenant principal).
                for (final p in widget.personnes) if (_sel.contains(p['uid'])) p['uid'].toString(),
              ]),
              style: ElevatedButton.styleFrom(backgroundColor: kDashTeal, foregroundColor: Colors.white, elevation: 0,
                  minimumSize: const Size(0, 48), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              child: Text(_sel.isEmpty ? 'Valider (aucun intervenant)' : 'Valider la sélection (${_sel.length})',
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
      );
}
