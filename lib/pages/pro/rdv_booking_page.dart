import 'dart:async';
import 'package:PetsMatch/utils/garde_chevauchement.dart';
import 'package:flutter/material.dart';
import 'package:PetsMatch/utils/moyens_paiement.dart';
import 'package:PetsMatch/utils/garde_essai.dart';
import 'package:PetsMatch/utils/consignes_rdv.dart' show questionnaireConsignes;
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:geocoding/geocoding.dart' as geo;
import 'package:google_maps_webservice/places.dart';
import 'package:PetsMatch/utils/poids.dart';
import 'package:PetsMatch/widgets/animal_picker_sheet.dart';
import 'package:PetsMatch/utils/protocoles.dart' show estHorsPriseEnCharge;
import 'package:PetsMatch/main.dart' show User_Info, getApiKey;
import 'package:PetsMatch/pages/pro/toilettage_prestations_page.dart' show prixPourAnimal;
import 'dart:math' show Random;
import 'package:PetsMatch/pages/pro/garde_facture_helper.dart' show gardeMotifLabel, dureeImposeeGarde, kAccesLogement, accesLogementLabel;
import 'package:PetsMatch/utils/geocoding_helper.dart';
import 'package:PetsMatch/widgets/rdv/rdv_form_widgets.dart';

// Vitesse moyenne heuristique (à vol d'oiseau, pas d'API Directions payante)
// + marge de sécurité — même heuristique que education_reservation_page.dart,
// utilisée ici pour filtrer les créneaux à domicile proposés au client santé/ostéo.
const int _kVitesseTrajetKmh = 30;
const int _kMargeTrajetMin = 15;

class RdvBookingPage extends StatefulWidget {
  final String proUid;
  final String proName;
  final Color categoryColor;
  final bool isPension;
  final bool isVet;
  final bool isAssociation;
  final bool isGarde;
  final bool isTaxi;
  final bool isPhotographe;
  final bool isToilettage;
  final String? preselectedAnimalId;
  final String? proProfileId; // user_profiles.id si profil secondaire
  final Map<String, dynamic>? visiteAnimal; // animal de l'association à visiter (id, nom, espece, photo_url)
  /// Pension : animaux déjà cochés dans la demande de séjour (enchaînement
  /// « Demander plutôt une visite ») — gardés cochés.
  final List<String>? animauxPreselectionIds;
  /// Pension : « première fois ? » déduit du « déjà venu ? » de la demande de séjour.
  final bool? premiereVisiteInitiale;

  const RdvBookingPage({
    super.key,
    required this.proUid,
    required this.proName,
    required this.categoryColor,
    this.isPension = false,
    this.isVet = false,
    this.isAssociation = false,
    this.isGarde = false,
    this.isTaxi = false,
    this.isPhotographe = false,
    this.isToilettage = false,
    this.preselectedAnimalId,
    this.proProfileId,
    this.visiteAnimal,
    this.animauxPreselectionIds,
    this.premiereVisiteInitiale,
  });

  @override
  State<RdvBookingPage> createState() => _RdvBookingPageState();
}

class _RdvBookingPageState extends State<RdvBookingPage> {
  static const _bg = Color(0xFFF8F8F8);

  // Profil du client réservant le RDV. `User_Info.activeProfileId` est vide
  // quand le profil principal du compte est actif (convention utilisée dans
  // toute l'appli) — sans ce repli, `rdv.client_profile_id` restait NULL et
  // la facture/notif générées ensuite (garde_facture_helper.dart) n'étaient
  // scopées à aucun profil : elles fuitaient sur tous les profils du compte
  // (facture visible depuis n'importe quel profil, notif partout).
  String? _resolveClientProfileId() {
    if (User_Info.activeProfileId.isNotEmpty) return User_Info.activeProfileId;
    final main = User_Info.availableProfiles.firstWhere(
      (p) => p['is_main'] == true,
      orElse: () => const {},
    );
    final id = main['id']?.toString();
    return (id != null && id.isNotEmpty) ? id : null;
  }

  // Common
  bool _loadingData = true;
  bool _saving = false;
  List<Map<String, dynamic>> _animaux = [];
  Map<String, dynamic>? _selectedAnimal;
  final _notesCtrl = TextEditingController();
  /// Toiletteur : consignes du questionnaire dès la demande (facultatif).
  final Map<String, String> _consignesResa = {};
  final _motifCtrl = TextEditingController();

  // Créneaux (tous les pros)
  List<Map<String, dynamic>> _availableSlots = [];
  List<Map<String, dynamic>> _existingRdvs = [];
  String? _selectedDateKey;
  Map<String, dynamic>? _selectedSlot;
  // Garde : RDV récurrent (visites/promenades hebdomadaires)
  bool _recurrent = false;
  int _occurrences = 4;
  // Pet-sitting — fréquence de la demande : une fois / chaque semaine /
  // certains jours / tous les jours, pendant _occurrences semaines, avec
  // éventuellement d'autres horaires dans la journée. Les passages forment
  // une série (rdv.serie_id) acceptée en une fois par le pet-sitter.
  String _gardeFrequence = 'une_fois';
  final Set<int> _gardeJours = {};
  final List<TimeOfDay> _gardeHorairesSupp = [];
  // Plusieurs animaux (rdv.animaux_ids) — _selectedAnimal = le premier.
  List<Map<String, dynamic>> _animauxGarde = [];
  // Garde : RDV en cours du pet-sitter avec leur nombre d'animaux
  // (pm_garde_occupation) — les places d'un créneau se comptent en animaux.
  List<({DateTime debut, int duree, String motif, int nb})> _occupGarde = [];
  // Vétérinaire, ostéo, toiletteur, éducateur : d'autres animaux sur le même
  // RDV, chacun avec son motif (ou sa prestation) et sa durée — le créneau
  // couvre la somme des durées (rdv.animaux_ids + rdv.animaux_detail).
  List<Map<String, dynamic>> _autresAnimaux = [];
  final Map<String, String> _motifAutres = {}; // id animal → clé du motif / id de prestation
  // Photographe : lieu du shooting — 'domicile' (adresse du client) ou
  // 'photographe' (plage, forêt, studio… proposé par le photographe).
  String? _lieuPhoto;
  final _lieuSouhaitCtrl = TextEditingController();
  // Accès au logement (rdv.acces_logement) — jamais de code ici.
  String? _accesLogement;
  // Forfait choisi (rdv.forfait_id).
  List<Map<String, dynamic>> _forfaitsGarde = [];
  String? _forfaitId;
  // Toiletteur : cartes de séances proposées, et carte en cours du client.
  List<Map<String, dynamic>> _forfaitsToilettage = [];
  List<Map<String, dynamic>> _mesCartesToilettage = [];
  // Pension-specific
  String? _selectedMotif;
  bool? _premiereVisite;

  // Pension : un seul motif — les arrivées / départs passent par la
  // réservation de séjour (PensionReservationPage).
  static const _pensionMotifs = [
    ('visite',  'Visite de la pension',  Icons.tour_outlined),
  ];

  static const _vetMotifs = [
    ('consultation', 'Consultation',  Icons.medical_services_outlined),
    ('vaccination',  'Vaccination',   Icons.medication_outlined),
    ('bilan',        'Bilan annuel',  Icons.assignment_outlined),
    ('urgence',      'Urgence',       Icons.warning_amber_outlined),
    ('chirurgie',    'Chirurgie',     Icons.healing_outlined),
    ('autre',        'Autre',         Icons.more_horiz_outlined),
  ];

  static const _vetMotifDescriptions = <String, String>{
    'consultation': 'Examen, symptôme ou suivi',
    'vaccination':  'Primo-vaccination ou rappel',
    'bilan':        'Check-up de santé complet',
    'urgence':      'Prise en charge rapide',
    'chirurgie':    'Intervention programmée',
    'autre':        'Précisez votre demande',
  };

  String? _selectedVetMotif;
  /// Vétérinaire / santé : le propriétaire partage le carnet de santé de
  /// l'animal avec le cabinet dès la réservation (accès animal_access).
  bool _partagerCarnet = true;
  bool get _proposePartageCarnet => (widget.isVet || _catPro == 'sante') && (widget.proProfileId ?? '').isNotEmpty;

  // Clinique vétérinaire (migration_clinique_rdv.sql) : praticiens (titulaire
  // = id null), salles actives (id, type), motif → type de salle.
  List<({String? id, String nom, String? photo})> _praticiens = [];
  List<({String id, String type})> _salles = [];
  Map<String, String> _sallesParMotif = {};
  /// '*' = peu importe ; '' = titulaire ; sinon profil du praticien.
  String _choixPraticien = '*';
  /// Réglage de la clinique : le client peut choisir son vétérinaire.
  bool _choixPraticienPermis = true;
  bool get _modeClinique => widget.isVet && (_praticiens.length > 1 || _salles.isNotEmpty);
  int _selectedVetDuration = 30;

  // Durées et motifs dynamiques (chargés depuis le profil du pro)
  Map<String, int> _dureesMotifs = {};
  String _catPro = '';
  String? _selectedMotifKey; // pour les pros autres que vet/pension

  // Santé/ostéo : rendez-vous à domicile ou au cabinet, avec calcul du temps
  // de trajet — même mécanisme générique que education_reservation_page.dart
  // (creneaux_pro.domicile_ok/trajet_origine, user_profiles.trajet_origine_defaut/
  // autre_domicile_*, rdv.lieu_lat/lieu_lng), adapté au flux générique à un
  // seul écran (pas de vue semaine dédiée).
  // Ostéo / santé et toiletteur : à domicile sur les créneaux marqués (trajet vérifié).
  bool get _hasDomicileOption => _catPro == 'sante' || _catPro == 'toilettage' || widget.isToilettage;
  bool _domicile = false;
  // Toiletteur : supplément déplacement des RDV à domicile (figé sur le RDV).
  double _supplementDomicile = 0;
  bool get _avecSupplement => widget.isToilettage && _domicile && _supplementDomicile > 0;
  bool _geocodingDomicile = false;
  final _adresseDomicileCtrl = TextEditingController();
  String _origineDefaut = 'cabinet';
  double? _cabinetLat, _cabinetLng, _autreDomicileLat, _autreDomicileLng;
  double? _domicileLat, _domicileLng;
  // Adresse déjà connue depuis le profil du client (user_profiles) — pré-remplit
  // le champ pour éviter une ressaisie ; sinon le champ passe en autocomplétion
  // Google Places comme le trajet taxi.
  String? _clientAdresseConnue;
  double? _clientAdresseLat, _clientAdresseLng;
  Timer? _debounceDomicile;
  List<Prediction> _predictionsDomicile = [];

  // Garde à domicile : la pet-sitter autorise-t-elle les prestations qui se
  // chevauchent (jusqu'à la capacité du jour) ? + réservation d'une garde-journée
  // sur une plage de dates.
  bool _gardeChevauchementOk = true;
  DateTime? _gardeDebut;
  DateTime? _gardeFin;
  bool get _isGardeJournee => widget.isGarde && _selectedMotifKey == 'garde_journee';
  // Pet-sitting (promenade / visite) : adresse de prise en charge de l'animal,
  // pré-remplie depuis le profil du client (_loadClientAdresse).
  bool get _gardeAvecAdresse => widget.isGarde && _selectedMotifKey != null && !_isGardeJournee;
  bool get _gardePromenade => _selectedMotifKey?.startsWith('promenade') == true;
  bool _gardeRecupDomicile = true;
  // Le pet-sitter vient chez le client (visite, ou promenade avec récupération).
  bool get _gardeChezClient => !_gardePromenade || _gardeRecupDomicile;
  String get _gardeLieuNote => [
        if (_gardePromenade)
          _gardeRecupDomicile ? "Récupération de l'animal à domicile." : 'Rendez-vous au lieu indiqué.',
        if (_gardeChezClient && _accesLogement != null) 'Accès : ${accesLogementLabel(_accesLogement)}.',
      ].join(' ');

  // Éducateur : un nouveau client ne peut réserver qu'un bilan tant qu'il
  // n'a pas eu de séance confirmée avec ce pro (sauf si le pro désactive
  // cette exigence dans son profil).
  bool _educationBilanRequis = true;
  bool _isFirstTimeEducationClient = false;
  // Pet-sitter : visite d'essai d'un nouveau client (lib/utils/garde_essai.dart).
  ReglagesEssai _essaiReg = const ReglagesEssai();
  String _essaiEtat = 'connu';
  String? _essaiDate, _essaiMotif;
  bool get _essaiBloque => widget.isGarde && (_essaiEtat == 'non_concluant'
      || (_essaiReg.actif && _essaiReg.obligatoire && _essaiEtat == 'en_attente'));
  String _educationBilanDescription = '';
  // Délai minimum (h) imposé par le pro entre maintenant et le début du RDV.
  int _delaiMinReservationH = 0;

  // Taxi animalier : trajet départ/arrivée + animaux transportés
  final _adresseDepartCtrl = TextEditingController();
  final _adresseArriveeCtrl = TextEditingController();
  List<Map<String, dynamic>> _animauxTaxi = [];
  double? _latDepart, _lngDepart, _latArrivee, _lngArrivee;

  // Autocomplétion d'adresse (taxi départ/arrivée, aussi réutilisée par le
  // lieu du shooting photographe qui partage _adresseDepartCtrl).
  late final GoogleMapsPlaces _places;
  Timer? _debounceDepart, _debounceArrivee;
  List<Prediction> _predictionsDepart = [], _predictionsArrivee = [];

  // Photographe / Toiletteur : prestation choisie (remplace le motif
  // dynamique). Photographe ajoute un lieu (réutilise adresseDepart/
  // latDepart/lngDepart) ; toiletteur ajoute un employé assigné.
  List<Map<String, dynamic>> _prestations = [];
  Map<String, dynamic>? _selectedPrestation;

  // Toiletteur : employé assigné (uniquement si le pro en a configuré).
  List<Map<String, dynamic>> _employesToilettage = [];
  Map<String, dynamic>? _selectedEmploye;

  static const _motifLabels = <String, String>{
    'consultation': 'Consultation', 'vaccination': 'Vaccination',
    'bilan': 'Bilan annuel', 'urgence': 'Urgence', 'chirurgie': 'Chirurgie',
    'visite': 'Visite', 'arrivee': 'Arrivée', 'depart': 'Départ',
    'promenade_30min': 'Promenade 30 min', 'promenade_1h': 'Promenade 1h',
    'promenade_2h': 'Promenade 2h', 'visite_domicile': 'Visite à domicile',
    'garde_journee': 'Garde journée', 'essai': kMotifEssai,
    'cours_individuel': 'Cours individuel', 'cours_collectif': 'Cours collectif',
    'evaluation': 'Évaluation', 'bain': 'Bain',
    'toilettage_complet': 'Toilettage complet', 'coupe': 'Coupe',
    'seance': 'Séance', 'visite_adoption': 'Visite pour adoption', 'autre': 'Autre',
    'course': 'Course',
    'bilan_osteo': 'Bilan ostéopathique', 'seance_suivi': 'Séance de suivi',
    'consultation_ponctuelle': 'Consultation ponctuelle', 'suivi_sportif': 'Suivi sportif',
  };
  static const _motifIcons = <String, IconData>{
    'consultation': Icons.medical_services_outlined,
    'vaccination': Icons.medication_outlined,
    'bilan': Icons.assignment_outlined,
    'urgence': Icons.warning_amber_outlined,
    'chirurgie': Icons.healing_outlined,
    'visite': Icons.tour_outlined,
    'arrivee': Icons.login_outlined,
    'depart': Icons.logout_outlined,
    'promenade_30min': Icons.directions_walk_outlined,
    'promenade_1h': Icons.directions_walk_outlined,
    'promenade_2h': Icons.directions_walk,
    'visite_domicile': Icons.doorbell_outlined,
    'garde_journee': Icons.home_outlined,
    'essai': Icons.handshake_outlined,
    'cours_individuel': Icons.school_outlined,
    'cours_collectif': Icons.groups_outlined,
    'evaluation': Icons.quiz_outlined,
    'bain': Icons.bathtub_outlined,
    'toilettage_complet': Icons.content_cut_outlined,
    'coupe': Icons.content_cut_outlined,
    'seance': Icons.self_improvement_outlined,
    'visite_adoption': Icons.favorite_border,
    'course': Icons.local_taxi_outlined,
    'autre': Icons.more_horiz_outlined,
    'bilan_osteo': Icons.assignment_outlined,
    'seance_suivi': Icons.self_improvement_outlined,
    'consultation_ponctuelle': Icons.medical_services_outlined,
    'suivi_sportif': Icons.fitness_center_outlined,
  };
  static const _defaultDureesByCatPro = <String, Map<String, int>>{
    'veterinaire': {'consultation': 30, 'vaccination': 20, 'bilan': 45, 'urgence': 60, 'chirurgie': 120, 'autre': 30},
    'pension':     {'visite': 30, 'arrivee': 60, 'depart': 30, 'autre': 30},
    'garde':       {'promenade_30min': 30, 'promenade_1h': 60, 'promenade_2h': 120, 'visite_domicile': 30, 'garde_journee': 480, 'autre': 60},
    'education':   {'cours_individuel': 60, 'cours_collectif': 90, 'evaluation': 45, 'autre': 60},
    'toilettage':  {'bain': 45, 'toilettage_complet': 90, 'coupe': 60, 'autre': 60},
    'sante':       {'bilan_osteo': 60, 'seance_suivi': 45, 'consultation_ponctuelle': 30, 'suivi_sportif': 45, 'autre': 30},
    'taxi_animalier': {'course': 30, 'urgence': 20, 'autre': 30},
  };

  bool get _multiAnimaux => !widget.isAssociation && !widget.isTaxi && !widget.isGarde
      && !widget.isPhotographe && !widget.isPension
      && (widget.isVet || widget.isToilettage || _catPro == 'sante' || _catPro == 'education');

  /// Autres animaux du RDV (sans l'animal principal).
  List<Map<String, dynamic>> get _animauxEnPlus => !_multiAnimaux || _selectedAnimal == null
      ? const []
      : _autresAnimaux.where((a) => a['id']?.toString() != _selectedAnimal!['id']?.toString()).toList();

  /// Motifs (ou prestations) proposés pour un autre animal : (clé, libellé, durée).
  List<(String, String, int)> get _optionsMotifAutre {
    if (widget.isToilettage) {
      return [for (final p in _prestations)
        (p['id'].toString(), p['nom']?.toString() ?? 'Prestation', (p['duree_minutes'] as num?)?.toInt() ?? 60)];
    }
    if (widget.isVet) {
      return [for (final m in _vetMotifs) if (m.$1 != 'autre') (m.$1, m.$2, _dureesMotifs[m.$1] ?? _selectedVetDuration)];
    }
    return [for (final e in _dureesMotifs.entries) if (e.key != 'autre') (e.key, _motifLabels[e.key] ?? e.key, e.value)];
  }

  /// Motif de l'animal principal, proposé par défaut pour les autres.
  String? get _motifPrincipalCle {
    if (widget.isToilettage) return _selectedPrestation?['id']?.toString();
    return widget.isVet ? _selectedVetMotif : _selectedMotifKey;
  }

  (String, String, int)? _optionAutre(Map<String, dynamic> a) {
    final opts = _optionsMotifAutre;
    if (opts.isEmpty) return null;
    final cle = _motifAutres[a['id']?.toString()] ?? _motifPrincipalCle;
    return opts.where((o) => o.$1 == cle).firstOrNull ?? opts.first;
  }

  int get _selectedDuration => _dureeAnimalPrincipal
      + _animauxEnPlus.fold<int>(0, (s, a) => s + (_optionAutre(a)?.$3 ?? 30));

  // Durée de l'animal principal selon le motif choisi
  int get _dureeAnimalPrincipal {
    if ((widget.isPhotographe || widget.isToilettage) && _selectedPrestation != null) {
      return (_selectedPrestation!['duree_minutes'] as num?)?.toInt() ?? 60;
    }
    if (widget.isVet && _selectedVetMotif != null && _selectedVetMotif != 'autre') {
      return _dureesMotifs[_selectedVetMotif] ?? _selectedVetDuration;
    }
    if (widget.isPension && _selectedMotif != null && _selectedMotif != 'autre') {
      return _dureesMotifs[_selectedMotif] ?? 30;
    }
    if (_selectedMotifKey != null && _selectedMotifKey != 'autre') {
      // Pet-sitting : « Promenade 30 min » dure 30 min, quel que soit le réglage.
      if (widget.isGarde) {
        final imposee = dureeImposeeGarde(_selectedMotifKey);
        if (imposee != null) return imposee;
      }
      return _dureesMotifs[_selectedMotifKey] ?? 30;
    }
    return _dureesMotifs['autre'] ?? 30;
  }

  String _durationLabel(int minutes) {
    if (minutes < 60) return '$minutes min';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m > 0 ? '${h}h$m' : '${h}h';
  }

  @override
  void initState() {
    super.initState();
    _places = GoogleMapsPlaces(apiKey: getApiKey());
    if (widget.isPension) _selectedMotif = 'visite';
    _premiereVisite = widget.premiereVisiteInitiale;
    _loadAll();
    _chargerMoyensPaiement();
  }

  // Moyens de paiement acceptés par le pro (récapitulatif avant l'envoi).
  String _moyensPaiement = '';
  Future<void> _chargerMoyensPaiement() async {
    try {
      final q = Supabase.instance.client.from('user_profiles_complet').select('moyens_paiement');
      final r = widget.proProfileId != null
          ? await q.eq('id', widget.proProfileId!).maybeSingle()
          : await q.eq('uid', widget.proUid).eq('is_main', true).maybeSingle();
      if (mounted) setState(() => _moyensPaiement = libelleMoyens(r?['moyens_paiement']));
    } catch (_) {}
  }

  Widget _lignePaiement() => _moyensPaiement.isEmpty && !_avecSupplement
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [
            const Icon(Icons.payments_outlined, size: 16, color: Color(0xFF6B7280)),
            const SizedBox(width: 6),
            Expanded(child: Text([
              if (_avecSupplement) 'Supplément déplacement à domicile : ${_supplementDomicile.toStringAsFixed(_supplementDomicile % 1 == 0 ? 0 : 2)} €',
              if (_moyensPaiement.isNotEmpty) 'Paiement accepté : $_moyensPaiement',
            ].join('\n'),
                style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFF4B5563)))),
          ]),
        );

  @override
  void dispose() {
    _motifCtrl.dispose();
    _notesCtrl.dispose();
    _adresseDepartCtrl.dispose();
    _lieuSouhaitCtrl.dispose();
    _adresseArriveeCtrl.dispose();
    _adresseDomicileCtrl.dispose();
    _debounceDepart?.cancel();
    _debounceArrivee?.cancel();
    _debounceDomicile?.cancel();
    _places.dispose();
    super.dispose();
  }

  // ── Autocomplétion d'adresse (Google Places) ────────────────────────────

  void _onDepartChanged(String val) {
    _debounceDepart?.cancel();
    if (val.trim().length < 3) { setState(() => _predictionsDepart = []); return; }
    _debounceDepart = Timer(const Duration(milliseconds: 400), () async {
      final res = await _places.autocomplete(val, components: [Component(Component.country, 'fr')], language: 'fr');
      if (mounted) setState(() => _predictionsDepart = res.isOkay ? res.predictions : []);
    });
  }

  void _onArriveeChanged(String val) {
    _debounceArrivee?.cancel();
    if (val.trim().length < 3) { setState(() => _predictionsArrivee = []); return; }
    _debounceArrivee = Timer(const Duration(milliseconds: 400), () async {
      final res = await _places.autocomplete(val, components: [Component(Component.country, 'fr')], language: 'fr');
      if (mounted) setState(() => _predictionsArrivee = res.isOkay ? res.predictions : []);
    });
  }

  Future<void> _selectDepartPrediction(Prediction p) async {
    setState(() { _adresseDepartCtrl.text = p.description ?? ''; _predictionsDepart = []; });
    if (p.placeId == null) return;
    final det = await _places.getDetailsByPlaceId(p.placeId!);
    final loc = det.isOkay ? det.result.geometry?.location : null;
    if (loc != null) { _latDepart = loc.lat; _lngDepart = loc.lng; }
  }

  Future<void> _selectArriveePrediction(Prediction p) async {
    setState(() { _adresseArriveeCtrl.text = p.description ?? ''; _predictionsArrivee = []; });
    if (p.placeId == null) return;
    final det = await _places.getDetailsByPlaceId(p.placeId!);
    final loc = det.isOkay ? det.result.geometry?.location : null;
    if (loc != null) { _latArrivee = loc.lat; _lngArrivee = loc.lng; }
  }

  void _onDomicileChanged(String val) {
    _debounceDomicile?.cancel();
    if (_domicileLat != null) setState(() { _domicileLat = null; _domicileLng = null; });
    if (val.trim().length < 3) { setState(() => _predictionsDomicile = []); return; }
    _debounceDomicile = Timer(const Duration(milliseconds: 400), () async {
      final res = await _places.autocomplete(val, components: [Component(Component.country, 'fr')], language: 'fr');
      if (mounted) setState(() => _predictionsDomicile = res.isOkay ? res.predictions : []);
    });
  }

  Future<void> _selectDomicilePrediction(Prediction p) async {
    setState(() { _adresseDomicileCtrl.text = p.description ?? ''; _predictionsDomicile = []; _selectedSlot = null; });
    if (p.placeId == null) return;
    final det = await _places.getDetailsByPlaceId(p.placeId!);
    final loc = det.isOkay ? det.result.geometry?.location : null;
    if (loc != null && mounted) setState(() { _domicileLat = loc.lat; _domicileLng = loc.lng; });
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadAnimaux(),
      _loadProProfile(),
      _loadAvailableSlots(),
      if (widget.isPhotographe || widget.isToilettage) _loadPrestations(),
      if (widget.isToilettage) _loadEmployesToilettage(),
      _loadClientAdresse(),
      if (widget.isGarde) _loadForfaitsGarde(),
    ]);
    if (mounted) setState(() => _loadingData = false);
  }

  // Adresse à domicile (santé/ostéo) : on a déjà l'adresse du client sur son
  // profil (user_profiles, saisie via Google Places lors de l'inscription/
  // édition du profil, déjà géocodée) — on la pré-remplit pour éviter une
  // ressaisie. Le client peut toujours la modifier (champ en autocomplétion
  // Places, cf. _buildDomicileLieuSection) si elle est fausse ou différente
  // du lieu du rendez-vous.
  //
  // Piège vérifié en base réelle : la colonne générique rue/code_postal/ville
  // de user_profiles est l'adresse personnelle et est renseignée (avec
  // lat/lng déjà géocodés) pour TOUS les types de profil, y compris éleveur —
  // les colonnes dédiées rue_elevage/code_postal_elevage/ville_elevage sont
  // en pratique quasi toujours NULL (rarement saisies séparément). On lit
  // donc les colonnes génériques en priorité, et on ne bascule sur
  // *_elevage (géocodées à la volée, pas de lat_elevage/lng_elevage) que si
  // les génériques sont vides.
  Future<void> _loadForfaitsGarde() async {
    final pid = widget.proProfileId ?? '';
    if (pid.isEmpty) return;
    try {
      final rows = await Supabase.instance.client.from('forfaits_garde').select()
          .eq('pro_profile_id', pid).eq('actif', true).order('nb_visites');
      _forfaitsGarde = [
        for (final r in rows as List)
          if ((r as Map)['affiche_public'] != false) Map<String, dynamic>.from(r),
      ];
    } catch (_) {}
  }

  static String _uuidV4() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  /// Passages (date + heure) de la demande pet-sitting selon la fréquence.
  /// Le premier est le créneau choisi ; les autres ne sont gardés que s'ils
  /// sont disponibles chez le pet-sitter.
  List<DateTime> _gardeOccurrences(DateTime slotDate, String heureDebut, int duree) {
    final hp = heureDebut.split(':');
    final heures = <TimeOfDay>[
      TimeOfDay(hour: int.parse(hp[0]), minute: int.parse(hp[1])),
      ..._gardeHorairesSupp,
    ];
    final jours = <DateTime>[slotDate];
    if (_gardeFrequence != 'une_fois') {
      // DateTime(y, m, j + i) : pas de décalage au changement d'heure.
      for (var i = 1; i < 7 * _occurrences; i++) {
        final d = DateTime(slotDate.year, slotDate.month, slotDate.day + i);
        final ok = switch (_gardeFrequence) {
          'hebdo' => d.weekday == slotDate.weekday,
          'jours' => _gardeJours.contains(d.weekday) || d.weekday == slotDate.weekday,
          _ => true,
        };
        if (ok) jours.add(d);
      }
    }
    final res = <DateTime>[];
    for (final d in jours) {
      for (var i = 0; i < heures.length; i++) {
        final t = heures[i];
        final hhmm = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
        final premier = d == slotDate && i == 0;
        if (premier || _isDateSlotAvailable(d, hhmm, duree)) {
          res.add(DateTime(d.year, d.month, d.day, t.hour, t.minute));
        }
        if (res.length >= 120) return res;
      }
    }
    return res;
  }

  Future<void> _loadClientAdresse() async {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;
      final supa = Supabase.instance.client;
      Map<String, dynamic>? row;
      final pid = User_Info.activeProfileId;
      if (pid.isNotEmpty) {
        row = await supa
            .from('user_profiles_complet')
            .select('rue, ville, code_postal, pays, lat, lng, '
                'rue_elevage, ville_elevage, code_postal_elevage, pays_elevage')
            .eq('id', pid)
            .maybeSingle();
      }
      row ??= await supa.from('users_complet').select('rue, ville, code_postal, pays, lat, lng').eq('uid', uid).maybeSingle();
      if (row == null) return;
      final genericParts = [row['rue'], row['code_postal'], row['ville']]
          .map((e) => e?.toString().trim() ?? '')
          .where((s) => s.isNotEmpty);
      if (genericParts.isNotEmpty) {
        _clientAdresseConnue = genericParts.join(', ');
        _clientAdresseLat = (row['lat'] as num?)?.toDouble();
        _clientAdresseLng = (row['lng'] as num?)?.toDouble();
      } else {
        final elevageParts = [row['rue_elevage'], row['code_postal_elevage'], row['ville_elevage']]
            .map((e) => e?.toString().trim() ?? '')
            .where((s) => s.isNotEmpty);
        if (elevageParts.isEmpty) return;
        _clientAdresseConnue = elevageParts.join(', ');
        final geo = await GeocodingHelper.geocode(_clientAdresseConnue!);
        _clientAdresseLat = geo?.lat;
        _clientAdresseLng = geo?.lng;
      }
      if (mounted && _adresseDomicileCtrl.text.trim().isEmpty) {
        setState(() {
          _adresseDomicileCtrl.text = _clientAdresseConnue!;
          _domicileLat = _clientAdresseLat;
          _domicileLng = _clientAdresseLng;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadPrestations() async {
    try {
      final table = widget.isToilettage ? 'prestations_toilettage' : 'prestations_photographe';
      final rows = await Supabase.instance.client.from(table).select()
          .eq('pro_uid', widget.proUid).eq('actif', true).order('created_at');
      if (mounted) setState(() => _prestations = List<Map<String, dynamic>>.from(rows as List));
    } catch (_) {}
    if (widget.isToilettage && (widget.proProfileId ?? '').isNotEmpty) {
      try {
        final f = await Supabase.instance.client.from('forfaits_toilettage').select()
            .eq('pro_profile_id', widget.proProfileId!).eq('actif', true).order('nb_seances');
        final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
        final mes = uid.isEmpty ? const [] : await Supabase.instance.client.from('forfaits_souscrits')
            .select('id, nom_snapshot, nb_seances_total, nb_seances_utilisees, prestation_toilettage_id, valide_jusqu_au')
            .eq('pro_profile_id', widget.proProfileId!).eq('client_uid', uid).eq('statut', 'actif')
            .not('forfait_toilettage_id', 'is', null);
        if (mounted) {
          setState(() {
            _forfaitsToilettage = List<Map<String, dynamic>>.from(f as List);
            _mesCartesToilettage = List<Map<String, dynamic>>.from(mes);
          });
        }
      } catch (_) {
        // Migration des cartes pas encore passée.
      }
    }
  }

  /// Carte proposée / en cours applicable à la prestation choisie.
  bool _carteCouvre(Map<String, dynamic> c, String cle) {
    final p = c[cle]?.toString() ?? '';
    return p.isEmpty || p == _selectedPrestation?['id']?.toString();
  }

  List<Widget> _buildCartesToilettage() {
    if (_selectedPrestation == null) return const [];
    final enCours = _mesCartesToilettage.where((c) {
      final fin = DateTime.tryParse(c['valide_jusqu_au']?.toString() ?? '');
      final reste = ((c['nb_seances_total'] as num?)?.toInt() ?? 0) - ((c['nb_seances_utilisees'] as num?)?.toInt() ?? 0);
      return reste > 0 && _carteCouvre(c, 'prestation_toilettage_id') && (fin == null || !fin.isBefore(DateTime.now()));
    }).firstOrNull;
    if (enCours != null) {
      final reste = ((enCours['nb_seances_total'] as num?)?.toInt() ?? 0) - ((enCours['nb_seances_utilisees'] as num?)?.toInt() ?? 0);
      if (_forfaitId != null) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) setState(() => _forfaitId = null); });
      return [
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: const Color(0xFFE8F5EE), borderRadius: BorderRadius.circular(12)),
          child: Text('Votre carte « ${enCours['nom_snapshot'] ?? 'Carte'} » : $reste séance${reste > 1 ? 's' : ''} restante${reste > 1 ? 's' : ''}. '
              'Ce rendez-vous sera décompté de votre carte.',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Color(0xFF2E7D5E), fontWeight: FontWeight.w600)),
        ),
      ];
    }
    final offres = _forfaitsToilettage.where((f) => _carteCouvre(f, 'prestation_id')).toList();
    if (offres.isEmpty) return const [];
    if (_forfaitId != null && !offres.any((f) => f['id']?.toString() == _forfaitId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) setState(() => _forfaitId = null); });
    }
    return [
      const SizedBox(height: 12),
      _sectionTitle('Carte de séances'),
      const SizedBox(height: 4),
      Text('Payée d\'avance : vos prochains rendez-vous sont décomptés de la carte.',
          style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: [
        ChoiceChip(
          label: const Text('Séance seule', style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
          selected: _forfaitId == null,
          selectedColor: widget.categoryColor.withValues(alpha: 0.15),
          onSelected: (_) => setState(() => _forfaitId = null),
        ),
        for (final f in offres)
          ChoiceChip(
            label: Text('${f['nom']} — ${f['nb_seances']} séances — ${((f['prix'] as num?) ?? 0).toStringAsFixed(0)} €',
                style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
            selected: _forfaitId == f['id']?.toString(),
            selectedColor: widget.categoryColor.withValues(alpha: 0.15),
            onSelected: (_) => setState(() => _forfaitId = f['id']?.toString()),
          ),
      ]),
    ];
  }

  // Employés actifs du toiletteur — scopé eleveur_profile_id (jamais le
  // seul uid_eleveur, qui fuiterait les employés d'un autre profil du même
  // compte — cf. fix cross-profil de cette session). La sélection n'est
  // proposée que s'il y en a plus d'un (mono-intervenant implicite sinon).
  Future<void> _loadEmployesToilettage() async {
    if (widget.proProfileId == null || widget.proProfileId!.isEmpty) return;
    try {
      // .neq('type', 'benevole') excluait TOUT le monde : ce champ n'est
      // jamais renseigné pour un employé normal (seuls les bénévoles
      // association l'ont), et NULL != 'benevole' n'est jamais vrai en SQL
      // — donc les lignes NULL étaient exclues.
      final rows = await Supabase.instance.client.from('employes').select('id, prenom, nom, uid_employe')
          .eq('eleveur_profile_id', widget.proProfileId!).eq('actif', true).or('type.is.null,type.neq.benevole');
      if (mounted) setState(() => _employesToilettage = List<Map<String, dynamic>>.from(rows as List));
    } catch (_) {}
  }

  Future<void> _loadProProfile() async {
    if (widget.isAssociation) {
      _dureesMotifs = {'visite_adoption': 30, 'autre': 30};
      _selectedMotifKey = 'visite_adoption';
      return;
    }
    try {
      // Profil secondaire (pension, éducateur…) → user_profiles ; sinon
      // compte principal → users. Sans cette distinction, cat_pro et
      // durees_motifs d'un profil secondaire ne sont jamais résolus (on lit
      // toujours le profil principal, potentiellement d'un autre type).
      final row = (widget.proProfileId != null && widget.proProfileId!.isNotEmpty)
          ? await Supabase.instance.client
              .from('user_profiles_complet')
              .select('durees_motifs, profile_type, cat_pro, education_bilan_requis, education_bilan_description, delai_min_reservation_h, garde_chevauchement_ok, trajet_origine_defaut, autre_domicile_lat, autre_domicile_lng, latitude, longitude, lat, lng, tarifs_garde, supplement_domicile')
              .eq('id', widget.proProfileId!)
              .maybeSingle()
          : await Supabase.instance.client
              .from('users_complet')
              .select('durees_motifs, cat_pro, garde_chevauchement_ok, trajet_origine_defaut, autre_domicile_lat, autre_domicile_lng, latitude, longitude, lat, lng')
              .eq('uid', widget.proUid)
              .maybeSingle();
      if (row != null && mounted) {
        _catPro = row['profile_type']?.toString() ?? row['cat_pro']?.toString() ?? '';
        _gardeChevauchementOk = row['garde_chevauchement_ok'] as bool? ?? true;
        _origineDefaut = row['trajet_origine_defaut']?.toString() ?? 'cabinet';
        _autreDomicileLat = (row['autre_domicile_lat'] as num?)?.toDouble();
        _autreDomicileLng = (row['autre_domicile_lng'] as num?)?.toDouble();
        _cabinetLat = (row['latitude'] as num?)?.toDouble() ?? (row['lat'] as num?)?.toDouble();
        _cabinetLng = (row['longitude'] as num?)?.toDouble() ?? (row['lng'] as num?)?.toDouble();
        if (row['durees_motifs'] is Map) {
          _dureesMotifs = Map<String, int>.from(
            (row['durees_motifs'] as Map).map((k, v) =>
                MapEntry(k.toString(), (v as num?)?.toInt() ?? 30)));
        }
        if (_dureesMotifs.isEmpty) {
          final cat = _catPro.isNotEmpty ? _catPro
              : widget.isVet ? 'veterinaire'
              : widget.isPension ? 'pension' : '';
          _dureesMotifs = Map<String, int>.from(
              _defaultDureesByCatPro[cat] ?? {'consultation': 30, 'autre': 30});
        }
        _educationBilanRequis = row['education_bilan_requis'] as bool? ?? true;
        _educationBilanDescription = (row['education_bilan_description'] ?? '').toString().trim();
        _delaiMinReservationH = (row['delai_min_reservation_h'] as num?)?.toInt() ?? 0;
        if (_catPro == 'education') await _checkFirstTimeEducationClient();
        if (widget.isGarde) await _chargerEssai(row['tarifs_garde']);
        _supplementDomicile = (row['supplement_domicile'] as num?)?.toDouble() ?? 0;
      }
    } catch (_) {}
  }

  /// Essai : nouveau client → l'essai est proposé (ou seul proposé s'il est obligatoire).
  Future<void> _chargerEssai(Object? tarifsGarde) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final pid = widget.proProfileId;
    if (uid == null) return;
    // Activité sur le compte principal (pas de profil pro séparé) : réglages
    // lus sur la ligne du compte, comme la fiche publique.
    if (pid == null || pid.isEmpty) {
      try {
        final r = await Supabase.instance.client.from('user_profiles_complet').select('tarifs_garde')
            .eq('uid', widget.proUid).eq('is_main', true).maybeSingle();
        tarifsGarde = r?['tarifs_garde'];
      } catch (_) {}
    }
    _essaiReg = ReglagesEssai.depuis(tarifsGarde);
    if (!_essaiReg.actif) return;
    final e = await etatEssaiClient(uid, pid, proUid: widget.proUid);
    _essaiEtat = e.etat; _essaiDate = e.date; _essaiMotif = e.motif;
    if (_essaiReg.actif && _essaiEtat == 'nouveau') {
      _dureesMotifs = _essaiReg.obligatoire
          ? {'essai': _essaiReg.duree}
          : {'essai': _essaiReg.duree, ..._dureesMotifs};
    }
    if (mounted) setState(() {});
  }

  // Un client est "nouveau" s'il n'a jamais eu de séance confirmée/terminée
  // avec ce pro — tant que le pro exige un bilan préalable, ses choix de
  // motif sont alors restreints à l'évaluation seule.
  Future<void> _checkFirstTimeEducationClient() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      var q = Supabase.instance.client.from('rdv').select('id')
          .eq('client_uid', uid).eq('pro_uid', widget.proUid)
          .inFilter('statut', ['confirme', 'termine']);
      if (widget.proProfileId != null && widget.proProfileId!.isNotEmpty) {
        q = q.eq('pro_profile_id', widget.proProfileId!);
      }
      final rows = await q.limit(1);
      _isFirstTimeEducationClient = (rows as List).isEmpty;
      if (_educationBilanRequis && _isFirstTimeEducationClient && _dureesMotifs.containsKey('evaluation')) {
        _dureesMotifs = {'evaluation': _dureesMotifs['evaluation'] ?? 45};
        _selectedMotifKey = 'evaluation';
      }
    } catch (_) {}
  }

  // ── Animal loading ────────────────────────────────────────────────────────────

  Future<void> _loadAnimaux() async {
    if (widget.isAssociation) {
      _selectedAnimal = widget.visiteAnimal;
      return;
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final supa = Supabase.instance.client;
      final pid = User_Info.activeProfileId;
      // Scopé au profil actif du client réservant le RDV (pas tout le compte
      // Firebase) — sinon un compte multi-profil (ex. particulier + éleveur)
      // voit les animaux de tous ses profils au lieu du seul profil courant.
      var directQ = supa
          .from('animaux')
          .select('id, nom, espece, race, photo_url, poids, portee_id, nom_mere, statut, date_sortie')
          .or('uid_eleveur.eq.$uid,uid_proprietaire.eq.$uid');
      if (pid.isNotEmpty) directQ = directQ.eq('profile_id', pid);
      final directRows = await directQ;
      final direct = List<Map<String, dynamic>>.from((directRows as List).map((e) => Map<String, dynamic>.from(e as Map)));

      // animaux_proprietes = source de vérité pour la propriété actuelle
      // (notamment après une cession — animaux.uid_proprietaire n'est pas
      // mis à jour lors d'une cession, seul animaux_proprietes l'est).
      var ownQ = supa.from('animaux_proprietes')
          .select('animal_id')
          .eq('uid_proprio', uid)
          .isFilter('date_fin', null);
      if (pid.isNotEmpty) ownQ = ownQ.eq('profile_id_proprio', pid);
      final ownRows = await ownQ;
      final cessionIds = (ownRows as List).map((r) => r['animal_id']?.toString()).whereType<String>().toSet();

      final missingIds = cessionIds.difference(direct.map((a) => a['id']?.toString() ?? '').toSet());
      List<Map<String, dynamic>> viaCession = [];
      if (missingIds.isNotEmpty) {
        final rows2 = await supa.from('animaux')
            .select('id, nom, espece, race, photo_url, poids, portee_id, nom_mere, statut, date_sortie')
            .inFilter('id', missingIds.toList());
        viaCession = List<Map<String, dynamic>>.from((rows2 as List).map((e) => Map<String, dynamic>.from(e as Map)));
      }

      // Seulement les animaux présents : pas ceux qui sont sortis (cédés,
      // vendus), adoptés, transférés ou décédés.
      final rows = [...direct, ...viaCession]
          .where((a) => !estHorsPriseEnCharge(a) && (a['date_sortie']?.toString() ?? '').isEmpty).toList()
        ..sort((a, b) => (a['nom']?.toString() ?? '').compareTo(b['nom']?.toString() ?? ''));
      if (mounted) {
        _animaux = rows;
        // Pré-sélection animal si fourni
        if (widget.preselectedAnimalId != null) {
          _selectedAnimal = _animaux.where(
              (a) => a['id']?.toString() == widget.preselectedAnimalId).firstOrNull;
        }
        // Pension : animaux cochés dans la demande de séjour, gardés.
        final pre = widget.animauxPreselectionIds ?? const <String>[];
        if (widget.isPension && pre.isNotEmpty) {
          _animauxGarde = [for (final a in _animaux) if (pre.contains(a['id']?.toString())) a];
          if (_animauxGarde.isNotEmpty) _selectedAnimal = _animauxGarde.first;
        }
      }
    } catch (_) {}
  }

  // ── Créneaux disponibles (tous les pros) ─────────────────────────────────────

  Future<void> _loadAvailableSlots() async {
    final now = DateTime.now();
    final today = '${now.year}-${now.month.toString().padLeft(2,'0')}-${now.day.toString().padLeft(2,'0')}';
    final maxDt = DateTime(now.year, now.month + 3, now.day);
    final maxDate = '${maxDt.year}-${maxDt.month.toString().padLeft(2,'0')}-${maxDt.day.toString().padLeft(2,'0')}';
    final profileId = widget.proProfileId ?? '';

    // Requêtes indépendantes : un échec sur les RDV ne prive pas des créneaux.
    // Pagination : PostgREST plafonne chaque réponse à 1000 lignes — un pro
    // très chargé (créneaux 15 min répliqués sur des mois) dépasserait ce
    // plafond et ne verrait jamais les dates lointaines. On boucle par pages.
    try {
      final all = <Map<String, dynamic>>[];
      for (var page = 0; page < 6; page++) {
        final rows = await Supabase.instance.client
            .from('creneaux_pro')
            .select('date, heure_debut, heure_fin, type_prestation, capacite, type_garde, domicile_ok, trajet_origine, praticien_profile_id')
            .eq('pro_uid', widget.proUid)
            .eq('statut', 'disponible')
            .eq('pro_profile_id', profileId)
            .gte('date', today)
            .lte('date', maxDate)
            // ⚠ postgrest-dart : .order() est DESCENDANT par défaut (≠ JS).
            .order('date', ascending: true)
            .order('heure_debut', ascending: true)
            .range(page * 1000, page * 1000 + 999);
        final list = (rows as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        all.addAll(list);
        if (list.length < 1000) break;
      }
      _availableSlots = all;
    } catch (_) {}

    // Plages occupées de TOUS les clients (+ indisponibilités du pro), sans
    // donnée personnelle : depuis la RLS, un client ne lit que SES rdv — la
    // lecture directe ignorait les créneaux pris par les autres.
    try {
      final rows = await Supabase.instance.client.rpc('pm_plages_occupees', params: {
        'p_pro_profile_id': profileId,
        'p_debut': now.toUtc().toIso8601String(),
        'p_fin': maxDt.add(const Duration(days: 1)).toUtc().toIso8601String(),
      });
      _existingRdvs = (rows as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {}
    if (widget.isGarde) await _chargerOccupGarde(profileId, now, maxDt);
    if (widget.isVet && profileId.isNotEmpty) {
      try {
        final pr = await Supabase.instance.client.rpc('pm_praticiens_clinique', params: {'p_pro_profile_id': profileId});
        _praticiens = [
          for (final p in pr as List)
            (id: p['praticien_profile_id'] as String?, nom: (p['nom'] as String?)?.trim().isNotEmpty == true
                ? p['nom'] as String : 'Vétérinaire', photo: p['avatar_url'] as String?),
        ];
        final sa = await Supabase.instance.client.rpc('pm_salles_actives', params: {'p_pro_profile_id': profileId});
        _salles = [for (final x in sa as List) (id: x['id'] as String, type: (x['type_salle'] as String?) ?? 'consultation')];
        final prof = await Supabase.instance.client.from('user_profiles_complet')
            .select('salles_par_motif, rdv_choix_praticien').eq('id', profileId).maybeSingle();
        _choixPraticienPermis = prof?['rdv_choix_praticien'] as bool? ?? true;
        if (prof?['salles_par_motif'] is Map) {
          _sallesParMotif = Map<String, String>.from(
              (prof!['salles_par_motif'] as Map).map((k, v) => MapEntry(k.toString(), v.toString())));
        }
      } catch (_) {}
    }
  }

  /// Clinique : créneaux libres par praticien ET salle du type du motif.
  /// « Peu importe » : premier praticien libre à chaque horaire.
  Map<String, List<Map<String, dynamic>>> _slotsClinique() {
    final duration = _selectedDuration;
    final now = DateTime.now();
    final earliestBookable = _delaiMinReservationH > 0
        ? now.add(Duration(hours: _delaiMinReservationH))
        : now.add(const Duration(minutes: 30));
    final domicileMode = _hasDomicileOption && _domicile;
    final cle = _selectedVetMotif ?? 'consultation';
    final typeSalle = _sallesParMotif[cle] ?? 'consultation';
    final sallesDuType = domicileMode || _salles.isEmpty
        ? <String>{}
        : {for (final x in _salles) if (x.type == typeSalle) x.id};
    // Clinique avec salles mais aucune de ce type → aucun créneau.
    if (!domicileMode && _salles.isNotEmpty && sallesDuType.isEmpty) return {};

    final candidats = _choixPraticien == '*'
        ? _praticiens
        : _praticiens.where((p) => (p.id ?? '') == _choixPraticien).toList();
    final occupe = <({String date, int s, int e, String? praticien, String? salle})>[];
    for (final r in _existingRdvs) {
      final dh = DateTime.tryParse(r['date_heure']?.toString() ?? '')?.toLocal();
      if (dh == null) continue;
      final d = '${dh.year}-${dh.month.toString().padLeft(2,'0')}-${dh.day.toString().padLeft(2,'0')}';
      final st = dh.hour * 60 + dh.minute;
      occupe.add((date: d, s: st, e: st + ((r['duree_minutes'] as num?)?.toInt() ?? 30),
          praticien: r['praticien_profile_id'] as String?, salle: r['salle_id'] as String?));
    }

    final result = <String, Map<int, String?>>{}; // date → début → praticien
    for (final p in candidats) {
      // Fenêtres de ce praticien (créneaux sans praticien = titulaire).
      final parDate = <String, List<({int s, int e})>>{};
      for (final slot in _availableSlots) {
        if ((slot['praticien_profile_id'] as String? ?? '') != (p.id ?? '')) continue;
        if (domicileMode && slot['domicile_ok'] != true) continue;
        final sp = (slot['heure_debut'] as String).split(':');
        final ep = (slot['heure_fin'] as String).split(':');
        parDate.putIfAbsent(slot['date'] as String, () => []).add((
          s: int.parse(sp[0]) * 60 + int.parse(sp[1]),
          e: int.parse(ep[0]) * 60 + int.parse(ep[1])));
      }
      for (final entry in parDate.entries) {
        final date = entry.key;
        final dp = date.split('-');
        final jour = DateTime(int.parse(dp[0]), int.parse(dp[1]), int.parse(dp[2]));
        final fen = entry.value..sort((a, b) => a.s.compareTo(b.s));
        final fusion = <({int s, int e})>[];
        for (final w in fen) {
          if (fusion.isNotEmpty && w.s <= fusion.last.e) {
            fusion[fusion.length - 1] = (s: fusion.last.s, e: w.e > fusion.last.e ? w.e : fusion.last.e);
          } else {
            fusion.add(w);
          }
        }
        final duJour = occupe.where((o) => o.date == date).toList();
        for (final w in fusion) {
          for (int t = w.s; t + duration <= w.e; t += 15) {
            if (jour.add(Duration(minutes: t)).isBefore(earliestBookable)) continue;
            final chevauche = duJour.where((o) => t < o.e && t + duration > o.s);
            if (chevauche.any((o) => (o.praticien ?? '') == (p.id ?? ''))) continue;
            if (sallesDuType.isNotEmpty &&
                chevauche.where((o) => o.salle != null && sallesDuType.contains(o.salle)).length >= sallesDuType.length) {
              continue;
            }
            result.putIfAbsent(date, () => {}).putIfAbsent(t, () => p.id);
          }
        }
      }
    }
    String hm(int m) => '${(m ~/ 60).toString().padLeft(2,'0')}:${(m % 60).toString().padLeft(2,'0')}:00';
    return {
      for (final e in result.entries)
        e.key: [
          for (final t in (e.value.keys.toList()..sort()))
            {'date': e.key, 'heure_debut': hm(t), 'heure_fin': hm(t + duration),
             'praticien_profile_id': e.value[t]},
        ],
    };
  }

  /// Garde : RDV en cours avec leur nombre d'animaux. Sans la fonction
  /// (migration_garde_places_animaux.sql non passée) : 1 animal par RDV.
  Future<void> _chargerOccupGarde(String profileId, DateTime debut, DateTime fin) async {
    List<Map<String, dynamic>> rows;
    try {
      final r = await Supabase.instance.client.rpc('pm_garde_occupation', params: {
        'p_pro_profile_id': profileId,
        'p_debut': debut.toUtc().toIso8601String(),
        'p_fin': fin.add(const Duration(days: 1)).toUtc().toIso8601String(),
      });
      rows = (r as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      rows = [for (final x in _existingRdvs) if (x['statut'] == 'demande' || x['statut'] == 'confirme') x];
    }
    _occupGarde = [
      for (final x in rows)
        if (DateTime.tryParse(x['date_heure']?.toString() ?? '') != null)
          (
            debut: DateTime.parse(x['date_heure'].toString()).toLocal(),
            duree: (x['duree_minutes'] as num?)?.toInt() ?? 30,
            motif: (x['motif']?.toString() ?? '').toLowerCase(),
            nb: (x['nb_animaux'] as num?)?.toInt() ?? 1,
          ),
    ];
  }

  /// Nombre d'animaux de la demande en cours (au moins 1).
  int get _nbAnimauxGarde => _animauxGarde.isEmpty ? 1 : _animauxGarde.length;

  /// Garde : places d'un créneau à l'heure [t] (minutes) — `capacite` du
  /// créneau de 15 min, 1 par défaut.
  int _capaciteA(String date, int t) {
    var cap = 0;
    for (final slot in _availableSlots) {
      if (slot['date'] != date || !_slotForPrestation(slot)) continue;
      final sp = (slot['heure_debut'] as String).split(':');
      if (int.parse(sp[0]) * 60 + int.parse(sp[1]) != t) continue;
      final c = (slot['capacite'] as num?)?.toInt() ?? 1;
      if (c > cap) cap = c;
    }
    return cap == 0 ? 1 : cap;
  }

  /// Garde : animaux déjà pris sur [début, fin) d'un jour.
  int _animauxOccupes(DateTime jour, int debutMin, int finMin) {
    var n = 0;
    for (final o in _occupGarde) {
      if (o.debut.year != jour.year || o.debut.month != jour.month || o.debut.day != jour.day) continue;
      final s = o.debut.hour * 60 + o.debut.minute;
      if (debutMin < s + o.duree && finMin > s) n += o.nb;
    }
    return n;
  }

  /// Un créneau accepte la garde-journée si `type_garde` est nul ou `'journee'`.
  bool _slotForJournee(Map<String, dynamic> slot) {
    final tg = slot['type_garde']?.toString();
    return tg == null || tg.isEmpty || tg == 'journee';
  }

  /// Un créneau accepte une prestation courte (promenade/visite) si `type_garde`
  /// est nul ou `'prestation'`.
  bool _slotForPrestation(Map<String, dynamic> slot) {
    final tg = slot['type_garde']?.toString();
    return tg == null || tg.isEmpty || tg == 'prestation';
  }

  /// Garde : capacité d'un jour = plus grande valeur `capacite` parmi les
  /// créneaux « journée » disponibles de ce jour (défaut 1).
  int _dayCapacity(String date) {
    var cap = 1;
    for (final slot in _availableSlots) {
      if (slot['date'] != date || !_slotForJournee(slot)) continue;
      final c = (slot['capacite'] as num?)?.toInt() ?? 1;
      if (c > cap) cap = c;
    }
    return cap;
  }

  /// Garde-journée : animaux déjà en garde-journée (demandée/confirmée) ce jour.
  int _gardeJourneeCount(DateTime day) {
    var n = 0;
    for (final o in _occupGarde) {
      if (o.motif != 'garde journée' && o.motif != 'garde_journee') continue;
      if (o.debut.year == day.year && o.debut.month == day.month && o.debut.day == day.day) n += o.nb;
    }
    return n;
  }

  // Créneaux intelligents : 15 min d'intervalle, en tenant compte des RDVs existants
  Map<String, List<Map<String, dynamic>>> get _smartSlotsByDate {
    if (_modeClinique) return _slotsClinique();
    final duration = _selectedDuration;
    if (_availableSlots.isEmpty) return {};

    // Heure minimale réservable : maintenant + délai imposé par le pro
    // (repli 30 min si aucun délai). Gère le multi-jours.
    final now = DateTime.now();
    final earliestBookable = _delaiMinReservationH > 0
        ? now.add(Duration(hours: _delaiMinReservationH))
        : now.add(const Duration(minutes: 30));

    // Rendez-vous à domicile (santé/ostéo) : n'accepter que les créneaux
    // marqués domicile_ok, et ne calculer le trajet que si l'adresse client
    // a été géocodée.
    final domicileMode = _hasDomicileOption && _domicile;
    final checkTrajet = domicileMode && _domicileLat != null && _domicileLng != null;

    // 1. Grouper les creneaux_pro par date
    // Un créneau marqué "collectif" par un éducateur est réservé à ses cours
    // collectifs (planifiés séparément) — non proposé ici pour un RDV individuel.
    final creneauxByDate = <String, List<({int startMin, int endMin, String? origine})>>{};
    for (final slot in _availableSlots) {
      if (_catPro == 'education' && slot['type_prestation'] == 'collectif') continue;
      // Garde : la grille horaire (promenade / visite) n'utilise pas les plages
      // réservées à la garde-journée.
      if (_catPro == 'garde' && !_slotForPrestation(slot)) continue;
      if (domicileMode && slot['domicile_ok'] != true) continue;
      final date = slot['date'] as String;
      final sp = (slot['heure_debut'] as String).split(':');
      final ep = (slot['heure_fin']   as String).split(':');
      final s = int.parse(sp[0]) * 60 + int.parse(sp[1]);
      final e = int.parse(ep[0]) * 60 + int.parse(ep[1]);
      creneauxByDate.putIfAbsent(date, () => []).add((startMin: s, endMin: e, origine: slot['trajet_origine']?.toString()));
    }

    final result = <String, List<Map<String, dynamic>>>{};
    for (final entry in creneauxByDate.entries) {
      final date = entry.key;
      final slots = entry.value..sort((a, b) => a.startMin.compareTo(b.startMin));

      // 2. Fusionner les créneaux consécutifs en fenêtres continues
      final windows = <({int startMin, int endMin, String? origine})>[];
      for (final s in slots) {
        if (windows.isNotEmpty && s.startMin <= windows.last.endMin) {
          windows[windows.length - 1] = (
            startMin: windows.last.startMin,
            endMin: s.endMin > windows.last.endMin ? s.endMin : windows.last.endMin,
            origine: windows.last.origine,
          );
        } else {
          windows.add(s);
        }
      }

      // 3. Intervals bloqués par les RDVs existants pour ce jour. Toiletteur
      // multi-employés : deux employés distincts peuvent travailler en
      // parallèle — on ne bloque que les RDV du même employé sélectionné
      // (mono-intervenant implicite si aucun employé sélectionné : blocage
      // pro-wide comme pour tous les autres types de pro). En mode domicile,
      // ces mêmes RDV servent aussi de points de chaînage pour le trajet.
      final blocked = <({int startMin, int endMin})>[];
      final rdvsDuJour = <({int startMin, int endMin, double? lat, double? lng})>[];
      final filterByEmploye = widget.isToilettage && _selectedEmploye != null;
      for (final rdv in _existingRdvs) {
        if (filterByEmploye && rdv['employe_id'] != _selectedEmploye!['id']) continue;
        final dh = DateTime.tryParse(rdv['date_heure'] as String? ?? '')?.toLocal();
        if (dh == null) continue;
        final rdvDate = '${dh.year}-${dh.month.toString().padLeft(2,'0')}-${dh.day.toString().padLeft(2,'0')}';
        if (rdvDate != date) continue;
        final rdvDuree = (rdv['duree_minutes'] as num?)?.toInt() ?? 30;
        final rdvStart = dh.hour * 60 + dh.minute;
        blocked.add((startMin: rdvStart, endMin: rdvStart + rdvDuree));
        if (checkTrajet) {
          rdvsDuJour.add((
            startMin: rdvStart, endMin: rdvStart + rdvDuree,
            lat: (rdv['lieu_lat'] as num?)?.toDouble(), lng: (rdv['lieu_lng'] as num?)?.toDouble(),
          ));
        }
      }
      rdvsDuJour.sort((a, b) => a.startMin.compareTo(b.startMin));

      // 4. Générer les créneaux disponibles (pas de 15 min)
      final available = <Map<String, dynamic>>[];
      final dp = date.split('-');
      final dayDate = DateTime(int.parse(dp[0]), int.parse(dp[1]), int.parse(dp[2]));
      // Garde + chevauchement autorisé : la pet-sitter enchaîne les visites,
      // deux prestations courtes peuvent se chevaucher → on n'exclut pas les
      // horaires déjà pris (seuls les créneaux « bloqué » sont retirés, et ils
      // ne sont pas chargés puisqu'on ne lit que statut='disponible').
      final gardeOverlapAllowed = _catPro == 'garde' && _gardeChevauchementOk;

      for (final window in windows) {
        for (int t = window.startMin; t + duration <= window.endMin; t += 15) {
          // Ignorer les créneaux avant l'heure minimale réservable
          if (dayDate.add(Duration(minutes: t)).isBefore(earliestBookable)) continue;
          final overlaps = gardeOverlapAllowed
              ? false
              : blocked.any((b) => t < b.endMin && t + duration > b.startMin);
          if (overlaps) continue;
          // Prestations qui se chevauchent : plus de place si les animaux déjà
          // pris + ceux de la demande dépassent les places du créneau (posées
          // par le pet-sitter ; 1 place = pas de limite, comme avant).
          if (gardeOverlapAllowed) {
            final cap = _capaciteA(date, t);
            if (cap > 1 && _animauxOccupes(dayDate, t, t + duration) + _nbAnimauxGarde > cap) continue;
          }
          if (checkTrajet && !_trajetOk(t, t + duration, window.origine, rdvsDuJour)) continue;
          final h = t ~/ 60;
          final m = t % 60;
          final eh = (t + duration) ~/ 60;
          final em = (t + duration) % 60;
          available.add({
            'date': date,
            'heure_debut': '${h.toString().padLeft(2,'0')}:${m.toString().padLeft(2,'0')}:00',
            'heure_fin':   '${eh.toString().padLeft(2,'0')}:${em.toString().padLeft(2,'0')}:00',
          });
        }
      }
      if (available.isNotEmpty) result[date] = available;
    }
    return result;
  }

  // Vérifie qu'il reste assez de temps pour le trajet avant/après ce créneau
  // à domicile — origine = le RDV précédent ce jour-là s'il est géocodé,
  // sinon l'origine du créneau (ou le défaut du pro) ; heuristique
  // _kVitesseTrajetKmh + marge _kMargeTrajetMin. Même logique que
  // education_reservation_page.dart._trajetOk.
  bool _trajetOk(int startMin, int endMin, String? origineCreneau,
      List<({int startMin, int endMin, double? lat, double? lng})> rdvsDuJour) {
    final origine = origineCreneau ?? _origineDefaut;
    final baseLat = origine == 'autre_domicile' ? _autreDomicileLat : _cabinetLat;
    final baseLng = origine == 'autre_domicile' ? _autreDomicileLng : _cabinetLng;

    ({int endMin, double? lat, double? lng})? precedent;
    ({int startMin, double? lat, double? lng})? suivant;
    for (final r in rdvsDuJour) {
      if (r.endMin <= startMin) precedent = (endMin: r.endMin, lat: r.lat, lng: r.lng);
      if (r.startMin >= endMin && suivant == null) suivant = (startMin: r.startMin, lat: r.lat, lng: r.lng);
    }

    final avantLat = precedent?.lat ?? baseLat;
    final avantLng = precedent?.lng ?? baseLng;
    final avantFin = precedent?.endMin ?? 0;
    if (avantLat != null && avantLng != null) {
      final distKm = GeocodingHelper.distanceKm(avantLat, avantLng, _domicileLat!, _domicileLng!);
      final trajetMin = (distKm / _kVitesseTrajetKmh * 60).ceil() + _kMargeTrajetMin;
      if (startMin - avantFin < trajetMin) return false;
    }

    if (suivant != null && suivant.lat != null && suivant.lng != null) {
      final distKm = GeocodingHelper.distanceKm(_domicileLat!, _domicileLng!, suivant.lat!, suivant.lng!);
      final trajetMin = (distKm / _kVitesseTrajetKmh * 60).ceil() + _kMargeTrajetMin;
      if (suivant.startMin - endMin < trajetMin) return false;
    }
    return true;
  }

  List<String> get _availableDates => _smartSlotsByDate.keys.toList()..sort();

  // ── Récurrence (garde uniquement) ────────────────────────────────────────────
  // Vérifie que TOUS les créneaux de 15 min nécessaires à la durée sont marqués
  // disponibles pour cette date, et qu'aucun RDV existant ne chevauche.
  bool _isDateSlotAvailable(DateTime date, String heureDebut, int durationMin) {
    final dateStr = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final startParts = heureDebut.split(':');
    final startMin = int.parse(startParts[0]) * 60 + int.parse(startParts[1]);
    final endMin = startMin + durationMin;

    final freeSet = <int>{};
    for (final slot in _availableSlots) {
      if (slot['date'] != dateStr) continue;
      final sp = (slot['heure_debut'] as String).split(':');
      freeSet.add(int.parse(sp[0]) * 60 + int.parse(sp[1]));
    }
    for (var m = startMin; m < endMin; m += 15) {
      if (!freeSet.contains(m)) return false;
    }

    for (final rdv in _existingRdvs) {
      final dh = DateTime.tryParse(rdv['date_heure'] as String? ?? '')?.toLocal();
      if (dh == null) continue;
      if (dh.year != date.year || dh.month != date.month || dh.day != date.day) continue;
      final rdvStart = dh.hour * 60 + dh.minute;
      final rdvEnd = rdvStart + ((rdv['duree_minutes'] as num?)?.toInt() ?? 30);
      if (startMin < rdvEnd && endMin > rdvStart) return false;
    }
    return true;
  }

  // ── Submit ────────────────────────────────────────────────────────────────────

  Future<void> _submit() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    // « Première fois ? » — obligatoire pour pension et garde.
    if ((widget.isPension || widget.isGarde) && _premiereVisite == null) {
      _snack('Indiquez s\'il s\'agit d\'une première fois', color: Colors.orange); return;
    }

    if (_essaiBloque) { _snack("Réservation possible une fois la visite d'essai validée par le pet-sitter.", color: Colors.orange); return; }

    // Garde-journée : réservation sur une plage de dates (une ligne rdv/jour).
    if (_isGardeJournee) { await _submitGardeJournee(uid); return; }

    // Validation créneau (tous les pros)
    if (_selectedSlot == null) {
      _snack('Veuillez sélectionner un créneau disponible', color: Colors.orange); return;
    }

    // Validation trajet (taxi uniquement)
    if (widget.isTaxi) {
      if (_adresseDepartCtrl.text.trim().isEmpty || _adresseArriveeCtrl.text.trim().isEmpty) {
        _snack('Veuillez indiquer l\'adresse de départ et d\'arrivée', color: Colors.orange); return;
      }
      if (_animauxTaxi.isEmpty) {
        _snack('Veuillez choisir au moins un animal à transporter', color: Colors.orange); return;
      }
    }

    // Validation prestation + lieu (photographe uniquement)
    if (widget.isPhotographe) {
      if (_selectedPrestation == null) {
        _snack('Veuillez choisir une prestation', color: Colors.orange); return;
      }
      if (_lieuPhoto == null) {
        _snack('Choisissez le lieu du shooting', color: Colors.orange); return;
      }
      if (_lieuPhoto == 'domicile' && _adresseDepartCtrl.text.trim().isEmpty) {
        _snack('Indiquez votre adresse pour le shooting à domicile', color: Colors.orange); return;
      }
    }

    // Pet-sitting : adresse de prise en charge obligatoire (promenade / visite).
    if (_gardeAvecAdresse && _adresseDomicileCtrl.text.trim().isEmpty) {
      _snack(_gardePromenade && !_gardeRecupDomicile
          ? 'Veuillez indiquer le lieu de rendez-vous'
          : "Veuillez indiquer l'adresse où récupérer l'animal", color: Colors.orange); return;
    }
    if (_gardeAvecAdresse && _gardeChezClient && _accesLogement == null) {
      _snack("Indiquez comment le pet-sitter accède au logement", color: Colors.orange); return;
    }
    if (_gardeAvecAdresse && _domicileLat == null) {
      final geo = await GeocodingHelper.geocode(_adresseDomicileCtrl.text.trim());
      _domicileLat = geo?.lat; _domicileLng = geo?.lng;
    }

    // Validation adresse domicile (santé/ostéo)
    if (_hasDomicileOption && _domicile && _domicileLat == null) {
      _snack('Veuillez indiquer et valider votre adresse', color: Colors.orange); return;
    }

    // Validation prestation (toiletteur)
    if (widget.isToilettage && _selectedPrestation == null) {
      _snack('Veuillez choisir une prestation', color: Colors.orange); return;
    }

    // Validation motif selon type
    if (widget.isPhotographe || widget.isToilettage) {
      // Motif dérivé de la prestation choisie — pas de saisie manuelle.
    } else if (widget.isPension) {
      if (_selectedMotif == null) {
        _snack('Veuillez choisir le motif du rendez-vous', color: Colors.orange); return;
      }
      if (_selectedMotif == 'autre' && _notesCtrl.text.trim().isEmpty) {
        _snack('Précisez le motif dans le champ "Autre"', color: Colors.orange); return;
      }
    } else if (widget.isVet) {
      if (_selectedVetMotif == null) {
        _snack('Veuillez choisir le motif de la consultation', color: Colors.orange); return;
      }
      if (_selectedVetMotif == 'autre' && _motifCtrl.text.trim().isEmpty) {
        _snack('Précisez le motif dans le champ "Autre"', color: Colors.orange); return;
      }
    } else if (_dureesMotifs.isNotEmpty) {
      // Pros avec motifs dynamiques
      if (_selectedMotifKey == null) {
        _snack('Veuillez choisir le type de prestation', color: Colors.orange); return;
      }
      if (_selectedMotifKey == 'autre' && _motifCtrl.text.trim().isEmpty) {
        _snack('Précisez le motif dans le champ "Autre"', color: Colors.orange); return;
      }
    } else {
      if (_motifCtrl.text.trim().isEmpty) {
        _snack('Veuillez indiquer le motif du rendez-vous', color: Colors.orange); return;
      }
    }

    setState(() => _saving = true);
    try {
      // Tous les pros : créneau sélectionné depuis creneaux_pro
      final slotDate = DateTime.parse(_selectedSlot!['date'] as String);
      final heureDebut = (_selectedSlot!['heure_debut'] as String).split(':');
      final dateHeure = DateTime(slotDate.year, slotDate.month, slotDate.day,
          int.parse(heureDebut[0]), int.parse(heureDebut[1])).toUtc();

      final String motif;
      if (widget.isPhotographe || widget.isToilettage) {
        motif = _selectedPrestation?['nom']?.toString() ?? '';
      } else if (widget.isPension) {
        motif = _selectedMotif == 'autre'
            ? _notesCtrl.text.trim()
            : _pensionMotifs.firstWhere((m) => m.$1 == _selectedMotif).$2;
      } else if (widget.isVet) {
        motif = _selectedVetMotif == 'autre'
            ? _motifCtrl.text.trim()
            : _vetMotifs.firstWhere((m) => m.$1 == _selectedVetMotif).$2;
      } else if (_selectedMotifKey != null && _selectedMotifKey != 'autre') {
        motif = _motifLabels[_selectedMotifKey] ?? _selectedMotifKey!;
      } else {
        motif = _motifCtrl.text.trim();
      }
      // Plusieurs animaux : détail par animal (motif + durée), motif combiné.
      final enPlus = _animauxEnPlus;
      final detailAnimaux = enPlus.isEmpty || _selectedAnimal == null ? null : [
        {
          'id': _selectedAnimal!['id']?.toString(), 'nom': _selectedAnimal!['nom']?.toString() ?? '',
          'motif': motif, 'motif_cle': _motifPrincipalCle, 'duree_minutes': _dureeAnimalPrincipal,
          if (widget.isToilettage && _selectedPrestation != null) ...{
            'prestation_id': _selectedPrestation!['id'], 'prix': _prixAffiche(_selectedPrestation!),
          },
        },
        for (final a in enPlus) () {
          final o = _optionAutre(a);
          final p = widget.isToilettage ? _prestations.where((x) => x['id'].toString() == o?.$1).firstOrNull : null;
          return {
            'id': a['id']?.toString(), 'nom': a['nom']?.toString() ?? '',
            'motif': o?.$2 ?? motif, 'motif_cle': o?.$1, 'duree_minutes': o?.$3 ?? 30,
            if (p != null) ...{
              'prestation_id': p['id'],
              'prix': prixPourAnimal(p, a['espece']?.toString() ?? '', poidsKg(a['poids'])),
            },
          };
        }(),
      ];
      final motifRdv = detailAnimaux == null ? motif : () {
        final parMotif = <String, List<String>>{};
        for (final d in detailAnimaux) {
          parMotif.putIfAbsent(d['motif'].toString(), () => []).add(d['nom'].toString());
        }
        return parMotif.length == 1 ? motif
            : parMotif.entries.map((e) => '${e.key} (${e.value.join(', ')})').join(' + ');
      }();

      // Géocodage des adresses de trajet (taxi) / lieu du shooting (photographe)
      // — uniquement en filet de sécurité si aucune suggestion Google Places
      // n'a été sélectionnée (lat/lng déjà résolus dans ce cas).
      if (widget.isTaxi) {
        if (_latDepart == null || _lngDepart == null) {
          try {
            final depart = await geo.locationFromAddress(_adresseDepartCtrl.text.trim());
            if (depart.isNotEmpty) { _latDepart = depart.first.latitude; _lngDepart = depart.first.longitude; }
          } catch (_) {}
        }
        if (_latArrivee == null || _lngArrivee == null) {
          try {
            final arrivee = await geo.locationFromAddress(_adresseArriveeCtrl.text.trim());
            if (arrivee.isNotEmpty) { _latArrivee = arrivee.first.latitude; _lngArrivee = arrivee.first.longitude; }
          } catch (_) {}
        }
      } else if (widget.isPhotographe && _lieuPhoto == 'domicile') {
        if (_latDepart == null || _lngDepart == null) {
          try {
            final lieu = await geo.locationFromAddress(_adresseDepartCtrl.text.trim());
            if (lieu.isNotEmpty) { _latDepart = lieu.first.latitude; _lngDepart = lieu.first.longitude; }
          } catch (_) {}
        }
      }

      final animalId = widget.isTaxi
          ? (_animauxTaxi.isNotEmpty ? _animauxTaxi.first['id']?.toString() : null)
          : _selectedAnimal?['id']?.toString();
      final dureeToSend = _selectedDuration;

      // Récurrence (garde uniquement) : une série hebdomadaire à partir du
      // créneau choisi, en ne retenant que les dates réellement disponibles
      // (créneaux du pro + absence de conflit avec un RDV existant).
      final occurrenceDates = <DateTime>[slotDate];
      // Pet-sitting : fréquence + horaires (heure portée par chaque passage).
      final gardePassagesTous = widget.isGarde
          ? _gardeOccurrences(slotDate, _selectedSlot!['heure_debut'] as String, dureeToSend)
          : const <DateTime>[];
      // Visite d'essai : un seul passage.
      final gardePassages = _selectedMotifKey == 'essai' ? gardePassagesTous.take(1).toList() : gardePassagesTous;
      final serieId = gardePassages.length > 1 ? _uuidV4() : null;
      if (widget.isGarde) {
        occurrenceDates
          ..clear()
          ..addAll(gardePassages);
      } else if (widget.isGarde && _recurrent) {
        for (var i = 1; i < _occurrences; i++) {
          final d = slotDate.add(Duration(days: 7 * i));
          if (_isDateSlotAvailable(d, (_selectedSlot!['heure_debut'] as String), dureeToSend)) {
            occurrenceDates.add(d);
          }
        }
      }

      final heureDebutStr = _selectedSlot!['heure_debut'] as String;
      // Pet-sitting et photographe : plusieurs animaux (même tarif pour la séance photo).
      final animauxGarde = (widget.isGarde || widget.isPhotographe || widget.isPension) && _animauxGarde.isNotEmpty ? _animauxGarde : null;
      final rows = occurrenceDates.map((d) {
        final hp = heureDebutStr.split(':');
        final dh = widget.isGarde
            ? d.toUtc()
            : DateTime(d.year, d.month, d.day, int.parse(hp[0]), int.parse(hp[1])).toUtc();
        return {
          'pro_uid':        widget.proUid,
          if ((widget.proProfileId ?? '').isNotEmpty) 'pro_profile_id': widget.proProfileId,
          'client_uid': uid,
          if (_resolveClientProfileId() != null) 'client_profile_id': _resolveClientProfileId(),
          if (animalId != null && animalId.isNotEmpty) 'animal_id': animalId,
          // Nom figé : le pro le voit même sans accès à la fiche de l'animal.
          if (animauxGarde != null) ...{
            'animal_nom_manuel': animauxGarde.map((a) => a['nom']?.toString() ?? '').where((n) => n.isNotEmpty).join(' + '),
            'animaux_ids': animauxGarde.map((a) => a['id']?.toString()).toList(),
          } else if (detailAnimaux != null) ...{
            'animal_nom_manuel': detailAnimaux.map((d) => d['nom'].toString()).where((n) => n.isNotEmpty).join(' + '),
            'animaux_ids': detailAnimaux.map((d) => d['id']).toList(),
            'animaux_detail': detailAnimaux,
            'nombre_animaux': detailAnimaux.length,
          } else if (!widget.isTaxi && _selectedAnimal?['nom'] != null) 'animal_nom_manuel': _selectedAnimal!['nom'].toString(),
          if (_avecSupplement) 'supplement_deplacement': _supplementDomicile,
          if (widget.isGarde) ...{
            if (_selectedMotifKey == 'essai') 'est_essai': true,
            if (serieId != null) 'serie_id': serieId,
            if (_gardeAvecAdresse && _gardeChezClient && _accesLogement != null) 'acces_logement': _accesLogement,
            if (_forfaitId != null) 'forfait_id': _forfaitId,
          },
          'date_heure': dh.toIso8601String(),
          'motif':      motifRdv,
          if (widget.isTaxi) ...{
            'adresse_depart': _adresseDepartCtrl.text.trim(),
            'adresse_arrivee': _adresseArriveeCtrl.text.trim(),
            'nombre_animaux': _animauxTaxi.length,
            'animaux_ids': _animauxTaxi.map((a) => a['id']).toList(),
            if (_latDepart != null) 'lat_depart': _latDepart,
            if (_lngDepart != null) 'lng_depart': _lngDepart,
            if (_latArrivee != null) 'lat_arrivee': _latArrivee,
            if (_lngArrivee != null) 'lng_arrivee': _lngArrivee,
          },
          if (widget.isPhotographe) ...{
            'prestation_id': _selectedPrestation?['id'],
            'lieu_type': _lieuPhoto,
            if (_lieuPhoto == 'domicile') ...{
              'adresse_depart': _adresseDepartCtrl.text.trim(),
              if (_latDepart != null) 'lat_depart': _latDepart,
              if (_lngDepart != null) 'lng_depart': _lngDepart,
            } else ...{
              // Lieu choisi par le photographe : le souhait du client reste indicatif.
              'lieu': _lieuSouhaitCtrl.text.trim().isEmpty ? 'Lieu proposé par le photographe' : 'Souhait : ${_lieuSouhaitCtrl.text.trim()}',
            },
          },
          if (widget.isToilettage) ...{
            'prestation_id': _selectedPrestation?['id'],
            if (_selectedPrestation != null) 'prix_calcule': detailAnimaux != null
                ? detailAnimaux.fold<double>(0, (s, d) => s + ((d['prix'] as num?)?.toDouble() ?? 0))
                : _prixAffiche(_selectedPrestation!),
            if (_selectedEmploye != null) 'employe_id': _selectedEmploye!['id'],
            if (_forfaitId != null) 'forfait_id': _forfaitId,
          },
          if ((_hasDomicileOption && _domicile) || _gardeAvecAdresse) ...{
            'lieu': _adresseDomicileCtrl.text.trim(),
            if (_domicileLat != null) 'lieu_lat': _domicileLat,
            if (_domicileLng != null) 'lieu_lng': _domicileLng,
          },
          if ((widget.isPension || widget.isGarde) && _premiereVisite != null)
            'premiere_visite': _premiereVisite,
          if (widget.isToilettage && _consignesResa.values.any((v) => v.trim().isNotEmpty)) ...{
            'consignes': {for (final e in _consignesResa.entries) if (e.value.trim().isNotEmpty) e.key: e.value.trim()},
            'consignes_le': DateTime.now().toUtc().toIso8601String(),
          },
          if ((_notesCtrl.text.trim().isNotEmpty && (widget.isPension ? _selectedMotif != 'autre' : true)) ||
              (_gardeAvecAdresse && _gardeLieuNote.isNotEmpty))
            'notes_client': [if (_gardeAvecAdresse) _gardeLieuNote, _notesCtrl.text.trim()]
                .where((t) => t.isNotEmpty).join('\n'),
          'duree_minutes': dureeToSend,
          'statut': 'demande',
          if (_modeClinique && _selectedSlot?['praticien_profile_id'] != null)
            'instructeur_profile_id': _selectedSlot!['praticien_profile_id'],
          // « Peu importe » : posé sur le premier praticien libre, visible
          // dans l'agenda de tous jusqu'à validation (migration_rdv_praticien_indifferent.sql).
          if (_modeClinique && _choixPraticien == '*' && _praticiens.length > 1)
            'praticien_indifferent': true,
        };
      }).toList();

      // Pet-sitter : pas deux gardes / visites / promenades du même animal en même temps.
      if (widget.isGarde) {
        final conflit = await chevauchementGarde(widget.proProfileId, rows,
            (id) => _animauxGarde.firstWhere((a) => a['id']?.toString() == id, orElse: () => _selectedAnimal ?? const {})['nom']?.toString() ?? 'Votre animal');
        if (conflit != null) {
          if (mounted) setState(() => _saving = false);
          _snack(conflit, color: Colors.orange);
          return;
        }
      }
      try {
        await Supabase.instance.client.from('rdv').insert(rows);
      } on PostgrestException catch (e) {
        // migration_garde_demande_serie.sql / migration_rdv_animaux_detail.sql
        // pas encore passées : on envoie la demande sans les nouvelles colonnes
        // (l'accès reste dans les consignes, les animaux dans le nom affiché).
        final colonne = e.code == 'PGRST204' || e.message.contains('column');
        if (!colonne || !(widget.isGarde || detailAnimaux != null)) rethrow;
        await Supabase.instance.client.from('rdv').insert([
          for (final r in rows) Map<String, dynamic>.from(r)
            ..remove('serie_id')..remove('acces_logement')..remove('forfait_id')..remove('animaux_detail'),
        ]);
      }

      // Partage du carnet de santé avec le cabinet (consentement du
      // propriétaire, donné ici) — le pro retrouve l'animal dans « Mes patients ».
      if (_proposePartageCarnet && _partagerCarnet && animalId != null && animalId.isNotEmpty) {
        try {
          // Plusieurs animaux : le carnet de chacun est partagé.
          for (final idPartage in [animalId, ...enPlus.map((a) => a['id']?.toString()).whereType<String>()]) {
            await Supabase.instance.client.from('animal_access').upsert({
              'animal_id': idPartage,
              'pro_profile_id': widget.proProfileId,
              if (_resolveClientProfileId() != null) 'granted_by_profile_id': _resolveClientProfileId(),
              'permissions': widget.isVet
                  ? ['read_basic', 'read_health', 'write_health']
                  : ['read_basic', 'write_notes'],
              'statut': 'active',
              'granted_at': DateTime.now().toUtc().toIso8601String(),
            }, onConflict: 'animal_id,pro_profile_id');
          }
        } catch (e) {
          // Le RDV est bien demandé ; on prévient au lieu d'échouer en silence.
          debugPrint('Partage du carnet refusé : $e');
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Rendez-vous demandé, mais le carnet de santé n’a pas pu être partagé avec le cabinet. Vous pourrez le partager depuis la fiche de l’animal.'),
              duration: Duration(seconds: 6),
            ));
          }
        }
      }

      // Notification in-app (cloche) pour le pro
      try {
        final composedName = User_Info.nameElevage.isNotEmpty
            ? User_Info.nameElevage
            : '${User_Info.firstname} ${User_Info.lastname}'.trim();
        final clientName = (composedName.isNotEmpty && composedName != 'none' && composedName != 'none none')
            ? composedName
            : (FirebaseAuth.instance.currentUser?.displayName?.isNotEmpty == true
                ? FirebaseAuth.instance.currentUser!.displayName!
                : 'Un client');
        final dateStr = _formatDate(dateHeure.toLocal());
        final isSerie = rows.length > 1;
        await Supabase.instance.client.from('notifications').insert({
          'uid':   widget.proUid,
          'type':  'rdv_demande',
          'title': isSerie ? 'Nouvelle série de RDV récurrents' : 'Nouvelle demande de RDV',
          'body':  isSerie
              ? '$clientName souhaite ${rows.length} RDV récurrents à partir du $dateStr — motif : $motif'
              : '$clientName souhaite un RDV le $dateStr — motif : $motifRdv',
          if ((widget.proProfileId ?? '').isNotEmpty) 'profile_id': widget.proProfileId,
          'data':  <String, dynamic>{
            'client_uid': uid,
            if (_selectedAnimal != null) 'animal_nom': _selectedAnimal!['nom']?.toString() ?? '',
          },
          'read':  false,
        });

        // Push FCM via Cloud Function
        await FirebaseFunctions.instanceFor(region: 'europe-west1')
            .httpsCallable('notifyProNewRdv')
            .call({
              'proUid':     widget.proUid,
              'clientName': clientName,
              'dateStr':    dateStr,
              'motif':      motifRdv,
            });
      } catch (_) {}

      if (mounted) {
        if (widget.isGarde && rows.length > 1) {
          _snack('Demande envoyée : ${rows.length} passages.', color: widget.categoryColor);
        } else if (widget.isGarde && _recurrent && rows.length < _occurrences) {
          _snack('${rows.length}/$_occurrences RDV créés — certaines dates n\'étaient pas disponibles.',
              color: widget.categoryColor);
        } else if (rows.length > 1) {
          _snack('${rows.length} demandes de RDV envoyées !', color: widget.categoryColor);
        } else {
          _snack('Demande de RDV envoyée !', color: widget.categoryColor);
        }
        Navigator.pop(context, true);
      }
    } catch (e) {
      // Contrôle en base (clinique) : créneau pris entre-temps → message clair
      // et créneaux rechargés.
      final msg = e is PostgrestException ? e.message : e.toString();
      if (msg.contains("vient d'être pris") || msg.contains('Plus de salle')) {
        await _loadAvailableSlots();
        if (mounted) {
          setState(() => _selectedSlot = null);
          _snack(msg, color: Colors.orange);
        }
      } else if (mounted) {
        _snack('Erreur : $e', color: Colors.red);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Garde-journée : crée une ligne `rdv` (motif « Garde journée ») par jour
  /// disponible de la plage [_gardeDebut, _gardeFin].
  Future<void> _submitGardeJournee(String uid) async {
    if (_gardeDebut == null || _gardeFin == null) {
      _snack('Choisissez les dates de garde', color: Colors.orange); return;
    }
    final okDays = _gardeJourDays.where((e) => e.ok).map((e) => e.day).toList();
    if (okDays.isEmpty) {
      _snack('Aucune date disponible sur cette période', color: Colors.orange); return;
    }
    final animalId = _selectedAnimal?['id']?.toString();

    setState(() => _saving = true);
    try {
      final rows = okDays.map((d) {
        final dh = DateTime(d.year, d.month, d.day, 9, 0).toUtc();
        return {
          'pro_uid': widget.proUid,
          if ((widget.proProfileId ?? '').isNotEmpty) 'pro_profile_id': widget.proProfileId,
          'client_uid': uid,
          if (_resolveClientProfileId() != null) 'client_profile_id': _resolveClientProfileId(),
          if (animalId != null && animalId.isNotEmpty) 'animal_id': animalId,
          if (_animauxGarde.length > 1) 'animaux_ids': [for (final a in _animauxGarde) a['id']?.toString()],
          'date_heure': dh.toIso8601String(),
          'motif': 'Garde journée',
          if (_premiereVisite != null) 'premiere_visite': _premiereVisite,
          if (_notesCtrl.text.trim().isNotEmpty) 'notes_client': _notesCtrl.text.trim(),
          'duree_minutes': 480,
          'statut': 'demande',
        };
      }).toList();

      // Pet-sitter : pas deux gardes / visites / promenades du même animal en même temps.
      if (widget.isGarde) {
        final conflit = await chevauchementGarde(widget.proProfileId, rows,
            (id) => _animauxGarde.firstWhere((a) => a['id']?.toString() == id, orElse: () => _selectedAnimal ?? const {})['nom']?.toString() ?? 'Votre animal');
        if (conflit != null) {
          if (mounted) setState(() => _saving = false);
          _snack(conflit, color: Colors.orange);
          return;
        }
      }
      await Supabase.instance.client.from('rdv').insert(rows);

      try {
        final composedName = User_Info.nameElevage.isNotEmpty
            ? User_Info.nameElevage
            : '${User_Info.firstname} ${User_Info.lastname}'.trim();
        final clientName = (composedName.isNotEmpty && composedName != 'none' && composedName != 'none none')
            ? composedName
            : (FirebaseAuth.instance.currentUser?.displayName?.isNotEmpty == true
                ? FirebaseAuth.instance.currentUser!.displayName!
                : 'Un client');
        final duStr = _formatDate(okDays.first);
        final auStr = _formatDate(okDays.last);
        await Supabase.instance.client.from('notifications').insert({
          'uid': widget.proUid,
          'type': 'rdv_demande',
          'title': 'Nouvelle demande de garde',
          'body': okDays.length > 1
              ? '$clientName souhaite une garde du $duStr au $auStr (${okDays.length} jours)'
              : '$clientName souhaite une garde le $duStr',
          if ((widget.proProfileId ?? '').isNotEmpty) 'profile_id': widget.proProfileId,
          'data': <String, dynamic>{
            'client_uid': uid,
            if (_selectedAnimal != null) 'animal_nom': _selectedAnimal!['nom']?.toString() ?? '',
          },
          'read': false,
        });
        await FirebaseFunctions.instanceFor(region: 'europe-west1')
            .httpsCallable('notifyProNewRdv')
            .call({
              'proUid': widget.proUid,
              'clientName': clientName,
              'dateStr': duStr,
              'motif': 'Garde journée',
            });
      } catch (_) {}

      if (mounted) {
        _snack(
          okDays.length == _gardeJourDays.length
              ? 'Demande de garde envoyée !'
              : '${okDays.length} jour(s) demandé(s) — dates complètes ignorées.',
          color: widget.categoryColor,
        );
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) _snack('Erreur : $e', color: Colors.red);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String msg, {Color color = Colors.black87}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(fontFamily: 'Galey')),
      backgroundColor: color,
      behavior: SnackBarBehavior.floating,
    ));
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: widget.categoryColor,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text('Prendre un RDV',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
      ),
      body: _loadingData
          ? Center(child: CircularProgressIndicator(color: widget.categoryColor))
          : widget.isVet
          ? _buildVetForm()
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildProBanner(),
                  const SizedBox(height: 20),
                  if (widget.isTaxi) ...[
                    _buildTaxiTrajetSection(),
                    const SizedBox(height: 20),
                  ],
                  ..._buildMotifSection(),
                  const SizedBox(height: 20),
                  // Plusieurs animaux : la durée en dépend, donc avant les créneaux.
                  if (_multiAnimaux || widget.isGarde) ...[
                    _buildAnimalSection(),
                    const SizedBox(height: 20),
                  ],
                  if (widget.isPhotographe) ...[
                    _buildPhotographeLieuSection(),
                    const SizedBox(height: 20),
                  ],
                  if (_hasDomicileOption) ...[
                    _buildDomicileLieuSection(),
                    const SizedBox(height: 20),
                  ],
                  if (_gardeAvecAdresse) ...[
                    _buildGardeAdresseSection(),
                    const SizedBox(height: 20),
                    if (_gardeChezClient) ...[
                      _buildAccesLogementSection(),
                      const SizedBox(height: 20),
                    ],
                  ],
                  if (_isGardeJournee)
                    ..._buildGardeJourneeDates()
                  else ...[
                    ..._buildSlotPicker(),
                    if (widget.isGarde && _selectedSlot != null) ...[
                      const SizedBox(height: 20),
                      _buildFrequenceGardeSection(),
                    ],
                  ],
                  const SizedBox(height: 20),
                  if (!_multiAnimaux && !widget.isGarde) ...[
                    _buildAnimalSection(),
                    const SizedBox(height: 20),
                  ],
                  _buildNotesSection(),
                  const SizedBox(height: 32),
                  _buildSubmitButton(),
                  const SizedBox(height: 8),
                  Center(child: Text(
                    widget.isPension
                        ? 'La pension vous confirmera l\'heure exacte de votre RDV.'
                        : widget.isVet
                            ? 'Le vétérinaire confirmera votre rendez-vous.'
                            : widget.isAssociation
                                ? 'L\'association confirmera votre rendez-vous de visite.'
                                : 'Le professionnel confirmera votre rendez-vous.',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500),
                    textAlign: TextAlign.center,
                  )),
                  const SizedBox(height: 32),
                ],
              ),
            ),
    );
  }

  // ── Formulaire vétérinaire (briques communes rdv_form_widgets.dart) ─────────

  void _choisirVetMotif(String key) => setState(() {
    _selectedVetMotif = key;
    if (_dureesMotifs.containsKey(key)) _selectedVetDuration = _dureesMotifs[key]!;
    if (key != 'autre') _motifCtrl.clear();
    _selectedSlot = null; // recalcul des créneaux selon la durée du motif
  });

  String _emojiEspece(String? espece) {
    final e = (espece ?? '').toLowerCase();
    if (e.contains('chien')) return '🐶';
    if (e.contains('chat')) return '🐱';
    if (e.contains('cheval') || e.contains('poney') || e.contains('âne') || e == 'ane') return '🐴';
    if (e.contains('lapin')) return '🐰';
    if (e.contains('oiseau')) return '🐦';
    return '🐾';
  }

  Widget _vignetteAnimal(Map<String, dynamic> a) {
    final url = a['photo_url'] as String? ?? '';
    final emoji = Center(child: Text(_emojiEspece(a['espece']?.toString()), style: const TextStyle(fontSize: 18)));
    return Container(
      width: 38, height: 38,
      decoration: BoxDecoration(color: widget.categoryColor.withValues(alpha: 0.08), shape: BoxShape.circle),
      clipBehavior: Clip.antiAlias,
      child: url.isNotEmpty
          ? Image.network(url, fit: BoxFit.cover, errorBuilder: (_, __, ___) => emoji)
          : emoji,
    );
  }

  /// Vétérinaire du créneau choisi (« Peu importe » → premier libre).
  String? _nomPraticienDuCreneau(Map<String, dynamic>? slot) {
    if (slot == null || _praticiens.length < 2) return null;
    final pid = slot['praticien_profile_id'] as String?;
    for (final p in _praticiens) {
      if ((p.id ?? '') == (pid ?? '')) return p.nom;
    }
    return null;
  }

  Widget _buildVetForm() {
    final c = widget.categoryColor;
    final slotsByDate = _smartSlotsByDate;
    final dates = slotsByDate.keys.toList()..sort();
    final dateSel = dates.contains(_selectedDateKey) ? _selectedDateKey : null;
    final slotsJour = dateSel == null ? const <Map<String, dynamic>>[] : (slotsByDate[dateSel] ?? const []);
    final heureSel = (_selectedSlot != null && _selectedSlot!['date'] == dateSel)
        ? (_selectedSlot!['heure_debut'] as String).substring(0, 5) : null;
    final choixPraticien = _praticiens.length > 1 && _choixPraticienPermis;
    var etape = 0;

    final motifLabel = _vetMotifs.where((m) => m.$1 == _selectedVetMotif).map((m) => m.$2).firstOrNull;
    final motifRecap = _selectedVetMotif == 'autre' && _motifCtrl.text.trim().isNotEmpty
        ? _motifCtrl.text.trim() : (motifLabel ?? '');
    final praticienNom = _nomPraticienDuCreneau(_selectedSlot);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _buildProBanner(),
          const SizedBox(height: 24),

          RdvSection(
            etape: ++etape, titre: 'Motif du rendez-vous', color: c,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              RdvChoiceGrid(
                color: c,
                selected: _selectedVetMotif,
                onSelect: _choisirVetMotif,
                options: [
                  for (final m in _vetMotifs) RdvOption(
                    key: m.$1, label: m.$2, icon: m.$3,
                    description: _vetMotifDescriptions[m.$1],
                    badge: m.$1 == 'autre' || !_dureesMotifs.containsKey(m.$1)
                        ? null : _durationLabel(_dureesMotifs[m.$1]!),
                  ),
                ],
              ),
              if (_selectedVetMotif == 'autre') ...[
                const SizedBox(height: 10),
                RdvTextArea(controller: _motifCtrl, color: c, minLines: 2,
                    hint: 'Précisez le motif de la consultation…'),
              ],
              const SizedBox(height: 16),
              const Text('Est-ce votre première visite ?', style: TextStyle(fontFamily: 'Galey',
                  fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF6F767B))),
              const SizedBox(height: 8),
              RdvSegmented<bool>(
                color: c,
                selected: _premiereVisite,
                onSelect: (v) => setState(() => _premiereVisite = v),
                options: const [(true, 'Première visite'), (false, 'Déjà patient·e')],
              ),
            ]),
          ),

          if (choixPraticien) ...[
            const SizedBox(height: 26),
            RdvSection(
              etape: ++etape, titre: 'Vétérinaire', color: c,
              sousTitre: 'Choisissez votre praticien, ou laissez-nous proposer le premier disponible.',
              child: RdvIntervenantList(
                color: c,
                selected: _choixPraticien,
                onSelect: (id) => setState(() { _choixPraticien = id; _selectedSlot = null; }),
                intervenants: [
                  const RdvIntervenant(id: '*', nom: 'Peu importe', sousTitre: 'Créneaux de tous les vétérinaires'),
                  for (final p in _praticiens) RdvIntervenant(id: p.id ?? '', nom: p.nom, photoUrl: p.photo),
                ],
              ),
            ),
          ],

          const SizedBox(height: 26),
          RdvSection(
            etape: ++etape, titre: 'Votre animal', color: c,
            child: _animaux.isEmpty
                ? Text('Aucun animal enregistré dans votre profil.',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade500))
                : RdvSelectField(
                    placeholder: _multiAnimaux ? 'Choisir un ou plusieurs animaux' : 'Choisir un animal',
                    leading: _selectedAnimal == null
                        ? Container(width: 38, height: 38,
                            decoration: BoxDecoration(color: c.withValues(alpha: 0.08), shape: BoxShape.circle),
                            child: Icon(Icons.pets_outlined, size: 18, color: c))
                        : _vignetteAnimal(_selectedAnimal!),
                    titre: _selectedAnimal == null ? null : _nomsAnimauxChoisis,
                    sousTitre: _selectedAnimal == null ? null
                        : _animauxEnPlus.isNotEmpty ? '${_animauxEnPlus.length + 1} animaux'
                        : [_selectedAnimal!['espece'], _selectedAnimal!['race']]
                            .where((v) => (v?.toString() ?? '').isNotEmpty).join(' · '),
                    onTap: _choisirAnimaux,
                  ),
          ),
          _buildAutresAnimaux(),
          if (_proposePartageCarnet && _selectedAnimal != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
              decoration: BoxDecoration(
                color: c.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.withValues(alpha: 0.18)),
              ),
              child: Row(children: [
                Icon(Icons.health_and_safety_outlined, size: 20, color: c),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_animauxEnPlus.isNotEmpty
                          ? 'Partager le carnet de santé de ces ${_animauxEnPlus.length + 1} animaux'
                          : 'Partager le carnet de santé de ${_selectedAnimal!['nom'] ?? 'mon animal'}',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF1E2025))),
                  const Text('Vaccins, traitements, antécédents — révocable à tout moment depuis sa fiche.',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Color(0xFF6F767B))),
                ])),
                Switch(value: _partagerCarnet, activeThumbColor: c,
                    onChanged: (v) => setState(() => _partagerCarnet = v)),
              ]),
            ),
          ],

          const SizedBox(height: 26),
          RdvSection(
            etape: ++etape, titre: 'Date et horaire', color: c,
            sousTitre: 'Durée estimée : ${_durationLabel(_selectedDuration)}',
            child: dates.isEmpty
                ? Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE4E7E2))),
                    child: Column(children: [
                      Icon(Icons.event_busy_outlined, size: 30, color: Colors.grey.shade300),
                      const SizedBox(height: 8),
                      Text('Aucun créneau disponible pour le moment',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade600)),
                      const SizedBox(height: 2),
                      Text('Contactez directement la clinique.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade400)),
                    ]),
                  )
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    RdvDateStrip(
                      color: c,
                      dates: dates,
                      selected: dateSel,
                      disponible: (d) => (slotsByDate[d] ?? const []).isNotEmpty,
                      onSelect: (d) => setState(() { _selectedDateKey = d; _selectedSlot = null; }),
                    ),
                    const SizedBox(height: 14),
                    if (dateSel == null)
                      Text('Sélectionnez une date pour voir les horaires disponibles.',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade500))
                    else ...[
                      Text(_formatDateLong(DateTime.parse(dateSel)),
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5,
                              fontWeight: FontWeight.w700, color: Color(0xFF1E2025))),
                      const SizedBox(height: 10),
                      if (slotsJour.isEmpty)
                        Text('Plus de créneau libre ce jour pour cette durée.',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.orange.shade700))
                      else
                        RdvTimeGrid(
                          color: c,
                          horaires: [for (final s in slotsJour) (s['heure_debut'] as String).substring(0, 5)],
                          selected: heureSel,
                          onSelect: (h) => setState(() => _selectedSlot = slotsJour.firstWhere(
                              (s) => (s['heure_debut'] as String).startsWith(h))),
                        ),
                    ],
                  ]),
          ),

          const SizedBox(height: 26),
          RdvSection(
            etape: ++etape, titre: 'Informations complémentaires', color: c,
            sousTitre: 'Facultatif — symptômes, contexte, traitement en cours…',
            child: RdvTextArea(controller: _notesCtrl, color: c,
                hint: 'Ex. : il se gratte l\'oreille gauche depuis 3 jours'),
          ),

          const SizedBox(height: 26),
          if (_selectedVetMotif != null && _selectedSlot != null) ...[
            RdvRecap(color: c, lignes: [
              (Icons.medical_services_outlined, 'Motif',
                  '$motifRecap${_premiereVisite == true ? ' · première visite' : ''}'),
              if (praticienNom != null) (Icons.person_outline, 'Vétérinaire', praticienNom),
              if (_selectedAnimal != null) (Icons.pets_outlined, 'Animal', _selectedAnimal!['nom']?.toString() ?? ''),
              (Icons.event_outlined, 'Date',
                  '${_formatDateLong(DateTime.parse(_selectedSlot!['date'] as String))} à '
                  '${(_selectedSlot!['heure_debut'] as String).substring(0, 5)}'),
              (Icons.schedule_outlined, 'Durée', _durationLabel(_selectedDuration)),
            ]),
            const SizedBox(height: 16),
          ],
          _lignePaiement(),
          RdvPrimaryButton(
            label: 'Confirmer le rendez-vous',
            color: c,
            loading: _saving,
            onPressed: _submit,
          ),
          const SizedBox(height: 10),
          Center(child: Text('Le vétérinaire confirmera votre rendez-vous.',
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500))),
        ]),
      )),
    );
  }

  Widget _buildProBanner() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(
      color: widget.categoryColor.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: widget.categoryColor.withValues(alpha: 0.3)),
    ),
    child: Row(children: [
      Icon(widget.isPension ? Icons.home_work_outlined
          : widget.isVet ? Icons.medical_services_outlined
          : widget.isAssociation ? Icons.favorite_border
          : Icons.person_outlined,
          color: widget.categoryColor, size: 20),
      const SizedBox(width: 10),
      Expanded(child: Text(widget.proName,
          style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
              fontSize: 15, color: widget.categoryColor))),
    ]),
  );

  // ── Motif section (varie selon type de pro) ──────────────────────────────────

  List<Widget> _buildMotifSection() {
    if (widget.isPension) return _buildPensionMotif();
    if (widget.isVet) return [..._buildVetMotif(), ..._buildChoixPraticien()];
    if (widget.isPhotographe || widget.isToilettage) return _buildPrestationSection();
    // Pour les autres pros : motifs dynamiques si configurés, sinon champ libre
    return _buildDynamicMotif();
  }

  /// Prix affiché pour une prestation dans la liste : résolu selon
  /// l'espèce/poids de l'animal sélectionné pour le toiletteur (grille de
  /// prix), prix fixe pour le photographe.
  double _prixAffiche(Map<String, dynamic> p) {
    if (widget.isToilettage) {
      final espece = _selectedAnimal?['espece']?.toString() ?? '';
      final poids = poidsKg(_selectedAnimal?['poids']);
      return prixPourAnimal(p, espece, poids);
    }
    return (p['prix'] as num?)?.toDouble() ?? 0;
  }

  // ── Sélection de prestation (photographe / toiletteur) — remplace le
  // motif dynamique.
  List<Widget> _buildPrestationSection() {
    if (_prestations.isEmpty) {
      return [
        _sectionTitle('Prestation'),
        const SizedBox(height: 8),
        Text('Ce professionnel n\'a pas encore configuré de prestations.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade600)),
      ];
    }
    return [
      _sectionTitle('Prestation *'),
      if (widget.isPhotographe) ...[
        const SizedBox(height: 4),
        Text('Même tarif quel que soit le nombre d\'animaux : le forfait comprend un nombre de photos, '
            'les photos supplémentaires se choisissent ensuite dans votre galerie.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600)),
      ],
      if (widget.isToilettage && _selectedAnimal == null) ...[
        const SizedBox(height: 4),
        Text('Sélectionnez d\'abord l\'animal ci-dessous pour voir le prix exact.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
      ],
      const SizedBox(height: 8),
      ..._prestations.map((p) {
        final selected = _selectedPrestation?['id'] == p['id'];
        return GestureDetector(
          onTap: () => setState(() => _selectedPrestation = p),
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: selected ? widget.categoryColor.withValues(alpha: 0.1) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: selected ? widget.categoryColor : Colors.grey.shade200),
            ),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p['nom']?.toString() ?? '', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14)),
                const SizedBox(height: 2),
                Text('${p['duree_minutes']} min'
                    '${p['nb_photos'] != null ? ' · ${p['nb_photos']} photos incluses' : ''}'
                    '${p['delai_livraison_jours'] != null ? ' · livraison ${p['delai_livraison_jours']}j' : ''}',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
                if (widget.isPhotographe && ((p['prix_photo_supp'] as num?) ?? 0) > 0)
                  Text('Puis ${((p['prix_photo_supp'] as num).toDouble()).toStringAsFixed(0)} € par photo supplémentaire choisie',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
              ])),
              Text('${_prixAffiche(p).toStringAsFixed(0)} €',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14, color: widget.categoryColor)),
            ]),
          ),
        );
      }),
      if (widget.isToilettage) ..._buildCartesToilettage(),
      if (widget.isToilettage && _employesToilettage.length > 1) ...[
        const SizedBox(height: 16),
        _sectionTitle('Intervenant'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: _employesToilettage.map((e) {
          final selected = _selectedEmploye?['id'] == e['id'];
          final nom = '${e['prenom'] ?? ''} ${e['nom'] ?? ''}'.trim();
          return ChoiceChip(
            label: Text(nom.isEmpty ? 'Employé' : nom, style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
            selected: selected,
            selectedColor: widget.categoryColor.withValues(alpha: 0.15),
            onSelected: (_) => setState(() => _selectedEmploye = selected ? null : e),
          );
        }).toList()),
      ],
    ];
  }

  // ── Slot picker (commun à tous les pros) ─────────────────────────────────────

  List<Widget> _buildSlotPicker() => [
    _sectionTitle('Choisir un créneau *'),
    const SizedBox(height: 10),
    _buildSlotSelector(),
  ];

  // ── Garde-journée : plage de dates + capacité par jour ──────────────────────

  /// Jours (début exclu du calcul d'indispo si complet) entre _gardeDebut et
  /// _gardeFin, avec pour chacun sa disponibilité.
  List<({DateTime day, bool ok})> get _gardeJourDays {
    if (_gardeDebut == null || _gardeFin == null) return [];
    final out = <({DateTime day, bool ok})>[];
    var d = DateTime(_gardeDebut!.year, _gardeDebut!.month, _gardeDebut!.day);
    final end = DateTime(_gardeFin!.year, _gardeFin!.month, _gardeFin!.day);
    while (!d.isAfter(end)) {
      final key = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      final hasSlot = _availableSlots.any((s) => s['date'] == key && _slotForJournee(s));
      // Places comptées en animaux : ceux déjà gardés + ceux de la demande.
      final ok = hasSlot && _gardeJourneeCount(d) + _nbAnimauxGarde <= _dayCapacity(key);
      out.add((day: d, ok: ok));
      d = d.add(const Duration(days: 1));
    }
    return out;
  }

  Future<void> _pickGardeDate(bool isStart) async {
    final now = DateTime.now();
    final first = now;
    final picked = await showDatePicker(
      context: context,
      initialDate: isStart
          ? (_gardeDebut ?? now.add(const Duration(days: 1)))
          : (_gardeFin ?? _gardeDebut ?? now.add(const Duration(days: 1))),
      firstDate: first,
      lastDate: now.add(const Duration(days: 120)),
      builder: (c, child) => Theme(
        data: Theme.of(c).copyWith(colorScheme: ColorScheme.light(primary: widget.categoryColor)),
        child: child!,
      ),
    );
    if (picked == null) return;
    setState(() {
      if (isStart) {
        _gardeDebut = picked;
        if (_gardeFin == null || _gardeFin!.isBefore(picked)) _gardeFin = picked;
      } else {
        _gardeFin = picked.isBefore(_gardeDebut ?? picked) ? _gardeDebut : picked;
      }
    });
  }

  List<Widget> _buildGardeJourneeDates() {
    final days = _gardeJourDays;
    final indispo = days.where((e) => !e.ok).toList();
    Widget dateCard(String label, DateTime? d, bool isStart) => Expanded(
      child: GestureDetector(
        onTap: () => _pickGardeDate(isStart),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE4E7E2)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey)),
            const SizedBox(height: 4),
            Text(d == null ? 'Choisir' : _formatDate(d),
                style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
          ]),
        ),
      ),
    );
    return [
      _sectionTitle('Dates de garde *'),
      const SizedBox(height: 10),
      Row(children: [
        dateCard('Du', _gardeDebut, true),
        const SizedBox(width: 10),
        dateCard('Au', _gardeFin, false),
      ]),
      if (days.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(
          indispo.isEmpty
              ? '${days.length} jour${days.length > 1 ? 's' : ''} de garde — toutes les dates sont disponibles.'
              : '${indispo.length} date(s) complète(s) ou fermée(s) seront ignorées : '
                  '${indispo.map((e) => _formatDate(e.day)).join(', ')}.',
          style: TextStyle(fontFamily: 'Galey', fontSize: 12,
              color: indispo.isEmpty ? Colors.grey.shade600 : Colors.orange.shade800),
        ),
      ],
    ];
  }

  // ── Pension motif ─────────────────────────────────────────────────────────────

  List<Widget> _buildPensionMotif() => [
    _sectionTitle('Motif du rendez-vous *'),
    const SizedBox(height: 10),
    Wrap(
      spacing: 8, runSpacing: 8,
      children: _pensionMotifs.map((m) {
        final sel = _selectedMotif == m.$1;
        return GestureDetector(
          onTap: () => setState(() {
            _selectedMotif = m.$1;
            if (m.$1 != 'autre') _notesCtrl.clear();
            _selectedSlot = null; // recalcul des créneaux selon durée du motif
          }),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: sel ? widget.categoryColor : Colors.white,
              border: Border.all(color: sel ? widget.categoryColor : const Color(0xFFE4E7E2)),
              borderRadius: BorderRadius.circular(22),
              boxShadow: sel ? [BoxShadow(color: widget.categoryColor.withValues(alpha: 0.2),
                  blurRadius: 6, offset: const Offset(0, 2))] : [],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(m.$3, size: 16, color: sel ? Colors.white : Colors.grey.shade500),
              const SizedBox(width: 6),
              Text(m.$2, style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: sel ? Colors.white : const Color(0xFF1E2025))),
            ]),
          ),
        );
      }).toList(),
    ),
    if (_selectedMotif == 'autre') ...[
      const SizedBox(height: 10),
      TextField(
        controller: _notesCtrl,
        maxLines: 2,
        style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
        decoration: _inputDecoration('Précisez le motif…'),
      ),
    ],
    const SizedBox(height: 20),

    // Première visite
    _sectionTitle('Avez-vous déjà visité cette pension ?'),
    const SizedBox(height: 10),
    Row(children: [
      for (final v in [(true, 'Première visite'), (false, 'Déjà venu·e')]) ...[
        GestureDetector(
          onTap: () => setState(() => _premiereVisite = v.$1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: _premiereVisite == v.$1 ? widget.categoryColor : Colors.white,
              border: Border.all(color: _premiereVisite == v.$1
                  ? widget.categoryColor : const Color(0xFFE4E7E2)),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Text(v.$2, style: TextStyle(
                fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600,
                color: _premiereVisite == v.$1 ? Colors.white : const Color(0xFF1E2025))),
          ),
        ),
        const SizedBox(width: 8),
      ],
    ]),
    const SizedBox(height: 20),

  ];

  Widget _buildSlotSelector() {
    final dates = _availableDates;
    if (dates.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white, borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE4E7E2)),
        ),
        child: Center(child: Column(children: [
          Icon(Icons.event_busy_outlined, size: 36, color: Colors.grey.shade300),
          const SizedBox(height: 8),
          Text('Aucun créneau disponible pour le moment',
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade500)),
          const SizedBox(height: 4),
          Text('Contactez le professionnel pour plus d\'informations',
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade400)),
        ])),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Horizontal date chips
        SizedBox(
          height: 68,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: dates.length,
            itemBuilder: (_, i) {
              final dateStr = dates[i];
              final date = DateTime.tryParse(dateStr);
              if (date == null) return const SizedBox.shrink();
              final sel = _selectedDateKey == dateStr;
              final slotsCount = _smartSlotsByDate[dateStr]?.length ?? 0;
              return GestureDetector(
                onTap: () => setState(() {
                  _selectedDateKey = dateStr;
                  _selectedSlot = null;
                }),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: sel ? widget.categoryColor : Colors.white,
                    border: Border.all(color: sel ? widget.categoryColor : const Color(0xFFE4E7E2)),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: sel ? [BoxShadow(color: widget.categoryColor.withValues(alpha: 0.2),
                        blurRadius: 6, offset: const Offset(0, 2))] : [],
                  ),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(_weekdayShort(date),
                        style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                            color: sel ? Colors.white.withValues(alpha: 0.8) : Colors.grey.shade500)),
                    Text('${date.day}/${date.month}',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: sel ? Colors.white : const Color(0xFF1E2025))),
                    Text('$slotsCount crén.',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 10,
                            color: sel ? Colors.white.withValues(alpha: 0.7) : Colors.grey.shade400)),
                  ]),
                ),
              );
            },
          ),
        ),

        // Slots for selected date
        if (_selectedDateKey != null) ...[
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: Text(_formatDateLong(DateTime.parse(_selectedDateKey!)),
                style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                    fontSize: 13, color: Color(0xFF1E2025)))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: widget.categoryColor.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text('⏱ ${_durationLabel(_selectedDuration)}',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                      fontWeight: FontWeight.w600, color: widget.categoryColor)),
            ),
          ]),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8, runSpacing: 8,
            children: (_smartSlotsByDate[_selectedDateKey!] ?? []).map((slot) {
              final sel = _selectedSlot != null &&
                  _selectedSlot!['date'] == slot['date'] &&
                  _selectedSlot!['heure_debut'] == slot['heure_debut'];
              final debut = (slot['heure_debut'] as String).substring(0, 5);
              return GestureDetector(
                onTap: () => setState(() => _selectedSlot = slot),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: sel ? widget.categoryColor : Colors.white,
                    border: Border.all(color: sel ? widget.categoryColor : const Color(0xFFE4E7E2)),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: sel ? [BoxShadow(color: widget.categoryColor.withValues(alpha: 0.2),
                        blurRadius: 6, offset: const Offset(0, 2))] : [],
                  ),
                  child: Text(debut,
                      style: TextStyle(fontFamily: 'Galey', fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: sel ? Colors.white : const Color(0xFF1E2025))),
                ),
              );
            }).toList(),
          ),
          if ((_smartSlotsByDate[_selectedDateKey!] ?? []).isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Aucun créneau disponible pour cette durée (${_durationLabel(_selectedDuration)}) ce jour.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.orange.shade700),
              ),
            ),
        ] else ...[
          const SizedBox(height: 10),
          Text('Sélectionnez une date pour voir les créneaux disponibles',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade400)),
        ],
      ],
    );
  }

  // ── Vet motif ─────────────────────────────────────────────────────────────────

  List<Widget> _buildChoixPraticien() => [
    if (_praticiens.length > 1 && _choixPraticienPermis) ...[
      const SizedBox(height: 18),
      _sectionTitle('Vétérinaire'),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final c in [(id: '*', nom: 'Peu importe'), for (final p in _praticiens) (id: p.id ?? '', nom: p.nom)])
          ChoiceChip(
            label: Text(c.nom, style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _choixPraticien == c.id ? Colors.white : const Color(0xFF1E2025))),
            selected: _choixPraticien == c.id,
            selectedColor: widget.categoryColor,
            backgroundColor: Colors.white,
            onSelected: (_) => setState(() { _choixPraticien = c.id; _selectedSlot = null; }),
          ),
      ]),
    ],
  ];

  List<Widget> _buildVetMotif() => [
    _sectionTitle('Motif de la consultation *'),
    const SizedBox(height: 10),
    Wrap(
      spacing: 8, runSpacing: 8,
      children: _vetMotifs.map((m) {
        final sel = _selectedVetMotif == m.$1;
        return GestureDetector(
          onTap: () => setState(() {
            _selectedVetMotif = m.$1;
            // Auto-remplir la durée depuis la config du pro
            if (_dureesMotifs.containsKey(m.$1)) {
              _selectedVetDuration = _dureesMotifs[m.$1]!;
            }
            if (m.$1 != 'autre') _motifCtrl.clear();
            _selectedSlot = null; // recalcul des créneaux
          }),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: sel ? widget.categoryColor : Colors.white,
              border: Border.all(color: sel ? widget.categoryColor : const Color(0xFFE4E7E2)),
              borderRadius: BorderRadius.circular(22),
              boxShadow: sel ? [BoxShadow(color: widget.categoryColor.withValues(alpha: 0.2),
                  blurRadius: 6, offset: const Offset(0, 2))] : [],
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(m.$3, size: 16, color: sel ? Colors.white : Colors.grey.shade500),
              const SizedBox(width: 6),
              Text(m.$2, style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: sel ? Colors.white : const Color(0xFF1E2025))),
            ]),
          ),
        );
      }).toList(),
    ),
    if (_selectedVetMotif == 'autre') ...[
      const SizedBox(height: 10),
      TextField(
        controller: _motifCtrl,
        maxLines: 2,
        style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
        decoration: _inputDecoration('Précisez le motif de la consultation…'),
      ),
    ],
    const SizedBox(height: 20),
    _sectionTitle('Première visite ?'),
    const SizedBox(height: 10),
    Row(children: [
      for (final v in [(true, 'Première visite'), (false, 'Déjà patient·e')]) ...[
        GestureDetector(
          onTap: () => setState(() => _premiereVisite = v.$1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: _premiereVisite == v.$1 ? widget.categoryColor : Colors.white,
              border: Border.all(color: _premiereVisite == v.$1
                  ? widget.categoryColor : const Color(0xFFE4E7E2)),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Text(v.$2, style: TextStyle(
                fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600,
                color: _premiereVisite == v.$1 ? Colors.white : const Color(0xFF1E2025))),
          ),
        ),
        const SizedBox(width: 8),
      ],
    ]),
  ];

  // ── Motifs dynamiques (tous pros hors vet/pension) ───────────────────────────

  List<Widget> _buildDynamicMotif() {
    if (_dureesMotifs.isEmpty) return _buildStandardMotif();
    String jourEssai() {
      final d = DateTime.tryParse(_essaiDate ?? '')?.toLocal();
      return d == null ? '' : ' du ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
    }
    Widget bandeau(String t, Color fond) => Container(
          width: double.infinity, margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(color: fond, borderRadius: BorderRadius.circular(10)),
          child: Text(t, style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Color(0xFF4B5563))));
    if (_essaiBloque) {
      return [
        _sectionTitle('Type de prestation *'),
        _essaiEtat == 'non_concluant'
            ? bandeau("Le pet-sitter n'a pas validé la visite d'essai${jourEssai()}.${(_essaiMotif ?? '').isNotEmpty ? ' Motif : $_essaiMotif' : ''} Contactez-le pour en parler.", const Color(0xFFFFF4E5))
            : bandeau("Visite d'essai${jourEssai()} : vous pourrez réserver vos gardes dès que le pet-sitter l'aura validée.", const Color(0xFFF3F4F6)),
      ];
    }
    return [
      _sectionTitle('Type de prestation *'),
      if (widget.isGarde && _essaiReg.actif && _essaiEtat == 'nouveau')
        bandeau("${_essaiReg.obligatoire ? "Première garde avec ce pet-sitter : une visite d'essai est demandée d'abord" : "Première garde avec ce pet-sitter : une visite d'essai est proposée"} — il rencontre votre animal (${_essaiReg.duree} min${_essaiReg.prix > 0 ? ', ${_essaiReg.prix} €' : ''}).", const Color(0xFFEEF5EA)),
      if (_catPro == 'education' && _educationBilanRequis && _isFirstTimeEducationClient) ...[
        const SizedBox(height: 6),
        Text('Premier rendez-vous avec ce professionnel : un bilan est requis avant de réserver un cours.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
        if (_educationBilanDescription.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(_educationBilanDescription,
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, height: 1.4, color: Colors.grey.shade600)),
        ],
      ],
      const SizedBox(height: 10),
      Wrap(
        spacing: 8, runSpacing: 8,
        children: _dureesMotifs.entries.map((e) {
          final sel = _selectedMotifKey == e.key;
          final label = widget.isGarde
              ? gardeMotifLabel(e.key, _selectedAnimal?['espece']?.toString())
              : (_motifLabels[e.key] ?? e.key);
          final icon  = _motifIcons[e.key] ?? Icons.more_horiz_outlined;
          return GestureDetector(
            onTap: () => setState(() {
              _selectedMotifKey = e.key;
              if (e.key != 'autre') _motifCtrl.clear();
              _selectedSlot = null;
            }),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: sel ? widget.categoryColor : Colors.white,
                border: Border.all(color: sel ? widget.categoryColor : const Color(0xFFE4E7E2)),
                borderRadius: BorderRadius.circular(22),
                boxShadow: sel ? [BoxShadow(color: widget.categoryColor.withValues(alpha: 0.2),
                    blurRadius: 6, offset: const Offset(0, 2))] : [],
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 16, color: sel ? Colors.white : Colors.grey.shade500),
                const SizedBox(width: 6),
                Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: sel ? Colors.white : const Color(0xFF1E2025))),
                const SizedBox(width: 6),
                Text(_durationLabel(e.value),
                    style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                        color: sel ? Colors.white.withValues(alpha: 0.75) : Colors.grey.shade400)),
              ]),
            ),
          );
        }).toList(),
      ),
      if (_selectedMotifKey == 'autre') ...[
        const SizedBox(height: 10),
        TextField(
          controller: _motifCtrl,
          maxLines: 2,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
          decoration: _inputDecoration('Précisez le motif…'),
        ),
      ],
      if (widget.isGarde) ...[
        const SizedBox(height: 20),
        _sectionTitle('Avez-vous déjà fait appel à ce pet-sitter ?'),
        const SizedBox(height: 10),
        Row(children: [
          for (final v in [(true, 'Première fois'), (false, 'Déjà client·e')]) ...[
            GestureDetector(
              onTap: () => setState(() => _premiereVisite = v.$1),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: _premiereVisite == v.$1 ? widget.categoryColor : Colors.white,
                  border: Border.all(color: _premiereVisite == v.$1
                      ? widget.categoryColor : const Color(0xFFE4E7E2)),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Text(v.$2, style: TextStyle(
                    fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600,
                    color: _premiereVisite == v.$1 ? Colors.white : const Color(0xFF1E2025))),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ]),
      ],
    ];
  }

  // ── Standard motif (fallback) ─────────────────────────────────────────────────

  List<Widget> _buildStandardMotif() => [
    _sectionTitle('Motif du rendez-vous *'),
    const SizedBox(height: 8),
    TextField(
      controller: _motifCtrl,
      maxLines: 3,
      style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
      decoration: _inputDecoration('Décrivez la raison de votre demande de RDV…'),
    ),
  ];

  // ── Récurrence (garde uniquement) ────────────────────────────────────────────

  Widget _chip(String label, bool sel, VoidCallback onTap) {
    final color = widget.categoryColor;
    return ChoiceChip(
      label: Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w600,
          color: sel ? Colors.white : color)),
      selected: sel, onSelected: (_) => onTap(),
      selectedColor: color, backgroundColor: color.withValues(alpha: 0.08), showCheckmark: false,
      side: BorderSide.none,
    );
  }

  // Pension : animaux à cocher, comme la demande de séjour
  // (PensionReservationPage) ; _selectedAnimal = le premier coché.
  Widget _buildAnimauxPensionSection() {
    final color = widget.categoryColor;
    bool coche(Map<String, dynamic> a) => _animauxGarde.any((x) => x['id']?.toString() == a['id']?.toString());
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle('Animaux concernés par la visite'),
      const SizedBox(height: 8),
      if (_animaux.isEmpty)
        Text('Aucune fiche animal sur votre profil.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade500))
      else
        Container(
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade300)),
          child: Column(children: [
            for (final (i, a) in _animaux.indexed) ...[
              if (i > 0) Divider(height: 1, color: Colors.grey.shade200),
              CheckboxListTile(
                value: coche(a),
                onChanged: (_) => setState(() {
                  _animauxGarde = coche(a)
                      ? [for (final x in _animauxGarde) if (x['id']?.toString() != a['id']?.toString()) x]
                      : [..._animauxGarde, a];
                  _selectedAnimal = _animauxGarde.isEmpty ? null : _animauxGarde.first;
                }),
                activeColor: color, dense: true, controlAffinity: ListTileControlAffinity.leading,
                secondary: _vignetteAnimal(a),
                title: Text(a['nom']?.toString() ?? 'Animal',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF1E2025))),
                subtitle: Text([a['espece'], a['race']].where((v) => (v?.toString() ?? '').isNotEmpty).join(' · '),
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
              ),
            ],
          ]),
        ),
    ]);
  }

  // Pet-sitting : plusieurs animaux possibles.
  Widget _buildAnimauxGardeSection() {
    final color = widget.categoryColor;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle('Pour quels animaux ?'),
      const SizedBox(height: 8),
      if (_animaux.isEmpty)
        Text('Aucun animal enregistré dans votre profil.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade500))
      else ...[
        // Menu déroulant avec photos, sélection multiple (AnimalPickerSheet.pickMany).
        GestureDetector(
          onTap: () async {
            final res = await AnimalPickerSheet.pickMany(context,
                preloaded: _animaux, current: _animauxGarde, accentColor: color, showPortees: false);
            if (res != null && mounted) {
              setState(() {
                _animauxGarde = res;
                _selectedAnimal = res.isEmpty ? null : res.first;
                // Places comptées en animaux : le créneau est à revérifier.
                if (widget.isGarde) _selectedSlot = null;
              });
            }
          },
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300),
                borderRadius: BorderRadius.circular(12), color: Colors.white),
            child: Row(children: [
              if (_animauxGarde.isEmpty) ...[
                Icon(Icons.pets_outlined, color: Colors.grey.shade400, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text('Choisir un ou plusieurs animaux…',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 14, color: Colors.grey.shade500))),
              ] else ...[
                SizedBox(
                  width: 24.0 * (_animauxGarde.length.clamp(1, 4) - 1) + 32,
                  height: 32,
                  child: Stack(children: [
                    for (var i = 0; i < _animauxGarde.length && i < 4; i++)
                      Positioned(left: 24.0 * i, child: Container(
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(9),
                            border: Border.all(color: Colors.white, width: 2)),
                        child: ClipRRect(borderRadius: BorderRadius.circular(8), child: _miniPhoto(_animauxGarde[i])),
                      )),
                  ]),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(
                  _animauxGarde.map((a) => a['nom']?.toString() ?? '').where((n) => n.isNotEmpty).join(' + '),
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600, color: color))),
              ],
              Icon(Icons.expand_more, color: Colors.grey.shade500, size: 20),
            ]),
          ),
        ),
        if (_animauxGarde.length > 1) ...[
          const SizedBox(height: 6),
          Text('${_animauxGarde.length} animaux pour cette prestation.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: color)),
        ],
      ],
    ]);
  }

  Widget _miniPhoto(Map<String, dynamic> a) {
    final url = a['photo_url']?.toString() ?? '';
    return Container(
      width: 28, height: 28, color: const Color(0xFFEEF5EA),
      child: url.isNotEmpty
          ? Image.network(url, width: 28, height: 28, fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Center(child: Text('🐾', style: TextStyle(fontSize: 12))))
          : const Center(child: Text('🐾', style: TextStyle(fontSize: 12))),
    );
  }

  // Pet-sitting : accès au logement (visite, ou promenade avec récupération).
  Widget _buildAccesLogementSection() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _sectionTitle('Accès au logement *'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final a in kAccesLogement) _chip(a.$2, _accesLogement == a.$1, () => setState(() => _accesLogement = a.$1)),
        ]),
        if (_accesLogement == 'boite_cles') ...[
          const SizedBox(height: 6),
          Text('Ne notez pas le code ici : vous le transmettrez au pet-sitter une fois la demande acceptée.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600)),
        ],
      ]);

  // Pet-sitting : fréquence, horaires, forfait.
  Widget _buildFrequenceGardeSection() {
    final color = widget.categoryColor;
    const nomsJours = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];
    final slotDate = DateTime.tryParse(_selectedSlot?['date']?.toString() ?? '');
    final heure = _selectedSlot?['heure_debut']?.toString() ?? '';
    final passages = slotDate == null || heure.isEmpty
        ? 0 : _gardeOccurrences(slotDate, heure, _selectedDuration).length;
    final forfait = _forfaitsGarde.where((f) => f['id']?.toString() == _forfaitId).firstOrNull;
    String hm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}h${t.minute.toString().padLeft(2, '0')}';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(12), color: Colors.white),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.repeat, size: 18, color: color),
          const SizedBox(width: 8),
          Text('Fréquence', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13, color: color)),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final f in const [('une_fois', 'Une fois'), ('hebdo', 'Chaque semaine'),
              ('jours', 'Certains jours'), ('quotidien', 'Tous les jours')])
            _chip(f.$2, _gardeFrequence == f.$1, () => setState(() => _gardeFrequence = f.$1)),
        ]),
        if (_gardeFrequence == 'jours') ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var j = 1; j <= 7; j++)
              _chip(nomsJours[j - 1], _gardeJours.contains(j) || slotDate?.weekday == j, () => setState(() {
                if (slotDate?.weekday == j) return; // jour du créneau choisi : toujours inclus
                _gardeJours.contains(j) ? _gardeJours.remove(j) : _gardeJours.add(j);
              })),
          ]),
        ],
        if (_gardeFrequence != 'une_fois') ...[
          const SizedBox(height: 10),
          Text('Pendant', style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            for (final n in const [1, 2, 4, 8, 12])
              _chip(n == 1 ? '1 semaine' : '$n semaines', _occurrences == n, () => setState(() => _occurrences = n)),
          ]),
        ],
        const SizedBox(height: 12),
        Text('Horaires dans la journée', style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (heure.isNotEmpty) _chip(heure.substring(0, 5).replaceAll(':', 'h'), true, () {}),
          for (final t in _gardeHorairesSupp)
            InputChip(
              label: Text(hm(t), style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w600)),
              onDeleted: () => setState(() => _gardeHorairesSupp.remove(t)),
            ),
          TextButton.icon(
            onPressed: () async {
              final t = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 18, minute: 0));
              if (t != null && mounted && !_gardeHorairesSupp.contains(t)) setState(() => _gardeHorairesSupp.add(t));
            },
            icon: Icon(Icons.add, size: 16, color: color),
            label: Text('Autre horaire (ex. le soir)', style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: color)),
          ),
        ]),
        if (_forfaitsGarde.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Forfait', style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            _chip('Sans forfait', _forfaitId == null, () => setState(() => _forfaitId = null)),
            for (final f in _forfaitsGarde)
              _chip('${f['nom']} — ${(f['prix'] as num?)?.toStringAsFixed(0) ?? '?'} €',
                  _forfaitId == f['id']?.toString(), () => setState(() => _forfaitId = f['id']?.toString())),
          ]),
        ],
        if (passages > 1 || forfait != null) ...[
          const SizedBox(height: 10),
          Text([
            '$passages passage${passages > 1 ? 's' : ''} prévu${passages > 1 ? 's' : ''}',
            if (forfait != null) 'forfait de ${forfait['nb_visites']}',
          ].join(' · '), style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: color)),
        ],
      ]),
    );
  }

  // ── Animal & notes sections ───────────────────────────────────────────────────

  Widget _buildAnimalSection() {
    final color = widget.categoryColor;
    if (widget.isPension) return _buildAnimauxPensionSection();
    // Taxi : la sélection des animaux transportés se fait dans
    // _buildTaxiTrajetSection (multi-sélection), pas ici.
    if (widget.isTaxi) return const SizedBox.shrink();
    if (widget.isAssociation) {
      if (_selectedAnimal == null) return const SizedBox.shrink();
      final photoUrl = _selectedAnimal!['photo_url'] as String? ?? '';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle('Animal à visiter'),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              border: Border.all(color: color.withValues(alpha: 0.3)),
              borderRadius: BorderRadius.circular(12),
              color: color.withValues(alpha: 0.06),
            ),
            child: Row(children: [
              Container(
                width: 36, height: 36,
                decoration: BoxDecoration(color: const Color(0xFFEEF5EA), borderRadius: BorderRadius.circular(8)),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: photoUrl.isNotEmpty
                      ? Image.network(photoUrl, width: 36, height: 36, fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Center(child: Text('🐾', style: TextStyle(fontSize: 15))))
                      : const Center(child: Text('🐾', style: TextStyle(fontSize: 15))),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(_selectedAnimal!['nom']?.toString() ?? '—',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600, color: color)),
                  if ((_selectedAnimal!['espece']?.toString() ?? '').isNotEmpty)
                    Text(_selectedAnimal!['espece'].toString(),
                        style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Color(0xFF888888))),
                ]),
              ),
            ]),
          ),
        ],
      );
    }
    if (widget.isGarde || widget.isPhotographe) return _buildAnimauxGardeSection();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle('Pour quel animal ?'),
        const SizedBox(height: 8),
        if (_animaux.isEmpty)
          Text('Aucun animal enregistré dans votre profil.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade500))
        else
          GestureDetector(
            onTap: () async {
              await _choisirAnimaux();
            },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey.shade300),
                borderRadius: BorderRadius.circular(12),
                color: Colors.white,
              ),
              child: Row(children: [
                if (_selectedAnimal != null) ...[
                  Builder(builder: (_) {
                    final photoUrl = _selectedAnimal!['photo_url'] as String? ?? '';
                    return Container(
                      width: 32, height: 32,
                      decoration: BoxDecoration(color: const Color(0xFFEEF5EA), borderRadius: BorderRadius.circular(8)),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: photoUrl.isNotEmpty
                            ? Image.network(photoUrl, width: 32, height: 32, fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Center(child: Text('🐾', style: TextStyle(fontSize: 14))))
                            : const Center(child: Text('🐾', style: TextStyle(fontSize: 14))),
                      ),
                    );
                  }),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(_nomsAnimauxChoisis,
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600, color: color)),
                      if (_animauxEnPlus.isEmpty && (_selectedAnimal!['espece']?.toString() ?? '').isNotEmpty)
                        Text(_selectedAnimal!['espece'].toString(),
                            style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Color(0xFF888888))),
                    ]),
                  ),
                ] else ...[
                  Icon(Icons.pets_outlined, color: Colors.grey.shade400, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_multiAnimaux ? 'Choisir un ou plusieurs animaux…' : 'Choisir un animal…',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 14, color: Colors.grey.shade500)),
                  ),
                ],
                Icon(Icons.expand_more, color: Colors.grey.shade500, size: 20),
              ]),
            ),
          ),
        if (_selectedAnimal != null) ...[
          const SizedBox(height: 6),
          GestureDetector(
            onTap: () => setState(() { _selectedAnimal = null; _autresAnimaux = []; _selectedSlot = null; }),
            child: Text('Supprimer la sélection',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500, decoration: TextDecoration.underline)),
          ),
        ],
        _buildAutresAnimaux(),
      ],
    );
  }

  String get _nomsAnimauxChoisis => [_selectedAnimal, ..._animauxEnPlus]
      .map((a) => a?['nom']?.toString() ?? '').where((n) => n.isNotEmpty).join(' + ');

  /// Choix des animaux : à cocher d'emblée quand le RDV peut en compter
  /// plusieurs (« Toute la portée » pour un éleveur) — le premier coché porte
  /// le motif choisi plus haut, les autres ont chacun le leur.
  Future<void> _choisirAnimaux() async {
    final c = widget.categoryColor;
    if (!_multiAnimaux) {
      final res = await AnimalPickerSheet.pickOne(context, preloaded: _animaux, current: _selectedAnimal, accentColor: c);
      if (mounted) setState(() => _selectedAnimal = res);
      return;
    }
    final res = await AnimalPickerSheet.pickMany(context, preloaded: _animaux,
        current: [if (_selectedAnimal != null) _selectedAnimal!, ..._animauxEnPlus], accentColor: c);
    if (res == null || !mounted) return;
    setState(() {
      _selectedAnimal = res.isEmpty ? null : res.first;
      _autresAnimaux = res.length > 1 ? res.sublist(1) : [];
      _selectedSlot = null;
    });
  }

  /// Autres animaux sur le même RDV (vétérinaire, ostéo, toiletteur,
  /// éducateur) : chacun avec son motif / sa prestation et sa durée.
  Widget _buildAutresAnimaux() {
    if (!_multiAnimaux || _selectedAnimal == null) return const SizedBox.shrink();
    final c = widget.categoryColor;
    final enPlus = _animauxEnPlus;
    if (enPlus.isEmpty) return const SizedBox.shrink();
    final opts = _optionsMotifAutre;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${_selectedAnimal!['nom'] ?? ''} : motif choisi plus haut. Motif des autres animaux :',
            style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
        const SizedBox(height: 6),
        for (final a in enPlus)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE4E7E2))),
            child: Row(children: [
              _vignetteAnimal(a),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a['nom']?.toString() ?? '—',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5, fontWeight: FontWeight.w700, color: Color(0xFF1E2025))),
                if (opts.isNotEmpty)
                  DropdownButton<String>(
                    value: _optionAutre(a)?.$1,
                    isExpanded: true, isDense: true, underline: const SizedBox.shrink(),
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: c, fontWeight: FontWeight.w600),
                    items: [for (final o in opts)
                      DropdownMenuItem(value: o.$1, child: Text('${o.$2} · ${_durationLabel(o.$3)}', overflow: TextOverflow.ellipsis))],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() { _motifAutres[a['id'].toString()] = v; _selectedSlot = null; });
                    },
                  ),
              ])),
              IconButton(
                tooltip: 'Retirer', icon: Icon(Icons.close, size: 18, color: Colors.grey.shade500),
                onPressed: () => setState(() {
                  _autresAnimaux.removeWhere((x) => x['id']?.toString() == a['id']?.toString());
                  _selectedSlot = null;
                }),
              ),
            ]),
          ),
        Text('${enPlus.length + 1} animaux · durée totale ${_durationLabel(_selectedDuration)}',
            style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: c)),
      ]),
    );
  }

  Widget _addressAutocompleteField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required List<Prediction> predictions,
    required void Function(String) onChanged,
    required void Function(Prediction) onSelect,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: controller,
          onChanged: onChanged,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
          decoration: _inputDecoration(label).copyWith(prefixIcon: Icon(icon, size: 18)),
        ),
        if (predictions.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 4),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade200),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 8, offset: const Offset(0, 4))],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: predictions.map((p) => InkWell(
                onTap: () => onSelect(p),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(children: [
                    Icon(Icons.location_on_outlined, size: 16, color: Colors.grey.shade400),
                    const SizedBox(width: 8),
                    Expanded(child: Text(p.description ?? '', style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
                  ]),
                ),
              )).toList(),
            ),
          ),
      ],
    );
  }

  Widget _buildTaxiTrajetSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _sectionTitle('Trajet'),
      const SizedBox(height: 8),
      _addressAutocompleteField(
        controller: _adresseDepartCtrl,
        label: 'Adresse de départ',
        icon: Icons.trip_origin,
        predictions: _predictionsDepart,
        onChanged: _onDepartChanged,
        onSelect: _selectDepartPrediction,
      ),
      const SizedBox(height: 8),
      _addressAutocompleteField(
        controller: _adresseArriveeCtrl,
        label: 'Adresse d\'arrivée',
        icon: Icons.location_on_outlined,
        predictions: _predictionsArrivee,
        onChanged: _onArriveeChanged,
        onSelect: _selectArriveePrediction,
      ),
      const SizedBox(height: 16),
      _sectionTitle('Animaux transportés'),
      const SizedBox(height: 8),
      AnimalPickerField(
        selected: _animauxTaxi,
        label: 'Choisir les animaux…',
        accentColor: widget.categoryColor,
        onTap: () async {
          final result = await AnimalPickerSheet.pickMany(
            context,
            preloaded: _animaux,
            current: _animauxTaxi,
            accentColor: widget.categoryColor,
          );
          if (result != null && mounted) setState(() => _animauxTaxi = result);
        },
      ),
    ],
  );

  Widget _buildPhotographeLieuSection() {
    Widget choix(String v, String label) => Expanded(child: OutlinedButton(
      onPressed: () => setState(() {
        _lieuPhoto = v;
        // À domicile : l'adresse du profil du client, modifiable.
        if (v == 'domicile' && _adresseDepartCtrl.text.trim().isEmpty && (_clientAdresseConnue ?? '').isNotEmpty) {
          _adresseDepartCtrl.text = _clientAdresseConnue!;
        }
      }),
      style: OutlinedButton.styleFrom(
        foregroundColor: _lieuPhoto == v ? Colors.white : widget.categoryColor,
        backgroundColor: _lieuPhoto == v ? widget.categoryColor : Colors.white,
        side: BorderSide(color: widget.categoryColor),
        padding: const EdgeInsets.symmetric(vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600)),
    ));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle('Lieu du shooting *'),
      const SizedBox(height: 8),
      Row(children: [
        choix('domicile', 'À domicile'),
        const SizedBox(width: 8),
        choix('photographe', 'Lieu proposé par le photographe'),
      ]),
      const SizedBox(height: 10),
      if (_lieuPhoto == 'domicile')
        TextField(
          controller: _adresseDepartCtrl,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
          decoration: _inputDecoration('Votre adresse').copyWith(prefixIcon: const Icon(Icons.home_outlined, size: 18)),
        )
      else if (_lieuPhoto == 'photographe') ...[
        Text('Plage, forêt, parc, studio… le photographe vous proposera le lieu de la séance.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade600)),
        const SizedBox(height: 8),
        TextField(
          controller: _lieuSouhaitCtrl,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
          decoration: _inputDecoration('Une envie particulière ? (facultatif)').copyWith(prefixIcon: const Icon(Icons.park_outlined, size: 18)),
        ),
      ],
    ]);
  }

  // Santé/ostéo : au cabinet (par défaut, tous les créneaux) ou à domicile
  // (seulement les créneaux que le pro a marqués "à domicile", filtrés en
  // plus par le temps de trajet une fois l'adresse géocodée — cf. _trajetOk).
  Future<void> _geocoderDomicile() async {
    final adresse = _adresseDomicileCtrl.text.trim();
    if (adresse.isEmpty) return;
    setState(() => _geocodingDomicile = true);
    final geo = await GeocodingHelper.geocode(adresse);
    if (!mounted) return;
    setState(() {
      _domicileLat = geo?.lat;
      _domicileLng = geo?.lng;
      _geocodingDomicile = false;
      _selectedSlot = null;
    });
    if (geo == null) {
      _snack('Adresse introuvable — précisez-la pour voir les créneaux à domicile.', color: Colors.orange);
    }
  }

  // Pet-sitting : où le pet-sitter prend l'animal en charge.
  Widget _buildGardeAdresseSection() {
    Widget choix(bool v, String label) => Expanded(child: OutlinedButton(
      onPressed: () => setState(() => _gardeRecupDomicile = v),
      style: OutlinedButton.styleFrom(
        foregroundColor: _gardeRecupDomicile == v ? Colors.white : widget.categoryColor,
        backgroundColor: _gardeRecupDomicile == v ? widget.categoryColor : Colors.white,
        side: BorderSide(color: widget.categoryColor),
        padding: const EdgeInsets.symmetric(vertical: 12),
      ),
      child: Text(label, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
    ));
    final domicile = !_gardePromenade || _gardeRecupDomicile;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _sectionTitle(_gardePromenade ? "Prise en charge de l'animal *" : 'Adresse de la visite *'),
      const SizedBox(height: 8),
      if (_gardePromenade) ...[
        Row(children: [
          choix(true, 'Récupérer à mon domicile'),
          const SizedBox(width: 10),
          choix(false, 'Autre lieu de rendez-vous'),
        ]),
        const SizedBox(height: 12),
      ],
      _addressAutocompleteField(
        controller: _adresseDomicileCtrl,
        label: domicile ? 'Votre adresse' : 'Lieu de rendez-vous',
        icon: domicile ? Icons.home_outlined : Icons.place_outlined,
        predictions: _predictionsDomicile,
        onChanged: _onDomicileChanged,
        onSelect: _selectDomicilePrediction,
      ),
      if (domicile && _clientAdresseConnue != null && _adresseDomicileCtrl.text.trim() == _clientAdresseConnue) ...[
        const SizedBox(height: 4),
        Text('Adresse enregistrée sur votre profil — modifiable ci-dessus.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
      ],
    ]);
  }

  Widget _buildDomicileLieuSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _sectionTitle('Lieu du rendez-vous'),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: OutlinedButton(
          onPressed: () => setState(() { _domicile = false; _selectedSlot = null; }),
          style: OutlinedButton.styleFrom(
            foregroundColor: !_domicile ? Colors.white : widget.categoryColor,
            backgroundColor: !_domicile ? widget.categoryColor : Colors.white,
            side: BorderSide(color: widget.categoryColor),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          child: Text(widget.isToilettage ? 'Au salon' : 'Au cabinet', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
        )),
        const SizedBox(width: 10),
        Expanded(child: OutlinedButton(
          onPressed: () => setState(() { _domicile = true; _selectedSlot = null; }),
          style: OutlinedButton.styleFrom(
            foregroundColor: _domicile ? Colors.white : widget.categoryColor,
            backgroundColor: _domicile ? widget.categoryColor : Colors.white,
            side: BorderSide(color: widget.categoryColor),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          child: const Text('À domicile', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
        )),
      ]),
      if (_domicile) ...[
        const SizedBox(height: 12),
        _addressAutocompleteField(
          controller: _adresseDomicileCtrl,
          label: 'Votre adresse',
          icon: Icons.home_outlined,
          predictions: _predictionsDomicile,
          onChanged: _onDomicileChanged,
          onSelect: _selectDomicilePrediction,
        ),
        if (_domicileLat != null && _clientAdresseConnue != null && _adresseDomicileCtrl.text.trim() == _clientAdresseConnue) ...[
          const SizedBox(height: 4),
          Text('Adresse enregistrée sur votre profil — modifiable ci-dessus.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
        ],
        const SizedBox(height: 8),
        if (_domicileLat != null)
          Text('Créneaux compatibles avec le trajet du professionnel affichés ci-dessous.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500))
        else
          SizedBox(width: double.infinity, child: OutlinedButton(
            onPressed: _geocodingDomicile || _adresseDomicileCtrl.text.trim().isEmpty ? null : _geocoderDomicile,
            style: OutlinedButton.styleFrom(foregroundColor: widget.categoryColor, side: BorderSide(color: widget.categoryColor)),
            child: _geocodingDomicile
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Voir les créneaux à domicile', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
          )),
      ],
    ],
  );

  Widget _buildNotesSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // Toiletteur : consignes (facultatif) dès la demande. Miroir site.
      if (widget.isToilettage) ...[
        _sectionTitle('Consignes pour le toiletteur (facultatif)'),
        const SizedBox(height: 8),
        for (final q in questionnaireConsignes('toilettage')) ...[
          Text(q.label, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          if (q.choix != null)
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in q.choix!)
                ChoiceChip(
                  label: Text(c, style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5)),
                  selected: _consignesResa[q.cle] == c,
                  onSelected: (sel) => setState(() => _consignesResa[q.cle] = sel ? c : ''),
                ),
            ])
          else
            TextField(
              onChanged: (v) => _consignesResa[q.cle] = v,
              style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
              decoration: _inputDecoration(q.aide ?? ''),
            ),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 6),
      ],
      _sectionTitle('Notes (optionnel)'),
      const SizedBox(height: 8),
      if (widget.isPension && _selectedMotif == 'autre') const SizedBox.shrink()
      else TextField(
        controller: _notesCtrl,
        maxLines: 2,
        style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
        decoration: _inputDecoration(widget.isPension
            ? 'Informations complémentaires pour la pension…'
            : widget.isVet
                ? 'Informations complémentaires pour le vétérinaire…'
                : 'Informations complémentaires…'),
      ),
    ],
  );

  Widget _buildSubmitButton() => Column(mainAxisSize: MainAxisSize.min, children: [
    _lignePaiement(),
    SizedBox(
    width: double.infinity,
    child: ElevatedButton(
      onPressed: _saving ? null : _submit,
      style: ElevatedButton.styleFrom(
        backgroundColor: widget.categoryColor, foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        elevation: 0,
      ),
      child: _saving
          ? const SizedBox(width: 20, height: 20,
              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
          : const Text('Envoyer la demande',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
    ),
  ),
  ]);

  // ── Helpers ───────────────────────────────────────────────────────────────────

  Widget _sectionTitle(String text) => Text(text,
      style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
          fontSize: 13, color: Color(0xFF1E2025)));

  InputDecoration _inputDecoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey),
    filled: true, fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE4E7E2))),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: widget.categoryColor, width: 1.5)),
    contentPadding: const EdgeInsets.all(14),
  );

  String _weekdayShort(DateTime d) {
    const j = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];
    return j[d.weekday - 1];
  }

  String _formatDate(DateTime d) {
    const jours = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];
    const mois  = ['jan', 'fév', 'mar', 'avr', 'mai', 'juin', 'juil', 'août', 'sep', 'oct', 'nov', 'déc'];
    return '${jours[d.weekday - 1]} ${d.day} ${mois[d.month - 1]} ${d.year}';
  }

  String _formatDateLong(DateTime d) {
    const jours = ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'];
    const mois  = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin',
                   'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
    return '${jours[d.weekday - 1]} ${d.day} ${mois[d.month - 1]}';
  }
}

