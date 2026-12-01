// Pension : tâches de protocole du jour et en retard des séjours en cours,
// regroupées par tâche — valider (une tâche ou tout le groupe) et attribuer
// à un employé. Page ouverte depuis la notification « Protocoles du jour » et
// le tableau de bord pension (carte compacte : PensionTachesJour(compact)).
// Miroir site : components/pension/TachesPensionJour.tsx, /pension/taches.
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/utils/pension_taches_jour.dart';

const _teal = Color(0xFF0C5C6C);
const _rouge = Color(0xFFB3261E);
const _ink = Color(0xFF1E2025);

class PensionTachesJourPage extends StatelessWidget {
  const PensionTachesJourPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white, foregroundColor: _ink, elevation: 0,
          title: const Text('Tâches des protocoles', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          Text("Aujourd'hui et en retard, pour les pensionnaires présents. Validez-les ou attribuez-les à un employé.",
              style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade600)),
          const SizedBox(height: 12),
          const PensionTachesJour(),
        ]),
      );
}

class PensionTachesJour extends StatefulWidget {
  /// Tableau de bord : 4 groupes au plus, sans le détail par logement.
  final bool compact;
  final ValueChanged<int>? onChange;
  const PensionTachesJour({super.key, this.compact = false, this.onChange});
  @override
  State<PensionTachesJour> createState() => _PensionTachesJourState();
}

class _PensionTachesJourState extends State<PensionTachesJour> {
  List<GroupeTachesPension>? _groupes;
  List<EmployePension> _employes = const [];
  String? _enCours;

  String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';
  String? get _pid => User_Info.activeProfileId.isEmpty ? null : User_Info.activeProfileId;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final r = await Future.wait([chargerTachesPension(_uid, _pid), employesPension(_uid, _pid)]);
      if (!mounted) return;
      setState(() {
        _groupes = r[0] as List<GroupeTachesPension>;
        _employes = r[1] as List<EmployePension>;
      });
      widget.onChange?.call(_groupes!.fold<int>(0, (n, g) => n + g.taches.length));
    } catch (_) {
      if (mounted) setState(() => _groupes = const []);
    }
  }

  Future<void> _agir(String cle, Future<void> Function() f) async {
    setState(() => _enCours = cle);
    try {
      await f();
      await _charger();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Action impossible : $e')));
    }
    if (mounted) setState(() => _enCours = null);
  }

  String? _nomEmp(String? uid) {
    if (uid == null || uid.isEmpty) return null;
    for (final e in _employes) {
      if (e.uid == uid) return e.nom;
    }
    return uid == _uid ? 'Moi' : 'Employé';
  }

  Future<void> _choisirEmploye(List<String> ids, String cle) async {
    final choix = await showModalBottomSheet<Object>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, children: [
        const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text('Attribuer à', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 16))),
        for (final e in _employes)
          ListTile(leading: const Icon(Icons.person_outline, color: _teal),
              title: Text(e.nom, style: const TextStyle(fontFamily: 'Galey')), onTap: () => Navigator.pop(ctx, e)),
        ListTile(leading: const Icon(Icons.person_off_outlined),
            title: const Text("Retirer l'attribution", style: TextStyle(fontFamily: 'Galey')), onTap: () => Navigator.pop(ctx, false)),
      ])),
    );
    if (choix == null) return;
    await _agir(cle, () => attribuerTachesPension(ids, choix is EmployePension ? choix : null));
  }

  @override
  Widget build(BuildContext context) {
    final groupes = _groupes;
    if (groupes == null) {
      return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(color: _teal)));
    }
    if (groupes.isEmpty) {
      return const Padding(padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Aucune tâche de protocole à faire.', style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey)));
    }
    final visibles = widget.compact ? groupes.take(4).toList() : groupes;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final g in visibles) _groupe(g),
      if (widget.compact)
        Align(alignment: Alignment.centerLeft, child: TextButton(
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PensionTachesJourPage())).then((_) => _charger()),
          child: Text(groupes.length > 4 ? 'Voir les ${groupes.length} tâches' : 'Détail par logement et animal',
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, color: _teal)),
        )),
    ]);
  }

  Widget _groupe(GroupeTachesPension g) {
    final cle = '${g.titre}|${g.retard}';
    final ids = [for (final x in g.taches) x['id'].toString()];
    final premier = g.taches.first['assigned_to']?.toString();
    final memeEmp = g.taches.every((x) => x['assigned_to']?.toString() == premier) ? premier : null;
    String lieu(Map<String, dynamic> x) => (x['lieu']?.toString() ?? '').isNotEmpty ? x['lieu'].toString()
        : ((x['animal_nom']?.toString() ?? '').isNotEmpty ? x['animal_nom'].toString() : 'Pension');
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE8ECEA))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text.rich(TextSpan(text: g.titre, children: [
            if (g.retard) const TextSpan(text: '  en retard', style: TextStyle(fontSize: 11.5, color: _rouge, fontWeight: FontWeight.w600)),
          ]), style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 14, color: _ink))),
          if (_employes.isNotEmpty)
            IconButton(tooltip: 'Attribuer le groupe', icon: const Icon(Icons.person_add_alt_1_outlined, color: _teal, size: 20),
                onPressed: _enCours == '$cle|a' ? null : () => _choisirEmploye(ids, '$cle|a')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _teal, padding: const EdgeInsets.symmetric(horizontal: 12), visualDensity: VisualDensity.compact),
            onPressed: _enCours == '$cle|v' ? null : () => _agir('$cle|v', () => validerTachesPension(ids, _uid, _pid)),
            child: Text(g.taches.length > 1 ? 'Tout valider (${g.taches.length})' : 'Valider',
                style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w700)),
          ),
        ]),
        if (widget.compact)
          Text([
            {for (final x in g.taches) lieu(x)}.join(', '),
            if (memeEmp != null) _nomEmp(memeEmp),
          ].whereType<String>().join(' · '), style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600))
        else
          for (final x in g.taches)
            Row(children: [
              Expanded(child: Text([
                lieu(x),
                if (g.retard) _jm(x['date_prevue']),
                if (_nomEmp(x['assigned_to']?.toString()) != null) _nomEmp(x['assigned_to']?.toString()),
              ].whereType<String>().join(' · '), style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
              if (_employes.isNotEmpty)
                IconButton(tooltip: 'Attribuer', icon: const Icon(Icons.person_add_alt_outlined, size: 18, color: _teal),
                    onPressed: _enCours == '${x['id']}|a' ? null : () => _choisirEmploye([x['id'].toString()], '${x['id']}|a')),
              TextButton(
                onPressed: _enCours == '${x['id']}|v' ? null
                    : () => _agir('${x['id']}|v', () => validerTachesPension([x['id'].toString()], _uid, _pid)),
                child: const Text('Valider', style: TextStyle(fontFamily: 'Galey', color: _teal, fontWeight: FontWeight.w700)),
              ),
            ]),
      ]),
    );
  }

  String _jm(Object? iso) {
    final s = iso?.toString() ?? '';
    return s.length >= 10 ? '${s.substring(8, 10)}/${s.substring(5, 7)}' : s;
  }
}
