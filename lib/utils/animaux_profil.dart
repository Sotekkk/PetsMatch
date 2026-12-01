// Animaux dont un profil est PROPRIÉTAIRE (animaux_proprietes, propriétés
// actives — achetés et copropriété compris) ou créés sur ce profil. Sert aux
// listes de choix (mère / père d'une portée, parents d'un animal) : jamais les
// animaux d'un autre profil du même compte (association, particulier…).
// Miroir site : website/src/lib/animaux-profil.ts.
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/utils/tableau_bord_eleveur.dart' show animauxDuProfil;

/// Identifiants des animaux du profil ; null si aucun profil (tout le compte).
Future<List<String>?> idsAnimauxProfil(String ownerUid, String? profileId) async {
  if (profileId == null || profileId.isEmpty) return null;
  final supa = Supabase.instance.client;
  final proprietes = await animauxDuProfil(ownerUid, profileId);
  final crees = await supa.from('animaux').select('id').eq('uid_eleveur', ownerUid).eq('profile_id', profileId).limit(2000);
  return {...proprietes, for (final r in crees as List) r['id'].toString()}.toList();
}

/// Lignes `animaux` du profil (colonnes `cols`), filtrées par `filtre`
/// (sexe, espèce…). Sans profil : tous les animaux du compte, comme avant.
Future<List<Map<String, dynamic>>> animauxProfil(String ownerUid, String? profileId, String cols,
    {PostgrestFilterBuilder<List<Map<String, dynamic>>> Function(PostgrestFilterBuilder<List<Map<String, dynamic>>> q)? filtre}) async {
  final supa = Supabase.instance.client;
  PostgrestFilterBuilder<List<Map<String, dynamic>>> f(PostgrestFilterBuilder<List<Map<String, dynamic>>> q) => filtre == null ? q : filtre(q);
  final ids = await idsAnimauxProfil(ownerUid, profileId);
  final res = <Map<String, dynamic>>[];
  if (ids == null) {
    res.addAll(List<Map<String, dynamic>>.from(await f(supa.from('animaux').select(cols).eq('uid_eleveur', ownerUid))));
  } else {
    for (var i = 0; i < ids.length; i += 150) {
      final lot = ids.sublist(i, i + 150 > ids.length ? ids.length : i + 150);
      res.addAll(List<Map<String, dynamic>>.from(await f(supa.from('animaux').select(cols).inFilter('id', lot))));
    }
  }
  res.sort((a, b) => (a['nom']?.toString() ?? '').toLowerCase().compareTo((b['nom']?.toString() ?? '').toLowerCase()));
  return res;
}
