// Pension — réservation d'un séjour par le client (au lieu d'un rendez-vous) :
// un ou plusieurs animaux (liste à cocher ; places vérifiées pour leur nombre), dates d'arrivée / départ, date d'essai si la pension l'exige pour un
// premier séjour, estimation du prix (tarifs publics), message. Demande à
// accepter par la pension (route /api/pension/sejour). Miroir site :
// website/src/components/pension/ReservationSejourModal.tsx.
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/utils/moyens_paiement.dart';
import 'package:PetsMatch/config.dart' show kSiteBaseUrl;
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/utils/site_api.dart';
import 'package:PetsMatch/pages/pro/pension_tarifs_page.dart' show pensionTarifKeyForEspece, pensionTarifPourKey, pensionTarifEquin, pensionPrixNuit, pensionGroupe;
import 'package:PetsMatch/pages/pro/rdv_booking_page.dart';
import 'package:PetsMatch/utils/pension_horaires.dart' show messageHeuresPension;

const _ink = Color(0xFF1F2A2E);

class PensionReservationPage extends StatefulWidget {
  final String proUid;
  final String? proProfileId;
  final String proName;
  final Color categoryColor;
  const PensionReservationPage({super.key, required this.proUid, required this.proProfileId, required this.proName, required this.categoryColor});

  @override
  State<PensionReservationPage> createState() => _PensionReservationPageState();
}

class _PensionReservationPageState extends State<PensionReservationPage> {
  final _supa = Supabase.instance.client;
  final _message = TextEditingController();
  List<Map<String, dynamic>> _animaux = [];
  // Animaux du séjour (liste à cocher, comme le vétérinaire).
  List<Map<String, dynamic>> _choisis = [];
  DateTimeRange? _dates;
  DateTime? _essai;
  Map<String, dynamic>? _pension;
  // Premier séjour de chaque animal chez cette pension.
  Map<String, bool> _premiers = {};
  // Sans historique chez cette pension : l'animal est-il déjà venu ? (absent = pas répondu)
  final Map<String, bool> _dejaVenus = {};
  // Places libres aux dates choisies pour le nombre d'animaux (message si complet).
  String? _complet;
  // Horaires de la pension : heures libres d'arrivée / de départ (null = pas
  // d'horaires) et heures choisies.
  Map<String, dynamic>? _creneaux;
  String? _heureArrivee, _heureDepart;
  // Heure de l'essai (créneaux d'arrivée libres le jour de l'essai).
  List<String>? _creneauxEssai;
  String? _heureEssai;
  // Équidés : hébergement souhaité ('box' / 'pre').
  /// Équidés : hébergement souhaité pour chaque animal ('box' / 'pre').
  final Map<String, String> _hebergements = {};
  bool _loading = true, _envoi = false;

  Color get _c => widget.categoryColor;
  String get _pid => widget.proProfileId ?? '';

  @override
  void initState() {
    super.initState();
    _charger();
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _charger() async {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    try {
      // Animaux du profil actif (propriété en cours).
      var q = _supa.from('animaux_proprietes').select('animal_id').eq('uid_proprio', uid).isFilter('date_fin', null);
      if (User_Info.activeProfileId.isNotEmpty) q = q.eq('profile_id_proprio', User_Info.activeProfileId);
      final ids = [for (final r in await q) r['animal_id'].toString()];
      if (ids.isNotEmpty) {
        _animaux = List<Map<String, dynamic>>.from(await _supa.from('animaux').select('id, nom, espece, race, photo_url, statut')
            .inFilter('id', ids).not('statut', 'in', '(sorti,decede)').order('nom'));
      }
    } catch (_) {}
    await _infosPension();
    if (mounted) setState(() => _loading = false);
  }

  /// L'espèce de l'animal fait partie de celles acceptées par la pension
  /// (aucune renseignée = toutes ; « NAC » accepte un lapin, « Équidés » un
  /// âne). Miroir serveur : api/pension/sejour accepte().
  bool _especeAcceptee(String? espece) {
    final acceptees = [for (final e in (_pension?['especes'] as List?) ?? const []) e.toString()];
    if (acceptees.isEmpty) return true;
    String cle(String? e) => pensionTarifKeyForEspece(e) ?? (e ?? '').trim().toLowerCase();
    final k = cle(espece);
    if (k.isEmpty) return true;
    return acceptees.any((x) { final c = cle(x); return c == k || pensionGroupe(c) == pensionGroupe(k); });
  }

  /// Seuls les animaux d'une espèce acceptée par la pension sont proposés.
  List<Map<String, dynamic>> get _proposes => [for (final a in _animaux) if (_especeAcceptee(a['espece']?.toString())) a];

  Future<void> _basculer(Map<String, dynamic> a) async {
    final id = a['id'].toString();
    setState(() {
      if (_choisis.any((x) => x['id'].toString() == id)) {
        _choisis = [for (final x in _choisis) if (x['id'].toString() != id) x];
      } else {
        _choisis = [..._choisis, a];
      }
    });
    await _actualiser();
  }

  /// Infos de la pension, premier séjour de chaque animal et places libres
  /// aux dates choisies pour le nombre d'animaux (route /api/pension/sejour).
  Future<void> _infosPension() async {
    if (_pid.isEmpty) return;
    final f = DateFormat('yyyy-MM-dd');
    try {
      final qs = <String, String>{
        'pensionProfileId': _pid,
        if (_choisis.isNotEmpty) 'animalIds': _choisis.map((a) => a['id'].toString()).join(','),
        if (_dates != null) ...{
          'arrivee': f.format(_dates!.start), 'depart': f.format(_dates!.end),
          'nb': '${_choisis.isEmpty ? 1 : _choisis.length}',
          if (_nouveaux.isNotEmpty) 'nouveau': '1',
        },
        if (_essai != null && _nouveaux.isNotEmpty) ...{
          'essai': f.format(_essai!), 'nbEssai': '${_nouveaux.length}',
        },
      };
      final r = await http.get(Uri.parse('$kSiteBaseUrl/api/pension/sejour').replace(queryParameters: qs),
          headers: await siteApiHeaders());
      if (r.statusCode == 200) {
        final j = jsonDecode(r.body) as Map<String, dynamic>;
        _pension = Map<String, dynamic>.from(j['pension'] as Map);
        _premiers = {for (final e in ((j['premiers'] as Map?) ?? const {}).entries) e.key.toString(): e.value == true};
        _complet = (j['dispo'] as Map?)?['message']?.toString();
        _creneaux = j['creneaux'] is Map ? Map<String, dynamic>.from(j['creneaux'] as Map) : null;
        _creneauxEssai = j['creneaux_essai'] is List ? [for (final h in j['creneaux_essai'] as List) h.toString()] : null;
      }
    } catch (_) {}
  }

  Future<void> _actualiser() async {
    await _infosPension();
    if (mounted) setState(() {});
  }

  List<Map<String, dynamic>> get _aQuestionner => [for (final a in _choisis) if (_premiers[a['id'].toString()] == true) a];
  List<Map<String, dynamic>> get _nouveaux => [for (final a in _aQuestionner) if (_dejaVenus[a['id'].toString()] == false) a];
  List<Map<String, dynamic>> get _equins => [for (final a in _choisis) if (pensionTarifEquin(pensionTarifKeyForEspece(a['espece']?.toString()))) a];
  bool get _essaiRequis => _pension?['essai_requis'] == true && _nouveaux.isNotEmpty;
  /// Pour « Demander plutôt une visite » : première fois si un animal coché est
  /// nouveau ; déjà venu si tous ont un historique ou ont répondu « Oui ».
  bool? get _premiereVisite {
    if (_choisis.isEmpty || _choisis.any((a) => !_premiers.containsKey(a['id'].toString()))) return null;
    if (_nouveaux.isNotEmpty) return true;
    return _aQuestionner.every((a) => _dejaVenus[a['id'].toString()] == true) ? false : null;
  }

  /// Estimation : nuits × prix/nuit de l'espèce, pour chaque animal (tarifs publics).
  String? get _estimation {
    final tarifs = _pension?['tarifs'] as Map?;
    if (tarifs == null || _dates == null || _choisis.isEmpty) return null;
    var total = 0.0;
    for (final a in _choisis) {
      final key = pensionTarifKeyForEspece(a['espece']?.toString());
      if (key == null) return null;
      final t = pensionTarifPourKey((tarifs['especes'] as List?) ?? const [], key);
      if (t == null) return null;
      final prix = pensionPrixNuit(t, hebergement: _hebergements[a['id'].toString()]);
      if (prix <= 0) return null;
      total += prix;
    }
    final nuits = _dates!.end.difference(_dates!.start).inDays;
    if (nuits <= 0) return null;
    return '$nuits nuit${nuits > 1 ? 's' : ''} × ${total.toStringAsFixed(0)} €'
        '${_choisis.length > 1 ? ' (${_choisis.length} animaux)' : ''} = ${(nuits * total).toStringAsFixed(0)} € environ (hors réductions et options)';
  }

  Future<void> _choisirDates() async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context, firstDate: DateTime(now.year, now.month, now.day), lastDate: now.add(const Duration(days: 365)),
      initialDateRange: _dates, helpText: 'Arrivée et départ', saveText: 'Valider', locale: const Locale('fr', 'FR'),
    );
    if (r == null) return;
    setState(() { _dates = r; if (_essai != null && !_essai!.isBefore(r.start)) _essai = null; });
    await _actualiser();
  }

  Future<void> _choisirEssai() async {
    final now = DateTime.now();
    final fin = (_dates?.start ?? now.add(const Duration(days: 60))).subtract(const Duration(days: 1));
    if (fin.isBefore(DateTime(now.year, now.month, now.day))) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(
          "L'essai doit avoir lieu avant le séjour, au plus tard la veille de l'arrivée : il n'y a plus de jour possible avant cette arrivée. Choisissez un séjour qui commence plus tard.")));
      return;
    }
    final d = await showDatePicker(context: context, firstDate: DateTime(now.year, now.month, now.day), lastDate: fin,
        initialDate: _essai ?? fin, helpText: "Date de l'essai", locale: const Locale('fr', 'FR'));
    if (d == null) return;
    setState(() { _essai = d; _heureEssai = null; });
    await _actualiser();
  }

  Future<void> _envoyer() async {
    if (_choisis.isEmpty || _dates == null) return;
    // Dates aberrantes (même contrôle que le site et le serveur).
    if (_dates!.end.difference(_dates!.start).inDays > 180) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Séjour de plus de 6 mois : vérifiez les dates ou contactez directement la pension.')));
      return;
    }
    if (_complet != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_complet!)));
      return;
    }
    for (final a in _aQuestionner) {
      if (!_dejaVenus.containsKey(a['id'].toString())) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Indiquez si ${a['nom'] ?? 'votre animal'} est déjà venu dans cette pension.')));
        return;
      }
    }
    final manque = _creneaux == null ? null
        : messageHeuresPension(arriveeOk: _heures('arrivee').contains(_heureArrivee), departOk: _heures('depart').contains(_heureDepart));
    if (manque != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(manque)));
      return;
    }
    // Essai : date d'abord (avant le séjour), puis son heure — message précis. Miroir site.
    if (_essaiRequis && _dates != null) {
      final fr = DateFormat('EEEE d MMMM', 'fr_FR');
      final arrivee = DateUtils.dateOnly(_dates!.start);
      final veille = arrivee.subtract(const Duration(days: 1));
      final auj = DateUtils.dateOnly(DateTime.now());
      String? msg;
      if (_essai == null) {
        msg = "Cette pension demande un essai avant le premier séjour : choisissez sa date. L'essai doit avoir lieu avant le séjour, "
            "au plus tard le ${fr.format(veille)} (arrivée le ${fr.format(arrivee)}).";
      } else if (DateUtils.dateOnly(_essai!).isBefore(auj)) {
        msg = "La date d'essai (${fr.format(_essai!)}) est passée : choisissez une date entre aujourd'hui et le ${fr.format(veille)}.";
      } else if (!DateUtils.dateOnly(_essai!).isBefore(arrivee)) {
        msg = "La date d'essai doit avoir lieu avant le séjour : vous avez choisi le ${fr.format(_essai!)} alors que l'arrivée est le "
            "${fr.format(arrivee)}. Choisissez un essai au plus tard le ${fr.format(veille)}.";
      }
      if (msg != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 6)));
        return;
      }
    }
    if (_essaiRequis && _creneauxEssai != null && !_creneauxEssai!.contains(_heureEssai)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Choisissez l'heure de l'essai.")));
      return;
    }
    setState(() => _envoi = true);
    final f = DateFormat('yyyy-MM-dd');
    try {
      final r = await http.post(Uri.parse('$kSiteBaseUrl/api/pension/sejour'), headers: await siteApiHeaders(), body: jsonEncode({
        'pensionProfileId': _pid,
        'animalIds': [for (final a in _choisis) a['id']], 'animalId': _choisis.first['id'],
        'dateArrivee': f.format(_dates!.start), 'dateDepart': f.format(_dates!.end),
        if (_aQuestionner.isNotEmpty) 'dejaVenus': {for (final a in _aQuestionner) a['id'].toString(): _dejaVenus[a['id'].toString()]},
        if (_equins.any((a) => _hebergements.containsKey(a['id'].toString())))
          'hebergements': {for (final a in _equins) if (_hebergements.containsKey(a['id'].toString())) a['id'].toString(): _hebergements[a['id'].toString()]},
        if (_essaiRequis && _essai != null) 'essaiDate': f.format(_essai!),
        if (_creneaux != null) ...{'heureArrivee': _heureArrivee, 'heureDepart': _heureDepart},
        if (_essaiRequis && _creneauxEssai != null) 'heureEssai': _heureEssai,
        'message': _message.text.trim(),
        if (User_Info.activeProfileId.isNotEmpty) 'profileId': User_Info.activeProfileId,
      }));
      Map<String, dynamic> j;
      try { j = jsonDecode(r.body) as Map<String, dynamic>; } on FormatException { j = {'error': 'Service momentanément indisponible.'}; }
      if (r.statusCode != 200) throw Exception(j['error'] ?? 'Demande impossible');
      if (!mounted) return;
      final noms = _choisis.map((a) => a['nom']?.toString() ?? 'Animal').join(', ');
      await showDialog(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Demande envoyée', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        content: Text('${widget.proName} va étudier votre demande de séjour${_choisis.length > 1 ? ' pour $noms' : ''}. Vous serez prévenu dès qu\'elle sera acceptée.',
            style: const TextStyle(fontFamily: 'Galey')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Voir mes demandes')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      )).then((voir) {
        if (!mounted) return;
        if (voir == true) {
          Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const MesSejoursPensionPage()));
        } else {
          Navigator.pop(context, true);
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _envoi = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    }
  }

  List<String> _heures(String type) => [for (final h in (_creneaux?[type] as List?) ?? const []) h.toString()];

  /// Heures libres (créneaux) sous forme de pastilles.
  Widget _choixHeure(String titre, String type, String? valeur, ValueChanged<String> onChange) {
    final heures = _heures(type);
    final duree = _creneaux?['duree_$type'];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _titre('$titre${duree != null ? ' · environ $duree min' : ''}'),
      if (heures.isEmpty)
        const Text("Plus d'heure libre ce jour-là : choisissez une autre date.",
            style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFFB3261E)))
      else
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final h in heures)
            ChoiceChip(
              label: Text(h.replaceAll(':', 'h'), style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: valeur == h ? Colors.white : _ink)),
              selected: valeur == h, showCheckmark: false, selectedColor: _c, backgroundColor: Colors.white,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => onChange(h),
            ),
        ]),
    ]);
  }

  Widget _titre(String t) => Padding(padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Text(t, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15, color: _ink)));

  Widget _vignette(Map<String, dynamic> a) {
    final url = a['photo_url']?.toString() ?? '';
    return ClipRRect(borderRadius: BorderRadius.circular(8), child: Container(
      width: 32, height: 32, color: _c.withValues(alpha: 0.08),
      child: url.isNotEmpty
          ? Image.network(url, width: 32, height: 32, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Icon(Icons.pets_outlined, size: 16, color: _c))
          : Icon(Icons.pets_outlined, size: 16, color: _c),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final f = DateFormat('EEE d MMM', 'fr_FR');
    return Scaffold(
      backgroundColor: const Color(0xFFF8F8F6),
      appBar: AppBar(backgroundColor: _c, foregroundColor: Colors.white, elevation: 0,
          title: const Text('Réserver un séjour', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700))),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: _c))
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
              Text(widget.proName, style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade700)),
              _titre('Animaux à mettre en pension'),
              if (_proposes.isEmpty)
                Text(_animaux.isEmpty ? 'Aucune fiche animal sur votre profil.'
                    : "Aucun de vos animaux n'est d'une espèce accueillie par cette pension.",
                    style: TextStyle(fontFamily: 'Galey', color: Colors.grey.shade600))
              else
                Container(
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade300)),
                  child: Column(children: [
                    for (final (i, a) in _proposes.indexed) ...[
                      if (i > 0) Divider(height: 1, color: Colors.grey.shade200),
                      CheckboxListTile(
                        value: _choisis.any((x) => x['id'].toString() == a['id'].toString()),
                        onChanged: (_) => _basculer(a),
                        activeColor: _c, dense: true, controlAffinity: ListTileControlAffinity.leading,
                        secondary: _vignette(a),
                        title: Text(a['nom']?.toString() ?? 'Animal',
                            style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600, color: _ink)),
                        subtitle: Text([a['espece'], a['race']].where((v) => (v?.toString() ?? '').isNotEmpty).join(' · '),
                            style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
                      ),
                    ],
                  ]),
                ),
              if (_proposes.isNotEmpty && _proposes.length < _animaux.length)
                Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                    '${_animaux.length - _proposes.length} animal${_animaux.length - _proposes.length > 1 ? 'aux non proposés' : ' non proposé'} : espèce non accueillie par cette pension.',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500))),
              if (_choisis.length > 1)
                Padding(padding: const EdgeInsets.only(top: 6), child: Text('${_choisis.length} animaux pour ce séjour.',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: _c))),
              for (final a in _aQuestionner) ...[
                _titre('${a['nom'] ?? 'Votre animal'} est-il déjà venu dans cette pension ?'),
                Wrap(spacing: 8, children: [
                  for (final (v, lib) in [(false, 'Non, nouveau pensionnaire'), (true, 'Oui, il est déjà venu')])
                    ChoiceChip(
                      label: Text(lib, style: TextStyle(fontFamily: 'Galey', color: _dejaVenus[a['id'].toString()] == v ? Colors.white : _ink)),
                      selected: _dejaVenus[a['id'].toString()] == v, showCheckmark: false, selectedColor: _c, backgroundColor: Colors.white,
                      onSelected: (_) async {
                        setState(() => _dejaVenus[a['id'].toString()] = v);
                        await _actualiser();
                      },
                    ),
                ]),
              ],
              for (final a in _equins) ...[
                _titre('Hébergement souhaité pour ${a['nom'] ?? 'cet animal'}'),
                Wrap(spacing: 8, children: [
                  for (final (v, lib) in [('box', 'Box'), ('pre', 'Pré')])
                    ChoiceChip(
                      label: Text(lib, style: TextStyle(fontFamily: 'Galey', color: _hebergements[a['id'].toString()] == v ? Colors.white : _ink)),
                      selected: _hebergements[a['id'].toString()] == v, showCheckmark: false, selectedColor: _c, backgroundColor: Colors.white,
                      onSelected: (_) => setState(() {
                        final id = a['id'].toString();
                        if (_hebergements[id] == v) { _hebergements.remove(id); } else { _hebergements[id] = v; }
                      }),
                    ),
                ]),
              ],
              Padding(padding: const EdgeInsets.only(top: 8), child: Text(
                  "Votre animal n'est pas dans la liste ? Créez d'abord sa fiche dans « Mes animaux », puis revenez réserver.",
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade600))),
              _titre('Dates du séjour'),
              OutlinedButton.icon(
                onPressed: _choisirDates,
                icon: const Icon(Icons.date_range_outlined, size: 18),
                label: Text(_dates == null ? "Choisir l'arrivée et le départ"
                    : 'Du ${f.format(_dates!.start)} au ${f.format(_dates!.end)} · ${_dates!.end.difference(_dates!.start).inDays} nuit(s)',
                    style: const TextStyle(fontFamily: 'Galey')),
                style: OutlinedButton.styleFrom(foregroundColor: _c, minimumSize: const Size(double.infinity, 46), alignment: Alignment.centerLeft),
              ),
              if (_estimation != null)
                Padding(padding: const EdgeInsets.only(top: 6), child: Text('Estimation : $_estimation',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade700))),
              if (_complet != null)
                Padding(padding: const EdgeInsets.only(top: 8), child: Text(
                    "$_complet Choisissez d'autres dates${_choisis.length > 1 ? " ou moins d'animaux" : ''}.",
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFFB3261E)))),
              if (_creneaux != null && _complet == null) ...[
                _choixHeure("Heure d'arrivée", 'arrivee', _heureArrivee, (h) => setState(() => _heureArrivee = h)),
                _choixHeure('Heure de départ', 'depart', _heureDepart, (h) => setState(() => _heureDepart = h)),
              ],
              if (_essaiRequis) ...[
                _titre("Essai avant le premier séjour"),
                Text('${(_pension?['essai_info']?.toString() ?? '').trim().isNotEmpty
                    ? _pension!['essai_info'].toString()
                    : "Cette pension demande une journée d'essai avant le premier séjour de votre animal."}'
                    '${_nouveaux.length > 1 ? ' Un seul essai pour ${_nouveaux.map((a) => a['nom'] ?? 'Animal').join(', ')}.' : ''}',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade700)),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _choisirEssai,
                  icon: const Icon(Icons.event_available_outlined, size: 18),
                  label: Text(_essai == null ? "Choisir la date de l'essai" : 'Essai le ${f.format(_essai!)}', style: const TextStyle(fontFamily: 'Galey')),
                  style: OutlinedButton.styleFrom(foregroundColor: _c, minimumSize: const Size(double.infinity, 46), alignment: Alignment.centerLeft),
                ),
                if (_essai != null && _creneauxEssai != null)
                  Builder(builder: (_) {
                    final heures = _creneauxEssai!;
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _titre("Heure de l'essai"),
                      if (heures.isEmpty)
                        const Text("Plus d'heure libre ce jour-là : choisissez une autre date.",
                            style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFFB3261E)))
                      else
                        Wrap(spacing: 6, runSpacing: 6, children: [
                          for (final h in heures)
                            ChoiceChip(
                              label: Text(h.replaceAll(':', 'h'), style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: _heureEssai == h ? Colors.white : _ink)),
                              selected: _heureEssai == h, showCheckmark: false, selectedColor: _c, backgroundColor: Colors.white,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => setState(() => _heureEssai = h),
                            ),
                        ]),
                    ]);
                  }),
              ],
              _titre('Consignes pour le séjour (facultatif)'),
              TextField(controller: _message, maxLines: 3, minLines: 2,
                  decoration: const InputDecoration(hintText: "Traitement à donner, habitudes, horaires d'arrivée…",
                      border: OutlineInputBorder(), filled: true, fillColor: Colors.white)),
              const SizedBox(height: 8),
              Text("La pension aura accès à la fiche de votre animal (santé, alimentation) pour préparer le séjour.",
                  style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600)),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _envoi || _choisis.isEmpty || _dates == null || _complet != null ? null : _envoyer,
                style: FilledButton.styleFrom(backgroundColor: _c, padding: const EdgeInsets.symmetric(vertical: 14)),
                child: Text(_envoi ? 'Envoi…' : 'Envoyer la demande de séjour', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              ),
              // Bouton grisé : ce qui manque, précisément.
              if (!_envoi && (_choisis.isEmpty || _dates == null))
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Pour envoyer la demande, ${[
                      if (_choisis.isEmpty) 'cochez au moins un animal',
                      if (_dates == null) "choisissez les dates d'arrivée et de départ",
                    ].join(' et ')}.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade700)),
                ),
              const SizedBox(height: 10),
              TextButton(
                onPressed: () => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => RdvBookingPage(
                    proUid: widget.proUid, proName: widget.proName, categoryColor: _c, isPension: true, proProfileId: widget.proProfileId,
                    animauxPreselectionIds: [for (final a in _choisis) a['id'].toString()],
                    premiereVisiteInitiale: _premiereVisite))),
                child: Text('Demander plutôt une visite de la pension', style: TextStyle(fontFamily: 'Galey', color: _c)),
              ),
            ]),
    );
  }
}

/// Client — mes demandes de séjour en pension (statut, annulation tant que la
/// pension n'a pas répondu). Miroir site : /mes-sejours.
class MesSejoursPensionPage extends StatefulWidget {
  const MesSejoursPensionPage({super.key});
  @override
  State<MesSejoursPensionPage> createState() => _MesSejoursPensionPageState();
}

class _MesSejoursPensionPageState extends State<MesSejoursPensionPage> {
  final _supa = Supabase.instance.client;
  List<Map<String, dynamic>> _demandes = [];
  final Map<String, String> _pensions = {};
  bool _loading = true;
  String? _enCours;
  static const _c = Color(0xFF0C5C6C);

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    try {
      var q = _supa.from('pension_demandes').select().eq('client_uid', uid);
      // Profil actif : ses demandes (les anciennes sans profil restent visibles).
      if (User_Info.activeProfileId.isNotEmpty) {
        q = q.or('client_profile_id.eq.${User_Info.activeProfileId},client_profile_id.is.null');
      }
      _demandes = List<Map<String, dynamic>>.from(await q.order('date_arrivee', ascending: false));
      final ids = {for (final d in _demandes) if (d['pro_profile_id'] != null) d['pro_profile_id'].toString()}.toList();
      if (ids.isNotEmpty) {
        for (final p in await _supa.from('user_profiles').select('id, nom').inFilter('id', ids)) {
          _pensions[p['id'].toString()] = p['nom']?.toString() ?? 'Pension';
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _annuler(Map<String, dynamic> d) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Annuler la demande ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
      content: Text('La pension sera prévenue que vous annulez la demande pour ${d['animal_nom'] ?? 'votre animal'}.',
          style: const TextStyle(fontFamily: 'Galey')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Non')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Annuler la demande')),
      ],
    ));
    if (ok != true) return;
    setState(() => _enCours = d['id'].toString());
    try {
      final r = await http.post(Uri.parse('$kSiteBaseUrl/api/pension/sejour'), headers: await siteApiHeaders(),
          body: jsonEncode({'action': 'annuler', 'demandeId': d['id']}));
      if (r.statusCode != 200) {
        String m = 'Annulation impossible';
        try { m = (jsonDecode(r.body) as Map)['error']?.toString() ?? m; } catch (_) {}
        throw Exception(m);
      }
      await _charger();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
    if (mounted) setState(() => _enCours = null);
  }

  /// Demandes du même séjour (même pension, mêmes dates, même statut) : traitées ensemble.
  List<Map<String, dynamic>> _memeSejour(Map<String, dynamic> d) => _demandes.where((x) =>
      x['pro_profile_id'] == d['pro_profile_id'] && x['statut'] == d['statut'] &&
      x['date_arrivee'] == d['date_arrivee'] && x['date_depart'] == d['date_depart'] &&
      (x['type_demande'] ?? 'sejour') == (d['type_demande'] ?? 'sejour')).toList();

  /// Modifier les dates (demande en attente) ou demander une prolongation (séjour accepté).
  Future<void> _changerDates(Map<String, dynamic> d, {required bool prolonger}) async {
    final groupe = _memeSejour(d);
    DateTime? parse(Object? v) => DateTime.tryParse(v?.toString() ?? '');
    String iso(DateTime x) => '${x.year}-${x.month.toString().padLeft(2, '0')}-${x.day.toString().padLeft(2, '0')}';
    final auj = DateTime.now();
    DateTime? arrivee = parse(d['date_arrivee']);
    if (!prolonger) {
      arrivee = await showDatePicker(context: context, helpText: 'Nouvelle date d\'arrivée', locale: const Locale('fr'),
          initialDate: (arrivee != null && arrivee.isAfter(auj)) ? arrivee : auj,
          firstDate: DateTime(auj.year, auj.month, auj.day), lastDate: auj.add(const Duration(days: 366)));
      if (arrivee == null || !mounted) return;
    }
    final departActuel = parse(d['date_depart']) ?? auj;
    final premier = prolonger ? departActuel.add(const Duration(days: 1)) : arrivee!;
    final depart = await showDatePicker(context: context, locale: const Locale('fr'),
        helpText: prolonger ? 'Nouvelle date de départ' : 'Nouvelle date de départ',
        initialDate: prolonger ? premier : (departActuel.isBefore(premier) ? premier : departActuel),
        firstDate: premier, lastDate: premier.add(const Duration(days: 180)));
    if (depart == null || !mounted) return;
    setState(() => _enCours = d['id'].toString());
    try {
      final r = await http.post(Uri.parse('$kSiteBaseUrl/api/pension/sejour'), headers: await siteApiHeaders(),
          body: jsonEncode(prolonger
              ? {'action': 'prolonger', 'demandeIds': [for (final x in groupe) x['id']], 'dateDepart': iso(depart)}
              : {'action': 'modifier', 'demandeIds': [for (final x in groupe) x['id']], 'dateArrivee': iso(arrivee!), 'dateDepart': iso(depart)}));
      if (r.statusCode != 200) {
        String m = 'Action impossible';
        try { m = (jsonDecode(r.body) as Map)['error']?.toString() ?? m; } catch (_) {}
        throw Exception(m);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
            prolonger ? 'Demande de prolongation envoyée à la pension.' : 'Dates modifiées : la pension est prévenue.',
            style: const TextStyle(fontFamily: 'Galey'))));
      }
      await _charger();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
    if (mounted) setState(() => _enCours = null);
  }

  (String, Color) _statut(String s) => switch (s) {
        'acceptee' => ('Confirmé', const Color(0xFF2E7D5E)),
        'refusee' => ('Non accepté', const Color(0xFFB3261E)),
        'annulee' => ('Annulé', Colors.grey),
        _ => ('En attente de la pension', const Color(0xFFD97706)),
      };

  @override
  Widget build(BuildContext context) {
    final f = DateFormat('d MMM yyyy', 'fr_FR');
    String jour(dynamic v) { final d = DateTime.tryParse(v?.toString() ?? ''); return d == null ? '' : f.format(d); }
    return Scaffold(
      backgroundColor: const Color(0xFFF8F8F6),
      appBar: AppBar(backgroundColor: _c, foregroundColor: Colors.white, elevation: 0,
          title: const Text('Mes séjours en pension', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700))),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _c))
          : _demandes.isEmpty
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(
                  "Aucune demande de séjour. Réservez depuis la fiche d'une pension dans l'annuaire des pros.",
                  textAlign: TextAlign.center, style: TextStyle(fontFamily: 'Galey', color: Colors.grey.shade600))))
              : RefreshIndicator(
                  onRefresh: _charger,
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _demandes.length,
                    separatorBuilder: (_, __) => const Divider(height: 24),
                    itemBuilder: (_, i) {
                      final d = _demandes[i];
                      final (lib, coul) = _statut(d['statut']?.toString() ?? '');
                      final id = d['id'].toString();
                      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text('${d['animal_nom'] ?? 'Animal'} · ${_pensions[d['pro_profile_id']?.toString()] ?? 'Pension'}',
                              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14.5, color: _ink))),
                          Text(lib, style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 12.5, color: coul)),
                        ]),
                        const SizedBox(height: 2),
                        Text(d['type_demande'] == 'prolongation'
                            ? 'Prolongation : départ repoussé du ${jour(d['date_arrivee'])} au ${jour(d['date_depart'])}'
                            : 'Du ${jour(d['date_arrivee'])} au ${jour(d['date_depart'])}'
                              '${d['essai_date'] != null ? ' · essai le ${jour(d['essai_date'])}' : ''}',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade700)),
                        if (d['statut'] == 'refusee' && (d['motif_refus']?.toString() ?? '').isNotEmpty)
                          Text('Motif : ${d['motif_refus']}', style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade700)),
                        // Moyens de paiement de la pension (+ RIB si virement).
                        if (d['statut'] != 'refusee' && d['statut'] != 'annulee')
                          MoyensPaiementDuPro(proProfileId: d['pro_profile_id']?.toString()),
                        Wrap(spacing: 16, children: [
                          if (d['statut'] == 'demande' && d['type_demande'] != 'prolongation')
                            TextButton(
                              onPressed: _enCours == id ? null : () => _changerDates(d, prolonger: false),
                              style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: _c),
                              child: const Text('Modifier les dates', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                            ),
                          if (d['statut'] == 'acceptee' && d['type_demande'] != 'prolongation'
                              && !(DateTime.tryParse(d['date_depart']?.toString() ?? '')?.isBefore(DateTime.now().subtract(const Duration(days: 1))) ?? true))
                            TextButton(
                              onPressed: _enCours == id ? null : () => _changerDates(d, prolonger: true),
                              style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: _c),
                              child: const Text('Demander une prolongation', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                            ),
                          if (d['statut'] == 'demande')
                            TextButton(
                              onPressed: _enCours == id ? null : () => _annuler(d),
                              style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: const Color(0xFFB3261E)),
                              child: Text(_enCours == id ? 'Annulation…' : 'Annuler la demande',
                                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                            ),
                        ]),
                      ]);
                    },
                  ),
                ),
    );
  }
}
