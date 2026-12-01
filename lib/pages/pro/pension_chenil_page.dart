import 'package:flutter/material.dart';
import 'package:PetsMatch/utils/pension_occupation.dart' show confirmerLogementLibre;
import 'package:PetsMatch/utils/pension_protocoles.dart' show changerLogementSejour;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/services/plan_service.dart';
import 'package:PetsMatch/pages/pro/pension_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/pension_tarifs_page.dart'
    show kPensionEspeces, kPensionLogementTypes, kPensionLogementTypeLabels;

class PensionChenilPage extends StatefulWidget {
  const PensionChenilPage({super.key});
  @override
  State<PensionChenilPage> createState() => _PensionChenilPageState();
}

class _PensionChenilPageState extends State<PensionChenilPage> {
  final _supa = Supabase.instance.client;
  static const _teal = Color(0xFF0C5C6C);
  static const _green = Color(0xFF6E9E57);

  List<Map<String, dynamic>> _logements = [];
  List<Map<String, dynamic>> _entrees = [];
  bool _loading = true;
  String? _uid;
  String _planCode = 'free';

  // Espèces proposées pour un logement = espèces acceptées par la pension
  // (repli sur la liste canonique si le profil n'en a pas encore défini).
  List<String> get _especesList => User_Info.especesAcceptees.isNotEmpty
      ? User_Info.especesAcceptees
      : kPensionEspeces.map((e) => e['label']!).toList();
  String? _filterEspece;

  @override
  void initState() {
    super.initState();
    _load();
    _loadPlan();
  }

  Future<void> _loadPlan() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final code = await PlanService.getPensionPlanCode(uid);
    if (mounted) setState(() => _planCode = code);
  }

  Future<void> _load() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    _uid = uid;
    try {
      final results = await Future.wait([
        _supa.from('enclos_chenil').select().eq('uid_eleveur', uid).order('nom'),
        _supa.from('pension_entrees').select().eq('pro_uid', uid).eq('statut', 'en_pension').order('date_entree'),
      ]);
      if (mounted) {
        setState(() {
          _logements = List<Map<String, dynamic>>.from(results[0] as List);
          _entrees   = List<Map<String, dynamic>>.from(results[1] as List);
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> _occupants(String logementId) =>
      _entrees.where((e) => e['logement_id'] == logementId).toList();

  List<Map<String, dynamic>> get _filteredLogements => _filterEspece == null
      ? _logements
      : _logements.where((l) => List<String>.from(l['especes'] as List? ?? []).contains(_filterEspece)).toList();

  List<Map<String, dynamic>> get _nonAssignes =>
      _entrees.where((e) => e['logement_id'] == null).toList();

  Future<void> _saveLogement({String? id, required String nom, required String type, required int capacite, String? notes, required List<String> especes}) async {
    if (_uid == null) return;
    final payload = {
      'uid_eleveur': _uid,
      'nom': nom,
      'type': type,
      'capacite': capacite,
      'notes': notes?.isEmpty == true ? null : notes,
      'especes': especes,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    if (id != null) {
      await _supa.from('enclos_chenil').update(payload).eq('id', id);
    } else {
      await _supa.from('enclos_chenil').insert(payload);
    }
    _load();
  }

  Future<void> _deleteLogement(String id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer ce logement ?', style: TextStyle(fontFamily: 'Galey')),
        content: const Text('Les animaux qui y sont assignés seront libérés.', style: TextStyle(fontFamily: 'Galey')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Supprimer', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (confirm == true) {
      await _supa.from('enclos_chenil').delete().eq('id', id);
      _load();
    }
  }

  Future<void> _assign(String entreeId, String? logementId) async {
    // Logement complet sur les dates du séjour : avertir avant de surbooker.
    final sej = _entrees.where((x) => x['id'].toString() == entreeId).firstOrNull;
    if (sej != null && !await confirmerLogementLibre(context, logementId, sej, exclure: [entreeId])) return;
    await _supa.from('pension_entrees').update({'logement_id': logementId}).eq('id', entreeId);
    // Protocoles du séjour : tâches à venir sur le nouveau logement.
    await changerLogementSejour([entreeId]);
    _load();
  }

  // Réservation intelligente (Phase 2 item 4/4) — suggère le logement optimal
  // pour un animal non assigné : catégorie compatible (espèce), de la place
  // disponible, en privilégiant le plus petit logement qui convient (garde
  // les grands logements libres pour les besoins qui en ont vraiment besoin).
  Map<String, dynamic>? _suggestLogement(Map<String, dynamic> entree) {
    final espece = (entree['espece'] as String?) ?? '';
    final especeLabel = espece.isNotEmpty
        ? espece[0].toUpperCase() + espece.substring(1).toLowerCase()
        : '';
    final candidats = _logements.where((l) {
      final especesLogement = List<String>.from(l['especes'] as List? ?? []);
      final compatible = especesLogement.isEmpty || especesLogement.contains(especeLabel);
      if (!compatible) return false;
      final capacite = (l['capacite'] as int?) ?? 1;
      final occupes = _occupants(l['id'] as String).length;
      return occupes < capacite;
    }).toList()
      ..sort((a, b) {
        final capA = (a['capacite'] as int?) ?? 1;
        final capB = (b['capacite'] as int?) ?? 1;
        if (capA != capB) return capA.compareTo(capB); // le plus petit d'abord (best fit)
        final dispoA = capA - _occupants(a['id'] as String).length;
        final dispoB = capB - _occupants(b['id'] as String).length;
        return dispoA.compareTo(dispoB); // à capacité égale, le plus proche de plein
      });
    return candidats.isEmpty ? null : candidats.first;
  }

  Future<void> _autoAssign(Map<String, dynamic> entree) async {
    final suggestion = _suggestLogement(entree);
    if (suggestion == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Aucun logement disponible pour ${_espLabel(entree['espece']?.toString())} pour le moment.',
              style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.orange,
        ));
      }
      return;
    }
    await _assign(entree['id'] as String, suggestion['id'] as String);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${entree['animal_nom'] ?? 'Animal'} placé dans ${suggestion['nom']} ✓',
            style: const TextStyle(fontFamily: 'Galey')),
        backgroundColor: const Color(0xFF6E9E57),
      ));
    }
  }

  Future<void> _assignAllAuto() async {
    final todo = List<Map<String, dynamic>>.from(_nonAssignes);
    var placed = 0;
    for (final e in todo) {
      final suggestion = _suggestLogement(e);
      if (suggestion == null) continue;
      await _supa.from('pension_entrees').update({'logement_id': suggestion['id']}).eq('id', e['id']);
      await changerLogementSejour([e['id'].toString()]);
      placed++;
      // Recharger localement pour que les occupations comptent dans les suggestions suivantes
      _entrees = _entrees.map((x) => x['id'] == e['id'] ? {...x, 'logement_id': suggestion['id']} : x).toList();
    }
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(placed == 0
            ? 'Aucun placement possible pour le moment.'
            : '$placed ${placed > 1 ? 'animaux placés' : 'animal placé'} automatiquement.',
            style: const TextStyle(fontFamily: 'Galey')),
        backgroundColor: placed == 0 ? Colors.orange : const Color(0xFF6E9E57),
      ));
    }
  }

  String _espLabel(String? e) {
    if (e == null || e.isEmpty) return 'cet animal';
    return e[0].toUpperCase() + e.substring(1).toLowerCase();
  }

  void _showLogementSheet({Map<String, dynamic>? logement}) {
    if (logement == null && _planCode == 'free' && _logements.isNotEmpty) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const PensionAbonnementPage()));
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('La formule Découverte est limitée à 1 logement — passez en formule Pro pour en ajouter davantage.',
            style: TextStyle(fontFamily: 'Galey')),
      ));
      return;
    }
    final nomCtrl = TextEditingController(text: logement?['nom'] as String? ?? '');
    final capaciteCtrl = TextEditingController(text: (logement?['capacite'] ?? 1).toString());
    final notesCtrl = TextEditingController(text: logement?['notes'] as String? ?? '');
    String type = logement?['type'] as String? ?? 'box';
    final especes = <String>{...List<String>.from(logement?['especes'] as List? ?? [])};

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(logement != null ? 'Modifier le logement' : 'Ajouter un logement',
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18))),
              IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
            ]),
            const SizedBox(height: 12),
            TextField(controller: nomCtrl, decoration: const InputDecoration(labelText: 'Nom (ex : Box 3)', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: kPensionLogementTypes.map((t) {
              final active = type == t.$1;
              return GestureDetector(
                onTap: () => setSheet(() => type = t.$1),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: active ? _teal : Colors.white,
                    border: Border.all(color: active ? _teal : Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(t.$2, style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                      color: active ? Colors.white : Colors.black87)),
                ),
              );
            }).toList()),
            const SizedBox(height: 14),
            const Text('Espèces acceptées', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black54)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: _especesList.map((e) {
              final active = especes.contains(e);
              return GestureDetector(
                onTap: () => setSheet(() => active ? especes.remove(e) : especes.add(e)),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: active ? _green : Colors.white,
                    border: Border.all(color: active ? _green : Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(e, style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                      color: active ? Colors.white : Colors.black87)),
                ),
              );
            }).toList()),
            const SizedBox(height: 12),
            TextField(controller: capaciteCtrl, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Capacité (nb d\'animaux)', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextField(controller: notesCtrl, maxLines: 2,
                decoration: const InputDecoration(labelText: 'Notes (optionnel)', border: OutlineInputBorder())),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  final nom = nomCtrl.text.trim();
                  if (nom.isEmpty) return;
                  Navigator.pop(ctx);
                  _saveLogement(
                    id: logement?['id'] as String?,
                    nom: nom,
                    type: type,
                    capacite: int.tryParse(capaciteCtrl.text.trim()) ?? 1,
                    notes: notesCtrl.text.trim(),
                    especes: especes.toList(),
                  );
                },
                style: ElevatedButton.styleFrom(backgroundColor: _teal, foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                child: Text(logement != null ? 'Enregistrer' : 'Ajouter',
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  void _showAssignSheet(Map<String, dynamic> logement) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Assigner à ${logement['nom']}',
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 12),
          if (_nonAssignes.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text('Aucun animal en pension non assigné.', style: TextStyle(fontFamily: 'Galey', color: Colors.grey)),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _nonAssignes.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final e = _nonAssignes[i];
                  return ListTile(
                    title: Text(e['animal_nom'] as String? ?? '?',
                        style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                    subtitle: Text(e['espece'] as String? ?? '', style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
                    trailing: ElevatedButton(
                      onPressed: () { Navigator.pop(context); _assign(e['id'] as String, logement['id'] as String); },
                      style: ElevatedButton.styleFrom(backgroundColor: _green, foregroundColor: Colors.white),
                      child: const Text('Placer', style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
                    ),
                  );
                },
              ),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8F8F6),
      appBar: AppBar(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        title: const Text('Logements / Chenil', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showLogementSheet(),
        backgroundColor: _teal,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('Ajouter', style: TextStyle(fontFamily: 'Galey', color: Colors.white)),
      ),
      body: Column(children: [
          if (_nonAssignes.isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.orange.shade200),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.auto_awesome_outlined, size: 16, color: Colors.orange.shade800),
                  const SizedBox(width: 8),
                  Expanded(child: Text('${_nonAssignes.length} ${_nonAssignes.length > 1 ? 'animaux' : 'animal'} à placer',
                      style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                          fontSize: 13, color: Colors.orange.shade900))),
                  if (_nonAssignes.length > 1)
                    TextButton(
                      onPressed: _assignAllAuto,
                      child: const Text('Tout placer auto',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                ]),
                const SizedBox(height: 6),
                for (final e in _nonAssignes)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Expanded(child: Text(
                          '${e['animal_nom'] ?? 'Animal'} (${_espLabel(e['espece']?.toString())})',
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
                      TextButton.icon(
                        onPressed: () => _autoAssign(e),
                        icon: const Icon(Icons.auto_awesome_outlined, size: 14),
                        label: const Text('Placer', style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
                        style: TextButton.styleFrom(
                          foregroundColor: _teal,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ]),
                  ),
              ]),
            ),
          if (_logements.isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              color: Colors.white,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  _FilterChip(label: 'Toutes espèces', active: _filterEspece == null, onTap: () => setState(() => _filterEspece = null)),
                  const SizedBox(width: 6),
                  for (final e in _especesList) ...[
                    _FilterChip(label: e, active: _filterEspece == e, onTap: () => setState(() => _filterEspece = e)),
                    const SizedBox(width: 6),
                  ],
                ]),
              ),
            ),
          Expanded(
            child: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: _filteredLogements.isEmpty
                  ? ListView(children: [
                      const SizedBox(height: 80),
                      Center(child: Column(children: [
                        Icon(Icons.home_work_outlined, size: 60, color: Colors.grey.shade300),
                        const SizedBox(height: 12),
                        Text(_logements.isEmpty ? 'Aucun logement enregistré' : 'Aucun logement pour cette espèce',
                            style: TextStyle(fontFamily: 'Galey', color: Colors.grey.shade500)),
                        const SizedBox(height: 4),
                        if (_logements.isEmpty)
                          Text('Créez vos box, prés, paddocks ou enclos pour suivre l\'occupation.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade400)),
                      ])),
                    ])
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
                      itemCount: _filteredLogements.length,
                      itemBuilder: (_, i) {
                        final l = _filteredLogements[i];
                        final occ = _occupants(l['id'] as String);
                        final capacite = (l['capacite'] as int?) ?? 1;
                        final dispo = capacite - occ.length;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 6)],
                          ),
                          padding: const EdgeInsets.all(14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(color: _teal.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                                child: Text(kPensionLogementTypeLabels[l['type']] ?? l['type']?.toString() ?? '',
                                    style: const TextStyle(fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w600, color: _teal)),
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: Text(l['nom'] as String? ?? '',
                                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15))),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: dispo > 0 ? _green.withValues(alpha: 0.12) : Colors.orange.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text('${occ.length}/$capacite',
                                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 12,
                                        color: dispo > 0 ? _green : Colors.orange)),
                              ),
                              IconButton(icon: const Icon(Icons.edit_outlined, size: 18, color: Colors.grey),
                                  onPressed: () => _showLogementSheet(logement: l)),
                              IconButton(icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                                  onPressed: () => _deleteLogement(l['id'] as String)),
                            ]),
                            if (List<String>.from(l['especes'] as List? ?? []).isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Wrap(spacing: 4, runSpacing: 4, children: List<String>.from(l['especes'] as List)
                                  .map((e) => Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(8)),
                                        child: Text(e, style: TextStyle(fontFamily: 'Galey', fontSize: 10, color: Colors.grey.shade600)),
                                      )).toList()),
                            ],
                            if (occ.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(spacing: 6, runSpacing: 4, children: occ.map((e) => GestureDetector(
                                onTap: () => _assign(e['id'] as String, null),
                                child: Chip(
                                  label: Text('${e['animal_nom'] ?? '?'} ✕', style: const TextStyle(fontFamily: 'Galey', fontSize: 11)),
                                  padding: EdgeInsets.zero,
                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  backgroundColor: _teal.withValues(alpha: 0.08),
                                ),
                              )).toList()),
                            ],
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: dispo > 0 ? () => _showAssignSheet(l) : null,
                                icon: const Icon(Icons.pets, size: 14),
                                label: const Text('Assigner un animal', style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
                                style: OutlinedButton.styleFrom(foregroundColor: _green,
                                    side: BorderSide(color: _green.withValues(alpha: 0.5))),
                              ),
                            ),
                          ]),
                        );
                      },
                    ),
            ),
          ),
        ]),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _FilterChip({required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    const teal = Color(0xFF0C5C6C);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? teal : Colors.white,
          border: Border.all(color: active ? teal : Colors.grey.shade300),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 12,
            color: active ? Colors.white : Colors.black87, fontWeight: FontWeight.w500)),
      ),
    );
  }
}
