// Créneaux des pros « sans fin » : la semaine affichée devient la semaine type,
// générée sur 12 mois puis prolongée chaque nuit par le serveur
// (migration_creneaux_recurrence.sql). Un créneau supprimé (congés) n'est
// jamais recréé. Miroir site : website/src/lib/creneaux-recurrence.ts.
import 'package:supabase_flutter/supabase_flutter.dart';

/// Jour ISO (lundi = 1 … dimanche = 7) d'une date « AAAA-MM-JJ ».
int jourIso(String date) => DateTime.parse(date).weekday;

/// Semaine type active de l'agenda (profil + praticien), ou null.
Future<Map<String, dynamic>?> recurrenceActive(String proUid, String? proProfileId, String? praticien) async {
  try {
    var q = Supabase.instance.client.from('creneaux_recurrence')
        .select('id, depuis, genere_jusqu, semaine').eq('pro_uid', proUid).eq('actif', true);
    q = (proProfileId ?? '').isNotEmpty ? q.eq('pro_profile_id', proProfileId!) : q.isFilter('pro_profile_id', null);
    q = (praticien ?? '').isNotEmpty ? q.eq('praticien_profile_id', praticien!) : q.isFilter('praticien_profile_id', null);
    return await q.maybeSingle();
  } catch (_) {
    return null; // migration pas encore passée
  }
}

/// Définit (ou remplace) la semaine type ; renvoie le nombre de créneaux créés.
Future<int> definirRecurrence({required String? proProfileId, required String? praticien, required String? salle,
    required List<Map<String, dynamic>> semaine, required String depuis}) async {
  try {
    final r = await Supabase.instance.client.rpc('pm_creneaux_recurrence_definir', params: {
      'p_pro_profile_id': (proProfileId ?? '').isEmpty ? null : proProfileId,
      'p_praticien': praticien, 'p_salle': salle, 'p_semaine': semaine, 'p_depuis': depuis,
    });
    return ((r as Map?)?['crees'] as num?)?.toInt() ?? 0;
  } on PostgrestException catch (e) {
    if (RegExp('does not exist|Could not find').hasMatch(e.message)) {
      throw Exception('Migration migration_creneaux_recurrence.sql à passer.');
    }
    throw Exception(e.message);
  }
}

/// Arrête la semaine type ; [supprimer] : retire aussi ses créneaux libres à venir.
Future<int> arreterRecurrence(String id, bool supprimer) async {
  final r = await Supabase.instance.client.rpc('pm_creneaux_recurrence_arreter', params: {'p_id': id, 'p_supprimer': supprimer});
  return (r as num?)?.toInt() ?? 0;
}

/// Résumé lisible : « lun. 9 h 00–12 h 00 · jeu. 14 h 00–17 h 00 ».
String resumeSemaine(List semaine) {
  const j = ['', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];
  final parJour = <int, List<Map>>{};
  for (final c in semaine.whereType<Map>()) {
    parJour.putIfAbsent((c['jour'] as num).toInt(), () => []).add(c);
  }
  String hm(Object? t) => (t?.toString() ?? '').padRight(5).substring(0, 5).replaceFirst(':', ' h ');
  final jours = parJour.keys.toList()..sort();
  return jours.map((d) {
    final tri = parJour[d]!..sort((a, b) => a['heure_debut'].toString().compareTo(b['heure_debut'].toString()));
    final plages = <List<String>>[];
    for (final c in tri) {
      final deb = c['heure_debut'].toString(), fin = c['heure_fin'].toString();
      if (plages.isNotEmpty && plages.last[1].substring(0, 5) == deb.substring(0, 5)) {
        plages.last[1] = fin;
      } else {
        plages.add([deb, fin]);
      }
    }
    return '${j[d]} ${plages.map((p) => '${hm(p[0])}–${hm(p[1])}').join(', ')}';
  }).join(' · ');
}
