// Pension : tâches de protocole du jour et en retard (plan_taches,
// profil_source 'pension') des séjours EN COURS — un séjour sorti ou annulé
// n'a plus rien à faire (même règle que la notification du matin,
// functions/protocoles.js). Regroupées par tâche (Repas : Box 1, Box 3…),
// validées ou attribuées à un employé de la pension.
// Miroir site : website/src/lib/pension-taches-jour.ts.
import 'package:supabase_flutter/supabase_flutter.dart';

class GroupeTachesPension {
  final String titre;
  final bool retard;
  final List<Map<String, dynamic>> taches;
  GroupeTachesPension(this.titre, this.retard, this.taches);
}

class EmployePension {
  final String uid;
  final String? profileId;
  final String nom;
  const EmployePension(this.uid, this.profileId, this.nom);
}

String _t(Object? v) => (v?.toString() ?? '').trim();
String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Titre commun d'une tâche (sans le logement ni le n° de jour), comme la notification.
String titreTachePension(Map<String, dynamic> x) {
  final brut = _t(x['label']).isNotEmpty ? _t(x['label']) : (_t(x['type_acte']).isNotEmpty ? _t(x['type_acte']) : 'Tâche');
  final r = brut.split(' — ').first
      .replaceAll(RegExp(r'\s*\(\d+e/\d+e\)\s*$'), '').replaceAll(RegExp(r'\s*\(mois \d+/\d+\)\s*$'), '').trim();
  return r.isEmpty ? 'Tâche' : r;
}

/// Tâches à faire (aujourd'hui et en retard sur 14 jours) des séjours en cours.
Future<List<GroupeTachesPension>> chargerTachesPension(String proUid, String? proProfileId) async {
  final supa = Supabase.instance.client;
  final today = DateTime.now();
  final jour = _iso(today);
  var q = supa.from('plan_taches')
      .select('id, label, type_acte, date_prevue, animal_id, animal_nom, lieu, assigned_to, assigned_profile_id, pension_entree_id')
      .eq('profil_source', 'pension').inFilter('statut', ['en_attente', 'reporte'])
      .lte('date_prevue', jour).gte('date_prevue', _iso(today.subtract(const Duration(days: 14))));
  q = (proProfileId ?? '').isNotEmpty ? q.eq('eleveur_profile_id', proProfileId!) : q.eq('uid_eleveur', proUid);
  final taches = List<Map<String, dynamic>>.from(await q.order('date_prevue').limit(2000));
  final ids = {for (final x in taches) if (_t(x['pension_entree_id']).isNotEmpty) _t(x['pension_entree_id'])}.toList();
  final enCours = <String>{};
  for (var i = 0; i < ids.length; i += 150) {
    final lot = ids.sublist(i, i + 150 > ids.length ? ids.length : i + 150);
    for (final r in await supa.from('pension_entrees').select('id').inFilter('id', lot).eq('statut', 'en_pension') as List) {
      enCours.add(r['id'].toString());
    }
  }
  final groupes = <String, GroupeTachesPension>{};
  for (final x in taches) {
    final sejour = _t(x['pension_entree_id']);
    if (sejour.isNotEmpty && !enCours.contains(sejour)) continue;
    final d = _t(x['date_prevue']);
    final retard = (d.length >= 10 ? d.substring(0, 10) : d).compareTo(jour) < 0;
    final titre = titreTachePension(x);
    groupes.putIfAbsent('$titre|$retard', () => GroupeTachesPension(titre, retard, [])).taches.add(x);
  }
  final l = groupes.values.toList()
    ..sort((a, b) => a.retard != b.retard ? (a.retard ? 1 : -1) : a.titre.toLowerCase().compareTo(b.titre.toLowerCase()));
  return l;
}

/// Employés actifs de la pension (profil), pour l'attribution.
Future<List<EmployePension>> employesPension(String proUid, String? proProfileId) async {
  final supa = Supabase.instance.client;
  var q = supa.from('employes').select('uid_employe, employe_profile_id, prenom, nom').eq('actif', true);
  q = (proProfileId ?? '').isNotEmpty ? q.eq('eleveur_profile_id', proProfileId!) : q.eq('uid_eleveur', proUid);
  final rows = [for (final r in await q as List) if (_t(r['uid_employe']).isNotEmpty) Map<String, dynamic>.from(r)];
  final pids = [for (final r in rows) if (_t(r['employe_profile_id']).isNotEmpty) _t(r['employe_profile_id'])];
  final noms = <String, String>{};
  if (pids.isNotEmpty) {
    for (final p in await supa.from('user_profiles_complet').select('id, firstname, lastname').inFilter('id', pids) as List) {
      noms[p['id'].toString()] = '${_t(p['firstname'])} ${_t(p['lastname'])}'.trim();
    }
  }
  final l = [
    for (final r in rows)
      EmployePension(_t(r['uid_employe']), _t(r['employe_profile_id']).isEmpty ? null : _t(r['employe_profile_id']),
          (noms[_t(r['employe_profile_id'])] ?? '').isNotEmpty ? noms[_t(r['employe_profile_id'])]!
              : ('${_t(r['prenom'])} ${_t(r['nom'])}'.trim().isEmpty ? 'Employé' : '${_t(r['prenom'])} ${_t(r['nom'])}'.trim())),
  ]..sort((a, b) => a.nom.toLowerCase().compareTo(b.nom.toLowerCase()));
  return l;
}

/// Tâches faites (auteur, profil).
Future<void> validerTachesPension(List<String> ids, String uid, String? profileId) async {
  if (ids.isEmpty) return;
  await Supabase.instance.client.from('plan_taches').update({
    'statut': 'fait', 'valide_par': uid, 'valide_par_profile_id': (profileId ?? '').isEmpty ? null : profileId,
    'valide_at': DateTime.now().toUtc().toIso8601String(),
  }).inFilter('id', ids);
}

/// Tâches attribuées à un employé (null : retirées à l'employé).
Future<void> attribuerTachesPension(List<String> ids, EmployePension? emp) async {
  if (ids.isEmpty) return;
  await Supabase.instance.client.from('plan_taches')
      .update({'assigned_to': emp?.uid, 'assigned_profile_id': emp?.profileId}).inFilter('id', ids);
}
