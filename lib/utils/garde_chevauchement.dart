// Pet-sitter / promeneur : un animal n'est pas gardé deux fois en même temps
// par le même pro — une demande qui chevauche une garde, une visite ou une
// promenade déjà demandée ou confirmée pour cet animal est bloquée.
// Miroir site : website/src/lib/garde-chevauchement.ts.
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// [lignes] : les rdv sur le point d'être créés (animal_id, animaux_ids,
/// date_heure, duree_minutes). Texte du premier chevauchement, ou null.
Future<String?> chevauchementGarde(String? proProfileId, List<Map<String, dynamic>> lignes,
    String Function(String id) nomAnimal) async {
  if ((proProfileId ?? '').isEmpty || lignes.isEmpty) return null;
  Set<String> animauxDe(Map r) => {
        if ((r['animal_id']?.toString() ?? '').isNotEmpty) r['animal_id'].toString(),
        for (final a in (r['animaux_ids'] as List?) ?? const []) if (a != null) a.toString(),
      };
  final plages = [
    for (final l in lignes)
      if (DateTime.tryParse(l['date_heure']?.toString() ?? '') != null)
        (
          debut: DateTime.parse(l['date_heure'].toString()),
          fin: DateTime.parse(l['date_heure'].toString()).add(Duration(minutes: (l['duree_minutes'] as num?)?.toInt() ?? 30)),
          animaux: animauxDe(l),
        ),
  ];
  if (plages.isEmpty) return null;
  final min = plages.map((p) => p.debut).reduce((a, b) => a.isBefore(b) ? a : b).subtract(const Duration(days: 1));
  final max = plages.map((p) => p.fin).reduce((a, b) => a.isAfter(b) ? a : b);
  try {
    final rdvs = await Supabase.instance.client.from('rdv')
        .select('animal_id, animaux_ids, date_heure, duree_minutes, motif')
        .eq('pro_profile_id', proProfileId!).inFilter('statut', ['demande', 'confirme'])
        .gte('date_heure', min.toUtc().toIso8601String()).lte('date_heure', max.toUtc().toIso8601String()).limit(1000);
    for (final r in rdvs as List) {
      final debut = DateTime.parse(r['date_heure'].toString());
      final fin = debut.add(Duration(minutes: (r['duree_minutes'] as num?)?.toInt() ?? 30));
      for (final p in plages) {
        final commun = animauxDe(r).intersection(p.animaux);
        if (commun.isEmpty || !(p.debut.isBefore(fin) && p.fin.isAfter(debut))) continue;
        final quand = DateFormat("EEEE d MMMM 'à' HH'h'mm", 'fr_FR').format(debut.toLocal());
        final motif = (r['motif']?.toString() ?? '').isNotEmpty ? '« ${r['motif']} »' : 'une réservation';
        return '${commun.map(nomAnimal).join(' et ')} ${commun.length > 1 ? 'ont' : 'a'} déjà $motif avec ce pet-sitter le $quand. '
            'Modifiez ou annulez cette réservation avant d\'en faire une autre sur ce créneau.';
      }
    }
  } catch (_) {}
  return null;
}
