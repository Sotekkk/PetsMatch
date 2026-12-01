import 'dart:io';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/utils/storage_helper.dart' as storage;
import 'morpho_constants.dart';
import 'morpho_silhouette.dart';

const int _kMaxVideoBytes = 50 * 1024 * 1024; // 50 Mo — aligné sur pension_journal_page.dart

/// Création d'un nouveau suivi morphologique. Page complète (pas une bottom
/// sheet — trop de contenu), sections dans l'ordre du formulaire papier
/// d'origine : infos générales → données animal → photos → vidéos →
/// silhouette → observations statiques → observations dynamiques.
class MorphoFormPage extends StatefulWidget {
  /// Null pour un client/animal saisi à la main (pas de fiche animal
  /// existante — voir [animalNomLibre]/[clientNomLibre]).
  final String? animalId;
  final String espece;
  final String? proProfileId; // non-null si créé par un pro (source = professionnel)
  final String? proNom;
  final String? animalNomLibre;
  final String? clientNomLibre;
  /// RDV pendant lequel ce suivi est réalisé — permet de le retrouver
  /// directement depuis la carte RDV plutôt que d'en recréer un nouveau.
  final String? rdvId;
  /// Non-null pour modifier un suivi existant (pro uniquement) — pré-remplit
  /// tout le formulaire ; l'enregistrement met à jour la même ligne au lieu
  /// d'en créer une nouvelle (aucune notification renvoyée au propriétaire).
  final Map<String, dynamic>? existingSuivi;

  const MorphoFormPage({
    super.key,
    this.animalId,
    required this.espece,
    this.proProfileId,
    this.proNom,
    this.animalNomLibre,
    this.clientNomLibre,
    this.existingSuivi,
    this.rdvId,
  });

  @override
  State<MorphoFormPage> createState() => _MorphoFormPageState();
}

class _MorphoFormPageState extends State<MorphoFormPage> {
  final _supa = Supabase.instance.client;
  bool _saving = false;

  DateTime _date = DateTime.now();
  String _typeSuivi = 'bilan_morphologique';
  final _professionnelCtrl = TextEditingController();
  final _motifCtrl = TextEditingController();
  final _commentairesCtrl = TextEditingController();
  /// Contrôle conseillé par le professionnel (null = aucun).
  DateTime? _prochainControle;
  final _poidsCtrl = TextEditingController();
  final _tailleCtrl = TextEditingController();
  final _checkpointCtrl = TextEditingController();
  String _niveauActivite = 'non_evalue';
  final _activiteSportiveCtrl = TextEditingController();
  late final _animalNomCtrl = TextEditingController(text: widget.animalNomLibre ?? '');
  late final _clientNomCtrl = TextEditingController(text: widget.clientNomLibre ?? '');
  final _clientContactCtrl = TextEditingController();

  final Map<String, File> _photosVues = {}; // face/dos/profil_g/profil_d — nouvelles
  final Map<String, String> _photosVuesExistantes = {}; // vue -> url déjà enregistrée
  final List<File> _photosExtra = [];
  final List<String> _photosExtraExistantes = [];
  final List<_VideoEntree> _videos = [];
  final List<_PointEntree> _points = [];
  late final Map<String, _ObsStatique> _observations = {
    for (final c in kCategoriesObservationStatique) c.$1: _ObsStatique(),
  };
  final List<_Mouvement> _mouvements = [];

  late String _vueSilhouette = vuesDisponibles(morphoSpeciesKey(widget.espece) ?? 'chien').first.$1;
  bool _loadingExisting = false;

  // ── Compte rendu de séance (professionnel) — Soins & Rééducation ──────────
  final _intituleCtrl = TextEditingController();
  final _observationsBilanCtrl = TextEditingController();
  final _interventionCtrl = TextEditingController();
  final _suiviRecommandeCtrl = TextEditingController();
  bool _orientationVeto = false;
  String? _lieu; // cabinet | exterieur
  /// « Ajouter un bilan anatomique » — facultatif. Désactivé : les points
  /// déjà posés sont conservés mais n'apparaissent plus dans le compte rendu.
  bool _avecAnatomie = false;
  final List<_Exercice> _exercices = [];
  /// null = ancien suivi / nouveau ; brouillon | finalise.
  String? _statut;

  bool get _saisieLibre => widget.animalId == null;
  bool get _isEditing => widget.existingSuivi != null;
  /// Séance d'un professionnel : formulaire de compte rendu complet.
  bool get _modePro => widget.proProfileId != null;
  bool get _dejaFinalise => _statut == 'finalise';

  @override
  void initState() {
    super.initState();
    if (_isEditing) {
      _prefillFromExisting();
    } else {
      if (widget.proNom != null) _professionnelCtrl.text = widget.proNom!;
      if (_modePro) _typeSuivi = 'autre';
      if (widget.proProfileId != null) _prefillPro();
      if (widget.animalId != null) _prefillAnimal();
      if (widget.rdvId != null) _prefillRdv();
    }
  }

  /// Compte rendu rédigé depuis un rendez-vous : date (et lieu) de la séance.
  Future<void> _prefillRdv() async {
    try {
      final r = await _supa.from('rdv').select('date_heure, lieu, salle_id, lieu_lat')
          .eq('id', widget.rdvId!).maybeSingle();
      final d = DateTime.tryParse(r?['date_heure']?.toString() ?? '');
      if (!mounted || r == null) return;
      // Même règle que estExterieur (tableau de bord) : adresse saisie hors salle.
      final exterieur = ((r['lieu']?.toString().trim() ?? '').isNotEmpty && r['salle_id'] == null) || r['lieu_lat'] != null;
      setState(() {
        if (d != null) _date = d.toLocal();
        _lieu ??= exterieur ? 'exterieur' : 'cabinet';
      });
    } catch (_) {}
  }

  /// Nom du profil pro ACTIF (jamais is_main : « Pomsky de la Luna » sortait
  /// pour un suivi fait depuis le profil ostéo).
  Future<void> _prefillPro() async {
    try {
      final p = await _supa.from('user_profiles_complet')
          .select('nom, firstname, lastname, profession_pro').eq('id', widget.proProfileId!).maybeSingle();
      final nom = (p?['nom'] ?? '').toString().trim();
      final complet = nom.isNotEmpty ? nom : '${p?['firstname'] ?? ''} ${p?['lastname'] ?? ''}'.trim();
      if (!mounted) return;
      setState(() {
        if (complet.isNotEmpty && _professionnelCtrl.text.trim().isEmpty) _professionnelCtrl.text = complet;
        if (!_isEditing) _typeSuivi = typeSeanceParDefaut(p?['profession_pro']?.toString());
      });
    } catch (_) {}
  }

  Future<void> _prefillFromExisting() async {
    setState(() => _loadingExisting = true);
    final s = widget.existingSuivi!;
    final suiviId = s['id'].toString();
    _typeSuivi = s['type_suivi']?.toString() ?? _typeSuivi;
    _date = DateTime.tryParse(s['date']?.toString() ?? '') ?? _date;
    _professionnelCtrl.text = s['professionnel_nom']?.toString() ?? '';
    _motifCtrl.text = s['motif']?.toString() ?? '';
    _commentairesCtrl.text = s['commentaires']?.toString() ?? '';
    _prochainControle = DateTime.tryParse(s['prochain_controle']?.toString() ?? '');
    _poidsCtrl.text = s['poids']?.toString() ?? '';
    _tailleCtrl.text = s['taille']?.toString() ?? '';
    _niveauActivite = s['niveau_activite']?.toString() ?? _niveauActivite;
    _activiteSportiveCtrl.text = s['activite_sportive']?.toString() ?? '';
    _checkpointCtrl.text = s['checkpoint_age']?.toString() ?? '';
    _animalNomCtrl.text = s['animal_nom_libre']?.toString() ?? _animalNomCtrl.text;
    _clientNomCtrl.text = s['client_nom_libre']?.toString() ?? _clientNomCtrl.text;
    _clientContactCtrl.text = s['client_contact_libre']?.toString() ?? '';
    _intituleCtrl.text = s['intitule']?.toString() ?? '';
    _observationsBilanCtrl.text = s['observations_bilan']?.toString() ?? '';
    _interventionCtrl.text = s['intervention']?.toString() ?? '';
    _suiviRecommandeCtrl.text = s['suivi_recommande']?.toString() ?? '';
    _orientationVeto = s['orientation_veto'] == true;
    _lieu = s['lieu']?.toString();
    // Ancien suivi déjà envoyé au client : traité comme finalisé (corrections tracées).
    _statut = s['statut']?.toString() ?? (s['notifie_a'] != null ? 'finalise' : null);

    try {
      final results = await Future.wait([
        _supa.from('suivis_morpho_photos').select().eq('suivi_id', suiviId),
        _supa.from('suivis_morpho_videos').select().eq('suivi_id', suiviId),
        _supa.from('suivis_morpho_points').select().eq('suivi_id', suiviId),
        _supa.from('suivis_morpho_observations').select().eq('suivi_id', suiviId),
        _supa.from('suivis_morpho_mouvements').select().eq('suivi_id', suiviId),
      ]);
      final photos = List<Map<String, dynamic>>.from(results[0] as List);
      final videos = List<Map<String, dynamic>>.from(results[1] as List);
      final points = List<Map<String, dynamic>>.from(results[2] as List);
      final observations = List<Map<String, dynamic>>.from(results[3] as List);
      final mouvements = List<Map<String, dynamic>>.from(results[4] as List);
      // Ancien suivi (avec_anatomie NULL) : anatomie affichée s'il a des points.
      _avecAnatomie = s['avec_anatomie'] == true || (s['avec_anatomie'] == null && points.isNotEmpty);
      try {
        final ex = await _supa.from('suivis_morpho_exercices').select().eq('suivi_id', suiviId).order('ordre');
        for (final e in ex as List) {
          _exercices.add(_Exercice.fromRow(Map<String, dynamic>.from(e as Map)));
        }
      } catch (_) {} // migration_soins_reeducation.sql pas encore passée

      for (final p in photos) {
        final vue = p['vue']?.toString() ?? '';
        if (kVuesPhotos.any((v) => v.$1 == vue)) {
          _photosVuesExistantes[vue] = p['url'] as String;
        } else if (vue == 'autre') {
          _photosExtraExistantes.add(p['url'] as String);
        }
      }

      final videoIdToIndex = <String, int>{};
      for (final v in videos) {
        videoIdToIndex[v['id'].toString()] = _videos.length;
        _videos.add(_VideoEntree(
          existingUrl: v['url'] as String,
          activite: v['activite']?.toString() ?? kActivitesMouvement.first.$1,
          commentaire: v['commentaire']?.toString() ?? '',
        ));
      }

      for (final p in points) {
        final photoRow = photos.cast<Map<String, dynamic>?>().firstWhere(
            (ph) => ph?['point_id']?.toString() == p['id'].toString(), orElse: () => null);
        _points.add(_PointEntree(
          xPct: ((p['x_pct'] as num).toDouble()) / 100,
          yPct: ((p['y_pct'] as num).toDouble()) / 100,
          vue: p['vue']?.toString() ?? _vueSilhouette,
          categorie: p['categorie']?.toString() ?? 'autre',
          note: p['note']?.toString() ?? '',
          couleur: p['couleur']?.toString(),
          existingPhotoUrl: photoRow?['url'] as String?,
        ));
      }

      for (final o in observations) {
        final cat = o['categorie']?.toString();
        if (cat != null && _observations.containsKey(cat)) {
          _observations[cat]!.valeur = o['valeur']?.toString() ?? 'non_evalue';
          _observations[cat]!.commentaire = o['commentaire']?.toString() ?? '';
        }
      }

      for (final m in mouvements) {
        final vid = m['video_id']?.toString();
        _mouvements.add(_Mouvement()
          ..activite = m['activite']?.toString() ?? kActivitesMouvement.first.$1
          ..observation = m['observation']?.toString() ?? ''
          ..geneObservee = m['gene_observee'] as bool?
          ..commentaire = m['commentaire']?.toString() ?? ''
          ..videoIndex = vid != null ? videoIdToIndex[vid] : null);
      }
    } catch (_) {}
    if (mounted) setState(() => _loadingExisting = false);
  }

  Future<void> _prefillAnimal() async {
    try {
      final a = await _supa.from('animaux').select('poids, taille, date_naissance')
          .eq('id', widget.animalId!).maybeSingle();
      if (a == null || !mounted) return;
      if (a['poids'] != null) _poidsCtrl.text = a['poids'].toString();
      if (a['taille'] != null) _tailleCtrl.text = a['taille'].toString();
    } catch (_) {}
  }

  @override
  void dispose() {
    _professionnelCtrl.dispose();
    _motifCtrl.dispose();
    _commentairesCtrl.dispose();
    _poidsCtrl.dispose();
    _tailleCtrl.dispose();
    _checkpointCtrl.dispose();
    _activiteSportiveCtrl.dispose();
    _animalNomCtrl.dispose();
    _clientNomCtrl.dispose();
    _clientContactCtrl.dispose();
    _intituleCtrl.dispose();
    _observationsBilanCtrl.dispose();
    _interventionCtrl.dispose();
    _suiviRecommandeCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickVuePhoto(String vue) async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 88);
    if (f == null) return;
    setState(() { _photosVues[vue] = File(f.path); _photosVuesExistantes.remove(vue); });
  }

  Future<void> _pickVuePhotoCamera(String vue) async {
    final f = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 88);
    if (f == null) return;
    setState(() { _photosVues[vue] = File(f.path); _photosVuesExistantes.remove(vue); });
  }

  Future<void> _ajouterPhotoExtra() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (f == null) return;
    setState(() => _photosExtra.add(File(f.path)));
  }

  Future<void> _ajouterVideo() async {
    final choix = await showModalBottomSheet<_VideoEntree>(
      context: context, backgroundColor: Colors.white, isScrollControlled: true, useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => const _AjoutVideoSheet(),
    );
    if (choix != null) setState(() => _videos.add(choix));
  }

  Future<void> _ajouterPoint(double xPct, double yPct) async {
    final result = await showModalBottomSheet<_PointEntree>(
      context: context, backgroundColor: Colors.white, isScrollControlled: true, useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _PointSheet(initial: _PointEntree(xPct: xPct, yPct: yPct, vue: _vueSilhouette)),
    );
    if (result != null) setState(() => _points.add(result));
  }

  Future<void> _editerPoint(_PointEntree point) async {
    final result = await showModalBottomSheet<_PointEntree>(
      context: context, backgroundColor: Colors.white, isScrollControlled: true, useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _PointSheet(initial: point, allowDelete: true),
    );
    if (result != null) {
      setState(() {
        final i = _points.indexOf(point);
        if (result.deleted) {
          _points.removeAt(i);
        } else {
          _points[i] = result;
        }
      });
    }
  }

  /// Points du profil actuellement affiché, avec pour id l'index dans la
  /// liste complète [_points] (permet de retrouver la bonne entrée au tap).
  List<MorphoPoint> _displayedPoints() => [
        for (var i = 0; i < _points.length; i++)
          if (_points[i].vue == _vueSilhouette)
            MorphoPoint(id: '$i', xPct: _points[i].xPct, yPct: _points[i].yPct, categorie: _points[i].categorie, note: _points[i].note, couleur: _points[i].couleur),
      ];

  Future<void> _ajouterMouvement() async {
    final result = await showModalBottomSheet<_Mouvement>(
      context: context, backgroundColor: Colors.white, isScrollControlled: true, useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => const _MouvementSheet(),
    );
    if (result != null) setState(() => _mouvements.add(result));
  }

  Future<void> _ajouterExercice([_Exercice? initial]) async {
    final result = await showModalBottomSheet<_Exercice>(
      context: context, backgroundColor: Colors.white, isScrollControlled: true, useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ExerciceSheet(initial: initial),
    );
    if (result == null) return;
    setState(() {
      if (initial == null) {
        _exercices.add(result);
      } else {
        final i = _exercices.indexOf(initial);
        if (result.supprime) { _exercices.removeAt(i); } else { _exercices[i] = result; }
      }
    });
  }

  /// Finaliser : le compte rendu devient le document de la séance (partageable,
  /// PDF) ; toute correction ultérieure archive la version précédente.
  Future<void> _finaliser() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Finaliser le compte rendu ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        content: const Text(
            'Il pourra ensuite être partagé avec le propriétaire ou envoyé au client. '
            'Une correction restera possible : la version précédente sera conservée.',
            style: TextStyle(fontFamily: 'Galey')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Finaliser', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, color: kMorphoTeal))),
        ],
      ),
    );
    if (ok == true) await _enregistrer(finaliser: true);
  }

  Future<void> _enregistrer({bool finaliser = false}) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    setState(() => _saving = true);
    try {
      final source = widget.proProfileId != null ? 'professionnel' : 'proprietaire';
      final headerData = <String, dynamic>{
        'type_suivi': _typeSuivi,
        'date': _date.toIso8601String().split('T').first,
        'professionnel_nom': _professionnelCtrl.text.trim().isEmpty ? null : _professionnelCtrl.text.trim(),
        'motif': _motifCtrl.text.trim().isEmpty ? null : _motifCtrl.text.trim(),
        'commentaires': _commentairesCtrl.text.trim().isEmpty ? null : _commentairesCtrl.text.trim(),
        // Envoyé seulement si renseigné (ou à effacer) : sans la migration
        // migration_suivis_prochain_controle.sql, la colonne n'existe pas.
        if (widget.proProfileId != null && (_prochainControle != null || widget.existingSuivi?['prochain_controle'] != null))
          'prochain_controle': _prochainControle?.toIso8601String().split('T').first,
        'poids': double.tryParse(_poidsCtrl.text.replaceAll(',', '.')),
        'taille': double.tryParse(_tailleCtrl.text.replaceAll(',', '.')),
        'niveau_activite': _niveauActivite,
        'activite_sportive': _activiteSportiveCtrl.text.trim().isEmpty ? null : _activiteSportiveCtrl.text.trim(),
        'checkpoint_age': _checkpointCtrl.text.trim().isEmpty ? null : _checkpointCtrl.text.trim(),
        // Compte rendu de séance (pro) — colonnes de migration_soins_reeducation.sql,
        // jamais envoyées pour un suivi saisi par le propriétaire.
        if (_modePro) ...{
          'intitule': _txt(_intituleCtrl),
          'observations_bilan': _txt(_observationsBilanCtrl),
          'intervention': _txt(_interventionCtrl),
          'suivi_recommande': _txt(_suiviRecommandeCtrl),
          'orientation_veto': _orientationVeto,
          'lieu': _lieu,
          'avec_anatomie': _avecAnatomie,
          'statut': (finaliser || _dejaFinalise) ? 'finalise' : 'brouillon',
          if (finaliser && !_dejaFinalise) 'finalise_a': DateTime.now().toUtc().toIso8601String(),
          // Correction d'un compte rendu finalisé : updated_at change toujours →
          // le trigger archive la version précédente (exercices compris).
          if (_dejaFinalise) 'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        if (_saisieLibre) ...{
          'animal_nom_libre': _animalNomCtrl.text.trim().isEmpty ? null : _animalNomCtrl.text.trim(),
          'espece_libre': morphoSpeciesKey(widget.espece) ?? widget.espece,
          'client_nom_libre': _clientNomCtrl.text.trim().isEmpty ? null : _clientNomCtrl.text.trim(),
          'client_contact_libre': _clientContactCtrl.text.trim().isEmpty ? null : _clientContactCtrl.text.trim(),
        },
      };

      final String suiviId;
      if (_isEditing) {
        suiviId = widget.existingSuivi!['id'].toString();
        await _supa.from('suivis_morpho').update(headerData).eq('id', suiviId);
        // Les enfants sont entièrement recréés à chaque enregistrement (plus
        // simple et sûr qu'un diff champ par champ) ; les fichiers déjà
        // uploadés (photos/vidéos non remplacées) sont réutilisés tels quels
        // ci-dessous, sans nouvel upload.
        await Future.wait([
          _supa.from('suivis_morpho_photos').delete().eq('suivi_id', suiviId),
          _supa.from('suivis_morpho_videos').delete().eq('suivi_id', suiviId),
          _supa.from('suivis_morpho_points').delete().eq('suivi_id', suiviId),
          _supa.from('suivis_morpho_observations').delete().eq('suivi_id', suiviId),
          _supa.from('suivis_morpho_mouvements').delete().eq('suivi_id', suiviId),
          if (_modePro) _supa.from('suivis_morpho_exercices').delete().eq('suivi_id', suiviId),
        ]);
      } else {
        final inserted = await _supa.from('suivis_morpho').insert({
          if (widget.animalId != null) 'animal_id': widget.animalId,
          'uid_auteur': uid,
          if (widget.proProfileId != null) 'pro_profile_id': widget.proProfileId,
          if (widget.rdvId != null) 'rdv_id': widget.rdvId,
          'source': source,
          ...headerData,
        }).select('id').single();
        suiviId = inserted['id'] as String;
      }
      final base = 'animaux/${widget.animalId ?? 'libre'}/morpho/$suiviId';
      // Noms uniques par enregistrement : un nom fixe écrasait les fichiers
      // encore utilisés (extra_0.jpg d'une édition précédente) et, avec les
      // policies Storage « seul le déposant remplace son fichier », une
      // ré-édition par une autre personne échouerait.
      final stamp = DateTime.now().millisecondsSinceEpoch;

      // Photos de vues guidées — nouvelle (upload) ou existante conservée
      for (final vue in {..._photosVues.keys, ..._photosVuesExistantes.keys}) {
        final url = _photosVues.containsKey(vue)
            ? await storage.uploadPhoto(_photosVues[vue]!, '$base/${vue}_$stamp.jpg')
            : _photosVuesExistantes[vue];
        if (url != null) {
          await _supa.from('suivis_morpho_photos').insert({'suivi_id': suiviId, 'vue': vue, 'url': url});
        }
      }
      // Photos extra — nouvelles (upload) + existantes non retirées
      for (var i = 0; i < _photosExtra.length; i++) {
        final url = await storage.uploadPhoto(_photosExtra[i], '$base/extra_${i}_$stamp.jpg');
        await _supa.from('suivis_morpho_photos').insert({'suivi_id': suiviId, 'vue': 'autre', 'url': url});
      }
      for (final url in _photosExtraExistantes) {
        await _supa.from('suivis_morpho_photos').insert({'suivi_id': suiviId, 'vue': 'autre', 'url': url});
      }
      // Vidéos — nouvelle (upload) ou existante conservée
      final videoIds = <int, String>{};
      for (var i = 0; i < _videos.length; i++) {
        final v = _videos[i];
        final String url;
        if (v.file != null) {
          final ext = v.file!.path.split('.').last.toLowerCase();
          url = await storage.uploadRawFile(v.file!, '$base/video_${i}_$stamp.$ext');
        } else {
          url = v.existingUrl!;
        }
        final row = await _supa.from('suivis_morpho_videos').insert({
          'suivi_id': suiviId, 'activite': v.activite,
          if (v.commentaire.trim().isNotEmpty) 'commentaire': v.commentaire.trim(),
          'url': url,
        }).select('id').single();
        videoIds[i] = row['id'] as String;
      }
      // Points (silhouette — pointage libre)
      for (var i = 0; i < _points.length; i++) {
        final p = _points[i];
        final row = await _supa.from('suivis_morpho_points').insert({
          'suivi_id': suiviId, 'vue': p.vue,
          'x_pct': p.xPct * 100, 'y_pct': p.yPct * 100,
          'categorie': p.categorie,
          if (p.note.trim().isNotEmpty) 'note': p.note.trim(),
          if (p.couleur != null) 'couleur': p.couleur,
        }).select('id').single();
        final pointPhotoUrl = p.photo != null
            ? await storage.uploadPhoto(p.photo!, '$base/point_${i}_$stamp.jpg')
            : p.existingPhotoUrl;
        if (pointPhotoUrl != null) {
          await _supa.from('suivis_morpho_photos').insert({
            'suivi_id': suiviId, 'vue': 'zone', 'point_id': row['id'], 'url': pointPhotoUrl,
          });
        }
      }
      // Observations statiques
      for (final entry in _observations.entries) {
        final o = entry.value;
        if (o.valeur == 'non_evalue' && o.commentaire.trim().isEmpty) continue;
        await _supa.from('suivis_morpho_observations').insert({
          'suivi_id': suiviId, 'categorie': entry.key, 'valeur': o.valeur,
          if (o.commentaire.trim().isNotEmpty) 'commentaire': o.commentaire.trim(),
        });
      }
      // Observations dynamiques
      for (final m in _mouvements) {
        await _supa.from('suivis_morpho_mouvements').insert({
          'suivi_id': suiviId, 'activite': m.activite,
          if (m.observation.trim().isNotEmpty) 'observation': m.observation.trim(),
          'gene_observee': m.geneObservee,
          if (m.commentaire.trim().isNotEmpty) 'commentaire': m.commentaire.trim(),
          if (m.videoIndex != null && videoIds.containsKey(m.videoIndex)) 'video_id': videoIds[m.videoIndex],
        });
      }

      // Conseils et exercices (même compte rendu, même PDF)
      if (_modePro) {
        for (var i = 0; i < _exercices.length; i++) {
          final e = _exercices[i];
          final photoUrl = e.photo != null
              ? await storage.uploadPhoto(e.photo!, '$base/exercice_${i}_$stamp.jpg')
              : e.photoUrl;
          await _supa.from('suivis_morpho_exercices').insert({
            'suivi_id': suiviId, 'ordre': i, 'nom': e.nom,
            if (e.description.trim().isNotEmpty) 'description': e.description.trim(),
            if (e.consignes.trim().isNotEmpty) 'consignes': e.consignes.trim(),
            if (e.frequence.trim().isNotEmpty) 'frequence': e.frequence.trim(),
            if (e.duree.trim().isNotEmpty) 'duree': e.duree.trim(),
            if (e.precautions.trim().isNotEmpty) 'precautions': e.precautions.trim(),
            if (photoUrl != null) 'photo_url': photoUrl,
          });
        }
      }

      // Pas de notification automatique ici : le pro décide lui-même quand
      // le suivi est prêt à être transmis, via le bouton "Envoyer au
      // client" sur la fiche du suivi (morpho_detail_page.dart).

      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        // Refus RLS (42501) : accès à l'animal non accordé par le propriétaire.
        final refus = e is PostgrestException && e.code == '42501';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(refus
              ? 'Accès non autorisé : demandez l\'accès au propriétaire de l\'animal (onglet Morphologie).'
              : 'Erreur : $e'),
          backgroundColor: refus ? Colors.red : null,
        ));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kMorphoBg,
      appBar: AppBar(
        backgroundColor: kMorphoTeal, foregroundColor: Colors.white, elevation: 0,
        title: Text(
            widget.proProfileId != null
                ? (_isEditing ? 'Modifier la consultation' : 'Nouvelle consultation')
                : (_isEditing ? 'Modifier le suivi' : 'Nouveau suivi'),
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 18)),
      ),
      body: _loadingExisting
          ? const Center(child: CircularProgressIndicator(color: kMorphoTeal))
          : _modePro ? _formulaireSeance() : ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100), children: [
        _sectionTitle('Informations générales'),
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _dateField(),
          const SizedBox(height: 12),
          _dropdown('Type de suivi', _typeSuivi, kTypesSuivi, (v) => setState(() => _typeSuivi = v)),
          const SizedBox(height: 12),
          _textField('Professionnel (si applicable)', _professionnelCtrl),
          const SizedBox(height: 12),
          _textField('Motif / raison du suivi', _motifCtrl, maxLines: 2),
          const SizedBox(height: 12),
          _textField('Commentaires généraux', _commentairesCtrl, maxLines: 3),
          if (widget.proProfileId != null) ...[
            const SizedBox(height: 12),
            _prochainControleField(),
          ],
        ])),

        if (_saisieLibre) ...[
          _sectionTitle('Client'),
          _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Client occasionnel, sans fiche existante dans l\'application.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500)),
            const SizedBox(height: 10),
            _textField('Nom de l\'animal', _animalNomCtrl),
            const SizedBox(height: 12),
            _textField('Nom du client (facultatif)', _clientNomCtrl),
            const SizedBox(height: 12),
            _textField('Contact — téléphone ou email (facultatif)', _clientContactCtrl),
          ])),
        ],

        _sectionTitle('Données de l\'animal'),
        _card(child: Column(children: [
          Row(children: [
            Expanded(child: _textField('Poids (kg)', _poidsCtrl, keyboardType: TextInputType.number)),
            const SizedBox(width: 12),
            Expanded(child: _textField('Taille (cm)', _tailleCtrl, keyboardType: TextInputType.number)),
          ]),
          const SizedBox(height: 12),
          _dropdown('Niveau d\'activité', _niveauActivite, kNiveauxActivite, (v) => setState(() => _niveauActivite = v)),
          const SizedBox(height: 12),
          _textField('Activité sportive éventuelle', _activiteSportiveCtrl),
          const SizedBox(height: 12),
          _textField('Étape (éleveur, optionnel — ex. "8 semaines")', _checkpointCtrl),
        ])),

        _sectionTitle('Photos de référence'),
        _card(child: _PhotoGrid(
          photos: _photosVues,
          existingUrls: _photosVuesExistantes,
          onPickGallery: _pickVuePhoto,
          onPickCamera: _pickVuePhotoCamera,
        )),
        const SizedBox(height: 10),
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Photos supplémentaires', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13, color: Colors.grey.shade700)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final url in _photosExtraExistantes)
              Stack(children: [
                ClipRRect(borderRadius: BorderRadius.circular(10),
                    child: Image.network(url, width: 70, height: 70, fit: BoxFit.cover)),
                Positioned(
                  top: 2, right: 2,
                  child: InkWell(
                    onTap: () => setState(() => _photosExtraExistantes.remove(url)),
                    child: const CircleAvatar(radius: 9, backgroundColor: Colors.black54,
                        child: Icon(Icons.close, color: Colors.white, size: 12)),
                  ),
                ),
              ]),
            for (final f in _photosExtra)
              Stack(children: [
                ClipRRect(borderRadius: BorderRadius.circular(10),
                    child: Image.file(f, width: 70, height: 70, fit: BoxFit.cover)),
                Positioned(
                  top: 2, right: 2,
                  child: InkWell(
                    onTap: () => setState(() => _photosExtra.remove(f)),
                    child: const CircleAvatar(radius: 9, backgroundColor: Colors.black54,
                        child: Icon(Icons.close, color: Colors.white, size: 12)),
                  ),
                ),
              ]),
            InkWell(
              onTap: _ajouterPhotoExtra,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 70, height: 70,
                decoration: BoxDecoration(color: const Color(0xFFF1F5F4), borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.add, color: kMorphoTeal),
              ),
            ),
          ]),
        ])),

        _sectionTitle('Vidéos'),
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final v in _videos)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                const Icon(Icons.videocam_outlined, color: kMorphoTeal, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(labelActivite(v.activite), style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
                IconButton(
                  icon: const Icon(Icons.close, size: 18, color: Colors.grey),
                  onPressed: () => setState(() => _videos.remove(v)),
                ),
              ]),
            ),
          TextButton.icon(
            onPressed: _ajouterVideo,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Ajouter une vidéo', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
            style: TextButton.styleFrom(foregroundColor: kMorphoTeal),
          ),
        ])),

        _sectionTitle('Silhouette anatomique'),
        _card(child: Column(children: [
          Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
            for (final v in vuesDisponibles(morphoSpeciesKey(widget.espece) ?? 'chien'))
              _segButton(v.$2, _vueSilhouette == v.$1, () => setState(() => _vueSilhouette = v.$1)),
          ]),
          const SizedBox(height: 12),
          MorphoSilhouette(
            espece: morphoSpeciesKey(widget.espece) ?? 'chien',
            vue: _vueSilhouette,
            points: _displayedPoints(),
            onTapEmpty: _ajouterPoint,
            onTapPoint: (mp) => _editerPoint(_points[int.parse(mp.id!)]),
            refreshPoints: _displayedPoints,
            onVueChanged: (v) => setState(() => _vueSilhouette = v),
          ),
          const SizedBox(height: 8),
          const MorphoLegende(),
          const SizedBox(height: 6),
          Text('Touchez la silhouette pour poser un point', style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
        ])),

        _sectionTitle('Observation statique (posture)'),
        _card(child: Column(children: [
          for (final c in kCategoriesObservationStatique)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _ObservationStatiqueRow(
                categorie: c.$1, label: c.$2, state: _observations[c.$1]!,
                onChanged: () => setState(() {}),
              ),
            ),
        ])),

        _sectionTitle('Observation en mouvement'),
        _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final m in _mouvements)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                Icon(kActivitesMouvement.firstWhere((a) => a.$1 == m.activite, orElse: () => ('', '', Icons.circle)).$3,
                    color: kMorphoTeal, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(labelActivite(m.activite), style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
                if (m.geneObservee == true)
                  const Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706), size: 18),
                IconButton(
                  icon: const Icon(Icons.close, size: 18, color: Colors.grey),
                  onPressed: () => setState(() => _mouvements.remove(m)),
                ),
              ]),
            ),
          TextButton.icon(
            onPressed: _ajouterMouvement,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Ajouter une observation', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
            style: TextButton.styleFrom(foregroundColor: kMorphoTeal),
          ),
        ])),
      ]),
      bottomNavigationBar: _modePro ? _barreSeance() : SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _saving ? null : _enregistrer,
              style: ElevatedButton.styleFrom(
                backgroundColor: kMorphoTeal, foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: _saving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Text(_isEditing ? 'Enregistrer les modifications' : 'Enregistrer le suivi', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            ),
          ),
        ),
      ),
    );
  }

  String? _txt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  /// Compte rendu de séance (ostéo, physio, rééducation…) : sections dans
  /// l'ordre du PDF, repliables, toutes facultatives sauf la séance.
  Widget _formulaireSeance() {
    final especeKey = morphoSpeciesKey(widget.espece) ?? 'chien';
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 110), children: [
      if (_dejaFinalise)
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: const Color(0xFFF1F5F4), borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            const Icon(Icons.history, size: 16, color: kMorphoTeal),
            const SizedBox(width: 8),
            Expanded(child: Text('Compte rendu finalisé : la correction sera enregistrée comme nouvelle version, la précédente est conservée.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade700))),
          ]),
        ),
      _Bloc(titre: 'Séance', ouvert: true, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _dateField(),
        const SizedBox(height: 12),
        _dropdown('Type de séance', kTypesSeancePro.any((t) => t.$1 == _typeSuivi) ? _typeSuivi : 'autre',
            kTypesSeancePro, (v) => setState(() => _typeSuivi = v)),
        const SizedBox(height: 12),
        Text('Lieu', style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, children: [
          _segButton('Cabinet', _lieu == 'cabinet', () => setState(() => _lieu = _lieu == 'cabinet' ? null : 'cabinet')),
          _segButton('Intervention extérieure', _lieu == 'exterieur', () => setState(() => _lieu = _lieu == 'exterieur' ? null : 'exterieur')),
        ]),
        const SizedBox(height: 12),
        _textField('Intitulé court (facultatif)', _intituleCtrl),
        const SizedBox(height: 12),
        _textField('Professionnel', _professionnelCtrl),
      ])),
      if (_saisieLibre)
        _Bloc(titre: 'Client sans application', ouvert: true, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Animal sans fiche dans PetsMatch : le compte rendu PDF pourra être envoyé au client (e-mail, WhatsApp…).',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500)),
          const SizedBox(height: 10),
          _textField('Nom de l\'animal', _animalNomCtrl),
          const SizedBox(height: 12),
          _textField('Nom du client (facultatif)', _clientNomCtrl),
          const SizedBox(height: 12),
          _textField('Contact — téléphone ou e-mail (facultatif)', _clientContactCtrl),
        ])),
      _Bloc(titre: 'Motif de consultation', ouvert: true, child:
          _textField('Motif, demande du propriétaire, contexte, informations utiles', _motifCtrl, maxLines: 4)),
      _Bloc(titre: 'Observations et bilan', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _textField('Observations générales, posture, mobilité, locomotion, zones évaluées…', _observationsBilanCtrl, maxLines: 6),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _textField('Poids (kg)', _poidsCtrl, keyboardType: TextInputType.number)),
          const SizedBox(width: 12),
          Expanded(child: _textField('Taille (cm)', _tailleCtrl, keyboardType: TextInputType.number)),
        ]),
        const SizedBox(height: 12),
        _dropdown('Niveau d\'activité', _niveauActivite, kNiveauxActivite, (v) => setState(() => _niveauActivite = v)),
        const SizedBox(height: 12),
        _textField('Activité sportive éventuelle', _activiteSportiveCtrl),
        const SizedBox(height: 16),
        _sousTitre('Posture (facultatif)'),
        for (final c in kCategoriesObservationStatique)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _ObservationStatiqueRow(categorie: c.$1, label: c.$2, state: _observations[c.$1]!, onChanged: () => setState(() {})),
          ),
        _sousTitre('En mouvement (facultatif)'),
        for (final m in _mouvements)
          Row(children: [
            Icon(kActivitesMouvement.firstWhere((a) => a.$1 == m.activite, orElse: () => ('', '', Icons.circle)).$3, color: kMorphoTeal, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(labelActivite(m.activite), style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
            if (m.geneObservee == true) const Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706), size: 18),
            IconButton(icon: const Icon(Icons.close, size: 18, color: Colors.grey), onPressed: () => setState(() => _mouvements.remove(m))),
          ]),
        TextButton.icon(
          onPressed: _ajouterMouvement,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Ajouter une observation en mouvement', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
          style: TextButton.styleFrom(foregroundColor: kMorphoTeal),
        ),
      ])),
      _Bloc(titre: 'Intervention réalisée', child:
          _textField('Zones travaillées, techniques utilisées, déroulement, observations après la séance, précautions…', _interventionCtrl, maxLines: 6)),
      _Bloc(titre: 'Conseils et exercices', compteur: _exercices.length, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Recommandations à réaliser par le propriétaire (ce ne sont pas des ordonnances).',
            style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500)),
        const SizedBox(height: 8),
        for (final e in _exercices)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(color: const Color(0xFFF7F9F9), borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.grey.shade200)),
            child: ListTile(
              dense: true,
              title: Text(e.nom, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13.5)),
              subtitle: [e.frequence, e.duree].where((x) => x.trim().isNotEmpty).isEmpty ? null
                  : Text([e.frequence, e.duree].where((x) => x.trim().isNotEmpty).join(' · '),
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
              trailing: const Icon(Icons.edit_outlined, size: 18, color: kMorphoTeal),
              onTap: () => _ajouterExercice(e),
            ),
          ),
        TextButton.icon(
          onPressed: () => _ajouterExercice(),
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Ajouter un conseil ou un exercice', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
          style: TextButton.styleFrom(foregroundColor: kMorphoTeal),
        ),
      ])),
      _Bloc(titre: 'Suivi recommandé', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _textField('Évolution à surveiller, recommandations complémentaires…', _suiviRecommandeCtrl, maxLines: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          activeThumbColor: kMorphoTeal,
          value: _orientationVeto,
          onChanged: (v) => setState(() => _orientationVeto = v),
          title: const Text('Orientation vers un vétérinaire conseillée', style: TextStyle(fontFamily: 'Galey', fontSize: 13.5)),
        ),
        _prochainControleField(),
      ])),
      if (morphoSpeciesSupported(widget.espece) || _points.isNotEmpty)
      _Bloc(titre: 'Bilan anatomique', child: Column(children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          activeThumbColor: kMorphoTeal,
          value: _avecAnatomie,
          onChanged: (v) => setState(() => _avecAnatomie = v),
          title: const Text('Ajouter un bilan anatomique', style: TextStyle(fontFamily: 'Galey', fontSize: 13.5, fontWeight: FontWeight.w600)),
          subtitle: Text('Silhouettes et points de repérage, intégrés au compte rendu.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade500)),
        ),
        if (_avecAnatomie) ...[
          Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
            for (final v in vuesDisponibles(especeKey))
              _segButton(v.$2, _vueSilhouette == v.$1, () => setState(() => _vueSilhouette = v.$1)),
          ]),
          const SizedBox(height: 12),
          MorphoSilhouette(
            espece: especeKey,
            vue: _vueSilhouette,
            points: _displayedPoints(),
            onTapEmpty: _ajouterPoint,
            onTapPoint: (mp) => _editerPoint(_points[int.parse(mp.id!)]),
            refreshPoints: _displayedPoints,
            onVueChanged: (v) => setState(() => _vueSilhouette = v),
          ),
          const SizedBox(height: 8),
          const MorphoLegende(),
          const SizedBox(height: 6),
          Text('Touchez la silhouette pour poser un point', style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
        ] else if (_points.isNotEmpty)
          Text('${_points.length} point${_points.length > 1 ? 's' : ''} déjà posé${_points.length > 1 ? 's' : ''}, conservé${_points.length > 1 ? 's' : ''} mais absent${_points.length > 1 ? 's' : ''} du compte rendu.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500)),
      ])),
      _Bloc(titre: 'Photos et vidéos', compteur: _photosVues.length + _photosVuesExistantes.length + _photosExtra.length + _photosExtraExistantes.length + _videos.length,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Facultatif : posture, démarche, positionnement…', style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500)),
        const SizedBox(height: 10),
        _PhotoGrid(photos: _photosVues, existingUrls: _photosVuesExistantes, onPickGallery: _pickVuePhoto, onPickCamera: _pickVuePhotoCamera),
        const SizedBox(height: 12),
        _sousTitre('Autres photos'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final url in _photosExtraExistantes)
            _miniature(Image.network(url, width: 70, height: 70, fit: BoxFit.cover), () => setState(() => _photosExtraExistantes.remove(url))),
          for (final f in _photosExtra)
            _miniature(Image.file(f, width: 70, height: 70, fit: BoxFit.cover), () => setState(() => _photosExtra.remove(f))),
          InkWell(
            onTap: _ajouterPhotoExtra,
            borderRadius: BorderRadius.circular(10),
            child: Container(width: 70, height: 70,
                decoration: BoxDecoration(color: const Color(0xFFF1F5F4), borderRadius: BorderRadius.circular(10)),
                child: const Icon(Icons.add, color: kMorphoTeal)),
          ),
        ]),
        const SizedBox(height: 12),
        _sousTitre('Vidéos'),
        for (final v in _videos)
          Row(children: [
            const Icon(Icons.videocam_outlined, color: kMorphoTeal, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(labelActivite(v.activite), style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
            IconButton(icon: const Icon(Icons.close, size: 18, color: Colors.grey), onPressed: () => setState(() => _videos.remove(v))),
          ]),
        TextButton.icon(
          onPressed: _ajouterVideo,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Prendre ou ajouter une vidéo', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
          style: TextButton.styleFrom(foregroundColor: kMorphoTeal),
        ),
      ])),
      _Bloc(titre: 'Notes complémentaires', child: _textField('Commentaires généraux', _commentairesCtrl, maxLines: 3)),
    ]);
  }

  Widget _sousTitre(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 4),
        child: Text(t, style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 12.5, color: Colors.grey.shade700)),
      );

  Widget _miniature(Widget image, VoidCallback onRemove) => Stack(children: [
        ClipRRect(borderRadius: BorderRadius.circular(10), child: image),
        Positioned(top: 2, right: 2, child: InkWell(onTap: onRemove,
            child: const CircleAvatar(radius: 9, backgroundColor: Colors.black54, child: Icon(Icons.close, color: Colors.white, size: 12)))),
      ]);

  /// Brouillon / Finaliser (ou correction d'un compte rendu finalisé).
  Widget _barreSeance() {
    final enCours = _saving
        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
        : null;
    final style = ElevatedButton.styleFrom(
      backgroundColor: kMorphoTeal, foregroundColor: Colors.white,
      padding: const EdgeInsets.symmetric(vertical: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: _dejaFinalise
            ? ElevatedButton(onPressed: _saving ? null : () => _enregistrer(), style: style,
                child: enCours ?? const Text('Enregistrer la correction', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)))
            : Row(children: [
                Expanded(child: OutlinedButton(
                  onPressed: _saving ? null : () => _enregistrer(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: kMorphoTeal, side: const BorderSide(color: kMorphoTeal),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Enregistrer le brouillon', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                )),
                const SizedBox(width: 10),
                Expanded(child: ElevatedButton(onPressed: _saving ? null : _finaliser, style: style,
                    child: enCours ?? const Text('Finaliser', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)))),
              ]),
      ),
    );
  }

  Widget _segButton(String label, bool selected, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? kMorphoTeal : const Color(0xFFF1F5F4),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(label, style: TextStyle(
              fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600,
              color: selected ? Colors.white : Colors.grey.shade700)),
        ),
      );

  /// Contrôle conseillé (professionnel) : alimente « Suivis à prévoir ».
  Widget _prochainControleField() => InkWell(
        onTap: () async {
          final picked = await showDatePicker(
            context: context, initialDate: _prochainControle ?? DateTime.now().add(const Duration(days: 30)),
            firstDate: DateTime.now().subtract(const Duration(days: 1)),
            lastDate: DateTime.now().add(const Duration(days: 730)),
          );
          if (picked != null) setState(() => _prochainControle = picked);
        },
        child: InputDecorator(
          decoration: _decoration('Prochain contrôle conseillé (optionnel)').copyWith(
            suffixIcon: _prochainControle == null ? null : IconButton(
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => setState(() => _prochainControle = null),
            ),
          ),
          child: Text(_prochainControle == null ? 'Aucun'
              : '${_prochainControle!.day.toString().padLeft(2, '0')}/${_prochainControle!.month.toString().padLeft(2, '0')}/${_prochainControle!.year}',
              style: TextStyle(fontFamily: 'Galey', fontSize: 14,
                  color: _prochainControle == null ? Colors.grey : null)),
        ),
      );

  Widget _dateField() => InkWell(
        onTap: () async {
          final picked = await showDatePicker(
            context: context, initialDate: _date,
            firstDate: DateTime(2000), lastDate: DateTime.now().add(const Duration(days: 1)),
          );
          if (picked != null) setState(() => _date = picked);
        },
        child: InputDecorator(
          decoration: _decoration('Date'),
          child: Text('${_date.day.toString().padLeft(2, '0')}/${_date.month.toString().padLeft(2, '0')}/${_date.year}',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
        ),
      );
}

// ── Widgets/petites classes internes ────────────────────────────────────────

/// Section repliable du compte rendu de séance.
class _Bloc extends StatelessWidget {
  final String titre;
  final Widget child;
  final bool ouvert;
  final int compteur;
  const _Bloc({required this.titre, required this.child, this.ouvert = false, this.compteur = 0});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.grey.shade200)),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            initiallyExpanded: ouvert,
            maintainState: true,
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            iconColor: kMorphoTeal, collapsedIconColor: Colors.grey,
            title: Row(children: [
              Text(titre, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15, color: kMorphoDark)),
              if (compteur > 0) ...[
                const SizedBox(width: 8),
                Text('$compteur', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13, color: kMorphoTeal)),
              ],
            ]),
            children: [child],
          ),
        ),
      );
}

/// Conseil / exercice d'un compte rendu (suivis_morpho_exercices).
class _Exercice {
  String nom, description, consignes, frequence, duree, precautions;
  String? photoUrl;
  File? photo;
  bool supprime = false;
  _Exercice({this.nom = '', this.description = '', this.consignes = '', this.frequence = '',
      this.duree = '', this.precautions = '', this.photoUrl, this.photo});
  factory _Exercice.fromRow(Map<String, dynamic> r) => _Exercice(
        nom: r['nom']?.toString() ?? '',
        description: r['description']?.toString() ?? '',
        consignes: r['consignes']?.toString() ?? '',
        frequence: r['frequence']?.toString() ?? '',
        duree: r['duree']?.toString() ?? '',
        precautions: r['precautions']?.toString() ?? '',
        photoUrl: r['photo_url']?.toString(),
      );
}

class _ExerciceSheet extends StatefulWidget {
  final _Exercice? initial;
  const _ExerciceSheet({this.initial});
  @override
  State<_ExerciceSheet> createState() => _ExerciceSheetState();
}

class _ExerciceSheetState extends State<_ExerciceSheet> {
  late final _nom = TextEditingController(text: widget.initial?.nom ?? '');
  late final _description = TextEditingController(text: widget.initial?.description ?? '');
  late final _consignes = TextEditingController(text: widget.initial?.consignes ?? '');
  late final _frequence = TextEditingController(text: widget.initial?.frequence ?? '');
  late final _duree = TextEditingController(text: widget.initial?.duree ?? '');
  late final _precautions = TextEditingController(text: widget.initial?.precautions ?? '');
  late String? _photoUrl = widget.initial?.photoUrl;
  late File? _photo = widget.initial?.photo;
  bool _erreurNom = false;

  @override
  void dispose() {
    for (final c in [_nom, _description, _consignes, _frequence, _duree, _precautions]) { c.dispose(); }
    super.dispose();
  }

  Future<void> _choisirPhoto(ImageSource source) async {
    final f = await ImagePicker().pickImage(source: source, imageQuality: 85);
    if (f != null) setState(() { _photo = File(f.path); _photoUrl = null; });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(widget.initial == null ? 'Conseil ou exercice' : 'Modifier le conseil ou l\'exercice',
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 14),
          TextField(controller: _nom, style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
              decoration: _decoration('Nom *').copyWith(errorText: _erreurNom ? 'Indiquez un nom' : null)),
          const SizedBox(height: 10),
          _textField('Description', _description, maxLines: 3),
          const SizedBox(height: 10),
          _textField('Consignes de réalisation', _consignes, maxLines: 3),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: _textField('Fréquence', _frequence)),
            const SizedBox(width: 10),
            Expanded(child: _textField('Durée', _duree)),
          ]),
          const SizedBox(height: 10),
          _textField('Précautions particulières', _precautions, maxLines: 2),
          const SizedBox(height: 12),
          Row(children: [
            if (_photo != null || _photoUrl != null) ...[
              ClipRRect(borderRadius: BorderRadius.circular(10), child: _photo != null
                  ? Image.file(_photo!, width: 64, height: 64, fit: BoxFit.cover)
                  : Image.network(_photoUrl!, width: 64, height: 64, fit: BoxFit.cover)),
              IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() { _photo = null; _photoUrl = null; })),
            ],
            TextButton.icon(onPressed: () => _choisirPhoto(ImageSource.camera),
                icon: const Icon(Icons.camera_alt_outlined, size: 18), label: const Text('Photo', style: TextStyle(fontFamily: 'Galey')),
                style: TextButton.styleFrom(foregroundColor: kMorphoTeal)),
            TextButton.icon(onPressed: () => _choisirPhoto(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined, size: 18), label: const Text('Galerie', style: TextStyle(fontFamily: 'Galey')),
                style: TextButton.styleFrom(foregroundColor: kMorphoTeal)),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            if (widget.initial != null)
              TextButton(
                onPressed: () => Navigator.pop(context, widget.initial!..supprime = true),
                style: TextButton.styleFrom(foregroundColor: Colors.red),
                child: const Text('Supprimer', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
              ),
            const Spacer(),
            ElevatedButton(
              onPressed: () {
                if (_nom.text.trim().isEmpty) { setState(() => _erreurNom = true); return; }
                Navigator.pop(context, _Exercice(
                  nom: _nom.text.trim(), description: _description.text, consignes: _consignes.text,
                  frequence: _frequence.text, duree: _duree.text, precautions: _precautions.text,
                  photoUrl: _photoUrl, photo: _photo,
                ));
              },
              style: ElevatedButton.styleFrom(backgroundColor: kMorphoTeal, foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
              child: const Text('Valider', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            ),
          ]),
        ]),
      ),
    );
  }
}

InputDecoration _decoration(String label) => InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey),
      filled: true, fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFDDDDDD))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFDDDDDD))),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: kMorphoTeal, width: 1.5)),
    );

Widget _sectionTitle(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Text(t, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15, color: kMorphoDark)),
    );

Widget _card({required Widget child}) => Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.grey.shade100)),
      child: child,
    );

Widget _textField(String label, TextEditingController c, {int maxLines = 1, TextInputType? keyboardType}) => TextField(
      controller: c, maxLines: maxLines, keyboardType: keyboardType,
      style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
      decoration: _decoration(label),
    );

Widget _dropdown(String label, String value, List<(String, String)> options, void Function(String) onChanged) =>
    DropdownButtonFormField<String>(
      initialValue: value,
      decoration: _decoration(label),
      style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: Colors.black87),
      items: [for (final o in options) DropdownMenuItem(value: o.$1, child: Text(o.$2, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)))],
      onChanged: (v) { if (v != null) onChanged(v); },
    );

class _PhotoGrid extends StatelessWidget {
  final Map<String, File> photos;
  final Map<String, String> existingUrls;
  final void Function(String vue) onPickGallery;
  final void Function(String vue) onPickCamera;
  const _PhotoGrid({required this.photos, this.existingUrls = const {}, required this.onPickGallery, required this.onPickCamera});

  @override
  Widget build(BuildContext context) {
    Widget slot(String vue, String label) {
      final f = photos[vue];
      final existingUrl = existingUrls[vue];
      final hasImage = f != null || existingUrl != null;
      return Column(children: [
        Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w700, color: Colors.grey.shade600)),
        const SizedBox(height: 6),
        InkWell(
          onTap: () => _choix(context, vue),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 92, height: 92,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F4), borderRadius: BorderRadius.circular(12),
              image: f != null
                  ? DecorationImage(image: FileImage(f), fit: BoxFit.cover)
                  : existingUrl != null
                      ? DecorationImage(image: NetworkImage(existingUrl), fit: BoxFit.cover)
                      : null,
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: !hasImage
                ? const Center(child: Icon(Icons.camera_alt_outlined, color: kMorphoTeal, size: 26))
                : Align(
                    alignment: Alignment.bottomRight,
                    child: Container(
                      margin: const EdgeInsets.all(4),
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                      child: const Icon(Icons.edit, color: Colors.white, size: 14),
                    ),
                  ),
          ),
        ),
      ]);
    }

    return Column(children: [
      slot('face', 'FACE'),
      const SizedBox(height: 14),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        slot('profil_g', 'PROFIL G'),
        slot('profil_d', 'PROFIL D'),
      ]),
      const SizedBox(height: 14),
      slot('dos', 'ARRIÈRE / DOS'),
    ]);
  }

  Future<void> _choix(BuildContext context, String vue) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context, backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          ListTile(leading: const Icon(Icons.camera_alt_outlined, color: kMorphoTeal),
              title: const Text('Prendre une photo', style: TextStyle(fontFamily: 'Galey')),
              onTap: () => Navigator.pop(context, ImageSource.camera)),
          ListTile(leading: const Icon(Icons.photo_library_outlined, color: kMorphoTeal),
              title: const Text('Choisir dans la galerie', style: TextStyle(fontFamily: 'Galey')),
              onTap: () => Navigator.pop(context, ImageSource.gallery)),
        ]),
      ),
    );
    if (source == ImageSource.camera) onPickCamera(vue);
    if (source == ImageSource.gallery) onPickGallery(vue);
  }
}

class _ObsStatique {
  String valeur = 'non_evalue';
  String commentaire = '';
}

class _ObservationStatiqueRow extends StatefulWidget {
  final String categorie;
  final String label;
  final _ObsStatique state;
  final VoidCallback onChanged;
  const _ObservationStatiqueRow({required this.categorie, required this.label, required this.state, required this.onChanged});

  @override
  State<_ObservationStatiqueRow> createState() => _ObservationStatiqueRowState();
}

class _ObservationStatiqueRowState extends State<_ObservationStatiqueRow> {
  late final _ctrl = TextEditingController(text: widget.state.commentaire);

  @override
  Widget build(BuildContext context) {
    final labels = labelsValeurObservation(widget.categorie);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(widget.label, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13, color: kMorphoDark)),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final entry in labels.entries)
          ChoiceChip(
            label: Text(entry.value, style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
            selected: widget.state.valeur == entry.key,
            showCheckmark: false,
            selectedColor: colorValeurObservation(entry.key).withValues(alpha: 0.18),
            labelStyle: TextStyle(color: widget.state.valeur == entry.key ? colorValeurObservation(entry.key) : Colors.grey.shade700),
            onSelected: (_) { widget.state.valeur = entry.key; widget.onChanged(); },
          ),
      ]),
      const SizedBox(height: 6),
      TextField(
        controller: _ctrl,
        onChanged: (v) => widget.state.commentaire = v,
        style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
        decoration: _decoration('Commentaire (facultatif)'),
      ),
    ]);
  }
}

class _PointEntree {
  final double xPct;
  final double yPct;
  final String vue; // 'profil_g' | 'profil_d' — vue sur laquelle le point a été posé
  String categorie;
  String note;
  String? couleur; // hex sans # — indépendante de categorie, cf. kPaletteCouleursPoints
  File? photo;
  String? existingPhotoUrl; // photo déjà enregistrée (édition), conservée si non remplacée
  bool deleted;
  _PointEntree({
    required this.xPct, required this.yPct, required this.vue,
    this.categorie = 'autre', this.note = '', this.couleur, this.photo, this.existingPhotoUrl, this.deleted = false,
  });

  _PointEntree copyWith({String? categorie, String? note, String? couleur, File? photo, bool? deleted}) => _PointEntree(
        xPct: xPct, yPct: yPct, vue: vue,
        categorie: categorie ?? this.categorie, note: note ?? this.note,
        couleur: couleur ?? this.couleur,
        photo: photo ?? this.photo,
        // Une nouvelle photo choisie remplace l'existante (elle ne sera pas
        // reconservée à l'enregistrement — cf. _enregistrer).
        existingPhotoUrl: photo != null ? null : existingPhotoUrl,
        deleted: deleted ?? this.deleted,
      );
}

class _PointSheet extends StatefulWidget {
  final _PointEntree initial;
  final bool allowDelete;
  const _PointSheet({required this.initial, this.allowDelete = false});

  @override
  State<_PointSheet> createState() => _PointSheetState();
}

class _PointSheetState extends State<_PointSheet> {
  late String _categorie = widget.initial.categorie;
  late String _couleur = widget.initial.couleur ?? colorToHex(colorCategoriePoint(widget.initial.categorie));
  late final _noteCtrl = TextEditingController(text: widget.initial.note);
  File? _photo;
  bool _labelError = false;

  @override
  void initState() {
    super.initState();
    _photo = widget.initial.photo;
  }

  Future<void> _pickPhoto() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (f != null) setState(() => _photo = File(f.path));
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 20),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            const Text('Point', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 16),
            const Text('Couleur', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final c in kPaletteCouleursPoints)
                GestureDetector(
                  onTap: () => setState(() => _couleur = colorToHex(c)),
                  child: Container(
                    width: 30, height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle, color: c,
                      border: Border.all(
                          color: _couleur == colorToHex(c) ? kMorphoDark : Colors.transparent, width: 2.5),
                    ),
                    child: _couleur == colorToHex(c)
                        ? const Icon(Icons.check, color: Colors.white, size: 16) : null,
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            const Text('Catégorie (optionnel, pour classer le point)', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in kCategoriesOsteo)
                ChoiceChip(
                  label: Text(c.$2, style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
                  selected: _categorie == c.$1, showCheckmark: false,
                  selectedColor: c.$3.withValues(alpha: 0.25),
                  onSelected: (_) => setState(() => _categorie = c.$1),
                ),
            ]),
            const SizedBox(height: 14),
            Text('Ce qui a été travaillé *', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13, color: _labelError ? Colors.red : null)),
            const SizedBox(height: 6),
            TextField(
              controller: _noteCtrl,
              maxLines: 2,
              onChanged: (_) { if (_labelError) setState(() => _labelError = false); },
              style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
              decoration: _decoration('Ex. « Point tendu », « Zone travaillée en profondeur »').copyWith(
                errorText: _labelError ? 'Décrivez ce point pour la légende' : null,
              ),
            ),
            const SizedBox(height: 12),
            Row(children: [
              if (_photo != null)
                ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.file(_photo!, width: 50, height: 50, fit: BoxFit.cover)),
              if (_photo != null) const SizedBox(width: 10),
              TextButton.icon(onPressed: _pickPhoto, icon: const Icon(Icons.camera_alt_outlined, size: 18),
                  label: Text(_photo == null ? 'Ajouter une photo' : 'Changer la photo', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                  style: TextButton.styleFrom(foregroundColor: kMorphoTeal)),
            ]),
            const SizedBox(height: 16),
            Row(children: [
              if (widget.allowDelete) ...[
                TextButton(
                  onPressed: () => Navigator.pop(context, widget.initial.copyWith(deleted: true)),
                  style: TextButton.styleFrom(foregroundColor: Colors.red),
                  child: const Text('Supprimer', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(child: ElevatedButton(
                onPressed: () {
                  if (_noteCtrl.text.trim().isEmpty) { setState(() => _labelError = true); return; }
                  Navigator.pop(context, widget.initial.copyWith(
                      categorie: _categorie, note: _noteCtrl.text.trim(), couleur: _couleur, photo: _photo));
                },
                style: ElevatedButton.styleFrom(backgroundColor: kMorphoTeal, foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                child: const Text('Valider', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              )),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _VideoEntree {
  final File? file; // nouvelle vidéo, à uploader
  final String? existingUrl; // vidéo déjà enregistrée (édition), conservée telle quelle
  final String activite;
  final String commentaire;
  const _VideoEntree({this.file, this.existingUrl, required this.activite, this.commentaire = ''});
}

class _AjoutVideoSheet extends StatefulWidget {
  const _AjoutVideoSheet();
  @override
  State<_AjoutVideoSheet> createState() => _AjoutVideoSheetState();
}

class _AjoutVideoSheetState extends State<_AjoutVideoSheet> {
  File? _file;
  String _activite = kActivitesMouvement.first.$1;
  final _commentCtrl = TextEditingController();
  bool _picking = false;

  Future<void> _pick() async {
    setState(() => _picking = true);
    final f = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (f != null) {
      final size = await File(f.path).length();
      if (size > _kMaxVideoBytes) {
        if (mounted) {
          setState(() => _picking = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Vidéo trop lourde (max 50 Mo).', style: TextStyle(fontFamily: 'Galey'))));
        }
        return;
      }
      setState(() { _file = File(f.path); _picking = false; });
    } else {
      setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Ajouter une vidéo', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: _picking ? null : _pick,
            icon: const Icon(Icons.video_library_outlined),
            label: Text(_file == null ? 'Choisir une vidéo' : 'Vidéo sélectionnée ✓', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 14),
          _dropdown('Activité filmée', _activite, kActivitesMouvement.map((a) => (a.$1, a.$2)).toList(), (v) => setState(() => _activite = v)),
          const SizedBox(height: 12),
          TextField(controller: _commentCtrl, maxLines: 2, style: const TextStyle(fontFamily: 'Galey', fontSize: 13), decoration: _decoration('Commentaire (facultatif)')),
          const SizedBox(height: 16),
          SizedBox(width: double.infinity, child: ElevatedButton(
            onPressed: _file == null ? null : () => Navigator.pop(context, _VideoEntree(file: _file!, activite: _activite, commentaire: _commentCtrl.text)),
            style: ElevatedButton.styleFrom(backgroundColor: kMorphoTeal, foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            child: const Text('Ajouter', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
          )),
        ]),
      ),
    );
  }
}

class _Mouvement {
  String activite = kActivitesMouvement.first.$1;
  String observation = '';
  bool? geneObservee;
  String commentaire = '';
  int? videoIndex;
}

class _MouvementSheet extends StatefulWidget {
  const _MouvementSheet();
  @override
  State<_MouvementSheet> createState() => _MouvementSheetState();
}

class _MouvementSheetState extends State<_MouvementSheet> {
  String _activite = kActivitesMouvement.first.$1;
  final _obsCtrl = TextEditingController();
  final _commentCtrl = TextEditingController();
  bool? _gene;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 20),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Observation en mouvement', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 14),
            _dropdown('Activité', _activite, kActivitesMouvement.map((a) => (a.$1, a.$2)).toList(), (v) => setState(() => _activite = v)),
            const SizedBox(height: 12),
            TextField(controller: _obsCtrl, maxLines: 2, style: const TextStyle(fontFamily: 'Galey', fontSize: 13), decoration: _decoration('Observation')),
            const SizedBox(height: 12),
            const Text('Gêne observée ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, children: [
              ChoiceChip(label: const Text('Non', style: TextStyle(fontFamily: 'Galey', fontSize: 12)), selected: _gene == false, showCheckmark: false, onSelected: (_) => setState(() => _gene = false)),
              ChoiceChip(label: const Text('Oui', style: TextStyle(fontFamily: 'Galey', fontSize: 12)), selected: _gene == true, showCheckmark: false, selectedColor: const Color(0xFFD97706).withValues(alpha: 0.2), onSelected: (_) => setState(() => _gene = true)),
            ]),
            const SizedBox(height: 12),
            TextField(controller: _commentCtrl, maxLines: 2, style: const TextStyle(fontFamily: 'Galey', fontSize: 13), decoration: _decoration('Commentaire')),
            const SizedBox(height: 16),
            SizedBox(width: double.infinity, child: ElevatedButton(
              onPressed: () => Navigator.pop(context, _Mouvement()
                ..activite = _activite ..observation = _obsCtrl.text
                ..geneObservee = _gene ..commentaire = _commentCtrl.text),
              style: ElevatedButton.styleFrom(backgroundColor: kMorphoTeal, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              child: const Text('Ajouter', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            )),
          ]),
        ),
      ),
    );
  }
}
