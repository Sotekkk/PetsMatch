import 'package:PetsMatch/widgets/pro/chirurgie_cr_page.dart' show ouvrirCrChirurgie;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:PetsMatch/utils/creneaux_recurrence.dart';
import 'package:PetsMatch/utils/intervention.dart';
import 'package:PetsMatch/utils/historique_rdv.dart';
import 'package:PetsMatch/utils/prochain_rdv.dart';
import 'package:PetsMatch/utils/consignes_rdv.dart';
import 'package:PetsMatch/utils/rdv_animaux.dart';
import 'package:PetsMatch/widgets/rdv/motif_annulation.dart';
import 'package:PetsMatch/utils/fin_seance_osteo.dart' show finSeanceOsteo, facturerRdvOsteo;
import 'package:PetsMatch/pages/pro/nouveau_patient_clinique_page.dart' show NouveauPatientCliniquePage;
import 'package:PetsMatch/pages/pro/education_planning_page.dart' show EducationPlanningPage;
import 'package:PetsMatch/pages/pro/photographe_dossier_seance.dart' show showDossierSeance, genererContratPhoto;
import 'package:PetsMatch/pages/pro/toilettage_dossier_seance.dart' show showDossierToilettage, genererContratToilettage, facturerToilettage;
import 'package:PetsMatch/pages/pro/garde_fiche_animal_page.dart';
import 'package:PetsMatch/pages/pro/education_suivi_page.dart';
import 'package:PetsMatch/pages/pro/garde_dossier.dart' show showDossierGarde;
import 'package:PetsMatch/pages/pro/garde_acceptation.dart' show apresAcceptationGarde;
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:PetsMatch/pages/pro/education_devis_page.dart' show DevisPage, DevisPrefill, coordClientDevis;
import 'package:cloud_functions/cloud_functions.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/utils/contexte_pro.dart';
import 'package:PetsMatch/pages/pro/planning_clinique_page.dart';
import 'package:PetsMatch/pages/pro/vet_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/historique_patient_page.dart';
import 'package:PetsMatch/widgets/rdv/salles_clinique_widgets.dart';
import 'package:PetsMatch/utils/retards_rdv.dart';
import 'package:PetsMatch/main.dart';
import 'package:PetsMatch/config.dart';
import 'package:PetsMatch/pages/pro/compte_rendu_page.dart';
import 'package:PetsMatch/pages/animaux/morpho/morpho_form_page.dart';
import 'package:PetsMatch/pages/animaux/morpho/morpho_detail_page.dart';
import 'package:PetsMatch/pages/pro/sante_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/photographe_album_page.dart';
import 'package:PetsMatch/pages/pro/toilettage_fiche_client_page.dart';
import 'package:PetsMatch/pages/eleveur/animaux/animal_fiche.dart';
import 'package:PetsMatch/pages/pro/owner_contact.dart';
import 'package:PetsMatch/pages/message.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:PetsMatch/utils/geocoding_helper.dart';
import 'package:PetsMatch/pages/contrats/contrat_signature_page.dart';
import 'package:PetsMatch/pages/eleveur/admin/facturation.dart';
import 'package:PetsMatch/pages/pro/garde_facture_helper.dart';
import 'package:PetsMatch/pages/pro/visite_rapport_sheet.dart';
import 'package:PetsMatch/services/plan_service.dart';
import 'package:PetsMatch/pages/pro/creneaux_week_grid.dart';
import 'package:PetsMatch/pages/pro/education_planning_page.dart';
import 'package:PetsMatch/utils/site_api.dart';
import 'package:PetsMatch/utils/user_lookup.dart';
import 'package:PetsMatch/utils/document_pro.dart' show showDocumentProSheet;
import 'package:PetsMatch/utils/rdv_reouvrir.dart';

const _kMaxJoursSejour = 92;

/// Déduit la catégorie d'agenda (agenda_page.dart _kTypeColor) à partir du
/// motif texte saisi par le client à la réservation (ex. "Promenade 1h",
/// "Visite à domicile", "Cours individuel") — pour que les points RDV créés
/// depuis le profil public du pro héritent de la bonne couleur au lieu du
/// bleu générique "RDV". Repli 'rdv' si le motif ne correspond à rien de
/// connu (ex. garde-journée, consultation véto…).
String _typeFromMotif(String? motif) {
  final m = (motif ?? '').toLowerCase();
  if (m.contains('cours') && m.contains('collectif')) return 'cours_collectif';
  if (m.contains('cours') && m.contains('individuel')) return 'cours_individuel';
  if (m.contains('visite') && m.contains('domicile')) return 'visite_domicile';
  if (m.contains('promenade')) return 'promenade';
  return 'rdv';
}

class ProAgendaPage extends StatefulWidget {
  // Index de l'onglet initial (0=Demandes, 1=À venir, 2=Historique,
  // 3=Créneaux) — permet d'ouvrir directement sur "Mes créneaux" depuis
  // le menu, sans dupliquer la logique déjà présente dans cette page.
  /// Onglet d'ouverture ; par défaut « À venir » pour un vétérinaire,
  /// « Demandes » pour les autres métiers.
  /// Index logique : 0 Demandes, 1 À venir, 2 Historique, 3 Créneaux
  /// (l'onglet « Agenda » de l'éducateur, placé devant, décale l'index réel).
  final int? initialTabIndex;
  /// Éducateur : ouvrir sur l'onglet « Agenda » (RDV + cours collectifs).
  final bool ongletAgenda;
  /// Agenda d'une clinique ouvert par un de ses employés (null = le mien).
  final ({String uid, String profileId, String catPro})? employeur;
  /// RDV dont on ouvre directement la fiche d'actions (accueil vétérinaire).
  final String? focusRdvId;
  /// Ouvre directement le formulaire « Nouveau RDV » (accès rapide accueil).
  final bool nouveauRdv;
  /// « Nouveau RDV » depuis la fiche d'un patient : animal et propriétaire
  /// pré-remplis, retour à la fiche une fois le formulaire fermé.
  final String? nouveauRdvAnimalId;
  final String? nouveauRdvMotif;
  /// Garde : « Nouveau RDV » ouvert en « garde sur plusieurs jours ».
  final bool nouveauSejourGarde;
  /// Prochain RDV depuis un dossier à plusieurs animaux : animaux du RDV
  /// (id, nom, motif, duree_minutes, prestation_id, prix) proposés à cocher.
  final List<Map<String, dynamic>>? nouveauRdvAnimaux;
  /// RDV de l'intervention (CR préopératoire) : date prévue.
  final DateTime? nouveauRdvDate;
  /// Avec [focusRdvId] : ouvre directement « Modifier » puis revient en arrière.
  final bool modifierFocus;
  /// Avec [focusRdvId] : ouvre directement le dossier de la séance (toilettage,
  /// « À traiter » de l'accueil).
  final bool dossierFocus;
  const ProAgendaPage({super.key, this.initialTabIndex, this.ongletAgenda = false, this.employeur, this.focusRdvId, this.nouveauRdv = false,
      this.nouveauRdvAnimalId, this.nouveauRdvMotif, this.nouveauRdvDate, this.modifierFocus = false, this.dossierFocus = false, this.nouveauSejourGarde = false,
      this.nouveauRdvAnimaux});

  @override
  State<ProAgendaPage> createState() => _ProAgendaPageState();
}

class _ProAgendaPageState extends State<ProAgendaPage>
    with SingleTickerProviderStateMixin {
  static const _teal = Color(0xFF0C5C6C);
  static const _bg = Color(0xFFF8F8F8);
  static const _mois = ['jan.', 'fév.', 'mar.', 'avr.', 'mai', 'juin',
      'juil.', 'août', 'sep.', 'oct.', 'nov.', 'déc.'];

  late TabController _tabCtrl;
  /// Éducateur : onglet « Agenda » (RDV individuels + cours collectifs, ex-
  /// Planning des cours) devant Demandes / À venir / Historique / Disponibilités.
  /// Pas dans l'espace employé : le planning lit le compte connecté.
  bool get _avecAgendaEducation => AgendaContexte.catPro == 'education' && widget.employeur == null;
  bool _loading = true;
  List<Map<String, dynamic>> _rdvs = [];
  List<Map<String, dynamic>> _aujourdhui = [];
  // Cours collectifs (éducateur) — distincts des `rdv`, jamais montrés dans
  // « Demandes »/« À venir » sinon (table séparée) alors qu'ils suivent le
  // même cycle demande → confirmation. Affichés en mini-cartes au-dessus de
  // la liste RDV plutôt que fusionnés dans _RdvCard (schéma trop différent :
  // plusieurs participants par cours).
  List<Map<String, dynamic>> _coursDemandes = [];
  List<Map<String, dynamic>> _coursAvenir = [];

  // AG08 — créneaux
  late DateTime _weekStart;
  final Map<String, String> _blockedSlots = {};
  // Type de prestation par créneau (éducateur uniquement) : 'individuel' /
  // 'collectif' / absent = les deux.
  final Map<String, String> _slotTypes = {};
  // Créneau autorisé à domicile (éducateur uniquement) — utilisé par le
  // calcul de disponibilité de education_reservation_page.dart.
  final Set<String> _slotDomicile = {};
  // Lien optionnel créneau → prestation (éducateur) — reporté à la réplication.
  final Map<String, String> _slotPrestationIds = {};
  // Garde : type de créneau — 'journee' (hébergement) / 'prestation'
  // (promenade-visite) / absent = les deux.
  final Map<String, String> _slotTypeGarde = {};
  // Garde : nombre de places par créneau (pour la réplication).
  final Map<String, int> _slotCapacite = {};
  // Garde : la pet-sitter autorise-t-elle des prestations qui se chevauchent ?
  bool _gardeChevauchementOk = true;

  // VET07 — retard
  bool _retardDeclare = false;

  // Équipe d'intervenants — employés assignables à un RDV (instructeur_profile_id)
  List<({String profileId, String nom})> _employes = [];
  bool _employesLoaded = false;
  // Clinique vétérinaire : filtre par praticien (null = tous, '' = titulaire
  // du compte, sinon employe_profile_id du praticien).
  String? _filtrePraticien;
  /// Vétérinaire employé : le filtre « mes RDV » ne se retire pas.
  bool _filtreVerrouille = false;
  /// Pet-sitter : filtre par famille de prestation (garde, promenade, visite…).
  String _filtrePrestation = 'tous';
  // Historique : filtre par client / animal, jour, hospitalisations.
  final _rechercheHistorique = TextEditingController();
  DateTime? _jourHistorique;
  bool _hospitalisationsSeules = false;
  bool get _estClinique => AgendaContexte.catPro == 'veterinaire';
  /// Salon (toiletteur) : postes du salon (salles_clinique de type « poste »).
  bool get _estSalon => AgendaContexte.catPro == 'toilettage';
  /// Tous les pros (véto, ostéo, pet-sitter, éducateur…) : un RDV confirmé
  /// reste « À venir » tant qu'il n'est pas marqué terminé (badge « À
  /// clôturer » une fois l'heure passée) — jamais basculé seul en Historique.
  bool get _clotureManuelle => true;
  /// Formule véto de la clinique (titulaire) : planning par praticien et
  /// salles réservés à la formule Clinique.
  VetPlanConfig _vetCfg = PlanService.getVetConfig('free');
  /// Ostéo / santé : coordonnées du cabinet (trajets des retards en cascade).
  ({double lat, double lng})? _cabinet;

  Future<void> _loadCabinet() async {
    if (AgendaContexte.catPro != 'sante' && AgendaContexte.catPro != 'toilettage') return;
    final pid = _resolveProProfileId();
    if (pid.isEmpty) return;
    try {
      final p = await Supabase.instance.client.from('user_profiles_complet')
          .select('latitude, longitude, lat, lng').eq('id', pid).maybeSingle();
      final lat = ((p?['latitude'] ?? p?['lat']) as num?)?.toDouble();
      final lng = ((p?['longitude'] ?? p?['lng']) as num?)?.toDouble();
      if (lat != null && lng != null && mounted) setState(() => _cabinet = (lat: lat, lng: lng));
    } catch (_) {}
  }
  bool get _planningClinique => _vetCfg.hasMultiPraticiens || _vetCfg.hasSallesRdv;

  Future<void> _loadFormuleVeto() async {
    final uid = AgendaContexte.uid;
    if (!_estClinique || uid == null) return;
    final code = await PlanService.getVetPlanCode(uid);
    if (mounted) setState(() => _vetCfg = PlanService.getVetConfig(code));
  }

  void _formuleRequise(String fonction) {
    showDialog(context: context, builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(fonction, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
      content: Text(AgendaContexte.pourEmployeur
          ? 'Disponible avec la formule Clinique de la clinique.'
          : 'Disponible avec la formule Clinique (plusieurs vétérinaires, salles, planning par praticien).',
          style: const TextStyle(fontFamily: 'Galey')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer', style: TextStyle(fontFamily: 'Galey'))),
        if (!AgendaContexte.pourEmployeur)
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _teal),
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const VetAbonnementPage()))
                  .then((_) => _loadFormuleVeto());
            },
            child: const Text('Voir les formules', style: TextStyle(fontFamily: 'Galey')),
          ),
      ],
    ));
  }
  /// Onglet Créneaux (clinique) : disponibilités de quel praticien
  /// ('' = titulaire). Un praticien employé gère les siennes.
  String _praticienCreneaux = '';
  /// Salles de la clinique (id → nom, type) et salle attribuée aux créneaux
  /// saisis ('' = aucune).
  Map<String, ({String nom, String type})> _salles = {};
  String _salleCreneaux = '';
  String? get _salleCreneauxOuNull => _salleCreneaux.isEmpty ? null : _salleCreneaux;

  Future<void> _loadSalles() async {
    final pid = AgendaContexte.profileId;
    if (!_estClinique || pid.isEmpty) return;
    try {
      final rows = await Supabase.instance.client.from('salles_clinique')
          .select('id, nom, type_salle').eq('clinique_profile_id', pid).eq('actif', true).order('ordre');
      if (mounted) {
        setState(() => _salles = {
          for (final r in rows as List)
            r['id'] as String: (nom: (r['nom'] as String?) ?? 'Salle', type: (r['type_salle'] as String?) ?? 'consultation'),
        });
      }
    } catch (_) {}
  }
  String? get _praticienCreneauxOuNull => _praticienCreneaux.isEmpty ? null : _praticienCreneaux;

  /// Semaine type « sans fin » de l'agenda affiché (renouvelée chaque nuit).
  /// Seulement pour ses propres créneaux (pas en employé d'une clinique).
  Map<String, dynamic>? _recurrence;
  bool get _sansFinPossible =>
      AgendaContexte.uid != null && AgendaContexte.uid == FirebaseAuth.instance.currentUser?.uid;
  Future<void> _chargerRecurrence() async {
    if (!_sansFinPossible) return;
    final r = await recurrenceActive(AgendaContexte.uid!, _resolveProProfileId(), _praticienCreneauxOuNull);
    if (mounted) setState(() => _recurrence = r);
  }

  Future<void> _arreterRecurrence() async {
    final rec = _recurrence;
    if (rec == null) return;
    final choix = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Arrêter la semaine type ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
        content: const Text('Les créneaux ne seront plus prolongés. Que faire des créneaux libres à venir ?',
            style: TextStyle(fontFamily: 'Galey', fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler', style: TextStyle(color: Colors.grey))),
          TextButton(onPressed: () => Navigator.pop(ctx, 'garder'), child: const Text('Les garder')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'supprimer'),
              child: const Text('Les supprimer', style: TextStyle(color: Color(0xFFB3261E)))),
        ],
      ),
    );
    if (choix == null || !mounted) return;
    try {
      final n = await arreterRecurrence(rec['id'].toString(), choix == 'supprimer');
      if (!mounted) return;
      setState(() => _recurrence = null);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(choix == 'supprimer' ? 'Semaine type arrêtée, $n créneau(x) libre(s) supprimé(s).' : 'Semaine type arrêtée.',
            style: const TextStyle(fontFamily: 'Galey')),
        behavior: SnackBarBehavior.floating,
      ));
      _loadCreneaux();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  List<Map<String, dynamic>> get _rdvsFiltres {
    final f = _filtrePraticien;
    final base = _filtrePrestation == 'tous' || AgendaContexte.catPro != 'garde'
        ? _rdvs : _rdvs.where((r) => familleGarde(r) == _filtrePrestation).toList();
    if (f == null) return base;
    // « Peu importe » non encore validé : visible chez tous les praticiens.
    return base.where((r) => (r['instructeur_profile_id']?.toString() ?? '') == f
        || (r['praticien_indifferent'] == true && r['statut'] == 'demande')).toList();
  }

  /// rdv id → vétérinaire choisi dans « Attribuer à » ('' = titulaire).
  final Map<String, String> _attributionChoisie = {};
  /// rdv id → lieu choisi à la validation (kLieuAuto / kLieuDomicile / salle).
  final Map<String, String> _lieuChoisi = {};
  List<({String id, String nom})>? _praticiensClinique;

  /// Praticiens de la clinique (titulaire = id '') — pm_praticiens_clinique.
  Future<List<({String id, String nom})>> _chargerPraticiens() async {
    if (_praticiensClinique != null) return _praticiensClinique!;
    try {
      final rows = await Supabase.instance.client.rpc('pm_praticiens_clinique',
          params: {'p_pro_profile_id': AgendaContexte.profileId});
      return _praticiensClinique = [
        for (final r in rows as List)
          (id: r['praticien_profile_id']?.toString() ?? '',
           nom: (r['nom'] as String?)?.trim().isNotEmpty == true ? r['nom'] as String : 'Vétérinaire'),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Clinique à plusieurs praticiens : avant de valider une demande, choisir
  /// le vétérinaire (l'ASV l'attribue, elle ne le prend pas). false = annulé.
  Future<bool> _choisirVeterinaire(Map<String, dynamic> rdv) async {
    if (!(_estClinique || _estSalon) || rdv['statut'] != 'demande') return true;
    final praticiens = _estClinique ? await _chargerPraticiens() : const <({String id, String nom})>[];
    final debutRdv = DateTime.tryParse(rdv['date_heure']?.toString() ?? '')?.toLocal() ?? DateTime.now();
    final dureeRdv = (rdv['duree_minutes'] as num?)?.toInt() ?? 30;
    final salles = await chargerSallesDispo(_profilClinique(rdv), debutRdv, dureeRdv,
        exclureRdv: rdv['id']?.toString());
    if ((praticiens.length < 2 && salles.isEmpty) || !mounted) return true;
    final postes = sallesSontPostes(salles);
    // Plusieurs praticiens : « automatique » = salle du praticien choisi.
    var lieu = praticiens.length > 1 && _lieuInitial(rdv) != kLieuDomicile ? kLieuAuto : _lieuInitial(rdv);
    final actuel = rdv['instructeur_profile_id']?.toString() ?? '';
    var choix = actuel;
    if (rdv['praticien_indifferent'] == true) {
      final moi = AgendaContexte.pourEmployeur ? await AgendaContexte.monProfil() : '';
      if (moi != null && praticiens.any((p) => p.id == moi)) choix = moi;
    }
    if (!mounted) return false;
    const teal = Color(0xFF0C5C6C);
    final res = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setM) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(praticiens.length > 1 ? 'Attribuer à' : postes ? 'Poste du rendez-vous' : 'Lieu du rendez-vous',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 17, fontWeight: FontWeight.w700)),
          if (praticiens.length > 1) ...[
          const SizedBox(height: 4),
          Text(rdv['praticien_indifferent'] == true
                  ? 'Le client a choisi « peu importe ». Quel vétérinaire prend ce rendez-vous ?'
                  : 'Vétérinaire qui assurera ce rendez-vous.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade600)),
          const SizedBox(height: 8),
          for (final p in praticiens) RadioListTile<String>(
            value: p.id,
            groupValue: choix,
            onChanged: (v) => setM(() => choix = v ?? choix),
            activeColor: teal,
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(p.nom, style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600)),
            subtitle: p.id == actuel && rdv['praticien_indifferent'] == true
                ? const Text('Libre sur ce créneau', style: TextStyle(fontFamily: 'Galey', fontSize: 11.5))
                : null,
          ),
          ],
          if (salles.isNotEmpty) ...[
            const SizedBox(height: 12),
            LieuSalleField(
              profileId: _profilClinique(rdv), debut: debutRdv, dureeMinutes: dureeRdv,
              exclureRdv: rdv['id']?.toString(), value: lieu,
              onChanged: (v) => setM(() => lieu = v),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: teal, foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            onPressed: () => Navigator.pop(ctx, choix),
            child: const Text('Continuer', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
          )),
        ]),
      ))),
    );
    if (res == null) return false;
    if (praticiens.length > 1) _attributionChoisie[rdv['id'].toString()] = res;
    _lieuChoisi[rdv['id'].toString()] = lieu;
    return true;
  }

  /// Validation d'un RDV « peu importe » : le praticien qui accepte le prend
  /// pour lui (titulaire = sans praticien) ; une ASV le laisse au praticien
  /// posé provisoirement. Champs à ajouter à l'update de confirmation.
  Future<Map<String, dynamic>> _attributionPraticien(Map<String, dynamic> rdv) async {
    if (_estSalon) {
      final choix = _lieuChoisi.remove(rdv['id']?.toString());
      return choix == null ? const {} : champsPoste(choix);
    }
    if (!_estClinique) return const {};
    final lieu = _champsLieu(_lieuChoisi.remove(rdv['id']?.toString()), rdv);
    // Vétérinaire choisi à la validation (« Attribuer à ») — '' = titulaire.
    final choisi = _attributionChoisie.remove(rdv['id']?.toString());
    if (choisi != null) {
      return {...lieu, 'praticien_indifferent': false, 'instructeur_profile_id': choisi.isEmpty ? null : choisi};
    }
    if (rdv['praticien_indifferent'] != true) return lieu;
    final out = <String, dynamic>{'praticien_indifferent': false};
    if (!AgendaContexte.pourEmployeur) {
      out['instructeur_profile_id'] = null;
    } else {
      final moi = await AgendaContexte.monProfil();
      if (moi != null && _employes.any((e) => e.profileId == moi)) out['instructeur_profile_id'] = moi;
    }
    return {...lieu, ...out};
  }

  /// Champ « Lieu » (salles_clinique_widgets.dart) → colonnes du RDV.
  /// [adresse] : adresse saisie pour un RDV à domicile.
  Map<String, dynamic> _champsLieu(String? choix, Map<String, dynamic> rdv, {String adresse = ''}) {
    if (choix == null || choix == kLieuAuto) return const {};
    if (choix == kLieuDomicile) {
      final actuel = rdv['lieu']?.toString() ?? '';
      return {'salle_id': null, 'lieu': adresse.isNotEmpty ? adresse : (actuel.isNotEmpty ? actuel : 'À domicile')};
    }
    return {'salle_id': choix, 'lieu': null, 'lieu_lat': null, 'lieu_lng': null};
  }

  /// Profil de la clinique d'un RDV : celui du RDV, sinon le contexte
  /// (AgendaContexte.profileId est vide quand le profil principal est actif).
  String _profilClinique(Map<String, dynamic> rdv) {
    final p = rdv['pro_profile_id']?.toString() ?? '';
    return p.isNotEmpty ? p : _resolveProProfileId();
  }

  /// Valeur initiale du champ « Lieu » pour un RDV.
  String _lieuInitial(Map<String, dynamic> rdv) {
    final lieu = (rdv['lieu']?.toString() ?? '').toLowerCase();
    if (lieu.contains('domicile') || rdv['lieu_lat'] != null) return kLieuDomicile;
    return rdv['salle_id']?.toString() ?? kLieuAuto;
  }

  /// Update de confirmation avec attribution ; si le praticien qui valide
  /// n'est pas libre (contrôle en base), le RDV reste au praticien provisoire.
  Future<void> _updateConfirmation(String rdvId, Map<String, dynamic> update) async {
    final supa = Supabase.instance.client;
    final rdv = _rdvs.firstWhere((r) => r['id'].toString() == rdvId, orElse: () => {});
    final attribution = await _attributionPraticien(rdv);
    try {
      await supa.from('rdv').update({...update, ...attribution}).eq('id', rdvId);
    } on PostgrestException catch (e) {
      if (!attribution.containsKey('instructeur_profile_id') || e.code != 'P0001') rethrow;
      await supa.from('rdv').update({...update, 'praticien_indifferent': false}).eq('id', rdvId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("Ce vétérinaire n'est pas libre à cette heure : le RDV reste attribué comme avant.",
              style: TextStyle(fontFamily: 'Galey'))));
      }
    }
    // Toiletteur : le client est invité à préciser ses consignes (notification
    // + e-mail avec lien personnel), une seule fois à la confirmation.
    if (update['statut'] == 'confirme' && AgendaContexte.catPro == 'toilettage'
        && rdv['consignes'] == null && rdv['consignes_demandees_le'] == null) {
      ConsignesApi.demander(rdvId).catchError((_) => (notifie: false, email: false));
    }
  }

  /// Praticien assigné (clinique), pour l'affichage sur la carte.
  String? _nomPraticien(Map<String, dynamic> rdv) {
    if (!_estClinique) return null;
    final parts = <String>[];
    final id = rdv['instructeur_profile_id']?.toString();
    if (rdv['praticien_indifferent'] == true && rdv['statut'] == 'demande') {
      parts.add('🩺 Vétérinaire au choix — à attribuer');
    } else if (id != null && id.isNotEmpty) {
      for (final e in _employes) {
        if (e.profileId == id) parts.add('🩺 ${e.nom}');
      }
    }
    final salle = _salles[rdv['salle_id']?.toString()];
    if (salle != null) parts.add('🚪 ${salle.nom}');
    return parts.isEmpty ? null : parts.join('  ·  ');
  }

  // Durées par motif (pour pré-remplir le dialog de confirmation)
  Map<String, int> _dureesMotifs = {};
  static const _motifToDuree = <String, String>{
    'Consultation': 'consultation', 'Vaccination': 'vaccination',
    'Bilan annuel': 'bilan', 'Urgence': 'urgence', 'Chirurgie': 'chirurgie',
    'Visite de la pension': 'visite', "Arrivée de l'animal": 'arrivee',
    "Départ de l'animal": 'depart',
  };

  @override
  void initState() {
    super.initState();
    final emp = widget.employeur;
    if (emp != null) {
      AgendaContexte.ouvrir(uid: emp.uid, profileId: emp.profileId, catPro: emp.catPro);
    } else {
      AgendaContexte.fermer();
    }
    _tabCtrl = TabController(length: _avecAgendaEducation ? 5 : 4, vsync: this,
        initialIndex: _avecAgendaEducation && widget.ongletAgenda ? 0
            : (widget.initialTabIndex ?? (AgendaContexte.catPro == 'veterinaire' ? 1 : 0)) + (_avecAgendaEducation ? 1 : 0));
    final now = DateTime.now();
    _weekStart = now.subtract(Duration(days: now.weekday - 1));
    _loadRdvs();
    _loadCreneaux();
    _loadDureesMotifs();
    _loadAujourdhui();
    _loadEmployes();
    _loadSalles();
    _loadCoursCollectifs();
    _loadFormuleVeto();
    _loadCabinet();
    if (widget.nouveauRdv) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await _showNouveauRdvDialog(animalInit: widget.nouveauRdvAnimalId, motifInit: widget.nouveauRdvMotif, dateInit: widget.nouveauRdvDate, sejourInit: widget.nouveauSejourGarde,
            animauxInit: widget.nouveauRdvAnimaux);
        if (mounted && (widget.nouveauRdvAnimalId != null || widget.nouveauSejourGarde)) Navigator.pop(context);
      });
    }
    User_Info.profileNotifier.addListener(_onProfileChange);
  }

  // Équipe d'intervenants — employés assignables à un RDV/cours (ordre de
  // grandeur : quelques personnes, chargés une fois par ouverture de page).
  Future<void> _loadEmployes() async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    try {
      final pid = AgendaContexte.profileId;
      var q = Supabase.instance.client.from('employes')
          .select('uid_employe, employe_profile_id, role_pro').eq('actif', true);
      q = pid.isNotEmpty ? q.eq('eleveur_profile_id', pid) : q.eq('uid_eleveur', uid);
      final emps = await q;
      if (emps.isEmpty) { if (mounted) setState(() => _employesLoaded = true); return; }

      final uidByProfileId = <String, String>{};
      final profileIds = emps.map((e) => e['employe_profile_id'] as String?).whereType<String>().toList();
      if (profileIds.isNotEmpty) {
        final profs = await Supabase.instance.client.from('user_profiles_complet')
            .select('id, uid').inFilter('id', profileIds);
        for (final p in profs) {
          uidByProfileId[p['id'].toString()] = p['uid'].toString();
        }
      }

      final employeUids = <String>{};
      for (final e in emps) {
        final pfid = e['employe_profile_id'] as String?;
        final u = pfid != null ? uidByProfileId[pfid] : e['uid_employe'] as String?;
        if (u != null && u.isNotEmpty) employeUids.add(u);
      }
      if (employeUids.isEmpty) { if (mounted) setState(() => _employesLoaded = true); return; }

      final users = await Supabase.instance.client.from('users_complet')
          .select('uid, firstname, lastname').inFilter('uid', employeUids.toList());
      final nameByUid = <String, String>{
        for (final u in users)
          u['uid'].toString(): '${u['firstname'] ?? ''} ${u['lastname'] ?? ''}'.trim(),
      };

      final result = <({String profileId, String nom})>[];
      for (final e in emps) {
        final pfid = e['employe_profile_id'] as String?;
        if (pfid == null) continue;
        // Clinique : un RDV s'attribue à un vétérinaire, pas à un(e) ASV.
        if (_estClinique && e['role_pro'] != 'veterinaire') continue;
        final u = uidByProfileId[pfid];
        final nom = (u != null ? nameByUid[u] : null) ?? 'Employé';
        result.add((profileId: pfid, nom: nom.isNotEmpty ? nom : 'Employé'));
      }
      // Praticien employé de la clinique : ses propres RDV d'abord.
      String? monFiltre;
      if (AgendaContexte.pourEmployeur && _estClinique) {
        final moi = await AgendaContexte.monProfil();
        if (moi != null && result.any((e) => e.profileId == moi)) monFiltre = moi;
      }
      // Vétérinaire employé : uniquement ses RDV (l'ASV voit toute la clinique).
      final verrou = monFiltre != null && await AgendaContexte.praticienEmploye();
      if (mounted) {
        setState(() {
          _employes = result; _employesLoaded = true;
          _filtreVerrouille = verrou;
          if (monFiltre != null && (_filtrePraticien == null || verrou)) _filtrePraticien = monFiltre;
          if (monFiltre != null) _praticienCreneaux = monFiltre;
        });
        if (monFiltre != null) _loadCreneaux();
      }
    } catch (_) {
      if (mounted) setState(() => _employesLoaded = true);
    }
  }

  void _onProfileChange() {
    _loadRdvs();
    _loadCreneaux();
    _loadAujourdhui();
  }

  // Séances du jour (RDV + cours collectifs confondus, via agenda_events).
  Future<void> _loadAujourdhui() async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    // Même résolution de profil que _loadRdvs() — si le profil actif n'est
    // pas encore renseigné, ne pas afficher sans filtre (fuite cross-profil),
    // mais retomber sur le premier profil pro disponible.
    String pid = AgendaContexte.profileId;
    if (pid.isEmpty && User_Info.availableProfiles.isNotEmpty) {
      final proProfile = User_Info.availableProfiles.firstWhere(
        (p) => p['profile_type'] != 'particulier',
        orElse: () => User_Info.availableProfiles.first,
      );
      pid = proProfile['id']?.toString() ?? '';
    }
    if (pid.isEmpty) { if (mounted) setState(() => _aujourdhui = []); return; }
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    final end = start.add(const Duration(days: 1));
    try {
      final rows = await Supabase.instance.client
          .from('agenda_events')
          .select()
          .eq('uid', uid)
          .eq('pro_profile_id', pid)
          .gte('date_debut', start.toIso8601String())
          .lt('date_debut', end.toIso8601String())
          .order('date_debut');
      if (mounted) setState(() => _aujourdhui = List<Map<String, dynamic>>.from(rows));
    } catch (_) {}
  }

  Future<void> _loadDureesMotifs() async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    try {
      final row = await Supabase.instance.client
          .from('users_complet').select('durees_motifs').eq('uid', uid).maybeSingle();
      if (row?['durees_motifs'] is Map && mounted) {
        setState(() {
          _dureesMotifs = Map<String, int>.from(
            (row!['durees_motifs'] as Map).map((k, v) =>
                MapEntry(k.toString(), (v as num?)?.toInt() ?? 30)));
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    if (widget.employeur != null) AgendaContexte.fermer();
    User_Info.profileNotifier.removeListener(_onProfileChange);
    _tabCtrl.dispose();
    _rechercheHistorique.dispose();
    super.dispose();
  }

  Future<void> _ajouterIndisponibilite() async {
    final titreCtrl = TextEditingController(text: 'Indisponible');
    DateTime jour = DateTime.now();
    TimeOfDay debut = const TimeOfDay(hour: 9, minute: 0);
    TimeOfDay fin = const TimeOfDay(hour: 12, minute: 0);
    bool journee = false;
    String praticien = _praticienCreneaux;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setM) {
        String hm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Indisponibilité', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 17)),
            const SizedBox(height: 4),
            Text('Aucun RDV ne pourra être pris en ligne sur cette période.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
            const SizedBox(height: 14),
            TextField(controller: titreCtrl, decoration: const InputDecoration(
                labelText: 'Motif (congé, réunion, formation…)', border: OutlineInputBorder())),
            if (_estClinique && _employes.isNotEmpty) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: praticien,
                decoration: const InputDecoration(labelText: 'Vétérinaire concerné', border: OutlineInputBorder()),
                items: [
                  DropdownMenuItem(value: '',
                      child: Text(AgendaContexte.pourEmployeur ? 'Titulaire de la clinique' : 'Moi')),
                  for (final e in _employes) DropdownMenuItem(value: e.profileId, child: Text(e.nom)),
                ],
                onChanged: (v) => setM(() => praticien = v ?? ''),
              ),
            ],
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              label: Text('${jour.day.toString().padLeft(2, '0')}/${jour.month.toString().padLeft(2, '0')}/${jour.year}'),
              onPressed: () async {
                final d = await showDatePicker(context: ctx, initialDate: jour,
                    firstDate: DateTime.now().subtract(const Duration(days: 1)),
                    lastDate: DateTime.now().add(const Duration(days: 365)));
                if (d != null) setM(() => jour = d);
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Toute la journée', style: TextStyle(fontFamily: 'Galey', fontSize: 14)),
              value: journee,
              onChanged: (v) => setM(() => journee = v),
            ),
            if (!journee)
              Row(children: [
                Expanded(child: OutlinedButton(
                  onPressed: () async {
                    final t = await showTimePicker(context: ctx, initialTime: debut);
                    if (t != null) setM(() => debut = t);
                  },
                  child: Text('De ${hm(debut)}'),
                )),
                const SizedBox(width: 10),
                Expanded(child: OutlinedButton(
                  onPressed: () async {
                    final t = await showTimePicker(context: ctx, initialTime: fin);
                    if (t != null) setM(() => fin = t);
                  },
                  child: Text('à ${hm(fin)}'),
                )),
              ]),
            const SizedBox(height: 16),
            SizedBox(width: double.infinity, child: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _teal, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14)),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Enregistrer', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            )),
          ]),
        );
      }),
    );
    if (ok != true) return;
    final d0 = journee
        ? DateTime(jour.year, jour.month, jour.day, 0, 0)
        : DateTime(jour.year, jour.month, jour.day, debut.hour, debut.minute);
    final d1 = journee
        ? DateTime(jour.year, jour.month, jour.day, 23, 59)
        : DateTime(jour.year, jour.month, jour.day, fin.hour, fin.minute);
    if (!d1.isAfter(d0)) {
      _showErr("L'heure de fin doit être après l'heure de début.");
      return;
    }
    try {
      final pid = _resolveProProfileId();
      await Supabase.instance.client.from('agenda_events').insert({
        'uid': AgendaContexte.uid,
        if (pid.isNotEmpty) 'pro_profile_id': pid,
        'titre': titreCtrl.text.trim().isEmpty ? 'Indisponible' : titreCtrl.text.trim(),
        'type': 'indisponible',
        'date_debut': d0.toUtc().toIso8601String(),
        'date_fin': d1.toUtc().toIso8601String(),
        'duree_minutes': d1.difference(d0).inMinutes,
        if (praticien.isNotEmpty) 'praticien_profile_id': praticien,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Indisponibilité enregistrée.', style: TextStyle(fontFamily: 'Galey')),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      _showErr(e);
    }
  }

  Future<void> _loadRdvs() async {
    final uid = AgendaContexte.uid;
    if (uid == null) { setState(() => _loading = false); return; }
    // Si le profil actif est vide, utiliser le premier profil pro disponible
    String pid = AgendaContexte.profileId;
    if (pid.isEmpty && User_Info.availableProfiles.isNotEmpty) {
      final proProfile = User_Info.availableProfiles.firstWhere(
        (p) => p['profile_type'] != 'particulier',
        orElse: () => User_Info.availableProfiles.first,
      );
      pid = proProfile['id']?.toString() ?? '';
    }
    try {
      var q = Supabase.instance.client
          .from('rdv')
          .select()
          .eq('pro_uid', uid);
      if (pid.isNotEmpty) q = q.eq('pro_profile_id', pid);
      final rows = await q.order('date_heure', ascending: true);

      // Load client names in batch.
      // ⚠ Multi-profil : le nom doit venir du PROFIL avec lequel le RDV a été
      // pris (rdv.client_profile_id) — pas de users.name_elevage / is_main,
      // qui affichent le nom d'élevage à la place du particulier.
      final clientUids = rows
          .map((r) => r['client_uid'] as String?)
          .whereType<String>()
          .toSet()
          .toList();
      final clientProfileIds = rows
          .map((r) => r['client_profile_id'] as String?)
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList();

      Map<String, String> profileNames = {}; // clé = client_profile_id
      if (clientProfileIds.isNotEmpty) {
        try {
          final profs = await Supabase.instance.client
              .from('user_profiles_complet')
              .select('id, firstname, lastname, nom, profile_type')
              .inFilter('id', clientProfileIds);
          for (final p in profs) {
            final nom = (p['nom'] as String?)?.trim() ?? '';
            final composed = '${p['firstname'] ?? ''} ${p['lastname'] ?? ''}'.trim();
            // Profil particulier : prénom + nom de la personne (le champ « nom » peut
            // porter le nom d'élevage du compte) ; structure : son nom.
            final name = p['profile_type'] == 'particulier'
                ? (composed.isNotEmpty ? composed : nom) : (nom.isNotEmpty ? nom : composed);
            if (name.isNotEmpty) profileNames[p['id'] as String] = name;
          }
        } catch (_) {}
      }

      Map<String, String> clientNames = {}; // repli par client_uid
      if (clientUids.isNotEmpty) {
        try {
          final users = await Supabase.instance.client
              .from('users_complet')
              .select('uid, firstname, lastname')
              .inFilter('uid', clientUids);
          for (final u in users) {
            final name = '${u['firstname'] ?? ''} ${u['lastname'] ?? ''}'.trim();
            clientNames[u['uid'] as String] = name.isNotEmpty ? name : 'Client';
          }
        } catch (_) {}
      }

      // Load animal names in batch
      final animalIds = rows
          .map((r) => r['animal_id']?.toString())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

      Map<String, String> animalNames = {};
      if (animalIds.isNotEmpty) {
        try {
          final animaux = await Supabase.instance.client
              .from('animaux')
              .select('id, nom')
              .inFilter('id', animalIds);
          for (final a in animaux) {
            animalNames[a['id'].toString()] = a['nom']?.toString() ?? '';
          }
        } catch (_) {}
      }

      // Compter les visites précédentes par client (confirme + terminé) —
      // scopé au PROFIL pro actif : un même uid peut avoir plusieurs profils
      // pro (ex. ostéo + garde), sans le filtre pro_profile_id le compte
      // mélangeait les RDV des deux métiers pour un même client.
      Map<String, int> visitCounts = {};
      if (clientUids.isNotEmpty) {
        try {
          var historyQ = Supabase.instance.client
              .from('rdv')
              .select('client_uid')
              .eq('pro_uid', uid)
              .inFilter('client_uid', clientUids)
              .inFilter('statut', ['confirme', 'termine']);
          if (pid.isNotEmpty) historyQ = historyQ.eq('pro_profile_id', pid);
          final history = await historyQ;
          for (final h in history) {
            final cUid = h['client_uid'] as String? ?? '';
            if (cUid.isNotEmpty) visitCounts[cUid] = (visitCounts[cUid] ?? 0) + 1;
          }
        } catch (_) {}
      }

      if (mounted) {
        setState(() {
          _rdvs = rows.map((r) {
            final cUid = r['client_uid'] as String?;
            final cProfileId = r['client_profile_id'] as String?;
            final aId = r['animal_id']?.toString();
            final clientNomManuel = r['client_nom_manuel'] as String?;
            return {
              ...r,
              '_client_name': (cProfileId != null && profileNames[cProfileId] != null)
                  ? profileNames[cProfileId]!
                  : cUid != null
                      ? (clientNames[cUid] ?? 'Client')
                      : (clientNomManuel?.isNotEmpty == true ? clientNomManuel! : 'Client'),
              // Nom figé à la réservation si la fiche n'est pas lisible.
              '_animal_nom': (r['animaux_ids'] is List && (r['animaux_ids'] as List).length > 1 &&
                      (r['animal_nom_manuel'] as String?)?.isNotEmpty == true)
                  ? r['animal_nom_manuel'] as String
                  : (aId != null ? animalNames[aId] : null)?.isNotEmpty == true
                  ? animalNames[aId]!
                  : ((r['animal_nom_manuel'] as String?) ?? ''),
              '_visit_count': cUid != null ? (visitCounts[cUid] ?? 0) : 0,
            };
          }).toList();
          _loading = false;
        });
        _ouvrirFocus();
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Cours collectifs de l'éducateur avec au moins une demande en attente
  /// ou un participant inscrit à venir — table séparée de `rdv`, jamais
  /// visible sinon dans « Demandes »/« À venir » malgré le même besoin de
  /// validation par le pro (cf. remontée bêta : rien ne signalait la
  /// demande d'inscription à un cours collectif dans cet agenda).
  Future<void> _loadCoursCollectifs() async {
    if (AgendaContexte.catPro != 'education') return;
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    try {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      var q = Supabase.instance.client.from('cours_collectifs')
          .select('id, titre, date_heure, duree_minutes, pro_profile_id, lieu, lieu_lat, lieu_lng')
          .eq('pro_uid', uid).neq('statut', 'annule').gte('date_heure', nowIso);
      final pid = AgendaContexte.profileId;
      if (pid.isNotEmpty) q = q.eq('pro_profile_id', pid);
      final cours = await q.order('date_heure', ascending: true);
      final coursList = List<Map<String, dynamic>>.from(cours as List);
      if (coursList.isEmpty) {
        if (mounted) setState(() { _coursDemandes = []; _coursAvenir = []; });
        return;
      }
      final coursIds = coursList.map((c) => c['id'].toString()).toList();
      final parts = await Supabase.instance.client.from('cours_collectifs_participants')
          .select('cours_id, statut').inFilter('cours_id', coursIds).neq('statut', 'annule');
      final demandeCount = <String, int>{};
      final inscritCount = <String, int>{};
      for (final p in (parts as List)) {
        final cid = p['cours_id'].toString();
        if (p['statut'] == 'demande') demandeCount[cid] = (demandeCount[cid] ?? 0) + 1;
        if (p['statut'] == 'inscrit') inscritCount[cid] = (inscritCount[cid] ?? 0) + 1;
      }
      final demandes = <Map<String, dynamic>>[];
      final avenir = <Map<String, dynamic>>[];
      for (final c in coursList) {
        final cid = c['id'].toString();
        final withCounts = {...c, '_demandes': demandeCount[cid] ?? 0, '_inscrits': inscritCount[cid] ?? 0};
        if ((demandeCount[cid] ?? 0) > 0) demandes.add(withCounts);
        if ((inscritCount[cid] ?? 0) > 0) avenir.add(withCounts);
      }
      if (mounted) setState(() { _coursDemandes = demandes; _coursAvenir = avenir; });
    } catch (_) {}
  }

  Widget _coursCollectifCard(Map<String, dynamic> c, {required bool isDemande}) {
    final dh = DateTime.tryParse(c['date_heure']?.toString() ?? '')?.toLocal();
    final dateStr = dh != null
        ? '${dh.day.toString().padLeft(2, '0')}/${dh.month.toString().padLeft(2, '0')} à ${dh.hour.toString().padLeft(2, '0')}h${dh.minute.toString().padLeft(2, '0')}'
        : '';
    final count = (isDemande ? c['_demandes'] : c['_inscrits']) as int;
    final lieu = c['lieu']?.toString() ?? '';
    const violet = Color(0xFF7B5EA7);
    return GestureDetector(
      onTap: () async {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => CoursCollectifDetailPage(coursId: c['id'].toString()),
        ));
        if (mounted) _loadCoursCollectifs();
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: violet.withOpacity(0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: violet.withOpacity(0.2)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.groups_outlined, color: violet, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c['titre']?.toString() ?? 'Cours collectif',
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13)),
              Text(dateStr, style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
            ])),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: violet, borderRadius: BorderRadius.circular(20)),
              child: Text(
                isDemande ? '$count en attente' : '$count inscrit${count > 1 ? "s" : ""}',
                style: const TextStyle(color: Colors.white, fontSize: 11, fontFamily: 'Galey', fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, size: 18, color: Colors.grey),
          ]),
          // Lieu + itinéraire — même traitement que _RdvCard pour un RDV à
          // domicile (Google Maps, qui propose Waze comme appli tierce sur
          // le sélecteur natif Android/iOS).
          if (lieu.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(children: [
              const Icon(Icons.place_outlined, size: 14, color: violet),
              const SizedBox(width: 6),
              Expanded(child: Text(lieu, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: violet))),
              GestureDetector(
                onTap: () {
                  final lat = c['lieu_lat'], lng = c['lieu_lng'];
                  final q = (lat != null && lng != null) ? '$lat,$lng' : Uri.encodeComponent(lieu);
                  launchUrl(Uri.parse('https://www.google.com/maps/search/?api=1&query=$q'),
                      mode: LaunchMode.externalApplication);
                },
                child: const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.directions_outlined, size: 14, color: violet),
                    SizedBox(width: 3),
                    Text('Itinéraire', style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                        fontWeight: FontWeight.w700, color: violet)),
                  ]),
                ),
              ),
            ]),
          ],
        ]),
      ),
    );
  }

  Widget _buildTabWithCours(List<Map<String, dynamic>> cours, List<Map<String, dynamic>> rdvs,
      {bool showActions = false, bool showCancel = false, bool showDelete = false}) {
    if (cours.isEmpty) return _buildList(rdvs, showActions: showActions, showCancel: showCancel, showDelete: showDelete);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Column(children: cours.map((c) => _coursCollectifCard(c, isDemande: showActions)).toList()),
      ),
      Expanded(child: _buildList(rdvs, showActions: showActions, showCancel: showCancel, showDelete: showDelete)),
    ]);
  }

  Widget _filtresPrestation() {
    final presentes = [for (final f in kFamillesGarde) if (_rdvs.any((r) => familleGarde(r) == f.$1)) f];
    if (presentes.length < 2) return const SizedBox.shrink();
    Widget puce(String id, String label) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(
            label: Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w600,
                color: _filtrePrestation == id ? Colors.white : const Color(0xFF1F2A2E))),
            selected: _filtrePrestation == id, showCheckmark: false,
            selectedColor: _teal, backgroundColor: const Color(0xFFF1F4F3), side: BorderSide.none,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => setState(() => _filtrePrestation = id),
          ),
        );
    return SizedBox(
      height: 46,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), children: [
        puce('tous', 'Toutes les prestations'),
        for (final f in presentes) puce(f.$1, f.$2),
      ]),
    );
  }

  List<Map<String, dynamic>> get _demandes => _rdvsFiltres.where((r) =>
      r['statut'] == 'demande' || r['statut'] == 'contre_proposition').toList();
  // Vétérinaire : un RDV reste « À venir » tant qu'il n'est pas marqué
  // terminé (même si l'heure est passée — « À clôturer »), et porte son
  // retard estimé en cascade (lib/utils/retards_rdv.dart).
  List<Map<String, dynamic>> get _avenir {
    final now = DateTime.now();
    if (_estClinique) {
      final retards = retardsEnCascade(_rdvs);
      return [
        for (final r in _rdvsFiltres)
          if (r['statut'] == 'confirme')
            {...r, if (retards[r['id'].toString()] != null) '_retard_min': retards[r['id'].toString()]},
      ];
    }
    // Ostéo / santé : retard estimé en cascade, trajets compris.
    // Toiletteur : même calcul (RDV à domicile possibles).
    final retards = AgendaContexte.catPro == 'sante' || AgendaContexte.catPro == 'toilettage'
        ? retardsEnCascade(_rdvs, cabinet: _cabinet, avecTrajets: true) : const <String, int>{};
    return [
      for (final r in _rdvsFiltres)
        if (r['statut'] == 'confirme' && (_clotureManuelle || (DateTime.tryParse(r['date_heure'] ?? '')?.isAfter(now) ?? false)))
          {...r, if (retards[r['id'].toString()] != null) '_retard_min': retards[r['id'].toString()]},
    ];
  }
  List<Map<String, dynamic>> get _historique {
    final now = DateTime.now();
    // Plus récents en haut.
    return historiqueTrie(_rdvsFiltres.where((r) {
      if (r['statut'] == 'demande') return false;
      if (r['statut'] == 'contre_proposition') return false;
      if (r['statut'] == 'confirme') {
        if (_clotureManuelle) return false;
        final dh = DateTime.tryParse(r['date_heure'] ?? '');
        return dh != null && dh.isBefore(now);
      }
      return true;
    }));
  }

  /// Onglets À venir et Historique : recherche par client / animal, jour, hospitalisations.
  Widget _buildAvecFiltreRdv(List<Map<String, dynamic>> tous, Widget Function(List<Map<String, dynamic>>) contenu) {
    final liste = historiqueFiltre(tous, recherche: _rechercheHistorique.text, jour: _jourHistorique, hospitalisations: _hospitalisationsSeules);
    if (tous.isEmpty) return contenu(tous);
    final avecHospit = AgendaContexte.catPro == 'veterinaire' && tous.any((r) => r['intervention_type'] != null);
    final actif = _rechercheHistorique.text.trim().isNotEmpty || _jourHistorique != null || _hospitalisationsSeules;
    final j = _jourHistorique;
    const style = TextStyle(fontFamily: 'Galey', fontSize: 13);
    Widget puce(bool val, String label) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ChoiceChip(
            label: Text(label, style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w600,
                color: _hospitalisationsSeules == val ? Colors.white : const Color(0xFF1F2A2E))),
            selected: _hospitalisationsSeules == val, showCheckmark: false,
            selectedColor: _teal, backgroundColor: const Color(0xFFF1F4F3), side: BorderSide.none,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => setState(() => _hospitalisationsSeules = val),
          ),
        );
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        child: Row(children: [
          Expanded(child: TextField(
            controller: _rechercheHistorique,
            onChanged: (_) => setState(() {}),
            style: style,
            decoration: InputDecoration(
              hintText: 'Client, animal, motif', hintStyle: style, isDense: true,
              prefixIcon: const Icon(Icons.search, size: 18),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            ),
          )),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: () async {
              final d = await showDatePicker(context: context, initialDate: j ?? DateTime.now(),
                  firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 365)), helpText: 'Date du RDV');
              if (d != null && mounted) setState(() => _jourHistorique = d);
            },
            icon: const Icon(Icons.calendar_today_outlined, size: 15),
            label: Text(j == null ? 'Date' : '${j.day.toString().padLeft(2, '0')}/${j.month.toString().padLeft(2, '0')}/${j.year}',
                style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w600)),
            style: OutlinedButton.styleFrom(foregroundColor: _teal, side: const BorderSide(color: _teal),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9), visualDensity: VisualDensity.compact),
          ),
        ]),
      ),
      if (avecHospit || actif)
        SizedBox(
          height: 46,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(16, 6, 16, 0), children: [
            if (avecHospit) ...[puce(false, 'Tous les RDV'), puce(true, 'Hospitalisations')],
            if (actif) TextButton(
              onPressed: () => setState(() { _rechercheHistorique.clear(); _jourHistorique = null; _hospitalisationsSeules = false; }),
              style: TextButton.styleFrom(foregroundColor: _teal, visualDensity: VisualDensity.compact),
              child: Text('${liste.length} résultat${liste.length > 1 ? 's' : ''} · Effacer',
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      Expanded(child: contenu(liste)),
    ]);
  }

  /// Actions sur un RDV depuis le planning de la clinique — mêmes flux que
  /// les cartes de l'agenda.
  bool _focusFait = false;
  void _ouvrirFocus() {
    final id = widget.focusRdvId;
    if (_focusFait || id == null) return;
    _focusFait = true;
    final rdv = _rdvs.where((r) => r['id']?.toString() == id).firstOrNull;
    if (rdv == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.dossierFocus && AgendaContexte.catPro == 'toilettage') {
        await showDossierToilettage(context, rdv,
            nomClient: rdv['_client_name']?.toString() ?? 'Client',
            prestation: (rdv['motif']?.toString() ?? '').trim().isEmpty ? 'Toilettage' : rdv['motif'].toString().trim(),
            animal: rdv['_animal_nom']?.toString() ?? rdv['animal_nom_manuel']?.toString(),
            depuisAgenda: true, onChanged: _loadRdvs);
        return;
      }
      if (!widget.modifierFocus) { _actionsRdv(rdv); return; }
      await _showModifierDialog(rdv);
      if (mounted) Navigator.pop(context);
    });
  }

  /// Propriétaire d'un animal, pour un RDV pris depuis sa fiche : client du
  /// dernier RDV chez moi, sinon propriétaire principal, sinon fiche client
  /// de la clinique (propriétaire sans appli).
  Future<Map<String, String?>> _clientDeLAnimal(String animalId) async {
    final supa = Supabase.instance.client;
    final res = <String, String?>{};
    try {
      final a = await supa.from('animaux').select('nom, client_clinique_id').eq('id', animalId).maybeSingle();
      res['animal_nom'] = a?['nom']?.toString();
      final pid = _resolveProProfileId();
      if (pid.isNotEmpty) {
        final r = await supa.from('rdv')
            .select('client_uid, client_profile_id, client_nom_manuel, client_telephone_manuel, client_email_manuel')
            .eq('pro_profile_id', pid).eq('animal_id', animalId)
            .order('date_heure', ascending: false).limit(1).maybeSingle();
        if ((r?['client_uid']?.toString() ?? '').isNotEmpty) {
          res['uid'] = r!['client_uid'].toString();
          res['profile_id'] = r['client_profile_id']?.toString();
        } else if ((r?['client_nom_manuel']?.toString() ?? '').isNotEmpty) {
          res['nom'] = r!['client_nom_manuel'].toString();
          res['tel'] = r['client_telephone_manuel']?.toString();
          res['email'] = r['client_email_manuel']?.toString();
          return res;
        }
      }
      if (res['uid'] == null) {
        final p = await supa.from('animaux_proprietes').select('uid_proprio, profile_id_proprio')
            .eq('animal_id', animalId).eq('role_proprio', 'principal').eq('statut', 'actif')
            .isFilter('date_fin', null).limit(1).maybeSingle();
        if ((p?['uid_proprio']?.toString() ?? '').isNotEmpty) {
          res['uid'] = p!['uid_proprio'].toString();
          res['profile_id'] = p['profile_id_proprio']?.toString();
        }
      }
      if (res['uid'] != null) {
        final prof = (res['profile_id'] ?? '').isEmpty ? null : await supa.from('user_profiles_complet')
            .select('firstname, lastname, nom').eq('id', res['profile_id']!).maybeSingle();
        final n = '${prof?['firstname'] ?? ''} ${prof?['lastname'] ?? ''}'.trim();
        res['nom'] = n.isNotEmpty ? n : ((prof?['nom']?.toString() ?? '').isNotEmpty ? prof!['nom'].toString() : 'Propriétaire');
      } else if (a?['client_clinique_id'] != null) {
        final c = await supa.from('clients_clinique').select('nom, prenom, telephone, email')
            .eq('id', a!['client_clinique_id']).maybeSingle();
        if (c != null) {
          res['nom'] = '${c['prenom'] ?? ''} ${c['nom'] ?? ''}'.trim();
          res['tel'] = c['telephone']?.toString();
          res['email'] = c['email']?.toString();
        }
      }
    } catch (_) {}
    return res;
  }

  Future<void> _actionsRdv(Map<String, dynamic> rdv) async {
    final id = rdv['id']?.toString();
    if (id == null) return;
    // Les flux cherchent le RDV dans _rdvs (noms, effets de bord).
    final i = _rdvs.indexWhere((r) => r['id'].toString() == id);
    if (i < 0) { _rdvs.add(rdv); } else { _rdvs[i] = {..._rdvs[i], ...rdv}; }
    final demande = rdv['statut'] == 'demande';
    final choix = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        Widget tuile(String v, IconData ic, String t, {Color c = _teal}) => ListTile(
          leading: Icon(ic, color: c),
          title: Text(t, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
          onTap: () => Navigator.pop(ctx, v),
        );
        return SafeArea(child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Text(rdv['motif']?.toString() ?? 'Rendez-vous',
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            if (demande) ...[
              tuile('accepter', Icons.check_circle_outline, 'Accepter / attribuer'),
              tuile('refuser', Icons.cancel_outlined, 'Refuser', c: Colors.redAccent),
            ] else if (rdv['statut'] == 'confirme') ...[
              tuile('modifier', Icons.edit_calendar_outlined, 'Modifier (heure, praticien…)'),
              tuile('notes', Icons.notes_outlined, 'Notes'),
              tuile('annuler', Icons.event_busy_outlined, 'Annuler le RDV', c: Colors.redAccent),
            ] else
              tuile('notes', Icons.notes_outlined, 'Notes'),
          ]),
        ));
      },
    );
    switch (choix) {
      case 'accepter': await _showAcceptDialog(rdv);
      case 'refuser': await _showCancelDialog(rdv, isRefus: true);
      case 'modifier': await _showModifierDialog(rdv);
      case 'notes': await _showNotesDialog(rdv);
      case 'annuler': await _showCancelDialog(rdv);
    }
  }

  /// RDV confirmés du même profil (et du même praticien en clinique) qui
  /// chevauchent [debut ; debut + duree[.
  Future<List<Map<String, dynamic>>> _conflitsCreneau(Map<String, dynamic> rdv, DateTime debut, int duree) async {
    final pid = (rdv['pro_profile_id'] ?? '').toString().isNotEmpty ? rdv['pro_profile_id'].toString() : _resolveProProfileId();
    if (pid.isEmpty) return [];
    final d0 = debut.toUtc();
    final f0 = d0.add(Duration(minutes: duree));
    try {
      final rows = await Supabase.instance.client.from('rdv')
          .select('id, date_heure, duree_minutes, motif, animal_nom_manuel, client_nom_manuel, instructeur_profile_id')
          .eq('pro_profile_id', pid).eq('statut', 'confirme').neq('id', rdv['id'].toString())
          .gte('date_heure', d0.subtract(const Duration(hours: 12)).toIso8601String())
          .lt('date_heure', f0.toIso8601String());
      final praticien = (rdv['instructeur_profile_id'] ?? '').toString();
      final res = <Map<String, dynamic>>[];
      for (final r in rows as List) {
        final d = DateTime.tryParse(r['date_heure']?.toString() ?? '')?.toUtc();
        if (d == null) continue;
        final f = d.add(Duration(minutes: (r['duree_minutes'] as num?)?.toInt() ?? 30));
        if (!f.isAfter(d0)) continue;
        if ((r['instructeur_profile_id'] ?? '').toString() != praticien) continue;
        res.add(Map<String, dynamic>.from(r as Map));
      }
      return res;
    } catch (_) {
      return [];
    }
  }

  /// true : pas de chevauchement, ou le pro accepte quand même.
  Future<bool> _accepterMalgreConflit(Map<String, dynamic> rdv, DateTime debut, int duree) async {
    final conflits = await _conflitsCreneau(rdv, debut, duree);
    if (conflits.isEmpty || !mounted) return true;
    String hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final lignes = [
      for (final c in conflits)
        () {
          final d = DateTime.parse(c['date_heure'].toString()).toLocal();
          final f = d.add(Duration(minutes: (c['duree_minutes'] as num?)?.toInt() ?? 30));
          final qui = [c['motif'], c['animal_nom_manuel'] ?? c['client_nom_manuel']]
              .where((x) => (x?.toString() ?? '').isNotEmpty).join(' · ');
          return '${hm(d)} – ${hm(f)}${qui.isNotEmpty ? ' : $qui' : ''}';
        }(),
    ];
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text('Créneau déjà occupé', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
      content: Text('Sur la durée prévue (${hm(debut)} – ${hm(debut.add(Duration(minutes: duree)))}), ce RDV chevauche :\n\n'
          '${lignes.join('\n')}', style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Changer l\'heure', style: TextStyle(fontFamily: 'Galey'))),
        TextButton(onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Accepter quand même', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700))),
      ],
    ));
    return ok == true;
  }

  Future<void> _showAcceptDialog(Map<String, dynamic> rdv) async {
    if (!await _choisirVeterinaire(rdv)) return;
    // Pré-remplir la durée depuis la config du pro selon le motif
    final motifLabel = rdv['motif']?.toString() ?? '';
    final motifKey = _motifToDuree[motifLabel];
    final rdvDuree = (rdv['duree_minutes'] as num?)?.toInt();
    // « Promenade 30 min » : la durée suit la prestation (une demande faite
    // depuis le site portait la longueur du créneau, ex. 15 min).
    int duree = dureeImposeeGarde(motifLabel) ?? rdvDuree ??
        (motifKey != null ? (_dureesMotifs[motifKey] ?? 30) : 30);
    // Plusieurs animaux : durée réglable par animal, durée du RDV = la somme.
    final detail = animauxDetailRdv(rdv);
    if (detail.isNotEmpty) {
      duree = detail.fold<int>(0, (s, a) => s + ((a['duree_minutes'] as num?)?.toInt() ?? 30));
    }

    // Garde à domicile pour la journée : pas d'heure/durée précise à saisir —
    // le pro choisit « journée » ou « demi-journée » (matin / après-midi).
    final ml = motifLabel.toLowerCase();
    final isGardeJournee = ml.contains('garde') && ml.contains('journ');
    // 'journee' (8h, 480) / 'matin' (8h, 240) / 'aprem' (14h, 240)
    String gardeType = duree <= 300 ? 'matin' : 'journee';

    final requestedDh = DateTime.tryParse(rdv['date_heure']?.toString() ?? '')?.toLocal();
    int preciseHour   = requestedDh?.hour   ?? 10;
    int preciseMinute = requestedDh?.minute  ?? 0;

    // Counter-proposal state
    bool isCounter         = false;
    DateTime counterDate   = requestedDh ?? DateTime.now().add(const Duration(days: 1));
    int counterHour        = requestedDh?.hour ?? 10;
    int counterMinute      = 0;

    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 32),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Handle
              Center(child: Container(
                  width: 36, height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),

              // ── Toggle Confirmer / Contre-proposition ─────────────────────
              // Garde-journée : pas de contre-proposition d'horaire (la date
              // est ce qui compte, une ligne par jour).
              if (!isGardeJournee)
              Row(children: [
                  Expanded(child: GestureDetector(
                    onTap: () => setModal(() => isCounter = false),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: !isCounter ? _teal : Colors.white,
                        border: Border.all(color: _teal),
                        borderRadius: const BorderRadius.horizontal(left: Radius.circular(10)),
                      ),
                      child: Center(child: Text('Confirmer',
                          style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14,
                              color: !isCounter ? Colors.white : _teal))),
                    ),
                  )),
                  Expanded(child: GestureDetector(
                    onTap: () => setModal(() => isCounter = true),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: isCounter ? _teal : Colors.white,
                        border: Border.all(color: _teal),
                        borderRadius: const BorderRadius.horizontal(right: Radius.circular(10)),
                      ),
                      child: Center(child: Text('Autre créneau',
                          style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14,
                              color: isCounter ? Colors.white : _teal))),
                    ),
                  )),
                ]),
              const SizedBox(height: 20),

              if (isCounter) ...[
                // ── Contre-proposition : date + heure ─────────────────────────
                const Text('Proposer un autre créneau',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 4),
                const Text('Le client recevra une notification avec votre proposition.',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 14),
                // Date selector
                GestureDetector(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: counterDate,
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                      locale: const Locale('fr'),
                    );
                    if (picked != null) setModal(() => counterDate = picked);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: _teal),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(children: [
                      const Icon(Icons.calendar_today_outlined, color: _teal, size: 18),
                      const SizedBox(width: 10),
                      Text(
                        '${counterDate.day.toString().padLeft(2, "0")}/${counterDate.month.toString().padLeft(2, "0")}/${counterDate.year}',
                        style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600, color: _teal),
                      ),
                    ]),
                  ),
                ),
                const SizedBox(height: 14),
                // Counter hours
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: List.generate(14, (i) => i + 7).map((h) {
                      final sel = counterHour == h;
                      return GestureDetector(
                        onTap: () => setModal(() => counterHour = h),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          margin: const EdgeInsets.only(right: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(
                            color: sel ? _teal : Colors.white,
                            border: Border.all(color: sel ? _teal : const Color(0xFFE4E7E2)),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text('$h h', style: TextStyle(
                              fontFamily: 'Galey', fontSize: 13,
                              fontWeight: sel ? FontWeight.w700 : FontWeight.normal,
                              color: sel ? Colors.white : const Color(0xFF1E2025))),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 10),
                // Counter minutes
                Row(children: [0, 15, 30, 45].map((m) {
                  final sel = counterMinute == m;
                  return GestureDetector(
                    onTap: () => setModal(() => counterMinute = m),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: sel ? _teal : Colors.white,
                        border: Border.all(color: sel ? _teal : const Color(0xFFE4E7E2)),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(m == 0 ? '00' : '$m',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                              fontWeight: sel ? FontWeight.w700 : FontWeight.normal,
                              color: sel ? Colors.white : const Color(0xFF1E2025))),
                    ),
                  );
                }).toList()),
                const SizedBox(height: 6),
                Text(
                  'Proposition : ${counterDate.day.toString().padLeft(2,"0")}/${counterDate.month.toString().padLeft(2,"0")} à ${counterHour.toString().padLeft(2,"0")}h${counterMinute.toString().padLeft(2,"0")}',
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: _teal, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(ctx, {
                      'confirmed':     false,
                      'isCounter':     true,
                      'counterYear':   counterDate.year,
                      'counterMonth':  counterDate.month,
                      'counterDay':    counterDate.day,
                      'counterHour':   counterHour,
                      'counterMinute': counterMinute,
                    }),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _teal, foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      elevation: 0,
                    ),
                    child: const Text('Envoyer la contre-proposition',
                        style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
                  ),
                ),
              ] else ...[
                if (isGardeJournee) ...[
                  const Text('Type de garde',
                      style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 12),
                  Wrap(spacing: 10, runSpacing: 10, children: [
                    ('journee', 'Journée complète'),
                    ('matin', 'Demi-journée (matin)'),
                    ('aprem', 'Demi-journée (après-midi)'),
                  ].map((o) {
                    final sel = gardeType == o.$1;
                    return GestureDetector(
                      onTap: () => setModal(() {
                        gardeType = o.$1;
                        duree = o.$1 == 'journee' ? 480 : 240;
                      }),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        decoration: BoxDecoration(
                          color: sel ? _teal : Colors.white,
                          border: Border.all(color: sel ? _teal : const Color(0xFFE4E7E2)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(o.$2, style: TextStyle(
                            fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600,
                            color: sel ? Colors.white : const Color(0xFF1E2025))),
                      ),
                    );
                  }).toList()),
                  const SizedBox(height: 24),
                ] else ...[
                  // ── Confirmer : heure exacte dans le créneau demandé ────────
                  const Text('Heure exacte du rendez-vous',
                      style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 4),
                  Text(
                    requestedDh != null
                        ? 'Créneau demandé : ${requestedDh.hour.toString().padLeft(2,"0")}h — ajustez si besoin'
                        : 'Proposez l\'heure exacte au client',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 16),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: List.generate(14, (i) => i + 7).map((h) {
                        final sel = preciseHour == h;
                        return GestureDetector(
                          onTap: () => setModal(() => preciseHour = h),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            margin: const EdgeInsets.only(right: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: sel ? _teal : Colors.white,
                              border: Border.all(color: sel ? _teal : const Color(0xFFE4E7E2)),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text('$h h', style: TextStyle(
                                fontFamily: 'Galey', fontSize: 13,
                                fontWeight: sel ? FontWeight.w700 : FontWeight.normal,
                                color: sel ? Colors.white : const Color(0xFF1E2025))),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(children: [0, 15, 30, 45].map((m) {
                    final sel = preciseMinute == m;
                    return GestureDetector(
                      onTap: () => setModal(() => preciseMinute = m),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        margin: const EdgeInsets.only(right: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: sel ? _teal : Colors.white,
                          border: Border.all(color: sel ? _teal : const Color(0xFFE4E7E2)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(m == 0 ? '00' : '$m',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                                fontWeight: sel ? FontWeight.w700 : FontWeight.normal,
                                color: sel ? Colors.white : const Color(0xFF1E2025))),
                      ),
                    );
                  }).toList()),
                  const SizedBox(height: 6),
                  Text(
                    'Heure confirmée : ${preciseHour.toString().padLeft(2, "0")}h${preciseMinute.toString().padLeft(2, "0")}',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: _teal, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 20),
                ],

                // ── Durée par animal (RDV à plusieurs animaux) ─────────────
                if (detail.isNotEmpty) ...[
                  const Text('Durée par animal',
                      style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 6),
                  Text('Sert à bloquer votre agenda — durée totale : ${dureeRdvLabel(duree)}.',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 10),
                  for (final a in detail)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(children: [
                        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(a['nom']?.toString() ?? '—',
                              style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w700)),
                          if ((a['motif']?.toString() ?? '').isNotEmpty)
                            Text(a['motif'].toString(), style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
                        ])),
                        DropdownButton<int>(
                          value: (a['duree_minutes'] as num?)?.toInt() ?? 30,
                          underline: const SizedBox.shrink(),
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 13.5, fontWeight: FontWeight.w700, color: _teal),
                          items: [
                            for (final d in {5, 10, 15, 20, 30, 45, 60, 75, 90, 120, (a['duree_minutes'] as num?)?.toInt() ?? 30}.toList()..sort())
                              DropdownMenuItem(value: d, child: Text(dureeRdvLabel(d))),
                          ],
                          onChanged: (v) {
                            if (v == null) return;
                            setModal(() {
                              a['duree_minutes'] = v;
                              duree = detail.fold<int>(0, (s, x) => s + ((x['duree_minutes'] as num?)?.toInt() ?? 30));
                            });
                          },
                        ),
                      ]),
                    ),
                  const SizedBox(height: 16),
                ],
                // ── Durée (commun) ──────────────────────────────────────────
                if (!isGardeJournee && detail.isEmpty) ...[
                  const Text('Durée du rendez-vous',
                      style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
                  const SizedBox(height: 6),
                  const Text('Sert à bloquer votre agenda — le client ne la verra pas.',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 14),
                  Wrap(spacing: 10, runSpacing: 10, children: [15, 30, 45, 60, 90, 120].map((d) {
                    final sel = duree == d;
                    return GestureDetector(
                      onTap: () => setModal(() => duree = d),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        decoration: BoxDecoration(
                          color: sel ? _teal : Colors.white,
                          border: Border.all(color: sel ? _teal : const Color(0xFFE4E7E2)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          d < 60 ? '$d min' : (d == 60 ? '1 h' : '${d ~/ 60} h${d % 60 > 0 ? " ${d % 60}" : ""}'),
                          style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600,
                              color: sel ? Colors.white : const Color(0xFF1E2025)),
                        ),
                      ),
                    );
                  }).toList()),
                  const SizedBox(height: 24),
                ],
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(ctx, {
                      'confirmed': true,
                      'isCounter': false,
                      'preciseHour': isGardeJournee ? (gardeType == 'aprem' ? 14 : 8) : preciseHour,
                      'preciseMinute': isGardeJournee ? 0 : preciseMinute,
                      'duree': isGardeJournee ? (gardeType == 'journee' ? 480 : 240) : duree,
                      'gardeType': isGardeJournee ? gardeType : null,
                    }),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _teal, foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      elevation: 0,
                    ),
                    child: const Text('Confirmer le RDV',
                        style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ),
    );

    if (result == null) return;

    // ── Contre-proposition ────────────────────────────────────────────────────
    if (result['isCounter'] == true) {
      final counterDh = DateTime(
        result['counterYear'] as int, result['counterMonth'] as int, result['counterDay'] as int,
        result['counterHour'] as int, result['counterMinute'] as int,
      ).toUtc();
      await _sendCounterProposal(rdv, counterDh);
      return;
    }

    if (result['confirmed'] != true) return;

    final dureeMinutes = result['duree'] as int;

    // Créneau déjà occupé (autre RDV confirmé sur la durée prévue) : prévenir.
    final debutChoisi = requestedDh != null
        ? DateTime(requestedDh.year, requestedDh.month, requestedDh.day,
            result['preciseHour'] as int, result['preciseMinute'] as int)
        : DateTime.tryParse(rdv['date_heure']?.toString() ?? '')?.toLocal();
    if (debutChoisi != null && !await _accepterMalgreConflit(rdv, debutChoisi, dureeMinutes)) return;

    // Plusieurs animaux : durées retenues par animal.
    if (detail.isNotEmpty) {
      try {
        await Supabase.instance.client.from('rdv').update({'animaux_detail': detail}).eq('id', rdv['id'].toString());
      } catch (e) {
        debugPrint('animaux_detail non enregistré : $e');
      }
    }
    if (requestedDh != null) {
      // Update date_heure with the precise time chosen by the pro
      final preciseDh = DateTime(
        requestedDh.year, requestedDh.month, requestedDh.day,
        result['preciseHour'] as int, result['preciseMinute'] as int,
      ).toUtc();
      await _updateStatutWithPreciseTime(rdv['id'].toString(), preciseDh, dureeMinutes);
    } else {
      await _updateStatut(rdv['id'].toString(), 'confirme', dureeMinutes: dureeMinutes);
    }
    // Pet-sitter : contrat, facture, clés (garde_acceptation.dart).
    if (User_Info.catPro == 'garde' && mounted) {
      await apresAcceptationGarde(context, [{...rdv, 'duree_minutes': dureeMinutes}]);
    }
  }

  Future<void> _sendCounterProposal(Map<String, dynamic> rdv, DateTime counterDh) async {
    try {
      final supa = Supabase.instance.client;
      await supa.from('rdv').update({
        'statut':     'contre_proposition',
        'date_heure': counterDh.toIso8601String(),
      }).eq('id', rdv['id']);

      final clientUid = rdv['client_uid'] as String?;
      if (clientUid != null) {
        final proName = User_Info.nameElevage.isNotEmpty ? User_Info.nameElevage : 'La pension';
        final local = counterDh.toLocal();
        final dateStr =
            '${local.day.toString().padLeft(2, "0")}/${local.month.toString().padLeft(2, "0")} '
            'à ${local.hour.toString().padLeft(2, "0")}h${local.minute.toString().padLeft(2, "0")}';
        await supa.from('notifications').insert({
          'uid':   clientUid,
          'type':  'rdv_contre_proposition',
          'title': '$proName vous propose un autre créneau',
          'body':  'Nouvelle proposition : le $dateStr — confirmez ou refusez dans vos RDV.',
          if ((rdv['client_profile_id'] as String?)?.isNotEmpty == true) 'profile_id': rdv['client_profile_id'],
          'data':  {'rdv_id': rdv['id']},
          'read':  false,
        });
      }
      await _loadRdvs();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Contre-proposition envoyée au client.',
              style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: Color(0xFF6E9E57),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  Future<void> _updateStatutWithPreciseTime(String rdvId, DateTime preciseDh, int dureeMinutes,
      {bool notifier = true, bool recharger = true}) async {
    try {
      final supa = Supabase.instance.client;
      await _updateConfirmation(rdvId, {
        'statut':               'confirme',
        'duree_minutes':        dureeMinutes,
        'date_heure':           preciseDh.toIso8601String(),
        'reminder_1h_sent':    false,  // reset si heure modifiée
        'reminder_15min_sent': false,
      });

      final rdv = _rdvs.firstWhere((r) => r['id'].toString() == rdvId, orElse: () => {});
      final clientUid = rdv['client_uid'] as String?;
      final proUid    = AgendaContexte.uid;
      final names = await _rdvEventNames(rdv);
      final proName = names.proName;
      final clientName = names.clientName;
      // Garde à domicile : on annonce « journée / demi-journée », pas une heure.
      final mlc = (rdv['motif']?.toString() ?? '').toLowerCase();
      final estGardeJournee = mlc.contains('garde') && mlc.contains('journ');
      final dateJour = '${preciseDh.toLocal().day.toString().padLeft(2, "0")}/${preciseDh.toLocal().month.toString().padLeft(2, "0")}';
      final heureTxt = '${preciseDh.toLocal().hour.toString().padLeft(2, "0")}h${preciseDh.toLocal().minute.toString().padLeft(2, "0")}';
      final bodyConfirme = estGardeJournee
          ? 'Garde confirmée pour le $dateJour — ${dureeMinutes >= 400 ? "journée complète" : preciseDh.toLocal().hour < 12 ? "matinée" : "après-midi"}.'
          : 'Votre rendez-vous est confirmé pour le $dateJour à $heureTxt';
      final motifTxt = (rdv['motif'] as String?)?.trim() ?? '';
      final titreClient = _rdvEventTitle(proSide: false, motif: motifTxt, other: proName);
      final titrePro = _rdvEventTitle(proSide: true, motif: motifTxt, other: clientName, animal: names.animalName);
      // Agenda client
      if (clientUid != null) {
        // Aussi écrit côté serveur (trigger rdv_agenda_sync) : jamais bloquant.
        try { await supa.from('agenda_events').upsert({
          'uid':           clientUid,
          'titre':         titreClient,
          'type':          _typeFromMotif(rdv['motif']?.toString()),
          'date_debut':    preciseDh.toIso8601String(),
          'animal_id':     rdv['animal_id'],
          'notes':         rdv['motif'],
          'rdv_id':        rdv['id'],
          'duree_minutes': dureeMinutes,
          'pro_profile_id': rdv['client_profile_id'],
        }, onConflict: 'rdv_id'); } catch (_) {}
        // Notify client
        if (notifier) await supa.from('notifications').insert({
          'uid':   clientUid,
          'type':  'rdv_confirme',
          'title': estGardeJournee ? 'Garde confirmée par $proName' : 'RDV confirmé par $proName',
          'body':  bodyConfirme,
          if ((rdv['client_profile_id'] as String?)?.isNotEmpty == true) 'profile_id': rdv['client_profile_id'],
          'data':  {'rdv_id': rdv['id'], if (rdv['animal_id'] != null) 'animal_id': rdv['animal_id'].toString()},
          'read':  false,
        });
      }
      // Agenda pension — couleur trick (no unique constraint needed)
      if (proUid != null) {
        try {
          await supa.from('agenda_events').delete()
              .eq('uid', proUid).eq('couleur', 'rdv:${rdv['id']}');
          await supa.from('agenda_events').insert({
            'uid':            proUid,
            'titre':          titrePro,
            'type':           _typeFromMotif(rdv['motif']?.toString()),
            'date_debut':     preciseDh.toIso8601String(),
            'animal_id':      rdv['animal_id'],
            'notes':          rdv['motif'],
            'duree_minutes':  dureeMinutes,
            'couleur':        'rdv:${rdv['id']}',
            'pro_profile_id': rdv['pro_profile_id'],
          });
        } catch (_) {}
      }
      // A60 — accès carnet santé automatique
      await _autoGrantAccess(rdv);
      if (recharger) await _loadRdvs();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  // ── Série pet-sitting (rdv.serie_id) : acceptée / refusée en une fois ──────

  String _jjmm(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';

  /// « 12 passages · du 14/10 au 08/11 · Lun, Mer, Ven · 09h00 et 18h00 »
  String _resumeSerie(List<Map<String, dynamic>> serie) {
    final dates = [for (final r in serie) DateTime.tryParse(r['date_heure']?.toString() ?? '')?.toLocal()]
        .whereType<DateTime>().toList()..sort();
    if (dates.isEmpty) return '${serie.length} passages';
    const noms = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];
    final jours = {for (final d in dates) d.weekday}.toList()..sort();
    final heures = {for (final d in dates) '${d.hour.toString().padLeft(2, '0')}h${d.minute.toString().padLeft(2, '0')}'}.toList()..sort();
    return [
      '${serie.length} passages',
      'du ${_jjmm(dates.first)} au ${_jjmm(dates.last)}',
      if (jours.length < 7) jours.map((j) => noms[j - 1]).join(', ') else 'tous les jours',
      heures.join(' et '),
    ].join(' · ');
  }

  Future<void> _accepterSerie(List<Map<String, dynamic>> serie) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Accepter la série', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
        content: Text('${_resumeSerie(serie)}\n\nTous les passages seront confirmés aux horaires demandés. '
            'Vous pourrez modifier un passage ensuite depuis « À venir ».',
            style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler', style: TextStyle(color: Colors.grey))),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Tout accepter', style: TextStyle(fontWeight: FontWeight.w700, color: _teal))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    for (final r in serie) {
      final dh = DateTime.tryParse(r['date_heure']?.toString() ?? '');
      if (dh == null) continue;
      final duree = dureeImposeeGarde(r['motif']?.toString()) ?? (r['duree_minutes'] as num?)?.toInt() ?? 30;
      await _updateStatutWithPreciseTime(r['id'].toString(), dh.toUtc(), duree, notifier: false, recharger: false);
    }
    final first = serie.first;
    final clientUid = first['client_uid'] as String?;
    if (clientUid != null) {
      final names = await _rdvEventNames(first);
      try {
        await Supabase.instance.client.from('notifications').insert({
          'uid': clientUid,
          'type': 'rdv_confirme',
          'title': 'Série confirmée par ${names.proName}',
          'body': '${first['motif'] ?? 'Prestation'} : ${_resumeSerie(serie)}.',
          if ((first['client_profile_id'] as String?)?.isNotEmpty == true) 'profile_id': first['client_profile_id'],
          'data': {'rdv_id': first['id'], 'serie_id': first['serie_id']},
          'read': false,
        });
      } catch (_) {}
    }
    await _loadRdvs();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${serie.length} passages confirmés', style: const TextStyle(fontFamily: 'Galey')),
        backgroundColor: _teal, behavior: SnackBarBehavior.floating,
      ));
      // Contrat, facture, clés (garde_acceptation.dart).
      await apresAcceptationGarde(context, serie);
    }
  }

  Future<void> _refuserSerie(List<Map<String, dynamic>> serie) async {
    var motifChoisi = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Refuser la série', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_resumeSerie(serie), style: const TextStyle(fontFamily: 'Galey', fontSize: 13)),
          const SizedBox(height: 10),
          MotifAnnulationField(onChanged: (m) => setD(() => motifChoisi = m)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler', style: TextStyle(color: Colors.grey))),
          TextButton(onPressed: motifChoisi.isEmpty ? null : () => Navigator.pop(ctx, true),
              child: Text('Refuser', style: TextStyle(color: motifChoisi.isEmpty ? Colors.grey : Colors.red.shade600, fontWeight: FontWeight.w700))),
        ],
      )),
    );
    final motif = motifChoisi;
    if (ok != true || !mounted) return;
    final supa = Supabase.instance.client;
    await supa.from('rdv').update({
      'statut': 'annule',
      if (motif.isNotEmpty) 'notes_annulation': motif,
    }).inFilter('id', [for (final r in serie) r['id']]);
    final first = serie.first;
    final clientUid = first['client_uid'] as String?;
    if (clientUid != null) {
      final proName = User_Info.nameElevage.isNotEmpty ? User_Info.nameElevage : 'Le pet-sitter';
      try {
        await supa.from('notifications').insert({
          'uid': clientUid,
          'type': 'rdv_refuse',
          'title': 'Demande refusée',
          'body': '$proName a refusé votre demande (${_resumeSerie(serie)})${motif.isNotEmpty ? ' — Motif : $motif' : ''}',
          if ((first['client_profile_id'] as String?)?.isNotEmpty == true) 'profile_id': first['client_profile_id'],
          'data': {'rdv_id': first['id'], 'serie_id': first['serie_id']},
          'read': false,
        });
      } catch (_) {}
    }
    await _loadRdvs();
  }

  Future<void> _showModifierDialog(Map<String, dynamic> rdv) async {
    final currentDh = DateTime.tryParse(rdv['date_heure']?.toString() ?? '')?.toLocal() ?? DateTime.now();
    DateTime date = DateTime(currentDh.year, currentDh.month, currentDh.day);
    int hour = currentDh.hour;
    int minute = currentDh.minute;
    int duree = (rdv['duree_minutes'] as num?)?.toInt() ?? 60;
    final motifCtrl = TextEditingController(text: rdv['motif']?.toString() ?? '');
    final lieuCtrl = TextEditingController(text: rdv['lieu']?.toString() ?? '');
    final notesCtrl = TextEditingController(text: rdv['notes_pro']?.toString() ?? '');
    String? instructeurProfileId = rdv['instructeur_profile_id']?.toString();
    if (instructeurProfileId != null && instructeurProfileId.isEmpty) instructeurProfileId = null;
    // Clinique avec salles : « Lieu » = à domicile ou une salle.
    // Salon (toiletteur) avec postes : champ « Poste » à part, le lieu reste libre.
    final sallesModif = (_estClinique || _estSalon)
        ? await chargerSallesDispo(_profilClinique(rdv), currentDh, duree, exclureRdv: rdv['id']?.toString())
        : const <SalleDispo>[];
    final avecPostes = _estSalon && sallesSontPostes(sallesModif);
    final avecSalles = _estClinique && sallesModif.isNotEmpty;
    var lieuChoix = _lieuInitial(rdv);
    if (avecPostes) lieuChoix = rdv['salle_id']?.toString() ?? kLieuAuto;
    if (lieuChoix != kLieuDomicile && avecSalles) lieuCtrl.clear();
    if (!mounted) return;

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 32),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: Container(width: 36, height: 4, margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
              const Text('Modifier le RDV', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 16),
              GestureDetector(
                onTap: () async {
                  final picked = await showDatePicker(context: ctx, initialDate: date,
                      firstDate: DateTime.now().subtract(const Duration(days: 365)),
                      lastDate: DateTime.now().add(const Duration(days: 365)), locale: const Locale('fr'));
                  if (picked != null) setModal(() => date = picked);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(color: Colors.white, border: Border.all(color: _teal), borderRadius: BorderRadius.circular(10)),
                  child: Row(children: [
                    const Icon(Icons.calendar_today_outlined, color: _teal, size: 18),
                    const SizedBox(width: 10),
                    Text('${date.day.toString().padLeft(2, "0")}/${date.month.toString().padLeft(2, "0")}/${date.year}',
                        style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600, color: _teal)),
                  ]),
                ),
              ),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: DropdownButtonFormField<int>(
                  initialValue: hour,
                  decoration: const InputDecoration(labelText: 'Heure', border: OutlineInputBorder()),
                  items: List.generate(14, (i) => i + 7).map((h) => DropdownMenuItem(value: h, child: Text('${h}h'))).toList(),
                  onChanged: (v) => setModal(() => hour = v ?? hour),
                )),
                const SizedBox(width: 8),
                Expanded(child: DropdownButtonFormField<int>(
                  initialValue: minute,
                  decoration: const InputDecoration(labelText: 'Minutes', border: OutlineInputBorder()),
                  items: const [0, 15, 30, 45].map((m) => DropdownMenuItem(value: m, child: Text(m.toString().padLeft(2, '0')))).toList(),
                  onChanged: (v) => setModal(() => minute = v ?? minute),
                )),
              ]),
              const SizedBox(height: 14),
              const Text('Durée', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [15, 30, 45, 60, 90, 120].map((d) {
                final sel = duree == d;
                return GestureDetector(
                  onTap: () => setModal(() => duree = d),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: sel ? _teal : Colors.white,
                      border: Border.all(color: sel ? _teal : Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(d < 60 ? '$d min' : d == 60 ? '1 h' : '${d ~/ 60} h',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: sel ? Colors.white : Colors.black87)),
                  ),
                );
              }).toList()),
              const SizedBox(height: 14),
              TextField(controller: motifCtrl, decoration: const InputDecoration(labelText: 'Motif', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              if (avecSalles) ...[
                LieuSalleField(
                  profileId: _profilClinique(rdv),
                  debut: DateTime(date.year, date.month, date.day, hour, minute),
                  dureeMinutes: duree, exclureRdv: rdv['id']?.toString(),
                  value: lieuChoix, onChanged: (v) => setModal(() => lieuChoix = v),
                ),
                if (lieuChoix == kLieuDomicile) ...[
                  const SizedBox(height: 10),
                  TextField(controller: lieuCtrl, decoration: const InputDecoration(
                      labelText: 'Adresse du domicile (facultatif)', border: OutlineInputBorder())),
                ],
              ] else
                TextField(controller: lieuCtrl, decoration: const InputDecoration(
                    labelText: 'Lieu', hintText: 'Au cabinet, au domicile du client…', border: OutlineInputBorder())),
              if (avecPostes) ...[
                const SizedBox(height: 12),
                LieuSalleField(
                  profileId: _profilClinique(rdv),
                  debut: DateTime(date.year, date.month, date.day, hour, minute),
                  dureeMinutes: duree, exclureRdv: rdv['id']?.toString(),
                  value: lieuChoix, onChanged: (v) => setModal(() => lieuChoix = v),
                ),
              ],
              const SizedBox(height: 12),
              if (_employes.isNotEmpty) ...[
                DropdownButtonFormField<String?>(
                  initialValue: instructeurProfileId,
                  decoration: InputDecoration(
                      labelText: _estClinique ? 'Praticien' : 'Intervenant assigné',
                      border: const OutlineInputBorder()),
                  items: [
                    DropdownMenuItem<String?>(value: null,
                        child: Text(AgendaContexte.pourEmployeur ? 'Titulaire de la clinique' : 'Moi')),
                    for (final e in _employes)
                      DropdownMenuItem<String?>(value: e.profileId, child: Text(e.nom)),
                  ],
                  onChanged: (v) => setModal(() => instructeurProfileId = v),
                ),
                const SizedBox(height: 12),
              ],
              TextField(controller: notesCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Notes (optionnel)', border: OutlineInputBorder())),
              const SizedBox(height: 20),
              SizedBox(width: double.infinity, child: ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(backgroundColor: _teal, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
                child: const Text('Enregistrer', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              )),
            ]),
          ),
        ),
      ),
    );

    if (result != true) return;
    final newDh = DateTime(date.year, date.month, date.day, hour, minute);
    await _modifierRdv(rdv, newDh, duree, motifCtrl.text.trim(), lieuCtrl.text.trim(),
        notesCtrl.text.trim(), instructeurProfileId, lieuChoix: avecSalles ? lieuChoix : null,
        posteChoix: avecPostes ? lieuChoix : null);
  }

  Future<void> _modifierRdv(Map<String, dynamic> rdv, DateTime newDh, int duree, String motif,
      String lieu, String notes, String? instructeurProfileId, {String? lieuChoix, String? posteChoix}) async {
    try {
      final supa = Supabase.instance.client;
      final rdvId = rdv['id'].toString();
      // Ne re-géocode que si le lieu a changé, pour éviter un appel réseau inutile
      // à chaque modification (durée, motif…) qui ne touche pas l'adresse.
      double? lieuLat;
      double? lieuLng;
      if (lieu.isNotEmpty && lieu != (rdv['lieu']?.toString() ?? '')) {
        final geo = await GeocodingHelper.geocode(lieu);
        lieuLat = geo?.lat;
        lieuLng = geo?.lng;
      } else if (lieu.isNotEmpty) {
        lieuLat = (rdv['lieu_lat'] as num?)?.toDouble();
        lieuLng = (rdv['lieu_lng'] as num?)?.toDouble();
      }
      // Vétérinaire au bloc ou indisponible sur le nouveau créneau (temps d'intervention d'un autre RDV).
      final pidRdv = rdv['pro_profile_id']?.toString() ?? '';
      if (pidRdv.isNotEmpty && mounted) {
        try {
          final occ = await supa.rpc('pm_plages_occupees', params: {'p_pro_profile_id': pidRdv,
            'p_debut': newDh.toUtc().toIso8601String(), 'p_fin': newDh.add(Duration(minutes: duree)).toUtc().toIso8601String()}) as List;
          final bloque = occ.where((o) => (o['statut'] == 'occupation' || o['statut'] == 'indisponible')
              && (o['praticien_profile_id']?.toString() ?? '') == (instructeurProfileId ?? '')).firstOrNull;
          if (bloque != null && bloque['statut'] == 'occupation' && (bloque['motif'] ?? '').toString().startsWith('Intervention')) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Ce créneau est pris par une intervention (bloc) du vétérinaire (${bloque['motif']}). Choisissez un autre horaire.',
                  style: const TextStyle(fontFamily: 'Galey'))));
            }
            return;
          }
          if (bloque != null && mounted) {
            final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
              content: Text('Le vétérinaire est pris à ce moment (${bloque['statut'] == 'occupation' ? (bloque['motif'] ?? 'bloc') : 'indisponible'}). Déplacer quand même ?',
                  style: const TextStyle(fontFamily: 'Galey')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Non')),
                TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Déplacer quand même')),
              ],
            ));
            if (ok != true) return;
          }
        } catch (_) {}
      }
      // Intervention déplacée : bloc et récupération décalés d'autant (horaires
      // cohérents, contrôlés en base), salle / indisponibilité du bloc aussi.
      final ancien = DateTime.tryParse(rdv['date_heure']?.toString() ?? '');
      final decal = ancien == null ? Duration.zero : newDh.difference(ancien);
      String? plus(dynamic iso) {
        final d = DateTime.tryParse(iso?.toString() ?? '');
        return d?.add(decal).toUtc().toIso8601String();
      }
      final inter = rdv['intervention_type'] != null && decal != Duration.zero;
      await supa.from('rdv').update({
        if (inter) ...{'bloc_debut': plus(rdv['bloc_debut']), 'bloc_fin': plus(rdv['bloc_fin']), 'heure_recuperation': plus(rdv['heure_recuperation'])},
        'date_heure': newDh.toIso8601String(),
        'duree_minutes': duree,
        'motif': motif.isNotEmpty ? motif : null,
        'lieu': lieu.isNotEmpty ? lieu : null,
        'lieu_lat': lieuLat,
        'lieu_lng': lieuLng,
        'notes_pro': notes.isNotEmpty ? notes : null,
        'instructeur_profile_id': instructeurProfileId,
        // Clinique : salle choisie (ou à domicile) ; « automatique » → la base choisit.
        if (lieuChoix != null) ...{
          'salle_id': null,
          ..._champsLieu(lieuChoix, rdv, adresse: lieu),
          if (lieuChoix == kLieuDomicile && lieu.isEmpty) 'lieu': 'À domicile',
        },
        // Salon : poste choisi (ou aucun).
        if (posteChoix != null) ...champsPoste(posteChoix),
        'reminder_48h_sent': false, 'reminder_24h_sent': false,
        'reminder_1h_sent': false, 'reminder_15min_sent': false,
      }).eq('id', rdvId);
      if (inter && rdv['bloc_debut'] != null && rdv['bloc_fin'] != null) {
        try {
          await supa.from('occupations_salle').update({'debut': plus(rdv['bloc_debut']), 'fin': plus(rdv['bloc_fin'])}).eq('rdv_id', rdvId);
          await supa.from('agenda_events').update({'date_debut': plus(rdv['bloc_debut']), 'date_fin': plus(rdv['bloc_fin'])}).eq('couleur', 'bloc:$rdvId');
        } catch (e) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('RDV déplacé, mais la salle de bloc n’a pas pu suivre : $e')));
        }
      }

      final clientUid = rdv['client_uid'] as String?;
      final proUid = AgendaContexte.uid;
      final names = await _rdvEventNames(rdv);
      final proName = names.proName;
      final clientName = names.clientName;
      final motifTitre = motif.trim().isNotEmpty ? motif.trim() : ((rdv['motif'] as String?)?.trim() ?? '');
      final titreClient = _rdvEventTitle(proSide: false, motif: motifTitre, other: proName);
      final titrePro = _rdvEventTitle(proSide: true, motif: motifTitre, other: clientName, animal: names.animalName);

      if (clientUid != null) {
        // Aussi écrit côté serveur (trigger rdv_agenda_sync) : jamais bloquant.
        try { await supa.from('agenda_events').upsert({
          'uid': clientUid, 'titre': titreClient, 'type': _typeFromMotif(motifTitre),
          'date_debut': newDh.toIso8601String(), 'animal_id': rdv['animal_id'],
          'notes': motif, 'rdv_id': rdvId, 'duree_minutes': duree,
          'pro_profile_id': rdv['client_profile_id'],
        }, onConflict: 'rdv_id'); } catch (_) {}
        await supa.from('notifications').insert({
          'uid': clientUid, 'type': 'rdv_modifie',
          'title': 'RDV modifié par $proName',
          'body': 'Votre rendez-vous a été mis à jour : ${newDh.day.toString().padLeft(2, "0")}/${newDh.month.toString().padLeft(2, "0")} à ${newDh.hour.toString().padLeft(2, "0")}h${newDh.minute.toString().padLeft(2, "0")}${lieu.isNotEmpty ? " — $lieu" : ""}',
          if ((rdv['client_profile_id'] as String?)?.isNotEmpty == true) 'profile_id': rdv['client_profile_id'],
          'data': {'rdv_id': rdvId, if (rdv['animal_id'] != null) 'animal_id': rdv['animal_id'].toString()}, 'read': false,
        });
      }
      if (proUid != null) {
        await supa.from('agenda_events').delete().eq('uid', proUid).eq('couleur', 'rdv:$rdvId');
        await supa.from('agenda_events').insert({
          'uid': proUid, 'titre': titrePro, 'type': _typeFromMotif(motifTitre),
          'date_debut': newDh.toIso8601String(), 'animal_id': rdv['animal_id'],
          'notes': motif, 'duree_minutes': duree, 'couleur': 'rdv:$rdvId',
          'pro_profile_id': rdv['pro_profile_id'],
        });
      }
      await _loadRdvs();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('RDV modifié.', style: TextStyle(fontFamily: 'Galey')),
          backgroundColor: Color(0xFF6E9E57), behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e is PostgrestException && e.code == 'P0001' ? e.message : 'Erreur : $e',
              style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red, behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  // Photographe — génère (ou récupère) le contrat de prestation et copie le
  // lien de signature, sur le modèle de _genererContratSignature (garde,
  // registre_visites_page.dart).
  // Contrat photo : logique partagée avec le dossier de la séance
  // (photographe_dossier_seance.dart) — formules Essentiel et Premium.
  /// Tous les pros : mon propre compte rendu ou mon contrat (photo / PDF) —
  /// miroir site DocumentProModal (boutons « Mon compte rendu » / « Mon contrat »).
  Future<void> _documentPro(Map<String, dynamic> rdv, String mode) async {
    final proNom = User_Info.nameElevage.trim().isNotEmpty ? User_Info.nameElevage.trim() : '${User_Info.firstname} ${User_Info.lastname}'.trim();
    final devis = mode == 'devis';
    if (await showDocumentProSheet(context, rdv: {...rdv, 'pro_profile_id': rdv['pro_profile_id'] ?? _resolveProProfileId()},
        mode: devis ? 'contrat' : mode,
        clientNom: rdv['_client_name']?.toString() ?? 'Client', animalNom: rdv['_animal_nom']?.toString() ?? '', proNom: proNom,
        catPro: AgendaContexte.catPro, titre: devis ? 'Devis — ${rdv['_client_name'] ?? 'Client'}' : null)) {
      _loadRdvs();
    }
  }

  /// Contrat : celui de PetsMatch (généré) ou le mien (photo / PDF chargé).
  Future<void> _choixContrat(Map<String, dynamic> rdv, Future<void> Function() generer) async {
    final choix = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.auto_awesome_outlined, color: _teal),
            title: const Text('Contrat PetsMatch', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            subtitle: const Text('Généré à partir du rendez-vous', style: TextStyle(fontFamily: 'Galey')),
            onTap: () => Navigator.pop(ctx, 'petsmatch')),
        ListTile(leading: const Icon(Icons.upload_file_outlined, color: _teal),
            title: const Text('Mon contrat', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            subtitle: const Text('Votre document (photo ou PDF), signé en ligne par le client', style: TextStyle(fontFamily: 'Galey')),
            onTap: () => Navigator.pop(ctx, 'mien')),
      ])),
    );
    if (choix == 'petsmatch') await generer();
    if (choix == 'mien') await _documentPro(rdv, 'contrat');
  }

  Future<void> _genererContratPhoto(Map<String, dynamic> rdv) async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    try {
      await genererContratPhoto(context, rdv, uid: uid, profileId: AgendaContexte.profileId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red, behavior: SnackBarBehavior.floating));
      }
    }
  }

  // Toiletteur — contrat de prestation (toilettage_dossier_seance.dart).
  Future<void> _genererContratToilettage(Map<String, dynamic> rdv) async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    try {
      await genererContratToilettage(context, rdv, uid: uid, profileId: AgendaContexte.profileId);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red, behavior: SnackBarBehavior.floating));
      }
    }
  }

  // Maréchal-ferrant — génère (ou récupère) le contrat de prestation, même
  // principe que _genererContratPhoto / _genererContratToilettage.
  Future<void> _genererContratMarechal(Map<String, dynamic> rdv) async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    final planCode = await PlanService.getPlanCode(uid, profilType: 'marechal_ferrant');
    if (planCode == 'free') {
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Signature — Abonnement requis',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            content: const Text('La signature électronique de contrats est disponible à partir de l\'abonnement Pro.',
                style: TextStyle(fontFamily: 'Galey')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer')),
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const SanteAbonnementPage(profilType: 'marechal_ferrant')));
                },
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
                child: const Text('👑 Voir les plans', style: TextStyle(fontFamily: 'Galey', color: Colors.white)),
              ),
            ],
          ),
        );
      }
      return;
    }
    try {
      final supa = Supabase.instance.client;
      final existing = await supa
          .from('documents_animaux')
          .select('token')
          .eq('rdv_id', rdv['id'])
          .eq('type', 'contrat_prestation_marechal')
          .maybeSingle();

      String? token = existing?['token'] as String?;
      if (token == null) {
        final row = await supa.from('documents_animaux').insert({
          'uid_eleveur': uid,
          if (AgendaContexte.profileId.isNotEmpty) 'pro_profile_id': AgendaContexte.profileId,
          'animal_id': rdv['animal_id'],
          'rdv_id': rdv['id'],
          'type': 'contrat_prestation_marechal',
          'titre': 'Contrat de prestation maréchalerie — ${rdv['_client_name'] ?? ''}',
          'statut': 'en_attente',
          'metadata': {
            'client_nom': rdv['_client_name'],
          },
        }).select('token').single();
        token = row['token'] as String?;
        final clientUid = rdv['client_uid']?.toString();
        if (clientUid != null && clientUid.isNotEmpty && token != null) {
          try {
            await supa.from('notifications').insert({
              'uid': clientUid,
              'type': 'contrat_invite',
              'title': '🐴 Contrat de prestation à signer',
              'body': 'Votre maréchal-ferrant vous envoie un contrat de prestation — vérifiez et signez',
              if ((rdv['client_profile_id']?.toString() ?? '').isNotEmpty) 'profile_id': rdv['client_profile_id'],
              'data': {'token': token, 'url': '$kSiteBaseUrl/signer-contrat/$token'},
              'read': false,
            });
          } catch (_) {}
        }
      } else {
        await supa.from('documents_animaux')
            .update({'statut': 'en_attente'})
            .eq('rdv_id', rdv['id'])
            .eq('type', 'contrat_prestation_marechal');
      }
      if (token == null) return;
      if (mounted) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => ContratSignaturePage(token: token),
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  // Photographe — facture (acompte ou complète) via le moteur commun.
  Future<void> _facturerPhoto(Map<String, dynamic> rdv) async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    final supa = Supabase.instance.client;

    double prixTotal = 0;
    int acomptePourcentage = 30;
    final prestationId = rdv['prestation_id']?.toString();
    if (prestationId != null && prestationId.isNotEmpty) {
      final prestation = await supa.from('prestations_photographe')
          .select('prix, acompte_pourcentage').eq('id', prestationId).maybeSingle();
      prixTotal = (prestation?['prix'] as num?)?.toDouble() ?? 0;
      acomptePourcentage = (prestation?['acompte_pourcentage'] as num?)?.toInt() ?? 30;
    }
    if (!mounted) return;

    final acompteMontant = prixTotal * acomptePourcentage / 100;
    final choix = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 18, 20, 4),
            child: Align(alignment: Alignment.centerLeft, child: Text('Facturer la prestation',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16))),
          ),
          ListTile(
            leading: const Icon(Icons.pending_actions_outlined, color: Color(0xFF0C5C6C)),
            title: const Text('Facture d\'acompte', style: TextStyle(fontFamily: 'Galey')),
            subtitle: prixTotal > 0
                ? Text('$acomptePourcentage % = ${acompteMontant.toStringAsFixed(2)} €', style: const TextStyle(fontFamily: 'Galey'))
                : null,
            onTap: () => Navigator.pop(ctx, 'acompte'),
          ),
          ListTile(
            leading: const Icon(Icons.receipt_long_outlined, color: Color(0xFF0C5C6C)),
            title: const Text('Facture complète / solde', style: TextStyle(fontFamily: 'Galey')),
            onTap: () => Navigator.pop(ctx, 'complete'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (choix == null || !mounted) return;

    final isAcompte = choix == 'acompte';
    final designation = isAcompte
        ? 'Acompte $acomptePourcentage % — prestation photographe'
        : 'Prestation photographe';
    final montantLigne = isAcompte ? acompteMontant : prixTotal;
    final note = isAcompte && prixTotal > 0
        ? 'Total de la prestation : ${prixTotal.toStringAsFixed(2)} € — solde de ${(prixTotal - acompteMontant).toStringAsFixed(2)} € facturé à la livraison.'
        : null;
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => CreerFacturePage(
        clientNom: rdv['_client_name']?.toString(),
        typeFacture: isAcompte ? 'acompte' : null,
        noteInitiale: note,
        lignesPrefill: [
          FacturePrefillLigne(designation: designation, prixHT: montantLigne, tauxTVA: 20),
        ],
      ),
    ));
  }

  // Toiletteur — facture (prix TTC, client et animal préremplis).
  Future<void> _facturerToilettage(Map<String, dynamic> rdv) async {
    await facturerToilettage(context, rdv, nomClient: rdv['_client_name']?.toString());
  }

  // Garde / pet-sitting — facture d'une prestation (promenade / garde-journée)
  // via le moteur commun `factures` ; une garde-journée sur plusieurs jours
  // propose de tout facturer en une fois.
  Future<void> _facturerGarde(Map<String, dynamic> rdv) async {
    await facturerGardeDepuisRdv(context, rdv);
  }

  // Santé animale (ostéo / paramédical), vétérinaire, maréchal-ferrant —
  // facture de consultation via le moteur commun `factures`.
  Future<void> _facturerConsultation(Map<String, dynamic> rdv) async {
    final prix = (rdv['prix'] as num?)?.toDouble() ??
        (rdv['prix_calcule'] as num?)?.toDouble() ?? 0;
    final libelle = AgendaContexte.catPro == 'marechal_ferrant'
        ? 'Intervention maréchalerie'
        : AgendaContexte.catPro == 'veterinaire'
            ? 'Consultation vétérinaire'
            : 'Séance ${User_Info.professionPro.isNotEmpty ? User_Info.professionPro.toLowerCase() : 'de soin'}';
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => CreerFacturePage(
        clientNom: rdv['_client_name']?.toString(),
        lignesPrefill: [
          FacturePrefillLigne(designation: libelle, prixHT: prix, tauxTVA: 20),
        ],
      ),
    ));
  }

  /// Noms à afficher dans les agenda_events d'un RDV, résolus depuis les
  /// PROFILS (client_profile_id / pro_profile_id) et jamais via is_main /
  /// User_Info.nameElevage — sinon un compte multi-profils voit le mauvais
  /// nom (ex. « RDV avec Pomsky de la Luna » au lieu du particulier).
  Future<({String proName, String clientName, String animalName})> _rdvEventNames(Map<String, dynamic> rdv) async {
    final supa = Supabase.instance.client;
    String proName = '';
    String animalName = (rdv['_animal_name'] ?? rdv['_animal_nom'] ?? rdv['animal_nom_manuel'])
            ?.toString().trim() ?? '';
    String clientName = (rdv['_client_name']?.toString().trim().isNotEmpty ?? false)
        ? rdv['_client_name'].toString().trim() : '';
    final cpid = (rdv['client_profile_id'] as String?)?.trim();
    var ppid = (rdv['pro_profile_id'] as String?)?.trim();
    // RDV pris sans pro_profile_id (ancien flux / bug de réservation) : le pro
    // confirme depuis son profil actif → c'est celui-là qu'il faut nommer,
    // pas User_Info.nameElevage (éleveur) qui donnerait « Pomsky de la Luna »
    // pour un RDV pet-sitter.
    if ((ppid == null || ppid.isEmpty) && AgendaContexte.profileId.isNotEmpty) {
      ppid = AgendaContexte.profileId;
    }
    try {
      final ids = <String>{if (cpid?.isNotEmpty ?? false) cpid!, if (ppid?.isNotEmpty ?? false) ppid!};
      if (ids.isNotEmpty) {
        final rows = await supa.from('user_profiles_complet')
            .select('id, firstname, lastname, nom').inFilter('id', ids.toList());
        for (final r in rows as List) {
          final nom = (r['nom'] as String?)?.trim() ?? '';
          final composed = '${r['firstname'] ?? ''} ${r['lastname'] ?? ''}'.trim();
          if (r['id'] == cpid) clientName = composed.isNotEmpty ? composed : (nom.isNotEmpty ? nom : clientName);
          if (r['id'] == ppid) proName = nom.isNotEmpty ? nom : (composed.isNotEmpty ? composed : proName);
        }
      }
    } catch (_) {}
    if (proName.isEmpty) {
      proName = User_Info.nameElevage.isNotEmpty
          ? User_Info.nameElevage
          : (User_Info.professionPro.isNotEmpty ? User_Info.professionPro : 'Le professionnel');
    }
    if (clientName.isEmpty) {
      final manual = rdv['client_nom_manuel']?.toString().trim();
      clientName = (manual?.isNotEmpty ?? false) ? manual! : 'Client';
    }
    if (animalName.isEmpty) {
      final aid = rdv['animal_id']?.toString();
      if (aid != null && aid.isNotEmpty) {
        try {
          final a = await supa.from('animaux').select('nom').eq('id', aid).maybeSingle();
          animalName = (a?['nom'] as String?)?.trim() ?? '';
        } catch (_) {}
      }
    }
    return (proName: proName, clientName: clientName, animalName: animalName);
  }

  /// Titre d'un agenda_event de RDV. Côté pro : privilégie « motif pour animal »
  /// (utile pour un pet-sitter / véto qui pense à l'animal, pas au payeur) ;
  /// côté client : « motif — pro ».
  String _rdvEventTitle({required bool proSide, String motif = '', String other = '', String animal = ''}) {
    final m = motif.trim();
    if (proSide) {
      if (m.isNotEmpty && animal.trim().isNotEmpty) return '$m pour ${animal.trim()}';
      if (m.isNotEmpty) return '$m — ${other.isEmpty ? 'client' : other}';
      return 'RDV avec ${other.isEmpty ? 'client' : other}';
    }
    if (m.isNotEmpty) return '$m — ${other.isEmpty ? 'le professionnel' : other}';
    return 'RDV avec ${other.isEmpty ? 'le professionnel' : other}';
  }

  Future<void> _updateStatut(String rdvId, String statut,
      {int? dureeMinutes, String? motifAnnulation}) async {
    try {
      final supa = Supabase.instance.client;
      final update = <String, dynamic>{
        'statut': statut,
        // Heure réelle de fin : base des retards en cascade.
        if (statut == 'termine') 'termine_at': DateTime.now().toUtc().toIso8601String(),
      };
      if (dureeMinutes != null) update['duree_minutes'] = dureeMinutes;
      if (motifAnnulation != null) update['notes_annulation'] = motifAnnulation;
      if (statut == 'confirme') {
        await _updateConfirmation(rdvId, update);
      } else {
        await supa.from('rdv').update(update).eq('id', rdvId);
      }

      final rdv = _rdvs.firstWhere(
        (r) => r['id'].toString() == rdvId,
        orElse: () => {},
      );
      final clientUid = rdv['client_uid'] as String?;

      if (statut == 'confirme' && clientUid != null) {
        final proUid2   = AgendaContexte.uid;
        final names = await _rdvEventNames(rdv);
        final proName = names.proName;
        final clientName2 = names.clientName;
        final motifTxt = (rdv['motif'] as String?)?.trim() ?? '';
        final titreClient = _rdvEventTitle(proSide: false, motif: motifTxt, other: proName);
        final titrePro = _rdvEventTitle(proSide: true, motif: motifTxt, other: clientName2, animal: names.animalName);
        final dhUtc = DateTime.tryParse(rdv['date_heure']?.toString() ?? '')?.toUtc();
        // Agenda client — écrit côté serveur (trigger rdv_agenda_sync) : la
        // RLS refuse l'écriture pour le compte du client, jamais bloquant.
        try { await supa.from('agenda_events').upsert({
          'uid':           clientUid,
          'titre':         titreClient,
          'type':          _typeFromMotif(motifTxt),
          'date_debut':    dhUtc?.toIso8601String() ?? rdv['date_heure'],
          'animal_id':     rdv['animal_id'],
          'notes':         rdv['motif'],
          'rdv_id':        rdv['id'],
          'pro_profile_id': rdv['client_profile_id'],
          if (dureeMinutes != null) 'duree_minutes': dureeMinutes,
        }, onConflict: 'rdv_id'); } catch (_) {}
        // Agenda pension — couleur trick (no unique constraint needed)
        if (proUid2 != null) {
          try {
            await supa.from('agenda_events').delete()
                .eq('uid', proUid2).eq('couleur', 'rdv:${rdv['id']}');
            await supa.from('agenda_events').insert({
              'uid':            proUid2,
              'titre':          titrePro,
              'type':           _typeFromMotif(motifTxt),
              'date_debut':     dhUtc?.toIso8601String() ?? rdv['date_heure'],
              'animal_id':      rdv['animal_id'],
              'notes':          rdv['motif'],
              if (dureeMinutes != null) 'duree_minutes': dureeMinutes,
              'couleur':        'rdv:${rdv['id']}',
              'pro_profile_id': rdv['pro_profile_id'],
            });
          } catch (_) {}
        }
        // A60 — accès carnet santé automatique
        await _autoGrantAccess(rdv);
      } else if (statut == 'termine' && clientUid != null) {
        // Séance terminée → invite la famille à laisser un avis sur le pro
        // (réutilise le flux avis_pro / la vitrine publique). Une seule fois :
        // pas de relance si un avis existe déjà, ni si la notif a déjà été posée.
        await _demanderAvis(rdv, clientUid);
      } else if ((statut == 'annule' || statut == 'refuse') && rdv.isNotEmpty) {
        await supa.from('agenda_events').delete().eq('rdv_id', rdv['id']); // client
        final proUidDel = AgendaContexte.uid;
        if (proUidDel != null) {
          try {
            await supa.from('agenda_events').delete()
                .eq('uid', proUidDel).eq('couleur', 'rdv:${rdv['id']}');
          } catch (_) {}
        }

        // Notify client
        if (clientUid != null) {
          final proName = User_Info.nameElevage.isNotEmpty
              ? User_Info.nameElevage
              : User_Info.professionPro.isNotEmpty ? User_Info.professionPro : 'Le professionnel';
          final motifPart = (motifAnnulation?.isNotEmpty == true) ? ' — Motif : $motifAnnulation' : '';
          await supa.from('notifications').insert({
            'uid':   clientUid,
            'type':  statut == 'refuse' ? 'rdv_refuse' : 'rdv_annule',
            'title': statut == 'refuse' ? 'Demande de RDV refusée' : 'RDV annulé',
            'body':  statut == 'refuse'
                ? '$proName a refusé votre demande de RDV$motifPart'
                : 'Votre RDV avec $proName a été annulé$motifPart',
            if ((rdv['client_profile_id'] as String?)?.isNotEmpty == true) 'profile_id': rdv['client_profile_id'],
            'data':  {'rdv_id': rdv['id']},
            'read':  false,
          });
        }
      }

      await _loadRdvs();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  /// Après une séance terminée : notif « Donnez votre avis » à la famille,
  /// une seule fois (pas de relance si un avis existe déjà ou si la notif a
  /// déjà été envoyée pour ce RDV).
  Future<void> _demanderAvis(Map<String, dynamic> rdv, String clientUid) async {
    // Photographe : l'avis est demandé à la livraison des photos (le
    // travail n'est pas terminé à la fin de la séance).
    if (AgendaContexte.catPro == 'photographe') return;
    try {
      final supa = Supabase.instance.client;
      final proUid = AgendaContexte.uid;
      if (proUid == null) return;
      final proProfileId = rdv['pro_profile_id']?.toString();
      final rdvId = rdv['id']?.toString();

      // Déjà un avis de ce client pour ce pro ?
      var avisQ = supa.from('avis_pro').select('id').eq('pro_uid', proUid).eq('client_uid', clientUid);
      if (proProfileId != null && proProfileId.isNotEmpty) {
        avisQ = avisQ.eq('pro_profile_id', proProfileId);
      }
      final existingAvis = await avisQ.limit(1).maybeSingle();
      if (existingAvis != null) return;

      // Notif déjà postée pour ce RDV ?
      if (rdvId != null) {
        final dup = await supa.from('notifications').select('id')
            .eq('uid', clientUid).eq('type', 'avis_demande')
            .contains('data', {'rdv_id': rdvId}).limit(1).maybeSingle();
        if (dup != null) return;
      }

      final proName = User_Info.nameElevage.isNotEmpty
          ? User_Info.nameElevage
          : User_Info.professionPro.isNotEmpty ? User_Info.professionPro : 'votre professionnel';
      await supa.from('notifications').insert({
        'uid': clientUid,
        'type': 'avis_demande',
        'title': 'Votre avis compte',
        'body': 'Comment s\'est passée votre séance avec $proName ? Laissez un avis.',
        if ((rdv['client_profile_id'] as String?)?.isNotEmpty == true) 'profile_id': rdv['client_profile_id'],
        'data': {
          'rdv_id': rdvId,
          'pro_uid': proUid,
          if (proProfileId != null && proProfileId.isNotEmpty) 'pro_profile_id': proProfileId,
          'pro_nom': proName,
          'url': '/services/pro/$proUid?avis=1${proProfileId != null && proProfileId.isNotEmpty ? '&profileId=$proProfileId' : ''}',
        },
        'read': false,
      });
    } catch (_) {}
  }

  Future<void> _showCancelDialog(Map<String, dynamic> rdv, {bool isRefus = false}) async {
    // Motif obligatoire (liste + « Autre »), envoyé au client.
    var motif = '';
    final label = isRefus ? 'Refuser' : 'Annuler';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setModal) => Padding(
        padding: EdgeInsets.fromLTRB(24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 32),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 36, height: 4, margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
          Text('$label ce RDV',
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 4),
          const Text('Le motif sera envoyé au client.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 16),
          MotifAnnulationField(onChanged: (m) => setModal(() => motif = m)),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: motif.isEmpty ? null : () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade600, foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                elevation: 0,
              ),
              child: Text('$label ce RDV',
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
            ),
          ),
        ]),
      )),
    );
    if (ok != true || !mounted) return;
    await _updateStatut(rdv['id'].toString(), 'annule', motifAnnulation: motif);
  }

  void _contactClient(Map<String, dynamic> rdv) {
    final name = rdv['_client_name']?.toString() ?? 'le client';
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 36, height: 4, margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
          Text('Contacter $name',
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 12),
          const Text('Utilisez la messagerie intégrée pour contacter ce client directement.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 14, color: Colors.grey)),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(context, MaterialPageRoute(builder: (_) => MessagePage()));
              },
              icon: const Icon(Icons.message_outlined),
              label: const Text('Ouvrir la messagerie', style: TextStyle(fontFamily: 'Galey')),
              style: OutlinedButton.styleFrom(
                foregroundColor: _teal,
                side: const BorderSide(color: _teal),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Future<void> _showNotesDialog(Map<String, dynamic> rdv) async {
    String notes = (rdv['notes_pro'] as String?) ?? '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Notes (visibles par vous seul)',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
        content: TextFormField(
          initialValue: notes,
          maxLines: 4,
          style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
          decoration: InputDecoration(
            hintText: 'Ajouter des notes…',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            contentPadding: const EdgeInsets.all(12),
          ),
          onChanged: (v) => notes = v,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Enregistrer',
                style: TextStyle(color: _teal, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    try {
      await Supabase.instance.client
          .from('rdv')
          .update({'notes_pro': notes})
          .eq('id', rdv['id']);
      if (!mounted) return;
      setState(() {
        final idx = _rdvs.indexWhere((r) => r['id'] == rdv['id']);
        if (idx != -1) _rdvs[idx] = {..._rdvs[idx], 'notes_pro': notes};
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Note enregistrée', style: TextStyle(fontFamily: 'Galey')),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
        backgroundColor: Colors.red,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
      ));
    }
  }

  // ── VET07 — Retard ───────────────────────────────────────────────────────────

  Future<void> _showRetardDialog() async {
    int delai = 15;
    final msgCtrl = TextEditingController();
    bool sending = false;
    // Clinique : retard d'UN vétérinaire ('' = titulaire), ou de toute la
    // clinique ('*'). Praticien employé : le sien par défaut.
    String praticien = _estClinique ? (AgendaContexte.pourEmployeur ? '*' : '') : '*';
    if (_estClinique && AgendaContexte.pourEmployeur) {
      final moi = await AgendaContexte.monProfil();
      if (moi != null && _employes.any((e) => e.profileId == moi)) praticien = moi;
    }
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 32),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(child: Container(
                width: 36, height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
            Row(children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 22),
              const SizedBox(width: 8),
              const Text('Signaler un retard',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 17)),
            ]),
            const SizedBox(height: 4),
            const Text('Vos clients avec un RDV dans les 3 prochaines heures seront notifiés.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
            if (_estClinique && _employes.isNotEmpty) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: praticien,
                decoration: const InputDecoration(labelText: 'Vétérinaire en retard', border: OutlineInputBorder(), isDense: true),
                items: [
                  DropdownMenuItem(value: '',
                      child: Text(AgendaContexte.pourEmployeur ? 'Titulaire de la clinique' : 'Moi')),
                  for (final e in _employes) DropdownMenuItem(value: e.profileId, child: Text(e.nom)),
                  const DropdownMenuItem(value: '*', child: Text('Toute la clinique')),
                ],
                onChanged: (v) => setModal(() => praticien = v ?? '*'),
              ),
            ],
            const SizedBox(height: 20),
            const Text('Délai estimé',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 14)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8, runSpacing: 8,
              children: [15, 30, 45, 60, 90].map((d) {
                final sel = delai == d;
                return GestureDetector(
                  onTap: () => setModal(() => delai = d),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    decoration: BoxDecoration(
                      color: sel ? Colors.orange : Colors.white,
                      border: Border.all(color: sel ? Colors.orange : const Color(0xFFE4E7E2)),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      d < 60 ? '$d min' : '${d ~/ 60} h',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                          fontWeight: sel ? FontWeight.w700 : FontWeight.normal,
                          color: sel ? Colors.white : const Color(0xFF1E2025)),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: msgCtrl,
              maxLength: 140,
              style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Message optionnel pour vos clients…',
                hintStyle: const TextStyle(fontFamily: 'Galey', color: Colors.grey),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                contentPadding: const EdgeInsets.all(12),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: sending ? null : () async {
                  setModal(() => sending = true);
                  Navigator.pop(ctx);
                  await _sendRetard(delai, msgCtrl.text.trim(), praticien);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
                child: sending
                    ? const SizedBox(height: 20, width: 20,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : const Text('Envoyer la notification',
                        style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _sendRetard(int delaiMinutes, String message, [String praticien = '*']) async {
    try {
      final fn = FirebaseFunctions.instanceFor(region: 'europe-west1')
          .httpsCallable('sendRetardNotification');
      final pid = _resolveProProfileId();
      final result = await fn.call({
        'delaiMinutes': delaiMinutes, 'message': message,
        // Profil concerné (multi-profil) + vétérinaire (clinique).
        if (pid.isNotEmpty) 'proProfileId': pid,
        'praticienProfileId': praticien,
      });
      final notified = (result.data as Map?)?['notified'] as int? ?? 0;
      if (mounted) {
        setState(() => _retardDeclare = true);
        final delaiText = delaiMinutes < 60 ? '$delaiMinutes min' : '${delaiMinutes ~/ 60} h';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
            notified > 0
                ? 'Retard de $delaiText signalé — $notified client(s) notifié(s).'
                : 'Retard signalé. Aucun client avec RDV dans les 3h.',
            style: const TextStyle(fontFamily: 'Galey'),
          ),
          backgroundColor: Colors.orange,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  // ── RDV créé manuellement par le pro (walk-in, téléphone…) ──────────────────

  /// [praticienInit] '' = titulaire ; [dateInit] / [salleInit] : depuis le
  /// planning de la clinique (créneau touché).
  Future<void> _showNouveauRdvDialog({DateTime? dateInit, String? praticienInit, String? salleInit,
      String? animalInit, String? motifInit, bool sejourInit = false, List<Map<String, dynamic>>? animauxInit}) async {
    final clientNomCtrl = TextEditingController();
    final clientTelCtrl = TextEditingController();
    final clientEmailCtrl = TextEditingController();
    final animalNomCtrl = TextEditingController();
    final motifCtrl     = TextEditingController();
    final notesCtrl     = TextEditingController();
    DateTime date = dateInit ?? DateTime.now();
    TimeOfDay heure = dateInit != null ? TimeOfDay.fromDateTime(dateInit) : TimeOfDay.now();
    int duree = 30;
    // Prochain RDV d'un dossier à plusieurs animaux : un ou plusieurs à cocher
    // (prestation et durée de chacun reprises). Miroir site : NouveauRdvModal.
    final animauxRdv = [for (final a in animauxInit ?? const <Map<String, dynamic>>[]) if ((a['id']?.toString() ?? '').isNotEmpty) a];
    final cochesAnimaux = <String>{for (final a in animauxRdv) a['id'].toString()};
    List<Map<String, dynamic>> animauxCoches() => [for (final a in animauxRdv) if (cochesAnimaux.contains(a['id'].toString())) a];
    void majAnimaux() {
      final ch = animauxCoches();
      animalNomCtrl.text = ch.map((a) => (a['nom'] ?? '').toString()).where((n) => n.isNotEmpty).join(' + ');
      final total = ch.fold<int>(0, (t, a) => t + ((a['duree_minutes'] as num?)?.toInt() ?? 0));
      if (total > 0) duree = total;
    }
    // Garde sur plusieurs jours : une ligne rdv par jour (miroir site : creerSejour).
    final estGarde = AgendaContexte.catPro == 'garde';
    bool sejour = estGarde && sejourInit;
    DateTime? dateFinSejour;
    // Vétérinaire : RDV « Intervention » (détartrage, stérilisation…) — dépôt,
    // temps d'intervention, récupération prévue, consignes au propriétaire.
    final estVeto = AgendaContexte.catPro == 'veterinaire';
    String intervention = '';
    TimeOfDay recup = const TimeOfDay(hour: 17, minute: 0);
    DateTime? jourRecup; // null = jour du dépôt
    TimeOfDay? bloc;
    int blocDuree = 60;
    final consignesCtrl = TextEditingController();
    bool consignesModifiees = false;
    final consignesDefaut = estVeto ? await consignesPreopDefaut(AgendaContexte.profileId) : kConsignesPreopDefaut;
    // Salle de bloc (salles de type « chirurgie ») : réservée pendant le temps d'intervention.
    var sallesBloc = <Map<String, dynamic>>[];
    if (estVeto && AgendaContexte.profileId.isNotEmpty) {
      try {
        sallesBloc = List<Map<String, dynamic>>.from(await Supabase.instance.client.from('salles_clinique').select('id, nom')
            .eq('clinique_profile_id', AgendaContexte.profileId).eq('actif', true).eq('type_salle', 'chirurgie').order('ordre'));
      } catch (_) {}
    }
    String? salleBloc = sallesBloc.isNotEmpty ? sallesBloc.first['id'].toString() : null;
    void choisirIntervention(String k) {
      final ancien = libelleIntervention(intervention);
      intervention = k;
      blocDuree = kSousTypesIntervention.where((t) => t.key == k).firstOrNull?.duree ?? 60;
      if (!consignesModifiees) consignesCtrl.text = consignesDefaut[k] ?? '';
      if (motifCtrl.text.trim().isEmpty || motifCtrl.text.trim() == ancien) motifCtrl.text = libelleIntervention(k);
    }
    String hm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}h${t.minute.toString().padLeft(2, '0')}';
    bool saving = false;
    String? error;
    // Recherche d'un compte PetsMatch existant (téléphone OU email).
    bool searching = false;
    Map<String, dynamic>? foundUser;   // {uid, prenom, nom, email, profile_id}
    bool searched = false;             // au moins une recherche effectuée
    String? linkedUid, linkedProfileId, linkedNom;
    // Clinique : patient de la clinique (propriétaire hors appli) — remplit
    // client + animal et rattache le RDV à sa fiche (animal_id).
    String? patientAnimalId;
    // Puce : animal et propriétaire retrouvés (miroir site NouveauRdvModal).
    final puceCtrl = TextEditingController();
    bool puceCherche = false, puceIntrouvable = false;
    Map<String, dynamic>? puceRes;
    // Planning du jour choisi + créneaux libres (créneaux ouverts moins RDV pris).
    String? jourCharge;
    List<String> libres = [];
    List<String> planningJour = [];
    // Temps de bloc (interventions) et indisponibilités du vétérinaire, ce jour-là.
    var blocsJour = <({DateTime debut, int duree, String libelle})>[];
    Future<void> chargerJour(void Function(void Function()) setModal) async {
      final cle = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}|$duree';
      if (jourCharge == cle) return;
      jourCharge = cle;
      final supa = Supabase.instance.client;
      final pid = _resolveProProfileId();
      final jour = cle.split('|').first;
      try {
        final debut = DateTime(date.year, date.month, date.day), fin = debut.add(const Duration(days: 1));
        final res = await Future.wait([
          supa.from('creneaux_pro').select('heure_debut').eq('pro_uid', AgendaContexte.uid ?? '')
              .eq('pro_profile_id', pid).eq('date', jour).eq('statut', 'disponible').order('heure_debut'),
          supa.from('rdv').select('date_heure, duree_minutes, animal_nom_manuel, client_nom_manuel, motif')
              .eq('pro_profile_id', pid).gte('date_heure', debut.toUtc().toIso8601String())
              .lt('date_heure', fin.toUtc().toIso8601String()).not('statut', 'in', '(annule,refuse)').order('date_heure'),
        ]);
        var occ = <dynamic>[];
        try {
          occ = await supa.rpc('pm_plages_occupees', params: {'p_pro_profile_id': pid,
            'p_debut': debut.toUtc().toIso8601String(), 'p_fin': fin.toUtc().toIso8601String()}) as List;
        } catch (_) {}
        blocsJour = [
          for (final o in occ)
            if ((o['statut'] == 'occupation' || o['statut'] == 'indisponible')
                && (o['praticien_profile_id']?.toString() ?? '') == (praticienInit ?? ''))
              (debut: DateTime.parse(o['date_heure'].toString()).toLocal(), duree: (o['duree_minutes'] as num?)?.toInt() ?? 30,
               libelle: o['statut'] == 'occupation' ? ((o['motif'] ?? '').toString().isEmpty ? 'Bloc / salle occupée' : o['motif'].toString()) : 'Indisponible'),
        ];
        final pris = [
          for (final r in res[1] as List)
            (debut: DateTime.parse(r['date_heure'].toString()).toLocal(), duree: (r['duree_minutes'] as num?)?.toInt() ?? 30,
             libelle: [r['animal_nom_manuel'], r['client_nom_manuel'], r['motif']].map((x) => (x ?? '').toString().trim()).where((x) => x.isNotEmpty).join(' · ')),
          ...blocsJour,
        ]..sort((a, b) => a.debut.compareTo(b.debut));
        String hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
        final heures = {for (final c in res[0] as List) c['heure_debut'].toString().substring(0, 5)}.toList();
        setModal(() {
          planningJour = [for (final p in pris) '${hm(p.debut)} – ${hm(p.debut.add(Duration(minutes: p.duree)))} · ${p.libelle.isEmpty ? 'RDV' : p.libelle}'];
          libres = heures.where((h) {
            final d = DateTime(date.year, date.month, date.day, int.parse(h.substring(0, 2)), int.parse(h.substring(3, 5)));
            final f = d.add(Duration(minutes: duree));
            return d.isAfter(DateTime.now()) && !pris.any((p) => d.isBefore(p.debut.add(Duration(minutes: p.duree))) && f.isAfter(p.debut));
          }).toList();
        });
      } catch (_) {}
    }
    Future<void> chercherPuce(void Function(void Function()) setModal) async {
      final n = puceCtrl.text.replaceAll(RegExp(r'[\s-]'), '');
      if (n.isEmpty) return;
      setModal(() { puceCherche = true; puceRes = null; puceIntrouvable = false; });
      try {
        final supa = Supabase.instance.client;
        final hits = await supa.rpc('pm_puce_existante', params: {'p_identification': n, 'p_profile': _resolveProProfileId()}) as List;
        if (hits.isEmpty) { setModal(() { puceCherche = false; puceIntrouvable = true; }); return; }
        final h = Map<String, dynamic>.from(hits.first as Map);
        var ownerNom = '';
        if (h['owner_profile_id'] != null) {
          final up = await supa.from('user_profiles_complet').select('firstname, lastname, nom').eq('id', h['owner_profile_id']).maybeSingle();
          ownerNom = '${up?['firstname'] ?? ''} ${up?['lastname'] ?? ''}'.trim();
          if (ownerNom.isEmpty) ownerNom = up?['nom']?.toString() ?? '';
        }
        h['_owner_nom'] = ownerNom.isEmpty ? 'Propriétaire' : ownerNom;
        setModal(() { puceRes = h; puceCherche = false; });
      } catch (_) {
        setModal(() { puceCherche = false; puceIntrouvable = true; });
      }
    }
    // Client choisi dans mes clients : compte PetsMatch → RDV à son nom, sinon
    // coordonnées du fichier.
    void choisirClient(Map<String, dynamic> p, void Function(void Function()) setModal) {
      setModal(() {
        patientAnimalId = p['animal_id']?.toString();
        animalNomCtrl.text = p['animal_nom']?.toString() ?? '';
        if (p['client_uid'] != null && p['client_profile_id'] != null) {
          linkedUid = p['client_uid'].toString();
          linkedProfileId = p['client_profile_id'].toString();
          final nom = p['client_nom']?.toString() ?? '';
          linkedNom = nom.isEmpty ? 'Client' : nom;
        } else {
          linkedUid = null; linkedProfileId = null; linkedNom = null;
          clientNomCtrl.text = p['client_nom']?.toString() ?? '';
          clientTelCtrl.text = p['telephone']?.toString() ?? '';
          clientEmailCtrl.text = p['email']?.toString() ?? '';
        }
      });
    }
    // Fiche créée ou rattachée (nouveau client, puce) : sélectionnée d'office.
    Future<void> ouvrirFiche(void Function(void Function()) setModal, {String? puce, String? rattacher}) async {
      final id = await Navigator.push<String?>(context, MaterialPageRoute(
          builder: (_) => NouveauPatientCliniquePage(cliniqueProfileId: _resolveProProfileId(), estClinique: _estClinique,
              puceInitiale: puce, rattacherAnimalId: rattacher)));
      if (id == null || id.isEmpty) return;
      final p = await _patientParAnimal(id);
      setModal(() { puceRes = null; puceIntrouvable = false; puceCtrl.clear(); });
      if (p != null) choisirClient(p, setModal);
    }
    Future<void> utiliserPuce(void Function(void Function()) setModal) async {
      final h = puceRes;
      if (h == null) return;
      final aVous = h['a_vous'] == true, dejaLie = h['deja_lie'] == true;
      if (aVous || dejaLie) {
        // Déjà dans mes clients : animal et propriétaire repris de la fiche.
        final p = await _patientParAnimal(h['animal_id'].toString());
        if (p != null) {
          choisirClient(p, setModal);
          setModal(() { puceRes = null; puceCtrl.clear(); });
          return;
        }
      } else if (h['owner_uid'] != null && h['owner_profile_id'] != null) {
        // Compte PetsMatch : RDV au nom du propriétaire (il l'a demandé par téléphone).
        linkedUid = h['owner_uid'].toString();
        linkedProfileId = h['owner_profile_id'].toString();
        linkedNom = h['_owner_nom'].toString();
      } else if (h['detenteur'] == 'pro') {
        // Fiche créée par un autre pro : ajoutée à mes clients, propriétaire à saisir.
        await ouvrirFiche(setModal, rattacher: h['animal_id'].toString());
        return;
      }
      setModal(() {
        patientAnimalId = h['animal_id']?.toString();
        animalNomCtrl.text = h['nom']?.toString() ?? '';
        puceRes = null;
        puceCtrl.clear();
      });
    }
    // Depuis la fiche d'un patient : animal + propriétaire pré-remplis (le RDV
    // arrive dans l'agenda du propriétaire et de ses co-propriétaires).
    if (motifInit != null) motifCtrl.text = motifInit;
    if (animalInit != null) {
      final c = await _clientDeLAnimal(animalInit);
      if (!mounted) return;
      patientAnimalId = animalInit;
      animalNomCtrl.text = c['animal_nom'] ?? '';
      if (animauxRdv.length > 1) majAnimaux();
      if (c['uid'] != null) {
        linkedUid = c['uid'];
        linkedProfileId = c['profile_id'];
        linkedNom = c['nom'];
      } else {
        clientNomCtrl.text = c['nom'] ?? '';
        clientTelCtrl.text = c['tel'] ?? '';
        clientEmailCtrl.text = c['email'] ?? '';
      }
    }

    Future<void> rechercherClient(void Function(void Function()) setModal) async {
      final email = clientEmailCtrl.text.trim();
      final tel = clientTelCtrl.text.trim();
      if (email.isEmpty && tel.isEmpty) return;
      setModal(() { searching = true; foundUser = null; });
      try {
        final supa = Supabase.instance.client;
        Map<String, dynamic>? u;
        // Correspondance EXACTE (pm_trouver_utilisateur) : l'e-mail et le
        // téléphone d'un particulier sont masqués dans users_complet.
        if (email.isNotEmpty) {
          u = await trouverUtilisateurParEmail(email);
        }
        if (u == null && tel.replaceAll(RegExp(r'[^0-9]'), '').length >= 9) {
          u = await trouverUtilisateurParTelephone(tel);
          if (u != null) u['phone_number'] = tel;
        }
        if (u != null) {
          final prof = await supa.from('user_profiles_complet')
              .select('id').eq('uid', u['uid']).eq('profile_type', 'particulier').maybeSingle();
          if (prof != null) {
            u['profile_id'] = prof['id'];
            u['prenom'] = u['firstname'];
            u['nom'] = u['lastname'];
          } else {
            u = null; // compte sans profil particulier → on ne rattache pas
          }
        }
        setModal(() { foundUser = u; searching = false; searched = true; });
      } catch (_) {
        setModal(() { searching = false; searched = true; });
      }
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 32),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: Container(
                  width: 36, height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
              Row(children: [
                const Icon(Icons.event_available_outlined, color: _teal, size: 22),
                const SizedBox(width: 8),
                const Text('Nouveau RDV',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 17)),
              ]),
              const SizedBox(height: 4),
              const Text('Pour un client qui appelle. Le RDV est ajouté directement confirmé.',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 18),

              // Puce : retrouver l'animal et son propriétaire.
              if (linkedUid == null) ...[
                Row(children: [
                  Expanded(child: TextField(
                    controller: puceCtrl, keyboardType: TextInputType.number,
                    onChanged: (_) => setModal(() { puceRes = null; puceIntrouvable = false; }),
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
                    decoration: InputDecoration(labelText: 'Numéro de puce (facultatif)', labelStyle: const TextStyle(fontFamily: 'Galey'),
                        isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  )),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: puceCherche ? null : () => chercherPuce(setModal),
                    style: ElevatedButton.styleFrom(backgroundColor: _teal, foregroundColor: Colors.white),
                    child: Text(puceCherche ? '…' : 'Rechercher', style: const TextStyle(fontFamily: 'Galey')),
                  ),
                ]),
                if (puceRes != null)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: _teal.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _teal.withValues(alpha: 0.2))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${puceRes!['nom'] ?? 'Animal'}${(puceRes!['espece'] ?? '').toString().isNotEmpty ? ' · ${puceRes!['espece']}' : ''}',
                          style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                      Text(puceRes!['a_vous'] == true || puceRes!['deja_lie'] == true ? 'Déjà dans mes clients.'
                          : puceRes!['owner_uid'] != null ? 'Propriétaire : ${puceRes!['_owner_nom']} (compte PetsMatch)'
                          : puceRes!['detenteur'] == 'pro' ? 'Fiche créée par un autre professionnel : propriétaire à renseigner.' : '',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade700)),
                      const SizedBox(height: 6),
                      SizedBox(width: double.infinity, child: OutlinedButton(
                        onPressed: () => utiliserPuce(setModal),
                        style: OutlinedButton.styleFrom(foregroundColor: _teal),
                        child: Text(puceRes!['a_vous'] == true || puceRes!['deja_lie'] == true ? 'Utiliser cet animal'
                            : puceRes!['owner_uid'] != null ? 'Créer le RDV pour ce propriétaire'
                            : puceRes!['detenteur'] == 'pro' ? 'Ajouter à mes clients' : 'Utiliser cet animal',
                            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                      )),
                    ]),
                  )
                else if (puceIntrouvable)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: _teal.withValues(alpha: 0.05), borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _teal.withValues(alpha: 0.2))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Aucun animal avec cette puce sur PetsMatch.',
                          style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade700)),
                      const SizedBox(height: 6),
                      SizedBox(width: double.infinity, child: ElevatedButton(
                        onPressed: () => ouvrirFiche(setModal, puce: puceCtrl.text.replaceAll(RegExp(r'[\s-]'), '')),
                        style: ElevatedButton.styleFrom(backgroundColor: _teal, foregroundColor: Colors.white),
                        child: const Text('Créer sa fiche (propriétaire et animal)',
                            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                      )),
                    ]),
                  ),
                const SizedBox(height: 12),
              ],
              if (linkedUid == null) ...[
                OutlinedButton.icon(
                  onPressed: () async {
                    final p = await _choisirPatientClinique();
                    if (p != null) choisirClient(p, setModal);
                  },
                  icon: const Icon(Icons.search, size: 18),
                  label: Text(patientAnimalId == null
                      ? 'Rechercher dans mes clients'
                      : '${_estClinique ? 'Patient' : 'Client'} : ${animalNomCtrl.text} — changer',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 13)),
                  style: OutlinedButton.styleFrom(foregroundColor: _teal, minimumSize: const Size(double.infinity, 44),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                ),
                // Client sans appli : fiche client + animal créée par le pro
                // (même fichier que les patients de la clinique).
                TextButton.icon(
                  onPressed: () => ouvrirFiche(setModal),
                  icon: const Icon(Icons.person_add_alt_outlined, size: 18),
                  label: Text(_estClinique ? 'Nouveau patient (propriétaire sans appli)' : 'Nouveau client (sans appli)',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 13)),
                  style: TextButton.styleFrom(foregroundColor: _teal),
                ),
                const SizedBox(height: 12),
              ],
              if (linkedUid != null) ...[
                // RDV rattaché à un compte existant
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0x0C6E9E57),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0x336E9E57)),
                  ),
                  child: Row(children: [
                    const Icon(Icons.verified_user_outlined, size: 20, color: Color(0xFF4A7A32)),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('RDV lié à un compte PetsMatch', style: TextStyle(
                          fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF4A7A32))),
                      Text(linkedNom ?? '', style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600)),
                    ])),
                    TextButton(
                      onPressed: () => setModal(() { linkedUid = null; linkedProfileId = null; linkedNom = null; }),
                      child: const Text('Détacher', style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
                    ),
                  ]),
                ),
                const SizedBox(height: 12),
              ] else ...[
                TextField(
                  controller: clientNomCtrl,
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
                  decoration: InputDecoration(
                    labelText: 'Nom du client *',
                    labelStyle: const TextStyle(fontFamily: 'Galey'),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: clientTelCtrl,
                  keyboardType: TextInputType.phone,
                  onChanged: (_) => setModal(() { searched = false; foundUser = null; }),
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
                  decoration: InputDecoration(
                    labelText: 'Téléphone *',
                    labelStyle: const TextStyle(fontFamily: 'Galey'),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: clientEmailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  onChanged: (_) => setModal(() { searched = false; foundUser = null; }),
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
                  decoration: InputDecoration(
                    labelText: 'Email *',
                    labelStyle: const TextStyle(fontFamily: 'Galey'),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
                const SizedBox(height: 8),
                if (clientEmailCtrl.text.trim().isNotEmpty || clientTelCtrl.text.trim().isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: searching ? null : () => rechercherClient(setModal),
                      icon: searching
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.search, size: 16),
                      label: const Text('Ce client a-t-il déjà PetsMatch ?', style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
                      style: TextButton.styleFrom(foregroundColor: _teal, padding: EdgeInsets.zero),
                    ),
                  ),
                if (foundUser != null) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0x0C6E9E57),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0x336E9E57)),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Compte trouvé : ${(foundUser!['prenom'] ?? '')} ${(foundUser!['nom'] ?? '')}'.trim(),
                          style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600)),
                      if ((foundUser!['email'] ?? '').toString().isNotEmpty)
                        Text(foundUser!['email'].toString(), style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade600)),
                      const SizedBox(height: 6),
                      SizedBox(width: double.infinity, child: OutlinedButton(
                        onPressed: () => setModal(() {
                          linkedUid = foundUser!['uid']?.toString();
                          linkedProfileId = foundUser!['profile_id']?.toString();
                          linkedNom = '${foundUser!['prenom'] ?? ''} ${foundUser!['nom'] ?? ''}'.trim();
                          foundUser = null;
                        }),
                        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF4A7A32),
                            side: const BorderSide(color: Color(0xFF6E9E57))),
                        child: const Text('Rattacher ce RDV à son compte', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700)),
                      )),
                    ]),
                  ),
                ] else if (searched && !searching) ...[
                  const SizedBox(height: 2),
                  Text('Aucun compte trouvé — le client recevra un email de confirmation l\'invitant à rejoindre PetsMatch.',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
                ],
                const SizedBox(height: 10),
              ],
              if (animauxRdv.length > 1) ...[
                const Text('Animaux du rendez-vous', style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w700)),
                for (final a in animauxRdv)
                  CheckboxListTile(
                    dense: true, contentPadding: EdgeInsets.zero, activeColor: _teal,
                    value: cochesAnimaux.contains(a['id'].toString()),
                    title: Text((a['nom'] ?? 'Animal').toString(), style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600)),
                    subtitle: Text([
                      if ((a['motif']?.toString() ?? '').trim().isNotEmpty) a['motif'].toString().trim(),
                      if (a['duree_minutes'] != null) '${a['duree_minutes']} min',
                    ].join(' · '), style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
                    onChanged: (v) => setModal(() {
                      final id = a['id'].toString();
                      // Au moins un animal.
                      if (v == true) { cochesAnimaux.add(id); } else if (cochesAnimaux.length > 1) { cochesAnimaux.remove(id); }
                      majAnimaux();
                    }),
                  ),
                const SizedBox(height: 6),
              ] else
              TextField(
                controller: animalNomCtrl,
                style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
                decoration: InputDecoration(
                  labelText: 'Nom de l\'animal',
                  labelStyle: const TextStyle(fontFamily: 'Galey'),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.all(12),
                ),
              ),
              if (estVeto) ...[
                const SizedBox(height: 10),
                Row(children: [
                  for (final (k, l) in const [('', 'Consultation'), ('intervention', 'Intervention (anesthésie)')])
                    Expanded(child: Padding(
                      padding: EdgeInsets.only(right: k.isEmpty ? 6 : 0),
                      child: ChoiceChip(
                        label: SizedBox(width: double.infinity, child: Text(l, textAlign: TextAlign.center,
                            style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w600,
                                color: (k.isEmpty ? intervention.isEmpty : intervention.isNotEmpty) ? Colors.white : const Color(0xFF1E2025)))),
                        selected: k.isEmpty ? intervention.isEmpty : intervention.isNotEmpty,
                        selectedColor: _teal, showCheckmark: false,
                        onSelected: (_) => setModal(() {
                          if (k.isEmpty) { intervention = ''; duree = 30; } else { choisirIntervention('detartrage'); duree = 15; }
                        }),
                      ),
                    )),
                ]),
                if (intervention.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: intervention,
                    decoration: InputDecoration(labelText: 'Intervention', labelStyle: const TextStyle(fontFamily: 'Galey'),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)), contentPadding: const EdgeInsets.all(12)),
                    items: [for (final t in kSousTypesIntervention)
                      DropdownMenuItem(value: t.key, child: Text(t.label, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)))],
                    onChanged: (v) => setModal(() => choisirIntervention(v ?? 'autre')),
                  ),
                ],
              ],
              const SizedBox(height: 10),
              if (estGarde) ...[
                Row(children: [
                  for (final o in const [(false, 'Visite / promenade'), (true, 'Garde sur plusieurs jours')]) Expanded(child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: OutlinedButton(
                      onPressed: () => setModal(() => sejour = o.$1),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: sejour == o.$1 ? _teal : Colors.white,
                        foregroundColor: sejour == o.$1 ? Colors.white : _teal,
                        side: const BorderSide(color: _teal),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                      ),
                      child: Text(o.$2, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600)),
                    ),
                  )),
                ]),
                const SizedBox(height: 10),
              ],
              if (sejour) ...[
                OutlinedButton.icon(
                  onPressed: () async {
                    final picked = await showDatePicker(context: ctx, initialDate: dateFinSejour ?? date, firstDate: date,
                        lastDate: date.add(const Duration(days: _kMaxJoursSejour - 1)));
                    if (picked != null) setModal(() => dateFinSejour = picked);
                  },
                  icon: const Icon(Icons.event_outlined, size: 16),
                  label: Text(dateFinSejour == null ? 'Départ prévu : choisir la date'
                      : 'Départ prévu : ${dateFinSejour!.day.toString().padLeft(2, '0')}/${dateFinSejour!.month.toString().padLeft(2, '0')}/${dateFinSejour!.year}',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 13)),
                  style: OutlinedButton.styleFrom(foregroundColor: _teal, side: const BorderSide(color: _teal)),
                ),
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('Ci-dessous : date et heure d\u2019arrivée.', style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFF6B7280))),
                ),
              ],
              if (!sejour) TextField(
                controller: motifCtrl,
                style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
                onChanged: (v) {
                  final key = _motifToDuree[v];
                  if (key != null && _dureesMotifs.containsKey(key)) {
                    setModal(() => duree = _dureesMotifs[key]!);
                  }
                },
                decoration: InputDecoration(
                  labelText: 'Motif',
                  labelStyle: const TextStyle(fontFamily: 'Galey'),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.all(12),
                ),
              ),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: date,
                        firstDate: DateTime.now().subtract(const Duration(days: 1)),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                        builder: (c, child) => Theme(
                          data: ThemeData.light().copyWith(colorScheme: const ColorScheme.light(primary: _teal)),
                          child: child!,
                        ),
                      );
                      if (picked != null) setModal(() => date = picked);
                    },
                    icon: const Icon(Icons.calendar_today_outlined, size: 16),
                    label: Text(
                      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _teal, side: const BorderSide(color: _teal),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showTimePicker(
                        context: ctx,
                        initialTime: heure,
                        builder: (c, child) => Theme(
                          data: ThemeData.light().copyWith(colorScheme: const ColorScheme.light(primary: _teal)),
                          child: child!,
                        ),
                      );
                      if (picked != null) setModal(() => heure = picked);
                    },
                    icon: const Icon(Icons.access_time_outlined, size: 16),
                    label: Text(
                      '${heure.hour.toString().padLeft(2, '0')}:${heure.minute.toString().padLeft(2, '0')}',
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _teal, side: const BorderSide(color: _teal),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ]),
              // Créneaux libres du jour, puis planning du jour pour vérifier.
              Builder(builder: (_) {
                Future.microtask(() => chargerJour(setModal));
                return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (libres.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    const Text('Créneaux libres', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final h in libres)
                        ChoiceChip(
                          label: Text(h.replaceAll(':', 'h'), style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5)),
                          selected: heure.hour == int.parse(h.substring(0, 2)) && heure.minute == int.parse(h.substring(3, 5)),
                          selectedColor: _teal.withValues(alpha: 0.2),
                          onSelected: (_) => setModal(() => heure = TimeOfDay(hour: int.parse(h.substring(0, 2)), minute: int.parse(h.substring(3, 5)))),
                        ),
                    ]),
                  ],
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: Colors.grey.shade50, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.grey.shade200)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Planning du ${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}',
                          style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 12, color: Colors.grey.shade700)),
                      if (planningJour.isEmpty)
                        Text('Aucun RDV ce jour-là.', style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade500))
                      else
                        for (final l in planningJour) Text(l, style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
                    ]),
                  ),
                ]);
              }),
              const SizedBox(height: 10),
              if (!sejour) Row(children: [
                Text(intervention.isNotEmpty ? 'Dépôt' : 'Durée',
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(
                    spacing: 8, runSpacing: 8,
                    children: [15, 30, 45, 60, 90].map((d) {
                      final sel = duree == d;
                      return GestureDetector(
                        onTap: () => setModal(() => duree = d),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: sel ? _teal : Colors.white,
                            border: Border.all(color: sel ? _teal : const Color(0xFFE4E7E2)),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            d < 60 ? '$d min' : '${d ~/ 60} h',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                                fontWeight: sel ? FontWeight.w700 : FontWeight.normal,
                                color: sel ? Colors.white : const Color(0xFF1E2025)),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ]),
              if (intervention.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: const Color(0xFFF1F7F8), borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _teal.withValues(alpha: 0.2))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('L\u2019heure ci-dessus est l\u2019heure de dépôt.', style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade700)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final t = await showTimePicker(context: ctx, initialTime: bloc ?? TimeOfDay(hour: heure.hour + 1, minute: heure.minute));
                          if (t != null) setModal(() => bloc = t);
                        },
                        icon: const Icon(Icons.medical_services_outlined, size: 16),
                        label: Text(bloc == null ? 'Intervention à…' : 'Intervention ${hm(bloc!)}', style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5)),
                        style: OutlinedButton.styleFrom(foregroundColor: _teal),
                      ),
                      DropdownButton<int>(
                        value: blocDuree,
                        items: [for (final m in const [30, 45, 60, 90, 120, 180, 240])
                          DropdownMenuItem(value: m, child: Text(m < 60 ? '$m min' : m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60}h${m % 60}',
                              style: const TextStyle(fontFamily: 'Galey', fontSize: 13)))],
                        onChanged: (v) => setModal(() => blocDuree = v ?? 60),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final t = await showTimePicker(context: ctx, initialTime: recup);
                          if (t != null) setModal(() => recup = t);
                        },
                        icon: const Icon(Icons.home_outlined, size: 16),
                        label: Text('Récupération ${hm(recup)}', style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5)),
                        style: OutlinedButton.styleFrom(foregroundColor: _teal),
                      ),
                      // Hospitalisation : récupération un autre jour.
                      OutlinedButton.icon(
                        onPressed: () async {
                          final j = await showDatePicker(context: ctx, initialDate: jourRecup ?? date,
                              firstDate: DateTime(date.year, date.month, date.day), lastDate: date.add(const Duration(days: 60)));
                          if (j != null) setModal(() => jourRecup = DateUtils.isSameDay(j, date) ? null : j);
                        },
                        icon: const Icon(Icons.event_outlined, size: 16),
                        label: Text(jourRecup == null ? 'Le jour même' : 'Le ${jourRecup!.day}/${jourRecup!.month}',
                            style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5)),
                        style: OutlinedButton.styleFrom(foregroundColor: _teal),
                      ),
                    ]),
                    if (bloc != null) ...[
                      const SizedBox(height: 8),
                      if (sallesBloc.isNotEmpty)
                        DropdownButtonFormField<String?>(
                          initialValue: salleBloc,
                          decoration: InputDecoration(labelText: 'Salle de bloc', labelStyle: const TextStyle(fontFamily: 'Galey'),
                              filled: true, fillColor: Colors.white, isDense: true,
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                          items: [
                            for (final x in sallesBloc)
                              DropdownMenuItem<String?>(value: x['id'].toString(), child: Text(x['nom']?.toString() ?? 'Bloc', style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
                            const DropdownMenuItem<String?>(value: null, child: Text('Sans salle (vétérinaire indisponible)', style: TextStyle(fontFamily: 'Galey', fontSize: 13))),
                          ],
                          onChanged: (v) => setModal(() => salleBloc = v),
                        )
                      else
                        Text('Pendant l\u2019intervention, le vétérinaire est indiqué indisponible (pas de réservation en ligne sur ce créneau).',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade600)),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      controller: consignesCtrl, maxLines: 4, minLines: 3,
                      onChanged: (_) => consignesModifiees = true,
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
                      decoration: InputDecoration(labelText: 'Consignes au propriétaire', labelStyle: const TextStyle(fontFamily: 'Galey'),
                          filled: true, fillColor: Colors.white,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)), contentPadding: const EdgeInsets.all(10)),
                    ),
                    const SizedBox(height: 4),
                    Text('Envoyées au client à la création (e-mail, et notification s\u2019il a l\u2019appli), rappelées la veille.',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade600)),
                  ]),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: notesCtrl,
                maxLines: 2,
                style: const TextStyle(fontFamily: 'Galey', fontSize: 14),
                decoration: InputDecoration(
                  labelText: 'Notes (optionnel)',
                  labelStyle: const TextStyle(fontFamily: 'Galey'),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.all(12),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 10),
                Text(error!, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.red)),
              ],
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: saving ? null : () async {
                    if (linkedUid == null) {
                      final missing = <String>[
                        if (clientNomCtrl.text.trim().isEmpty) 'nom',
                        if (clientTelCtrl.text.trim().isEmpty) 'téléphone',
                        if (clientEmailCtrl.text.trim().isEmpty) 'email',
                      ];
                      if (missing.isNotEmpty) {
                        setModal(() => error = 'Champs requis : ${missing.join(", ")}.');
                        return;
                      }
                    }
                    if (intervention.isNotEmpty && patientAnimalId == null) {
                      setModal(() => error = 'Une intervention se rattache à la fiche de l\u2019animal : choisissez le patient.');
                      return;
                    }
                    if (sejour) {
                      final fin = dateFinSejour;
                      // Fiche obligatoire : retrouvable par puce par les autres pros, récupérée par le client à son inscription.
                      final msg = patientAnimalId == null ? 'Une garde se rattache à la fiche de l\u2019animal : choisissez-le (liste de clients ou puce) ou créez sa fiche avec « Nouveau client (sans appli) ».'
                          : fin == null ? 'Indiquez la date de départ prévue.'
                          : DateTime(fin.year, fin.month, fin.day).isBefore(DateTime(date.year, date.month, date.day)) ? 'Le départ ne peut pas être avant l\u2019arrivée.' : null;
                      if (msg != null) { setModal(() => error = msg); return; }
                      setModal(() { saving = true; error = null; });
                      final ok = await _creerSejourGarde(
                        clientNom: clientNomCtrl.text.trim(), clientTel: clientTelCtrl.text.trim(), clientEmail: clientEmailCtrl.text.trim(),
                        animalNom: animalNomCtrl.text.trim(), notes: notesCtrl.text.trim(), debut: date, fin: fin!, heure: heure,
                        linkedUid: linkedUid, linkedProfileId: linkedProfileId, patientAnimalId: patientAnimalId,
                      );
                      if (ok && ctx.mounted) Navigator.pop(ctx);
                      else setModal(() { saving = false; error = _erreurCreationRdv ?? 'Erreur lors de la création de la garde.'; });
                      return;
                    }
                    DateTime? at(TimeOfDay? t) => t == null ? null : DateTime(date.year, date.month, date.day, t.hour, t.minute);
                    final depot = at(heure)!;
                    if (intervention.isNotEmpty) {
                      final rc = DateTime((jourRecup ?? date).year, (jourRecup ?? date).month, (jourRecup ?? date).day, recup.hour, recup.minute);
                      final bd = at(bloc), bf = at(bloc)?.add(Duration(minutes: blocDuree));
                      final msg = bd != null && bd.isBefore(depot) ? 'L\u2019intervention ne peut pas commencer avant le dépôt.'
                          : !rc.isAfter(depot) ? 'La récupération doit être après le dépôt.'
                          : bf != null && rc.isBefore(bf) ? 'La récupération doit être après la fin de l\u2019intervention.' : null;
                      if (msg != null) { setModal(() => error = msg); return; }
                    }
                    // Vétérinaire au bloc ou indisponible sur ce créneau (temps d'intervention d'un autre RDV).
                    final finRdv = depot.add(Duration(minutes: duree));
                    final bloque = blocsJour.where((b) => depot.isBefore(b.debut.add(Duration(minutes: b.duree))) && finRdv.isAfter(b.debut)).firstOrNull;
                    // Temps d'intervention : refusé (bloquant aussi en base) ; autre indisponibilité : à confirmer.
                    if (bloque != null && bloque.libelle.startsWith('Intervention')) {
                      setModal(() => error = 'Ce créneau est pris par une intervention (bloc) du vétérinaire (${bloque.libelle}). Choisissez un autre horaire.');
                      return;
                    }
                    if (bloque != null && ctx.mounted) {
                      final ok = await showDialog<bool>(context: ctx, builder: (c) => AlertDialog(
                        content: Text('Le vétérinaire est pris à ce moment (${bloque.libelle}, ${hm(TimeOfDay.fromDateTime(bloque.debut))}). Créer quand même ?',
                            style: const TextStyle(fontFamily: 'Galey')),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Non')),
                          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Créer quand même')),
                        ],
                      ));
                      if (ok != true) return;
                    }
                    // Temps d'intervention : salle de bloc libre, et vétérinaire sans autre RDV.
                    if (intervention.isNotEmpty && bloc != null) {
                      final bd = at(bloc)!, bf = at(bloc)!.add(Duration(minutes: blocDuree));
                      final supa = Supabase.instance.client;
                      if (salleBloc != null) {
                        try {
                          final occ = await supa.rpc('pm_salle_occupee', params: {
                            'p_salle': salleBloc, 'p_debut': bd.toUtc().toIso8601String(), 'p_fin': bf.toUtc().toIso8601String()});
                          if (occ == true) {
                            setModal(() => error = 'La salle de bloc est déjà occupée sur ce créneau : changez l\u2019heure ou la salle.');
                            return;
                          }
                        } catch (_) {}
                      }
                      try {
                        var q = supa.from('rdv').select('date_heure, duree_minutes, motif').eq('pro_profile_id', AgendaContexte.profileId)
                            .inFilter('statut', ['confirme', 'demande']).lt('date_heure', bf.toUtc().toIso8601String())
                            .gte('date_heure', bd.subtract(const Duration(hours: 4)).toUtc().toIso8601String());
                        q = (praticienInit ?? '').isNotEmpty ? q.eq('instructeur_profile_id', praticienInit!) : q.isFilter('instructeur_profile_id', null);
                        final autres = List<Map<String, dynamic>>.from(await q);
                        final conflit = autres.where((x) {
                          final d0 = DateTime.tryParse(x['date_heure']?.toString() ?? '');
                          return d0 != null && d0.add(Duration(minutes: (x['duree_minutes'] as num?)?.toInt() ?? 30)).isAfter(bd);
                        }).firstOrNull;
                        if (conflit != null && ctx.mounted) {
                          final d0 = DateTime.parse(conflit['date_heure'].toString()).toLocal();
                          final ok = await showDialog<bool>(context: ctx, builder: (c) => AlertDialog(
                            content: Text('Le vétérinaire a déjà un RDV pendant l\u2019intervention (${hm(TimeOfDay.fromDateTime(d0))}'
                                '${(conflit['motif'] ?? '').toString().isNotEmpty ? ' — ${conflit['motif']}' : ''}). Créer quand même ?',
                                style: const TextStyle(fontFamily: 'Galey')),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Non')),
                              TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Créer quand même')),
                            ],
                          ));
                          if (ok != true) return;
                        }
                      } catch (_) {}
                    }
                    setModal(() { saving = true; error = null; });
                    final ok = await _creerRdvManuel(
                      intervention: intervention.isEmpty ? null : (
                        type: intervention,
                        recuperation: DateTime((jourRecup ?? date).year, (jourRecup ?? date).month, (jourRecup ?? date).day, recup.hour, recup.minute),
                        blocDebut: at(bloc),
                        blocFin: at(bloc)?.add(Duration(minutes: blocDuree)), consignes: consignesCtrl.text.trim(), salleBloc: salleBloc),
                      clientNom: clientNomCtrl.text.trim(),
                      clientTel: clientTelCtrl.text.trim(),
                      clientEmail: clientEmailCtrl.text.trim(),
                      animalNom: animalNomCtrl.text.trim(),
                      motif: motifCtrl.text.trim(),
                      notes: notesCtrl.text.trim(),
                      date: date,
                      heure: heure,
                      dureeMinutes: duree,
                      linkedUid: linkedUid,
                      linkedProfileId: linkedProfileId,
                      patientAnimalId: animauxRdv.length > 1 ? animauxCoches().first['id'].toString() : patientAnimalId,
                      animauxDetail: animauxRdv.length > 1 ? animauxCoches() : null,
                      praticienInit: praticienInit,
                      salleInit: salleInit,
                    );
                    if (ok && ctx.mounted) Navigator.pop(ctx);
                    else setModal(() { saving = false; error = _erreurCreationRdv ?? 'Erreur lors de la création du RDV.'; });
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _teal, foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    elevation: 0,
                  ),
                  child: saving
                      ? const SizedBox(height: 20, width: 20,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : Text(sejour ? 'Ajouter la garde' : 'Créer le RDV',
                          style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// Mes clients (tous métiers, pm_mes_clients — miroir site NouveauRdvModal) :
  /// fichier, animaux suivis et clients des RDV passés. Chaque ligne : animal_id
  /// (null = client de RDV sans fiche), animal_nom, espece, identification,
  /// client_nom, telephone, email, client_uid / client_profile_id (compte PetsMatch).
  Future<List<Map<String, dynamic>>> _mesClients() async {
    try {
      final rows = await Supabase.instance.client.rpc('pm_mes_clients', params: {'p_profile': _resolveProProfileId()});
      return [for (final r in rows as List) Map<String, dynamic>.from(r as Map)];
    } catch (_) {
      return [];
    }
  }

  /// Client de mes clients pour un animal (fiche qu'on vient de créer ou de rattacher).
  Future<Map<String, dynamic>?> _patientParAnimal(String animalId) async {
    final liste = await _mesClients();
    for (final p in liste) {
      if (p['animal_id']?.toString() == animalId) return p;
    }
    return null;
  }

  static String _sansAccents(String s) {
    const de = 'àâäáãçéèêëíìîïñóòôöõúùûüÿ', vers = 'aaaaaceeeeiiiinooooouuuuy';
    final b = StringBuffer();
    for (final c in s.toLowerCase().split('')) {
      final i = de.indexOf(c);
      b.write(i >= 0 ? vers[i] : c);
    }
    return b.toString();
  }

  /// Recherche dans mes clients : nom de l'animal, du propriétaire, téléphone, puce.
  Future<Map<String, dynamic>?> _choisirPatientClinique() async {
    final patients = await _mesClients();
    if (!mounted) return null;
    if (patients.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Aucun client pour l\'instant : recherchez par puce ou utilisez « Nouveau client ».', style: TextStyle(fontFamily: 'Galey')),
          behavior: SnackBarBehavior.floating));
      return null;
    }
    var q = '';
    return showModalBottomSheet<Map<String, dynamic>>(
      context: context, isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setM) {
        final qn = _sansAccents(q.trim());
        final chiffres = qn.replaceAll(RegExp(r'[^0-9]'), '');
        final liste = patients.where((p) => qn.isEmpty
            || _sansAccents('${p['animal_nom']} ${p['client_nom']} ${p['email']}').contains(qn)
            || (chiffres.length >= 3 && '${(p['telephone'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '')} '
                '${(p['identification'] ?? '').toString().replaceAll(RegExp(r'[^0-9A-Za-z]'), '')}'.contains(chiffres))).toList();
        return SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.75,
          child: Column(children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8 + MediaQuery.of(ctx).viewInsets.bottom * 0),
              child: TextField(autofocus: true, onChanged: (v) => setM(() => q = v),
                  decoration: const InputDecoration(hintText: 'Animal, propriétaire, téléphone…', prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(), isDense: true)),
            ),
            Expanded(child: ListView(children: [
              for (final p in liste) ListTile(
                leading: const Icon(Icons.pets_outlined, color: _teal),
                title: Text('${(p['animal_nom'] ?? '').toString().isEmpty ? 'Animal non renseigné' : p['animal_nom']}'
                    '${(p['espece'] ?? '').toString().isEmpty ? '' : ' · ${p['espece']}'}',
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
                subtitle: Text([p['client_nom'] ?? '', p['telephone'] ?? '', p['client_uid'] != null ? 'compte PetsMatch' : '']
                    .where((x) => x.toString().isNotEmpty).join(' · ')),
                onTap: () => Navigator.pop(ctx, p),
              ),
            ])),
          ]),
        );
      }),
    );
  }

  /// Garde sur plusieurs jours : une ligne rdv par jour (comme la réservation en ligne),
  /// regroupées en séjour dans le registre. Une seule notification / un seul e-mail.
  Future<bool> _creerSejourGarde({
    required String clientNom, required String clientTel, required String clientEmail,
    required String animalNom, required String notes,
    required DateTime debut, required DateTime fin, required TimeOfDay heure,
    String? linkedUid, String? linkedProfileId, String? patientAnimalId,
  }) async {
    _erreurCreationRdv = null;
    final uid = AgendaContexte.uid;
    if (uid == null) return false;
    // Toujours le profil actif : jamais de repli sur un autre profil du compte.
    final pid = AgendaContexte.profileId;
    if (pid.isEmpty) {
      _erreurCreationRdv = 'Profil de garde introuvable : rouvrez la page depuis votre profil Pet Sitter.';
      return false;
    }
    final linked = linkedUid != null && linkedUid.isNotEmpty;
    final supa = Supabase.instance.client;
    const motif = 'Garde à domicile (journée)';
    const duree = 480;
    try {
      final jours = <DateTime>[];
      for (var d = DateTime(debut.year, debut.month, debut.day, heure.hour, heure.minute);
          !DateTime(d.year, d.month, d.day).isAfter(DateTime(fin.year, fin.month, fin.day));
          d = DateTime(d.year, d.month, d.day + 1, heure.hour, heure.minute)) {
        jours.add(d);
      }
      final rows = List<Map<String, dynamic>>.from(await supa.from('rdv').insert([
        for (final d in jours) {
          'pro_uid': uid,
          'pro_profile_id': pid,
          if (linked) 'client_uid': linkedUid,
          if (linked && (linkedProfileId ?? '').isNotEmpty) 'client_profile_id': linkedProfileId,
          if (!linked) 'client_nom_manuel': clientNom,
          if (!linked && clientTel.isNotEmpty) 'client_telephone_manuel': clientTel,
          if (!linked && clientEmail.isNotEmpty) 'client_email_manuel': clientEmail,
          if (animalNom.isNotEmpty) 'animal_nom_manuel': animalNom,
          if (patientAnimalId != null) 'animal_id': patientAnimalId,
          'cree_par_pro': true, 'date_heure': d.toUtc().toIso8601String(), 'motif': motif, 'duree_minutes': duree,
          if (notes.isNotEmpty) 'notes_client': notes,
          'statut': 'confirme',
        },
      ]).select('id, date_heure'));
      if (mounted) await Future.wait([_loadRdvs(), _loadAujourdhui()]);
      String fr(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
      final periode = jours.length > 1 ? 'du ${fr(jours.first)} au ${fr(jours.last)}' : 'le ${fr(jours.first)}';
      final proNom = User_Info.nameElevage.isNotEmpty ? User_Info.nameElevage : 'votre professionnel';
      if (linked) {
        // Agenda client + pro et accès au carnet, jour par jour ; une seule notification.
        for (final r in rows) {
          await _updateStatut(r['id'].toString(), 'confirme', dureeMinutes: duree);
        }
        try {
          await supa.from('notifications').insert({
            'uid': linkedUid, 'type': 'rdv_confirme', 'title': 'Garde confirmée par $proNom',
            'body': 'Garde${animalNom.isNotEmpty ? ' de $animalNom' : ''} confirmée $periode',
            if ((linkedProfileId ?? '').isNotEmpty) 'profile_id': linkedProfileId,
            'data': {'rdv_id': rows.first['id'].toString(), if (patientAnimalId != null) 'animal_id': patientAnimalId},
            'read': false,
          });
        } catch (_) {}
      } else {
        try {
          await supa.from('agenda_events').insert([
            for (final r in rows) {
              'uid': uid, 'titre': 'Garde avec ${clientNom.isNotEmpty ? clientNom : 'Client'}${animalNom.isNotEmpty ? ' — $animalNom' : ''}',
              'type': _typeFromMotif(motif), 'date_debut': r['date_heure'], 'notes': motif, 'duree_minutes': duree,
              'couleur': 'rdv:${r['id']}', 'pro_profile_id': pid,
            },
          ]);
        } catch (_) {}
        if (clientEmail.isNotEmpty) {
          try {
            await http.post(Uri.parse('$kSiteBaseUrl/api/rdv/notify-email'), headers: await siteApiHeaders(),
                body: jsonEncode({'email': clientEmail, 'client_nom': clientNom, 'pro_nom': proNom,
                  'date_heure': rows.first['date_heure'], 'motif': 'Garde à domicile $periode', 'duree_minutes': duree}));
          } catch (_) {}
        }
      }
      return true;
    } catch (e) {
      _erreurCreationRdv = e is PostgrestException ? e.message : null;
      return false;
    }
  }

  Future<bool> _creerRdvManuel({
    required String clientNom,
    required String clientTel,
    required String clientEmail,
    required String animalNom,
    required String motif,
    required String notes,
    required DateTime date,
    required TimeOfDay heure,
    required int dureeMinutes,
    String? linkedUid,
    String? linkedProfileId,
    String? patientAnimalId,
    String? praticienInit,
    String? salleInit,
    ({String type, DateTime? recuperation, DateTime? blocDebut, DateTime? blocFin, String consignes, String? salleBloc})? intervention,
    /// Plusieurs animaux cochés : détail par animal (rdv.animaux_ids + animaux_detail).
    List<Map<String, dynamic>>? animauxDetail,
  }) async {
    final uid = AgendaContexte.uid;
    if (uid == null) return false;
    // Toujours le profil actif : jamais de repli sur un autre profil du compte.
    final pid = AgendaContexte.profileId;
    if (pid.isEmpty) {
      _erreurCreationRdv = 'Profil professionnel introuvable : rouvrez la page depuis le bon profil.';
      return false;
    }
    _erreurCreationRdv = null;
    final linked = linkedUid != null && linkedUid.isNotEmpty;
    try {
      final dh = DateTime(date.year, date.month, date.day, heure.hour, heure.minute).toUtc();
      final inserted = await Supabase.instance.client.from('rdv').insert({
        'pro_uid':                  uid,
        if (pid.isNotEmpty) 'pro_profile_id': pid,
        if (linked) 'client_uid': linkedUid,
        if (linked && (linkedProfileId ?? '').isNotEmpty) 'client_profile_id': linkedProfileId,
        if (!linked) 'client_nom_manuel': clientNom,
        if (!linked && clientTel.isNotEmpty) 'client_telephone_manuel': clientTel,
        if (!linked && clientEmail.isNotEmpty) 'client_email_manuel': clientEmail,
        if (animalNom.isNotEmpty) 'animal_nom_manuel': animalNom,
        if (patientAnimalId != null) 'animal_id': patientAnimalId,
        if (animauxDetail != null && animauxDetail.length > 1) ...{
          'animaux_ids': [for (final a in animauxDetail) a['id'].toString()],
          'animaux_detail': [
            for (final a in animauxDetail)
              {for (final k in const ['id', 'nom', 'motif', 'motif_cle', 'duree_minutes', 'prestation_id', 'prix']) if (a[k] != null) k: k == 'id' ? a[k].toString() : a[k]},
          ],
        },
        'cree_par_pro':             true,
        'date_heure':               dh.toIso8601String(),
        'motif':                    motif.isNotEmpty ? motif : 'RDV',
        'duree_minutes':            dureeMinutes,
        if (notes.isNotEmpty) 'notes_client': notes,
        'statut':                   'confirme',
        if (praticienInit != null && praticienInit.isNotEmpty) 'instructeur_profile_id': praticienInit,
        if (salleInit != null) 'salle_id': salleInit,
        if (intervention != null) ...{
          'intervention_type': intervention.type,
          if (intervention.blocDebut != null) 'bloc_debut': intervention.blocDebut!.toUtc().toIso8601String(),
          if (intervention.blocFin != null) 'bloc_fin': intervention.blocFin!.toUtc().toIso8601String(),
        },
      }).select('id').single();

      if (mounted) await Future.wait([_loadRdvs(), _loadAujourdhui()]);

      if (linked) {
        // Effets de bord d'une confirmation : agenda client + pro, notif
        // « RDV confirmé », accès carnet santé — réutilise _updateStatut.
        await _updateStatut(inserted['id'].toString(), 'confirme', dureeMinutes: dureeMinutes);
        // Notification « RDV confirmé » (avec l'animal : copie aux co-propriétaires).
        try {
          final proNom = User_Info.nameElevage.isNotEmpty
              ? User_Info.nameElevage
              : (User_Info.professionPro.isNotEmpty ? User_Info.professionPro : 'votre professionnel');
          final local = dh.toLocal();
          String d2(int n) => n.toString().padLeft(2, '0');
          await Supabase.instance.client.from('notifications').insert({
            'uid': linkedUid, 'type': 'rdv_confirme',
            'title': 'RDV confirmé par $proNom',
            'body': 'Votre rendez-vous est confirmé pour le ${d2(local.day)}/${d2(local.month)} à ${d2(local.hour)}h${d2(local.minute)}',
            if ((linkedProfileId ?? '').isNotEmpty) 'profile_id': linkedProfileId,
            'data': {'rdv_id': inserted['id'].toString(), if (patientAnimalId != null) 'animal_id': patientAnimalId},
            'read': false,
          });
        } catch (_) {}
      } else {
        // Client sans compte : au minimum, la visite doit apparaître dans
        // « Mon Agenda » du pro (aucun agenda_event côté client, il n'a pas
        // de compte).
        try {
          final rdvId = inserted['id'].toString();
          await Supabase.instance.client.from('agenda_events').delete()
              .eq('uid', uid).eq('couleur', 'rdv:$rdvId');
          await Supabase.instance.client.from('agenda_events').insert({
            'uid':            uid,
            'titre':          'RDV avec ${clientNom.isNotEmpty ? clientNom : 'Client'}',
            'type':           _typeFromMotif(motif),
            'date_debut':     dh.toIso8601String(),
            'notes':          motif.isNotEmpty ? motif : 'RDV',
            'duree_minutes':  dureeMinutes,
            'couleur':        'rdv:$rdvId',
            if (pid.isNotEmpty) 'pro_profile_id': pid,
          });
        } catch (_) {}
      }
      // Intervention : fiche (CR pré-op / opératoire / consignes), récupération
      // et consignes (posées après la confirmation : l'agenda de la famille
      // est alors réécrit en « Intervention … » par la base), puis envoi.
      if (intervention != null) {
        final rdvId = inserted['id'].toString();
        // Temps d'intervention bloqué : salle de bloc, sinon vétérinaire indisponible.
        if (intervention.blocDebut != null && intervention.blocFin != null) {
          final motifBloc = 'Intervention — ${motif.isNotEmpty ? motif : libelleIntervention(intervention.type)}${animalNom.isNotEmpty ? ' — $animalNom' : ''}';
          try {
            if (intervention.salleBloc != null) {
              await Supabase.instance.client.from('occupations_salle').insert({
                'clinique_profile_id': pid, 'salle_id': intervention.salleBloc,
                'debut': intervention.blocDebut!.toUtc().toIso8601String(), 'fin': intervention.blocFin!.toUtc().toIso8601String(),
                'motif': motifBloc, 'rdv_id': rdvId, 'cree_par_uid': uid,
                if ((praticienInit ?? '').isNotEmpty) 'praticien_profile_id': praticienInit,
              });
            } else {
              await Supabase.instance.client.from('agenda_events').insert({
                'uid': uid, 'titre': motifBloc, 'type': 'indisponible',
                'date_debut': intervention.blocDebut!.toUtc().toIso8601String(), 'date_fin': intervention.blocFin!.toUtc().toIso8601String(),
                'pro_profile_id': pid, if ((praticienInit ?? '').isNotEmpty) 'praticien_profile_id': praticienInit, 'couleur': 'bloc:$rdvId',
              });
            }
          } catch (e) {
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('RDV créé, mais le temps d\u2019intervention n\u2019a pas pu être bloqué : $e')));
          }
        }
        await lierChirurgieRdv(rdvId: rdvId, animalId: patientAnimalId, dateHeure: dh,
            motif: motif.isNotEmpty ? motif : libelleIntervention(intervention.type), proUid: uid, proProfileId: pid);
        try {
          await Supabase.instance.client.from('rdv').update({
            if (intervention.recuperation != null) 'heure_recuperation': intervention.recuperation!.toUtc().toIso8601String(),
            if (intervention.consignes.isNotEmpty) 'consignes_preop': intervention.consignes,
          }).eq('id', rdvId);
        } catch (_) {}
        if (intervention.consignes.isNotEmpty) {
          final msg = await envoyerConsignesPreop(rdvId);
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg, style: const TextStyle(fontFamily: 'Galey'))));
        }
      }
      // Toiletteur, client sans compte : demande de consignes par e-mail
      // (lien personnel) — un client avec compte la reçoit à la confirmation.
      if (!linked && clientEmail.isNotEmpty && AgendaContexte.catPro == 'toilettage') {
        ConsignesApi.demander(inserted['id'].toString()).catchError((_) => (notifie: false, email: false));
      }
      if (!linked && clientEmail.isNotEmpty) {
        // Email de confirmation + invitation à rejoindre PetsMatch.
        final proNom = User_Info.nameElevage.isNotEmpty
            ? User_Info.nameElevage
            : (User_Info.professionPro.isNotEmpty ? User_Info.professionPro : 'Le professionnel');
        try {
          await http.post(
            Uri.parse('$kSiteBaseUrl/api/rdv/notify-email'),
            headers: await siteApiHeaders(),
            body: jsonEncode({
              'email':        clientEmail,
              'client_nom':   clientNom,
              'pro_nom':      proNom,
              'date_heure':   dh.toIso8601String(),
              'motif':        motif.isNotEmpty ? motif : null,
              'duree_minutes': dureeMinutes,
            }),
          );
        } catch (_) {}
      }
      return true;
    } catch (e) {
      // Refus de la base (créneau pris, bloc, salle…) : message affiché tel quel.
      _erreurCreationRdv = e is PostgrestException && e.code == 'P0001' ? e.message : null;
      return false;
    }
  }
  String? _erreurCreationRdv;

  // ── A60 — Auto-accès carnet santé à la confirmation du RDV ───────────────────

  /// Tous les animaux du RDV (visite de pension, garde à plusieurs animaux…).
  Future<void> _autoGrantAccess(Map<String, dynamic> rdv) async {
    final ids = <String>{
      if ((rdv['animal_id']?.toString() ?? '').isNotEmpty) rdv['animal_id'].toString(),
      if (rdv['animaux_ids'] is List) for (final x in rdv['animaux_ids'] as List) if ((x?.toString() ?? '').isNotEmpty) x.toString(),
      if (rdv['animaux_detail'] is List)
        for (final x in rdv['animaux_detail'] as List) if (x is Map && (x['id']?.toString() ?? '').isNotEmpty) x['id'].toString(),
    };
    for (final id in ids) {
      await _autoGrantAccessAnimal(rdv, id);
    }
  }

  Future<void> _autoGrantAccessAnimal(Map<String, dynamic> rdv, String animalId) async {
    final clientUid = rdv['client_uid']?.toString();
    final proUid = AgendaContexte.uid;
    if (animalId.isEmpty || clientUid == null || proUid == null) return;
    try {
      final supa = Supabase.instance.client;

      // Profil pro DU RDV (pas is_main : un cabinet est souvent un profil
      // secondaire du compte — l'accès partait sur le mauvais profil).
      final proProfileId = (rdv['pro_profile_id']?.toString().isNotEmpty ?? false)
          ? rdv['pro_profile_id'].toString()
          : AgendaContexte.profileId;
      if (proProfileId.isEmpty) return;

      // Profil propriétaire : celui du client du RDV, sinon le propriétaire
      // actuel (plusieurs lignes possibles : co-propriétaires, cessions).
      String? ownerProfileId = rdv['client_profile_id']?.toString();
      if (ownerProfileId == null || ownerProfileId.isEmpty) {
        final ownerRows = await supa.from('animaux_proprietes')
            .select('profile_id_proprio')
            .eq('animal_id', animalId)
            .isFilter('date_fin', null)
            .limit(1);
        ownerProfileId = (ownerRows as List).isEmpty ? null : ownerRows.first['profile_id_proprio'] as String?;
      }
      if (ownerProfileId == null) return;

      // Accès déjà donné par le propriétaire (réservation) : ne pas l'écraser.
      final existant = await supa.from('animal_access').select('statut, revoked_at')
          .eq('animal_id', animalId).eq('pro_profile_id', proProfileId).maybeSingle();
      // Retiré AVANT la prise de ce RDV (ex. fin d'un séjour) : nouveau partage ; retiré après : respecté.
      final retire = DateTime.tryParse(existant?['revoked_at']?.toString() ?? '');
      final pris = DateTime.tryParse(rdv['created_at']?.toString() ?? '');
      final retireAvant = existant?['statut'] == 'revoked' && retire != null && pris != null && retire.isBefore(pris);
      if (existant != null && existant['statut'] != 'pending' && !retireAvant) return;

      final permissions = AgendaContexte.catPro == 'veterinaire'
          ? ['read_basic', 'read_health', 'write_health']
          : AgendaContexte.catPro == 'pension'
              ? ['read_basic', 'read_alimentation', 'write_notes']
              : ['read_basic', 'write_notes'];

      await supa.from('animal_access').upsert({
        'animal_id':             animalId,
        'pro_profile_id':        proProfileId,
        'granted_by_profile_id': ownerProfileId,
        'permissions':           permissions,
        'statut':                'active',
        'granted_at':            DateTime.now().toUtc().toIso8601String(),
        'revoked_at':            null,
      }, onConflict: 'animal_id,pro_profile_id');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(AgendaContexte.pourEmployeur ? 'Agenda de la clinique' : 'Mon agenda',
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        actions: [
          // Congé, réunion, formation… : bloque la prise de RDV en ligne
          // (pm_plages_occupees + contrôle en base pour les cliniques).
          IconButton(
            icon: const Icon(Icons.event_busy_outlined),
            tooltip: 'Ajouter une indisponibilité',
            onPressed: _ajouterIndisponibilite,
          ),
          if (_estClinique && !_planningClinique)
            IconButton(
              icon: Icon(Icons.view_week_outlined, color: Colors.white.withValues(alpha: 0.45)),
              tooltip: 'Planning de la clinique — formule Clinique',
              onPressed: () => _formuleRequise('Planning de la clinique'),
            ),
          if (_estClinique && _planningClinique)
            IconButton(
              icon: const Icon(Icons.view_week_outlined),
              tooltip: 'Planning de la clinique',
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PlanningCliniquePage(
                onOuvrirRdv: _actionsRdv,
                onNouveauRdv: (dt, praticien, salle) =>
                    _showNouveauRdvDialog(dateInit: dt, praticienInit: praticien, salleInit: salle),
              ))).then((_) => _loadRdvs()),
            ),
          if (_estClinique && _employes.isNotEmpty && _vetCfg.hasMultiPraticiens && !_filtreVerrouille)
            PopupMenuButton<String>(
              tooltip: 'Filtrer par praticien',
              icon: Icon(_filtrePraticien == null ? Icons.filter_alt_outlined : Icons.filter_alt),
              onSelected: (v) => setState(() => _filtrePraticien = v == '*' ? null : v),
              itemBuilder: (_) => [
                const PopupMenuItem(value: '*', child: Text('Tous les praticiens')),
                PopupMenuItem(value: '',
                    child: Text(AgendaContexte.pourEmployeur ? 'Titulaire de la clinique' : 'Mes rendez-vous')),
                for (final e in _employes) PopupMenuItem(value: e.profileId, child: Text(e.nom)),
              ],
            ),
          Stack(
            children: [
              IconButton(
                icon: const Icon(Icons.warning_amber_rounded),
                tooltip: 'Signaler un retard',
                onPressed: _showRetardDialog,
              ),
              if (_retardDeclare)
                Positioned(
                  top: 8, right: 8,
                  child: Container(
                    width: 8, height: 8,
                    decoration: const BoxDecoration(color: Colors.orange, shape: BoxShape.circle),
                  ),
                ),
            ],
          ),
        ],
        bottom: TabBar(
          controller: _tabCtrl,
          isScrollable: true,
          tabAlignment: TabAlignment.fill,
          indicatorColor: Colors.white,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white60,
          labelStyle: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13),
          tabs: [
            if (_avecAgendaEducation) const Tab(text: 'Agenda'),
            Tab(text: 'Demandes${_demandes.isNotEmpty ? " (${_demandes.length})" : ""}'),
            const Tab(text: 'À venir'),
            const Tab(text: 'Historique'),
            Tab(text: _avecAgendaEducation ? 'Disponibilités' : 'Créneaux'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _teal))
          : Column(children: [
              // Vétérinaire : la journée est déjà dans « À venir » (encadré trop haut si beaucoup de RDV).
              if (_aujourdhui.isNotEmpty && !_estClinique) _buildAujourdhuiCard(),
              // Pet-sitter : filtres selon les prestations réellement présentes.
              if (AgendaContexte.catPro == 'garde') _filtresPrestation(),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async { await Future.wait([_loadRdvs(), _loadAujourdhui(), _loadCoursCollectifs()]); },
                  color: _teal,
                  child: TabBarView(
                    controller: _tabCtrl,
                    children: [
                      if (_avecAgendaEducation) EducationPlanningPage(integre: true, onOuvrirDemandes: () => _tabCtrl.animateTo(1)),
                      _buildTabWithCours(_coursDemandes, _demandes, showActions: true),
                      _buildAvecFiltreRdv(_avenir, (l) => _buildTabWithCours(_coursAvenir, l, showCancel: true)),
                      _buildAvecFiltreRdv(_historique, (l) => _buildList(l, showDelete: true)),
                      _buildCreneauxTab(),
                    ],
                  ),
                ),
              ),
            ]),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _teal,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('Nouveau RDV',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, color: Colors.white)),
        onPressed: _showNouveauRdvDialog,
      ),
    );
  }

  // Agenda dynamique — alerte retard : pour des séances à domicile
  // consécutives et géocodées le même jour, estime si le temps entre les
  // deux (fin de la 1re → début de la 2e) suffit à parcourir la distance à
  // vol d'oiseau (heuristique 30 km/h, pas d'API Directions payante).
  List<String> _travelWarningsToday() {
    final today = DateTime.now();
    final rdvsToday = _rdvsFiltres.where((r) {
      final s = r['statut'] as String? ?? '';
      if (s != 'confirme') return false;
      final dh = DateTime.tryParse(r['date_heure']?.toString() ?? '')?.toLocal();
      return dh != null && _sameDay(dh, today);
    }).toList()
      ..sort((a, b) {
        final da = DateTime.tryParse(a['date_heure']?.toString() ?? '') ?? DateTime(0);
        final db = DateTime.tryParse(b['date_heure']?.toString() ?? '') ?? DateTime(0);
        return da.compareTo(db);
      });

    final warnings = <String>[];
    for (var i = 0; i < rdvsToday.length - 1; i++) {
      final a = rdvsToday[i];
      final b = rdvsToday[i + 1];
      final aLat = (a['lieu_lat'] as num?)?.toDouble();
      final aLng = (a['lieu_lng'] as num?)?.toDouble();
      final bLat = (b['lieu_lat'] as num?)?.toDouble();
      final bLng = (b['lieu_lng'] as num?)?.toDouble();
      if (aLat == null || aLng == null || bLat == null || bLng == null) continue;
      final aDh = DateTime.tryParse(a['date_heure']?.toString() ?? '')?.toLocal();
      final bDh = DateTime.tryParse(b['date_heure']?.toString() ?? '')?.toLocal();
      if (aDh == null || bDh == null) continue;
      final aDuree = (a['duree_minutes'] as num?)?.toInt() ?? 60;
      final gapMin = bDh.difference(aDh.add(Duration(minutes: aDuree))).inMinutes;
      final distKm = GeocodingHelper.distanceKm(aLat, aLng, bLat, bLng);
      final travelMin = (distKm / 30 * 60).ceil(); // 30 km/h à vol d'oiseau
      if (gapMin < travelMin) {
        final bHeure = '${bDh.hour.toString().padLeft(2, "0")}h${bDh.minute.toString().padLeft(2, "0")}';
        warnings.add('Risque de retard pour le RDV de $bHeure : '
            '~${distKm.toStringAsFixed(1)} km à parcourir en $gapMin min seulement.');
      }
    }
    return warnings;
  }

  Widget _buildAujourdhuiCard() {
    final warnings = _travelWarningsToday();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _teal.withValues(alpha: 0.2)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('📅 Aujourd\'hui (${_aujourdhui.length})',
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13, color: _teal)),
        const SizedBox(height: 8),
        ..._aujourdhui.map((e) {
          final dh = DateTime.tryParse(e['date_debut']?.toString() ?? '')?.toLocal();
          final heure = dh != null ? '${dh.hour.toString().padLeft(2, "0")}h${dh.minute.toString().padLeft(2, "0")}' : '';
          final estCollectif = e['type'] == 'cours_collectif';
          final rdvId = e['rdv_id']?.toString();
          final lieu = rdvId != null
              ? (_rdvs.firstWhere((r) => r['id']?.toString() == rdvId,
                  orElse: () => const {})['lieu']?.toString() ?? '')
              : '';
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Row(children: [
                Container(width: 6, height: 6, margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(color: estCollectif ? const Color(0xFF7B5EA7) : _teal, shape: BoxShape.circle)),
                Text(heure, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 12)),
              ]),
              const SizedBox(width: 8),
              Expanded(child: Text(e['titre']?.toString() ?? '',
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.black87),
                  overflow: TextOverflow.ellipsis)),
              if (lieu.isNotEmpty) ...[
                const SizedBox(width: 6),
                Icon(Icons.place_outlined, size: 12, color: Colors.grey.shade500),
                const SizedBox(width: 2),
                Text(lieu, style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade600),
                    overflow: TextOverflow.ellipsis),
              ],
            ]),
          );
        }),
        if (warnings.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final w in warnings)
            Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.shade200),
              ),
              child: Row(children: [
                Icon(Icons.warning_amber_rounded, size: 16, color: Colors.orange.shade800),
                const SizedBox(width: 8),
                Expanded(child: Text(w, style: TextStyle(fontFamily: 'Galey', fontSize: 11.5,
                    color: Colors.orange.shade900))),
              ]),
            ),
        ],
      ]),
    );
  }

  // ── AG08 — Créneaux ──────────────────────────────────────────────────────────

  // AgendaContexte.profileId peut être vide (ex. juste après un switch de
  // profil, ou compte employé) — repli sur le premier profil pro du compte,
  // comme _loadCreneaux le fait déjà. Utilisé aussi côté écriture
  // (_applyRange/_deleteRange/_replicateWeek) : sans ce repli, un créneau
  // créé avec pro_profile_id='' n'était jamais retrouvé par la lecture
  // (filtrée sur le vrai profile_id) → « Ajouter une plage » semblait ne
  // rien faire alors que la ligne était bien écrite en base.
  String _resolveProProfileId() {
    String pid = AgendaContexte.profileId;
    if (pid.isEmpty && User_Info.availableProfiles.isNotEmpty) {
      final proProfile = User_Info.availableProfiles.firstWhere(
        (p) => p['profile_type'] != 'particulier',
        orElse: () => User_Info.availableProfiles.first,
      );
      pid = proProfile['id']?.toString() ?? '';
    }
    return pid;
  }

  Future<void> _loadCreneaux() async {
    _chargerRecurrence();
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    final pid = _resolveProProfileId();
    final weekEnd = _weekStart.add(const Duration(days: 6));
    try {
      var creneauxQ = Supabase.instance.client
          .from('creneaux_pro')
          .select()
          .eq('pro_uid', uid)
          .inFilter('statut', ['disponible', 'bloque'])
          .gte('date', _weekStart.toIso8601String().substring(0, 10))
          .lte('date', weekEnd.toIso8601String().substring(0, 10));
      if (pid.isNotEmpty) creneauxQ = creneauxQ.eq('pro_profile_id', pid);
      // Clinique : créneaux du praticien choisi (titulaire = sans praticien).
      creneauxQ = _praticienCreneauxOuNull == null
          ? creneauxQ.isFilter('praticien_profile_id', null)
          : creneauxQ.eq('praticien_profile_id', _praticienCreneaux);
      final rows = await creneauxQ;

      bool chevauchementOk = true;
      if (AgendaContexte.catPro == 'garde') {
        try {
          final prof = pid.isNotEmpty
              ? await Supabase.instance.client.from('user_profiles_complet')
                  .select('garde_chevauchement_ok').eq('id', pid).maybeSingle()
              : await Supabase.instance.client.from('users_complet')
                  .select('garde_chevauchement_ok').eq('uid', uid).maybeSingle();
          chevauchementOk = prof?['garde_chevauchement_ok'] as bool? ?? true;
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        _blockedSlots.clear();
        _slotTypes.clear();
        _slotDomicile.clear();
        _slotPrestationIds.clear();
        _slotTypeGarde.clear();
        _slotCapacite.clear();
        _gardeChevauchementOk = chevauchementOk;
        for (final row in rows) {
          final date = row['date'] as String;
          final heureDebut = row['heure_debut'] as String; // 'HH:MM:SS'
          final hh = heureDebut.substring(0, 2);
          final mm = heureDebut.substring(3, 5);
          final key = '${date}_$hh:$mm';
          _blockedSlots[key] = row['statut'] as String? ?? 'disponible';
          final type = row['type_prestation'] as String?;
          if (type != null) _slotTypes[key] = type;
          if (row['domicile_ok'] == true) _slotDomicile.add(key);
          final presId = row['prestation_id']?.toString();
          if (presId != null && presId.isNotEmpty) _slotPrestationIds[key] = presId;
          final tg = row['type_garde']?.toString();
          if (tg != null && tg.isNotEmpty) _slotTypeGarde[key] = tg;
          final cap = (row['capacite'] as num?)?.toInt() ?? 1;
          if (cap > 1) _slotCapacite[key] = cap;
        }
      });
    } catch (_) {}
  }

  Future<void> _setGardeChevauchement(bool v) async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    setState(() => _gardeChevauchementOk = v);
    final pid = AgendaContexte.profileId;
    try {
      if (pid.isNotEmpty) {
        await Supabase.instance.client.from('user_profiles')
            .update({'garde_chevauchement_ok': v}).eq('id', pid);
      } else {
        await Supabase.instance.client.from('user_profiles')
            .update({'garde_chevauchement_ok': v}).eq('uid', uid).eq('is_main', true);
        await Supabase.instance.client.from('users')
            .update({'garde_chevauchement_ok': v}).eq('uid', uid);
      }
    } catch (e) {
      if (mounted) _showErr(e);
    }
  }

  // ── Helpers créneaux ─────────────────────────────────────────────────────────

  TimeOfDay _snapTo15(TimeOfDay t) {
    final mins = ((t.hour * 60 + t.minute) ~/ 15) * 15;
    return TimeOfDay(hour: mins ~/ 60, minute: mins % 60);
  }

  String _fmtTime(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  List<CreneauRange> _groupedRanges(String date) {
    final entries = _blockedSlots.entries
        .where((e) => e.key.startsWith('${date}_'))
        .map((e) {
          final tp = e.key.substring(date.length + 1).split(':');
          return (time: TimeOfDay(hour: int.parse(tp[0]), minute: int.parse(tp[1])),
              statut: e.value, type: _slotTypes[e.key], domicile: _slotDomicile.contains(e.key),
              typeGarde: _slotTypeGarde[e.key]);
        })
        .toList()
      ..sort((a, b) => (a.time.hour * 60 + a.time.minute).compareTo(b.time.hour * 60 + b.time.minute));

    if (entries.isEmpty) return [];
    final ranges = <CreneauRange>[];
    var rStart = entries.first.time;
    var prevMins = rStart.hour * 60 + rStart.minute;
    var curStatut = entries.first.statut;
    var curType = entries.first.type;
    var curDomicile = entries.first.domicile;
    var curTypeGarde = entries.first.typeGarde;

    for (var i = 1; i < entries.length; i++) {
      final curMins = entries[i].time.hour * 60 + entries[i].time.minute;
      if (entries[i].statut == curStatut && entries[i].type == curType && entries[i].domicile == curDomicile
          && entries[i].typeGarde == curTypeGarde && curMins == prevMins + 15) {
        prevMins = curMins;
      } else {
        final endM = prevMins + 15;
        ranges.add((start: rStart, end: TimeOfDay(hour: endM ~/ 60, minute: endM % 60), statut: curStatut, type: curType, domicile: curDomicile, typeGarde: curTypeGarde));
        rStart = entries[i].time; prevMins = curMins; curStatut = entries[i].statut; curType = entries[i].type; curDomicile = entries[i].domicile; curTypeGarde = entries[i].typeGarde;
      }
    }
    final endM = prevMins + 15;
    ranges.add((start: rStart, end: TimeOfDay(hour: endM ~/ 60, minute: endM % 60), statut: curStatut, type: curType, domicile: curDomicile, typeGarde: curTypeGarde));
    return ranges;
  }

  Future<void> _applyRange(String date, TimeOfDay start, TimeOfDay end, String statut, {String? type, bool domicileOk = false, String? prestationId, int capacite = 1, String? typeGarde}) async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    final pid = _resolveProProfileId();
    int curMins = start.hour * 60 + start.minute;
    final endMins = end.hour * 60 + end.minute;
    if (curMins >= endMins) return;

    final slots = <Map<String, dynamic>>[];
    while (curMins < endMins) {
      final finMins = curMins + 15;
      final hd = '${(curMins ~/ 60).toString().padLeft(2, '0')}:${(curMins % 60).toString().padLeft(2, '0')}:00';
      final hf = '${(finMins ~/ 60).toString().padLeft(2, '0')}:${(finMins % 60).toString().padLeft(2, '0')}:00';
      final key = '${date}_${(curMins ~/ 60).toString().padLeft(2, '0')}:${(curMins % 60).toString().padLeft(2, '0')}';
      if (mounted) setState(() {
        _blockedSlots[key] = statut;
        if (type != null) { _slotTypes[key] = type; } else { _slotTypes.remove(key); }
        if (domicileOk) { _slotDomicile.add(key); } else { _slotDomicile.remove(key); }
        if (prestationId != null) { _slotPrestationIds[key] = prestationId; } else { _slotPrestationIds.remove(key); }
        if (typeGarde != null) { _slotTypeGarde[key] = typeGarde; } else { _slotTypeGarde.remove(key); }
        if (capacite > 1) { _slotCapacite[key] = capacite; } else { _slotCapacite.remove(key); }
      });
      slots.add({'pro_uid': uid, 'pro_profile_id': pid, 'praticien_profile_id': _praticienCreneauxOuNull,
          if (_estClinique) 'salle_id': _salleCreneauxOuNull, 'date': date,
          'heure_debut': hd, 'heure_fin': hf, 'statut': statut, 'type_prestation': type,
          'domicile_ok': domicileOk, 'prestation_id': prestationId, 'capacite': capacite,
          'type_garde': typeGarde});
      curMins = finMins;
    }
    try {
      await Supabase.instance.client.from('creneaux_pro')
          .upsert(slots, onConflict: 'pro_uid,pro_profile_id,praticien_profile_id,date,heure_debut');
    } catch (e) {
      final keys = slots.map((s) {
        final hd = s['heure_debut'] as String;
        return '${date}_${hd.substring(0, 5)}';
      });
      if (mounted) setState(() { for (final k in keys) { _blockedSlots.remove(k); _slotTypes.remove(k); _slotDomicile.remove(k); } });
      if (mounted) _showErr(e);
    }
  }

  Future<void> _deleteRange(String date, TimeOfDay start, TimeOfDay end) async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    final pid = _resolveProProfileId();
    int curMins = start.hour * 60 + start.minute;
    final endMins = end.hour * 60 + end.minute;
    final hdList = <String>[];
    final keyList = <String>[];
    while (curMins < endMins) {
      hdList.add('${(curMins ~/ 60).toString().padLeft(2, '0')}:${(curMins % 60).toString().padLeft(2, '0')}:00');
      keyList.add('${date}_${(curMins ~/ 60).toString().padLeft(2, '0')}:${(curMins % 60).toString().padLeft(2, '0')}');
      curMins += 15;
    }
    if (mounted) setState(() { for (final k in keyList) { _blockedSlots.remove(k); _slotTypes.remove(k); _slotDomicile.remove(k); _slotPrestationIds.remove(k); _slotTypeGarde.remove(k); } });
    try {
      var del = Supabase.instance.client.from('creneaux_pro').delete()
          .eq('pro_uid', uid).eq('pro_profile_id', pid).eq('date', date)
          .inFilter('heure_debut', hdList);
      del = _praticienCreneauxOuNull == null
          ? del.isFilter('praticien_profile_id', null)
          : del.eq('praticien_profile_id', _praticienCreneaux);
      await del;
    } catch (e) { if (mounted) _showErr(e); }
  }

  void _showErr(dynamic e) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
    backgroundColor: Colors.red, behavior: SnackBarBehavior.floating,
  ));

  Future<void> _showRangeDialog(String dateStr,
      {TimeOfDay? initialStart, TimeOfDay? initialEnd, CreneauRange? editing}) async {
    // Pré-rempli soit par le glisser sur la grille semaine
    // (creneaux_week_grid.dart), soit par la plage existante tapée (édition),
    // sinon valeurs par défaut pour une saisie manuelle.
    TimeOfDay startTime = editing?.start ?? initialStart ?? const TimeOfDay(hour: 9, minute: 0);
    TimeOfDay endTime   = editing?.end   ?? initialEnd   ?? const TimeOfDay(hour: 10, minute: 0);
    String statut = editing?.statut ?? 'disponible';
    String? type = editing?.type; // 'individuel' / 'collectif' / null = les deux (éducateur uniquement)
    bool domicileOk = editing?.domicile ?? false; // créneau proposable à domicile (éducateur/comportementaliste et santé/ostéo)
    String? prestationId; // cours du catalogue (collectif) rattaché à ce créneau
    int capacite = 1; // nombre de places (garde à domicile : plusieurs animaux/jour)
    String? typeGarde = editing?.typeGarde; // garde : 'journee' / 'prestation' / null = les deux

    // capacite/prestationId ne font pas partie de CreneauRange (fusionnés par
    // _groupedRanges) — repris depuis le créneau de départ de la plage éditée.
    if (editing != null) {
      final key = '${dateStr}_${editing.start.hour.toString().padLeft(2, '0')}:'
          '${editing.start.minute.toString().padLeft(2, '0')}';
      capacite = _slotCapacite[key] ?? 1;
      prestationId = _slotPrestationIds[key];
    }

    List<Map<String, dynamic>> coursCollectifs = [];
    if (AgendaContexte.catPro == 'education') {
      try {
        var q = Supabase.instance.client.from('prestations_education')
            .select('id, nom').eq('pro_uid', AgendaContexte.uid ?? '')
            .eq('type', 'collectif').eq('actif', true).eq('reservable', true);
        if (AgendaContexte.profileId.isNotEmpty) q = q.eq('pro_profile_id', AgendaContexte.profileId);
        coursCollectifs = List<Map<String, dynamic>>.from(await q);
      } catch (_) {}
    }
    if (!mounted) return;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          Future<void> pickTime(bool isStart) async {
            final picked = await showTimePicker(
              context: context, // use outer context for safe navigation
              initialTime: isStart ? startTime : endTime,
              builder: (c, child) => Theme(
                data: ThemeData.light().copyWith(
                    colorScheme: const ColorScheme.light(primary: _teal)),
                child: child!,
              ),
            );
            if (picked == null) return;
            final snapped = _snapTo15(picked);
            setS(() {
              if (isStart) {
                startTime = snapped;
                final sm = snapped.hour * 60 + snapped.minute;
                final em = endTime.hour * 60 + endTime.minute;
                if (em <= sm) {
                  final nm = sm + 60;
                  endTime = TimeOfDay(hour: (nm ~/ 60).clamp(0, 23), minute: nm % 60);
                }
              } else {
                endTime = snapped;
              }
            });
          }

          Widget timeCard(String label, TimeOfDay t, bool isStart) => GestureDetector(
            onTap: () => pickTime(isStart),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F5F5),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE0E0E0)),
              ),
              child: Column(children: [
                Text(label, style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey)),
                const SizedBox(height: 4),
                Text(_fmtTime(t),
                    style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 24)),
              ]),
            ),
          );

          final isDisp = statut == 'disponible';
          return Padding(
            padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
            child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Center(child: Container(width: 40, height: 4,
                  decoration: BoxDecoration(color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2)))),
              const SizedBox(height: 16),
              Text(editing != null ? 'Modifier la plage' : 'Nouvelle plage', style: const TextStyle(
                  fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 16),
              // Mode
              Row(children: [
                for (final m in [('disponible', 'Disponible', const Color(0xFF6E9E57)),
                                 ('bloque', 'Bloqué', const Color(0xFFFF9800))])
                  Expanded(child: Padding(
                    padding: EdgeInsets.only(right: m.$1 == 'disponible' ? 6 : 0),
                    child: GestureDetector(
                      onTap: () => setS(() => statut = m.$1),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        decoration: BoxDecoration(
                          color: statut == m.$1 ? m.$3.withValues(alpha: 0.12) : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: statut == m.$1 ? m.$3 : Colors.grey.shade300,
                              width: statut == m.$1 ? 2 : 1),
                        ),
                        child: Center(child: Text(m.$2, style: TextStyle(
                            fontFamily: 'Galey', fontWeight: FontWeight.w600,
                            color: statut == m.$1 ? m.$3 : Colors.grey.shade500))),
                      ),
                    ),
                  )),
              ]),
              const SizedBox(height: 16),
              // Time pickers
              Row(children: [
                Expanded(child: timeCard('De', startTime, true)),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 14),
                    child: Text('→', style: TextStyle(fontSize: 22, color: Colors.grey))),
                Expanded(child: timeCard('À', endTime, false)),
              ]),
              // Options éducateur/comportementaliste (type de cours) et
              // santé/ostéo (domicile ou cabinet) — encadré teinté pour
              // qu'on pense à les régler.
              if ((AgendaContexte.catPro == 'education' || AgendaContexte.catPro == 'sante' || AgendaContexte.catPro == 'toilettage') && isDisp) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  decoration: BoxDecoration(
                    color: (AgendaContexte.catPro == 'sante' ? const Color(0xFF0C5C6C) : const Color(0xFF7B5EA7)).withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: (AgendaContexte.catPro == 'sante' ? const Color(0xFF0C5C6C) : const Color(0xFF7B5EA7)).withValues(alpha: 0.35), width: 1.5),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (AgendaContexte.catPro == 'education') ...[
                      const Text('Type de cours', style: TextStyle(
                          fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700,
                          color: Color(0xFF7B5EA7))),
                      const SizedBox(height: 8),
                      Row(children: [
                        for (final t in [('individuel', '🎓 Individuel'), ('collectif', '👥 Collectif'), (null, 'Les deux')])
                          Expanded(child: Padding(
                            padding: EdgeInsets.only(right: t.$1 == null ? 0 : 6),
                            child: GestureDetector(
                              onTap: () => setS(() => type = t.$1),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 9),
                                decoration: BoxDecoration(
                                  color: type == t.$1 ? const Color(0xFF7B5EA7) : Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                      color: type == t.$1 ? const Color(0xFF7B5EA7) : Colors.grey.shade300,
                                      width: type == t.$1 ? 2 : 1),
                                ),
                                child: Center(child: Text(t.$2, textAlign: TextAlign.center, style: TextStyle(
                                    fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w600,
                                    color: type == t.$1 ? Colors.white : Colors.grey.shade600))),
                              ),
                            ),
                          )),
                      ]),
                      if (type == 'collectif' && coursCollectifs.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        const Text('Cours associé (optionnel)', style: TextStyle(
                            fontFamily: 'Galey', fontSize: 11, color: Colors.grey,
                            fontWeight: FontWeight.w600)),
                        const SizedBox(height: 6),
                        DropdownButtonFormField<String?>(
                          initialValue: prestationId,
                          isExpanded: true,
                          decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true,
                              filled: true, fillColor: Colors.white,
                              contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                          items: [
                            const DropdownMenuItem(value: null, child: Text('Aucun', style: TextStyle(fontFamily: 'Galey', fontSize: 13))),
                            for (final c in coursCollectifs)
                              DropdownMenuItem(value: c['id'] as String, child: Text(c['nom']?.toString() ?? '', style: const TextStyle(fontFamily: 'Galey', fontSize: 13))),
                          ],
                          onChanged: (v) => setS(() => prestationId = v),
                        ),
                      ],
                      const Divider(height: 20),
                    ],
                    if (AgendaContexte.catPro == 'sante' || AgendaContexte.catPro == 'toilettage') ...[
                      const Text('Lieu du rendez-vous', style: TextStyle(
                          fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700,
                          color: Color(0xFF0C5C6C))),
                      const SizedBox(height: 8),
                    ],
                    Row(children: [
                      Icon(Icons.home_outlined, size: 18,
                          color: domicileOk
                              ? (AgendaContexte.catPro == 'sante' ? const Color(0xFF0C5C6C) : const Color(0xFF7B5EA7))
                              : Colors.grey.shade400),
                      const SizedBox(width: 8),
                      Expanded(child: Text('Proposer ce créneau à domicile', style: TextStyle(
                          fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w700,
                          color: Colors.grey.shade800))),
                      Switch(
                        value: domicileOk,
                        activeThumbColor: AgendaContexte.catPro == 'sante' ? const Color(0xFF0C5C6C) : const Color(0xFF7B5EA7),
                        onChanged: (v) => setS(() => domicileOk = v),
                      ),
                    ]),
                  ]),
                ),
              ],
              // Garde : type de créneau + nombre de places.
              if (AgendaContexte.catPro == 'garde' && isDisp) ...[
                const SizedBox(height: 16),
                const Align(alignment: Alignment.centerLeft, child: Text('Type de créneau',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                        fontWeight: FontWeight.w700, color: Color(0xFF0C5C6C)))),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final o in const [
                    (null, 'Les deux'),
                    ('journee', '🌙 Garde à la journée'),
                    ('prestation', '🦮 Promenade & visite'),
                  ])
                    GestureDetector(
                      onTap: () => setS(() => typeGarde = o.$1),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: typeGarde == o.$1 ? const Color(0xFF0C5C6C) : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: typeGarde == o.$1 ? const Color(0xFF0C5C6C) : Colors.grey.shade300),
                        ),
                        child: Text(o.$2, style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: typeGarde == o.$1 ? Colors.white : Colors.grey.shade700)),
                      ),
                    ),
                ]),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                  decoration: BoxDecoration(
                    color: const Color(0x0A0C5C6C),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0x330C5C6C)),
                  ),
                  child: Row(children: [
                    Expanded(child: Text(typeGarde == 'prestation' ? 'Prestations simultanées' : 'Nombre de places',
                        style: TextStyle(fontFamily: 'Galey', fontSize: 13,
                            fontWeight: FontWeight.w700, color: Color(0xFF0C5C6C)))),
                    IconButton(
                      onPressed: capacite > 1 ? () => setS(() => capacite--) : null,
                      icon: const Icon(Icons.remove_circle_outline, color: Color(0xFF0C5C6C)),
                      visualDensity: VisualDensity.compact,
                    ),
                    Text('$capacite', style: const TextStyle(fontFamily: 'Galey',
                        fontWeight: FontWeight.w700, fontSize: 16)),
                    IconButton(
                      onPressed: capacite < 10 ? () => setS(() => capacite++) : null,
                      icon: const Icon(Icons.add_circle_outline, color: Color(0xFF0C5C6C)),
                      visualDensity: VisualDensity.compact,
                    ),
                  ]),
                ),
              ],
              const SizedBox(height: 20),
              Row(children: [
                if (editing != null) ...[
                  Expanded(child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red.shade400,
                      side: BorderSide(color: Colors.red.shade200),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _confirmDeleteRange(dateStr, editing);
                    },
                    child: const Text('Supprimer', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 15)),
                  )),
                  const SizedBox(width: 10),
                ],
                Expanded(child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isDisp ? const Color(0xFF6E9E57) : const Color(0xFFFF9800),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Appliquer', style: TextStyle(
                      fontFamily: 'Galey', fontWeight: FontWeight.w600,
                      fontSize: 15, color: Colors.white)),
                )),
              ]),
            ]),
            ),
          );
        },
      ),
    );
    if (confirmed == true && mounted) {
      // Édition : la plage d'origine est effacée avant réécriture, pour
      // couvrir aussi le cas où l'horaire a été changé (rétréci/décalé).
      if (editing != null) {
        await _deleteRange(dateStr, editing.start, editing.end);
      }
      await _applyRange(dateStr, startTime, endTime, statut,
          type: statut == 'disponible' ? type : null,
          domicileOk: statut == 'disponible' && domicileOk,
          prestationId: statut == 'disponible' && type == 'collectif' ? prestationId : null,
          capacite: (AgendaContexte.catPro == 'garde' && statut == 'disponible') ? capacite : 1,
          typeGarde: (AgendaContexte.catPro == 'garde' && statut == 'disponible') ? typeGarde : null);
    }
  }

  Future<void> _confirmDeleteRange(String date, CreneauRange r) async {
    final label = '${_fmtTime(r.start)} — ${_fmtTime(r.end)}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer la plage ?',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
        content: Text(label, style: const TextStyle(fontFamily: 'Galey', fontSize: 16)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler', style: TextStyle(color: Colors.grey))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade400),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer', style: TextStyle(color: Colors.white, fontFamily: 'Galey')),
          ),
        ],
      ),
    );
    if (ok == true) await _deleteRange(date, r.start, r.end);
  }

  Future<void> _replicateWeek() async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;

    final pid = _resolveProProfileId();
    final weekSlots = _blockedSlots.entries.where((e) => e.value == 'disponible').toList();
    if (weekSlots.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Aucun créneau à répliquer cette semaine.',
              style: TextStyle(fontFamily: 'Galey')),
          behavior: SnackBarBehavior.floating,
        ));
      }
      return;
    }

    // Dialog : choisir la durée de réplication
    String _choice = '4semaines';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Répliquer les créneaux',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${weekSlots.length} créneau(x) de cette semaine à répliquer.',
                style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey)),
            const SizedBox(height: 12),
            for (final opt in [
              ('4semaines',  '4 semaines suivantes'),
              ('annee',      '12 mois'),
              ('perso',      'Date personnalisée…'),
              if (_sansFinPossible) ('sans_fin', 'Sans fin (renouvelé automatiquement)'),
            ])
              RadioListTile<String>(
                dense: true,
                activeColor: _teal,
                value: opt.$1,
                groupValue: _choice,
                title: Text(opt.$2, style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
                onChanged: (v) => setS(() => _choice = v!),
              ),
            if (_choice == 'sans_fin')
              Text("Cette semaine devient votre semaine type : créneaux créés sur 12 mois, puis prolongés chaque nuit. "
                  "Les créneaux que vous supprimez (congés) ne reviennent pas."
                  "${_recurrence != null ? ' Elle remplace la semaine type actuelle (créneaux libres à venir remplacés, réservations gardées).' : ''}",
                  style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Annuler', style: TextStyle(color: Colors.grey))),
            TextButton(onPressed: () => Navigator.pop(ctx, true),
                child: Text('Répliquer',
                    style: TextStyle(color: _teal, fontWeight: FontWeight.w600))),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    // Sans fin : la semaine affichée devient la semaine type (12 mois,
    // prolongée chaque nuit par le serveur).
    if (_choice == 'sans_fin') {
      try {
        final semaine = <Map<String, dynamic>>[];
        for (final entry in weekSlots) {
          final i = entry.key.lastIndexOf('_');
          if (i < 0) continue;
          final hhmm = entry.key.substring(i + 1);
          final tp = hhmm.split(':');
          final fin = (int.parse(tp[0]) * 60 + int.parse(tp[1])) + 15;
          semaine.add({
            'jour': jourIso(entry.key.substring(0, i)), 'heure_debut': hhmm,
            'heure_fin': '${(fin ~/ 60).toString().padLeft(2, '0')}:${(fin % 60).toString().padLeft(2, '0')}',
            'type_prestation': _slotTypes[entry.key], 'domicile_ok': _slotDomicile.contains(entry.key),
            'type_garde': _slotTypeGarde[entry.key], 'capacite': _slotCapacite[entry.key] ?? 1,
            'prestation_id': _slotPrestationIds[entry.key],
          });
        }
        final now = DateTime.now();
        final n = await definirRecurrence(proProfileId: pid, praticien: _praticienCreneauxOuNull,
            salle: _estClinique ? _salleCreneauxOuNull : null, semaine: semaine,
            depuis: '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Semaine type enregistrée : $n créneau(x) créé(s) sur 12 mois, prolongés automatiquement.',
              style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: const Color(0xFF6E9E57), behavior: SnackBarBehavior.floating,
        ));
        _loadCreneaux();
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
      return;
    }

    // Résoudre la date de fin
    DateTime endDate;
    if (_choice == 'annee') {
      // 12 mois à partir de la semaine affichée (plus « jusqu'au 31 décembre »).
      endDate = _weekStart.add(const Duration(days: 365));
    } else if (_choice == 'perso') {
      final picked = await showDatePicker(
        context: context,
        initialDate: _weekStart.add(const Duration(days: 28)),
        firstDate: _weekStart.add(const Duration(days: 7)),
        lastDate: DateTime(_weekStart.year + 1, 12, 31),
        helpText: 'Répliquer jusqu\'au…',
        builder: (ctx, child) => Theme(
          data: ThemeData.light().copyWith(
            colorScheme: const ColorScheme.light(primary: _teal)),
          child: child!,
        ),
      );
      if (picked == null || !mounted) return;
      endDate = picked;
    } else {
      endDate = _weekStart.add(const Duration(days: 28));
    }

    try {
      final supa = Supabase.instance.client;
      final rows = <Map<String, dynamic>>[];

      // Utilise la date UTC pure pour éviter les décalages timezone
      final weekStartUtc = DateTime.utc(_weekStart.year, _weekStart.month, _weekStart.day);
      final endDateUtc = DateTime.utc(endDate.year, endDate.month, endDate.day);

      for (DateTime target = weekStartUtc.add(const Duration(days: 7));
           !target.isAfter(endDateUtc);
           target = target.add(const Duration(days: 7))) {
        for (final entry in weekSlots) {
          final parts = entry.key.split('_');
          if (parts.length < 2) continue;
          final dateParts = parts[0].split('-');
          if (dateParts.length < 3) continue;
          final origUtc = DateTime.utc(
            int.parse(dateParts[0]), int.parse(dateParts[1]), int.parse(dateParts[2]));
          final timeParts = parts[1].split(':');
          if (timeParts.length < 2) continue;
          final startMins = (int.tryParse(timeParts[0]) ?? 0) * 60 + (int.tryParse(timeParts[1]) ?? 0);
          final finMins = startMins + 15;

          final diff = origUtc.difference(weekStartUtc).inDays;
          final targetDate = target.add(Duration(days: diff));
          final dateStr = '${targetDate.year}-${targetDate.month.toString().padLeft(2,'0')}-${targetDate.day.toString().padLeft(2,'0')}';
          final heureDebut = '${(startMins ~/ 60).toString().padLeft(2, '0')}:${(startMins % 60).toString().padLeft(2, '0')}:00';
          final heureFin = '${(finMins ~/ 60).toString().padLeft(2, '0')}:${(finMins % 60).toString().padLeft(2, '0')}:00';

          // Reporter le type de cours (individuel/collectif) + l'option à
          // domicile + le lien prestation du créneau source, sinon toutes les
          // copies redeviennent des créneaux individuels génériques.
          rows.add({
            'pro_uid':        uid,
            'pro_profile_id': pid,
            'praticien_profile_id': _praticienCreneauxOuNull,
            if (_estClinique) 'salle_id': _salleCreneauxOuNull,
            'date':           dateStr,
            'heure_debut':    heureDebut,
            'heure_fin':      heureFin,
            'statut':         'disponible',
            'type_prestation': _slotTypes[entry.key],
            'domicile_ok':    _slotDomicile.contains(entry.key),
            'capacite':       _slotCapacite[entry.key] ?? 1,
            if (_slotTypeGarde[entry.key] != null)
              'type_garde': _slotTypeGarde[entry.key],
            if (_slotPrestationIds[entry.key] != null)
              'prestation_id': _slotPrestationIds[entry.key],
          });
        }
      }

      if (rows.isEmpty) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Aucun créneau à ajouter.', style: TextStyle(fontFamily: 'Galey')),
          behavior: SnackBarBehavior.floating,
        ));
        return;
      }

      // Dédoublonnage par (date, heure_debut) avant upsert
      final seen = <String>{};
      final deduped = rows.where((r) =>
          seen.add('${r["date"]}_${r["heure_debut"]}')
      ).toList();

      await supa.from('creneaux_pro').upsert(deduped, onConflict: 'pro_uid,pro_profile_id,praticien_profile_id,date,heure_debut');

      if (mounted) {
        final nbSemaines = deduped.length ~/ weekSlots.length;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
            '${deduped.length} créneau(x) ajoutés sur $nbSemaines semaine(s).',
            style: const TextStyle(fontFamily: 'Galey'),
          ),
          backgroundColor: const Color(0xFF6E9E57),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// Copie les créneaux disponibles d'un jour vers un ou plusieurs autres
  /// jours de la MÊME semaine affichée — complémentaire de "Répliquer…"
  /// (qui reporte toute la semaine sur les semaines suivantes). Ex. dupliquer
  /// un lundi type sur un mercredi.
  Future<void> _copyDay(DateTime sourceDay) async {
    final uid = AgendaContexte.uid;
    if (uid == null) return;
    final pid = _resolveProProfileId();
    final sourceKey = CreneauxWeekGrid.dateKey(sourceDay);
    final daySlots = _blockedSlots.entries
        .where((e) => e.key.startsWith('${sourceKey}_') && e.value == 'disponible')
        .toList();
    if (daySlots.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Aucun créneau ce jour à copier.', style: TextStyle(fontFamily: 'Galey')),
          behavior: SnackBarBehavior.floating,
        ));
      }
      return;
    }

    const joursLong = ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'];
    final days = List.generate(7, (i) => _weekStart.add(Duration(days: i)));
    final otherDays = days.where((d) => !_sameDay(d, sourceDay)).toList();
    final selected = <DateTime>{};

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Copier ${joursLong[sourceDay.weekday - 1]} vers…',
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${daySlots.length ~/ 4 + (daySlots.length % 4 == 0 ? 0 : 1)} plage(s) de ce jour à copier.',
                style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 8),
            for (final d in otherDays)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                activeColor: _teal,
                value: selected.contains(d),
                title: Text('${joursLong[d.weekday - 1]} ${d.day} ${_mois[d.month - 1]}',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 14)),
                onChanged: (v) => setS(() { if (v == true) { selected.add(d); } else { selected.remove(d); } }),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Annuler', style: TextStyle(color: Colors.grey))),
            TextButton(onPressed: selected.isEmpty ? null : () => Navigator.pop(ctx, true),
                child: Text('Copier',
                    style: TextStyle(color: _teal, fontWeight: FontWeight.w600))),
          ],
        ),
      ),
    );
    if (confirmed != true || selected.isEmpty || !mounted) return;

    try {
      final rows = <Map<String, dynamic>>[];
      for (final target in selected) {
        final targetKey = CreneauxWeekGrid.dateKey(target);
        for (final entry in daySlots) {
          final timeStr = entry.key.substring(sourceKey.length + 1);
          final parts = timeStr.split(':');
          final startMins = (int.tryParse(parts[0]) ?? 0) * 60 + (int.tryParse(parts[1]) ?? 0);
          final finMins = startMins + 15;
          final heureDebut = '${(startMins ~/ 60).toString().padLeft(2, '0')}:${(startMins % 60).toString().padLeft(2, '0')}:00';
          final heureFin = '${(finMins ~/ 60).toString().padLeft(2, '0')}:${(finMins % 60).toString().padLeft(2, '0')}:00';
          rows.add({
            'pro_uid':        uid,
            'pro_profile_id': pid,
            'praticien_profile_id': _praticienCreneauxOuNull,
            if (_estClinique) 'salle_id': _salleCreneauxOuNull,
            'date':           targetKey,
            'heure_debut':    heureDebut,
            'heure_fin':      heureFin,
            'statut':         'disponible',
            'type_prestation': _slotTypes[entry.key],
            'domicile_ok':    _slotDomicile.contains(entry.key),
            'capacite':       _slotCapacite[entry.key] ?? 1,
            if (_slotTypeGarde[entry.key] != null)
              'type_garde': _slotTypeGarde[entry.key],
            if (_slotPrestationIds[entry.key] != null)
              'prestation_id': _slotPrestationIds[entry.key],
          });
        }
      }

      final seen = <String>{};
      final deduped = rows.where((r) => seen.add('${r["date"]}_${r["heure_debut"]}')).toList();

      await Supabase.instance.client.from('creneaux_pro')
          .upsert(deduped, onConflict: 'pro_uid,pro_profile_id,praticien_profile_id,date,heure_debut');

      await _loadCreneaux();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
            '${deduped.length} créneau(x) copiés sur ${selected.length} jour(s).',
            style: const TextStyle(fontFamily: 'Galey'),
          ),
          backgroundColor: const Color(0xFF6E9E57),
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(fontFamily: 'Galey')),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  Widget _buildCreneauxTab() {
    final days = List.generate(7, (i) => _weekStart.add(Duration(days: i)));

    // Plages + RDV groupés par jour pour la grille semaine (creneaux_week_grid.dart).
    final rangesByDay = <String, List<CreneauRange>>{};
    final rdvsByDay = <String, List<Map<String, dynamic>>>{};
    for (final day in days) {
      final key = CreneauxWeekGrid.dateKey(day);
      rangesByDay[key] = _groupedRanges(key);
      rdvsByDay[key] = _rdvsFiltres.where((r) {
        final s = r['statut'] as String? ?? '';
        if (s != 'confirme' && s != 'demande') return false;
        final dh = DateTime.tryParse(r['date_heure'] ?? '')?.toLocal();
        return dh != null && _sameDay(dh, day);
      }).toList();
    }

    return Column(children: [
      // Clinique : de qui saisit-on les disponibilités ?
      if (_estClinique && _employes.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: DropdownButtonFormField<String>(
            initialValue: _praticienCreneaux,
            decoration: const InputDecoration(labelText: 'Disponibilités de', border: OutlineInputBorder(), isDense: true),
            items: [
              DropdownMenuItem(value: '',
                  child: Text(AgendaContexte.pourEmployeur ? 'Titulaire de la clinique' : 'Moi')),
              for (final e in _employes) DropdownMenuItem(value: e.profileId, child: Text(e.nom)),
            ],
            onChanged: (v) {
              setState(() => _praticienCreneaux = v ?? '');
              _loadCreneaux();
            },
          ),
        ),
      // Clinique : salle de consultation occupée sur les créneaux ajoutés.
      if (_estClinique && _salles.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: DropdownButtonFormField<String>(
            initialValue: _salleCreneaux,
            decoration: const InputDecoration(
                labelText: 'Salle sur ces créneaux (ponctuel)', border: OutlineInputBorder(), isDense: true),
            items: [
              const DropdownMenuItem(value: '', child: Text('Salle par défaut du praticien')),
              for (final e in _salles.entries) DropdownMenuItem(value: e.key, child: Text(e.value.nom)),
            ],
            onChanged: (v) => setState(() => _salleCreneaux = v ?? ''),
          ),
        ),
      // Navigation semaine
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Row(children: [
          IconButton(
            onPressed: () {
              setState(() {
                _weekStart = _weekStart.subtract(const Duration(days: 7));
                _blockedSlots.clear();
              });
              _loadCreneaux();
            },
            icon: const Icon(Icons.chevron_left, color: _teal),
          ),
          Expanded(
            child: Text(
              'Semaine du ${_weekStart.day} ${_mois[_weekStart.month - 1]}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 14),
            ),
          ),
          IconButton(
            onPressed: () {
              setState(() {
                _weekStart = _weekStart.add(const Duration(days: 7));
                _blockedSlots.clear();
              });
              _loadCreneaux();
            },
            icon: const Icon(Icons.chevron_right, color: _teal),
          ),
        ]),
      ),
      if (AgendaContexte.catPro == 'garde')
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 8, 0),
          child: Row(children: [
            const Expanded(child: Text(
              'Autoriser les prestations qui se chevauchent',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12.5,
                  fontWeight: FontWeight.w600, color: Color(0xFF1E2025)),
            )),
            Switch(
              value: _gardeChevauchementOk,
              activeThumbColor: _teal,
              onChanged: _setGardeChevauchement,
            ),
          ]),
        ),
      if (_recurrence != null)
        Container(
          margin: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          decoration: BoxDecoration(color: _teal.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _teal.withValues(alpha: 0.35))),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Semaine type active — renouvelée automatiquement sur 12 mois',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w700, color: _teal)),
              Text(resumeSemaine((_recurrence!['semaine'] as List?) ?? const []),
                  style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600)),
            ])),
            TextButton(onPressed: _replicateWeek, child: const Text('Modifier', style: TextStyle(fontFamily: 'Galey', fontSize: 12.5))),
            TextButton(onPressed: _arreterRecurrence,
                child: Text('Arrêter', style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade700))),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
        child: Row(children: [
          Expanded(child: OutlinedButton.icon(
            onPressed: _replicateWeek,
            icon: const Icon(Icons.repeat, size: 16),
            label: const Text('Répliquer…', style: TextStyle(fontFamily: 'Galey', fontSize: 13)),
            style: OutlinedButton.styleFrom(
              foregroundColor: _teal, side: const BorderSide(color: _teal),
              padding: const EdgeInsets.symmetric(vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          )),
          const SizedBox(width: 8),
          Expanded(child: ElevatedButton.icon(
            onPressed: () => _showRangeDialog(CreneauxWeekGrid.dateKey(DateTime.now().isBefore(_weekStart) ? _weekStart : DateTime.now())),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('Ajouter une plage', style: TextStyle(fontFamily: 'Galey', fontSize: 13)),
            style: ElevatedButton.styleFrom(
              backgroundColor: _teal, foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          )),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Text('Glissez sur une plage horaire libre pour créer un créneau.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade500)),
      ),
      const Divider(height: 1),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: CreneauxWeekGrid(
            days: days,
            rangesByDay: rangesByDay,
            rdvsByDay: rdvsByDay,
            onCreateRange: (day, start, end) => _showRangeDialog(
                CreneauxWeekGrid.dateKey(day), initialStart: start, initialEnd: end),
            onTapRange: (day, range) => _showRangeDialog(CreneauxWeekGrid.dateKey(day), editing: range),
            onCopyDay: _copyDay,
          ),
        ),
      ),
    ]);
  }

  /// Garde-journée uniquement : « 🏠 Garde à domicile · N/Cap places ce jour-là »
  /// — capacité issue des créneaux de la semaine déjà chargés (_slotCapacite,
  /// défaut 1 si non renseigné), occupation comptée sur les RDV actifs du
  /// même jour. Regroupement par séjour : voir Registre visites (garde
  /// uniquement) — ici on garde une ligne par jour, cette vue reste générique
  /// à tous les métiers.
  String? _gardeBadge(Map<String, dynamic> rdv) {
    if (AgendaContexte.catPro != 'garde' || !estGardeJournee(rdv)) return null;
    final dh = DateTime.tryParse(rdv['date_heure']?.toString() ?? '')?.toLocal();
    if (dh == null) return null;
    final date = '${dh.year.toString().padLeft(4, '0')}-${dh.month.toString().padLeft(2, '0')}-${dh.day.toString().padLeft(2, '0')}';

    var cap = 1;
    for (final entry in _slotCapacite.entries) {
      if (entry.key.split('_').first == date && entry.value > cap) cap = entry.value;
    }

    var occupees = 0;
    for (final r in _rdvsFiltres) {
      final s = r['statut']?.toString() ?? '';
      if (s != 'confirme' && s != 'demande') continue;
      if (!estGardeJournee(r)) continue;
      final d = DateTime.tryParse(r['date_heure']?.toString() ?? '')?.toLocal();
      if (d != null && _sameDay(d, dh)) occupees++;
    }

    return '🏠 Garde à domicile · $occupees/$cap place${cap > 1 ? 's' : ''} ce jour-là';
  }

  Widget _buildList(List<Map<String, dynamic>> rdvs,
      {bool showActions = false, bool showCancel = false, bool showDelete = false}) {
    if (rdvs.isEmpty) {
      return ListView(children: [
        const SizedBox(height: 80),
        const Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.event_available_outlined, size: 60, color: Color(0xFFB0BEC5)),
            SizedBox(height: 12),
            Text('Aucun rendez-vous', style: TextStyle(fontFamily: 'Galey', fontSize: 15, color: Color(0xFFB0BEC5))),
          ]),
        ),
      ]);
    }
    // Demandes pet-sitting en série : une seule carte par série.
    if (showActions) {
      final series = <String, List<Map<String, dynamic>>>{};
      for (final r in rdvs) {
        final sid = r['serie_id']?.toString();
        if (sid != null && sid.isNotEmpty) (series[sid] ??= []).add(r);
      }
      if (series.isNotEmpty) {
        final vus = <String>{};
        rdvs = [
          for (final r in rdvs)
            if ((r['serie_id']?.toString() ?? '').isEmpty || (series[r['serie_id'].toString()]!.length < 2))
              r
            else if (vus.add(r['serie_id'].toString()))
              {...r, '_serie': series[r['serie_id'].toString()]!, '_serie_resume': _resumeSerie(series[r['serie_id'].toString()]!)},
        ];
      }
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: rdvs.length,
      itemBuilder: (_, i) {
        final rdv = rdvs[i];
        final serie = rdv['_serie'] is List ? List<Map<String, dynamic>>.from(rdv['_serie'] as List) : null;
        final animalId = rdv['animal_id']?.toString();
        final hasAnimal = animalId != null && animalId.isNotEmpty;
        final showProTools = !showActions; // confirme + historique uniquement
        // Séance confirmée dont l'heure est passée : elle bascule dans
        // l'Historique avec le badge « À clôturer » — il lui faut le bouton
        // « Terminé » (avant : visible seulement dans « À venir »).
        final aCloturer = rdv['statut'] == 'confirme'
            && (DateTime.tryParse(rdv['date_heure']?.toString() ?? '')?.isBefore(DateTime.now()) ?? false);
        return _RdvCard(
          rdv: rdv,
          gardeBadge: _nomPraticien(rdv) ?? _gardeBadge(rdv),
          showActions: showActions,
          showCancel: showCancel || aCloturer,
          onAccept:  () => serie != null ? _accepterSerie(serie) : _showAcceptDialog(rdv),
          onDecline: () => serie != null ? _refuserSerie(serie) : _showCancelDialog(rdv, isRefus: true),
          onCancel:  () => _showCancelDialog(rdv),
          onContact: showCancel ? () => _contactClient(rdv) : null,
          onModifier: showCancel ? () => _showModifierDialog(rdv) : null,
          onDelete: showDelete ? () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                title: const Text('Supprimer de l\'historique',
                    style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
                content: const Text('Ce RDV sera supprimé définitivement.',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 14)),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Annuler', style: TextStyle(color: Colors.grey))),
                  TextButton(onPressed: () => Navigator.pop(ctx, true),
                      child: Text('Supprimer', style: TextStyle(color: Colors.red.shade600, fontWeight: FontWeight.w600))),
                ],
              ),
            );
            if (ok != true || !mounted) return;
            final supa = Supabase.instance.client;
            await supa.from('agenda_events').delete().eq('rdv_id', rdv['id']);
            final proUidDel = AgendaContexte.uid;
            if (proUidDel != null) {
              try {
                await supa.from('agenda_events').delete()
                    .eq('uid', proUidDel).eq('couleur', 'rdv:${rdv['id']}');
              } catch (_) {}
            }
            await supa.from('rdv').delete().eq('id', rdv['id']);
            await _loadRdvs();
          } : null,
          // Un appui trop rapide arrive vite : confirmation, puis « Annuler « Terminé » ».
          onDone:    () async { if (await confirmerTermine(context)) await _updateStatut(rdv['id'].toString(), 'termine'); },
          onRouvrir: rdv['statut'] == 'termine' ? () async {
            if (!await confirmerRouvrir(context)) return;
            final err = await rouvrirRdv(rdv['id'].toString(), clientUid: rdv['client_uid']?.toString());
            if (!mounted) return;
            if (err != null) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Impossible de rouvrir : $err', style: const TextStyle(fontFamily: 'Galey'))));
              return;
            }
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rendez-vous rouvert : il est de nouveau confirmé.', style: TextStyle(fontFamily: 'Galey'))));
            await Future.wait([_loadRdvs(), _loadAujourdhui()]);
          } : null,
          onNotes:   () => _showNotesDialog(rdv),
          // Fiche/carnet de santé en lecture — désormais sur tous les onglets
          // (y compris « Demandes »), pas seulement les RDV confirmés.
          // Photographe : le client est le propriétaire — pas d'accès santé.
          onCarnetSante: (hasAnimal && AgendaContexte.catPro != 'education' && AgendaContexte.catPro != 'photographe')
              ? () async {
                  // Plusieurs animaux : choix de la fiche à ouvrir.
                  var animalFiche = animalId;
                  var nomFiche = rdv['_animal_nom']?.toString() ?? 'Animal';
                  if (animauxDetailRdv(rdv).isNotEmpty) {
                    final a = await choisirAnimalRdv(context, rdv, color: _teal, titre: 'Fiche de quel animal ?');
                    if (a == null) return;
                    animalFiche = a['id'].toString();
                    nomFiche = a['nom']?.toString() ?? 'Animal';
                  } else if (animauxFichesRdv(rdv).length > 1) {
                    // Visite de pension / garde : animaux_ids sans détail.
                    final a = await showModalBottomSheet<Map<String, dynamic>>(
                      context: context,
                      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
                      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Padding(padding: EdgeInsets.fromLTRB(20, 16, 20, 6),
                            child: Text('Fiche de quel animal ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16))),
                        for (final x in animauxFichesRdv(rdv))
                          ListTile(leading: const Icon(Icons.pets, color: _teal),
                              title: Text(x['nom'].toString(), style: const TextStyle(fontFamily: 'Galey')),
                              onTap: () => Navigator.pop(ctx, x)),
                      ])),
                    );
                    if (a == null) return;
                    animalFiche = a['id'].toString();
                    nomFiche = a['nom']?.toString() ?? 'Animal';
                  }
                  if (!context.mounted) return;
                  await Navigator.push(context, MaterialPageRoute(
                  // Pet-sitter : fiche métier (prestations, consignes, historique).
                  builder: (_) => AgendaContexte.catPro == 'garde'
                      ? GardeFicheAnimalPage(animalId: animalFiche, animalNom: nomFiche)
                      : AnimalFichePage(
                          animalId: animalFiche,
                          readOnly: true,
                          vetMode: true,
                          rdvId: rdv['id']?.toString(),
                        )));
                }
              : null,
          // CR / Ordonnance est un flux médical (vétérinaire, pension, santé…) —
          // sans objet pour l'éducateur (rapport de séance dédié) ni pour le
          // pet-sitter (pas d'ordonnance → « Envoyer des nouvelles », ci-dessous).
          // Ostéo / physio (sante) : pas de CR vétérinaire — leur compte rendu
          // de séance passe par onSuiviMorpho (Soins & Rééducation).
          // Toiletteur : compte rendu de toilettage dans le dossier de la séance.
          onCompteRendu: (showProTools && !const {'education', 'garde', 'sante', 'photographe', 'toilettage'}.contains(AgendaContexte.catPro))
              ? () async {
                  // Plusieurs animaux : un compte rendu par animal, choisi ici.
                  String? animalCr;
                  if (animauxDetailRdv(rdv).isNotEmpty) {
                    final a = await choisirAnimalRdv(context, rdv, table: 'comptes_rendus', color: _teal);
                    if (a == null) return;
                    animalCr = a['id'].toString();
                  }
                  if (!context.mounted) return;
                  await Navigator.push(context, MaterialPageRoute(
                  builder: (_) => CompteRenduPage(
                    rdv: rdv,
                    animalId: animalCr,
                    clientName: rdv['_client_name']?.toString() ?? 'Client',
                    categoryColor: _teal,
                    isPension: AgendaContexte.catPro == 'pension',
                  )));
                }
              : null,
          // Accès direct au compte-rendu morpho depuis le RDV (était
          // seulement accessible via le menu « Mon activité santé > Mes
          // suivis », peu visible juste après une séance). Si un suivi existe
          // déjà pour CE rdv, on rouvre celui-là (lecture/PDF/envoi) au lieu
          // d'en recréer un nouveau à chaque tap.
          onFinSeance: (showProTools && hasAnimal && AgendaContexte.catPro == 'sante' && rdv['statut'] != 'demande')
              ? () => finSeanceOsteo(context, rdvId: rdv['id'].toString(),
                  proProfileId: AgendaContexte.profileId.isNotEmpty ? AgendaContexte.profileId : null)
              : null,
          onSuiviMorpho: (showProTools && hasAnimal && AgendaContexte.catPro == 'sante')
              ? () async {
                  final rdvId = rdv['id']?.toString();
                  // Plusieurs animaux : une séance (compte rendu) par animal.
                  var animalSeance = animalId;
                  var especeSeance = rdv['_animal_espece']?.toString() ?? '';
                  if (animauxDetailRdv(rdv).isNotEmpty) {
                    final a = await choisirAnimalRdv(context, rdv, table: 'suivis_morpho', color: _teal,
                        titre: 'Séance de quel animal ?');
                    if (a == null) return;
                    animalSeance = a['id'].toString();
                    especeSeance = a['espece']?.toString() ?? '';
                  }
                  Map<String, dynamic>? existing;
                  if (rdvId != null) {
                    try {
                      existing = await Supabase.instance.client
                          .from('suivis_morpho').select().eq('rdv_id', rdvId).eq('animal_id', animalSeance)
                          .order('created_at', ascending: false).limit(1).maybeSingle();
                    } catch (_) {}
                  }
                  if (!context.mounted) return;
                  if (existing != null) {
                    await Navigator.push(context, MaterialPageRoute(
                        builder: (_) => MorphoDetailPage(
                              suivi: existing!,
                              espece: especeSeance,
                              readOnly: false,
                            )));
                  } else {
                    final fait = await Navigator.push<bool>(context, MaterialPageRoute(
                        builder: (_) => MorphoFormPage(
                              animalId: animalSeance,
                              espece: especeSeance,
                              proProfileId: AgendaContexte.profileId.isNotEmpty ? AgendaContexte.profileId : null,
                              rdvId: rdvId,
                              // Pas de proNom : User_Info.primaryLabel reflète le
                              // profil PRINCIPAL du compte (ex. l'élevage), pas
                              // forcément le profil santé actif — le champ reste
                              // vide et éditable, comme dans
                              // sante_suivis_morpho_page.dart.
                            )));
                    // Séance finalisée : fin de séance proposée (facture, envoi, acquittée).
                    if (fait == true && rdvId != null && context.mounted) {
                      try {
                        final fin = await Supabase.instance.client.from('suivis_morpho').select('id')
                            .eq('rdv_id', rdvId).eq('animal_id', animalSeance).eq('statut', 'finalise').limit(1);
                        if ((fin as List).isNotEmpty && context.mounted) {
                          await finSeanceOsteo(context, rdvId: rdvId,
                              proProfileId: AgendaContexte.profileId.isNotEmpty ? AgendaContexte.profileId : null);
                        }
                      } catch (_) {}
                    }
                  }
                }
              : null,
          // Pet-sitter : nouvelles / photo au propriétaire (rapport de visite ou
          // journal de garde selon la prestation).
          onNouvelles: (AgendaContexte.catPro == 'garde' && hasAnimal)
              ? () => sendGardeNews(context, rdv)
              : null,
          onContrat: (showProTools && AgendaContexte.catPro == 'photographe')
              ? () => _choixContrat(rdv, () => _genererContratPhoto(rdv))
              : (showProTools && AgendaContexte.catPro == 'toilettage')
                  ? () => _choixContrat(rdv, () => _genererContratToilettage(rdv))
                  : (showProTools && AgendaContexte.catPro == 'marechal_ferrant')
                      ? () => _choixContrat(rdv, () => _genererContratMarechal(rdv))
                      : null,
          onDocumentPro: showProTools && AgendaContexte.catPro != 'education' && rdv['statut'] != 'annule' && rdv['statut'] != 'refuse'
              ? (mode) => _documentPro(rdv, mode)
              : null,
          onFacturer: (showProTools && rdv['statut'] == 'termine' &&
                  const {
                    'toilettage',
                    'sante', 'veterinaire', 'marechal_ferrant', 'garde',
                  }.contains(AgendaContexte.catPro))
              ? () async {
                  switch (AgendaContexte.catPro) {
                    case 'toilettage':
                      await _facturerToilettage(rdv);
                    case 'photographe':
                      await _facturerPhoto(rdv);
                    case 'garde':
                      await _facturerGarde(rdv);
                    case 'sante':
                      // Ostéo / kiné : prix selon le motif du RDV et les tarifs du profil.
                      await facturerRdvOsteo(context, rdvId: rdv['id'].toString(),
                          proProfileId: (rdv['pro_profile_id']?.toString() ?? '').isNotEmpty ? rdv['pro_profile_id'].toString() : AgendaContexte.profileId);
                    default:
                      await _facturerConsultation(rdv);
                  }
                }
              : null,
          onAlbum: (showProTools && AgendaContexte.catPro == 'photographe')
              ? () => Navigator.push(context, MaterialPageRoute(
                  builder: (_) => PhotographeAlbumPage(
                    rdvId: rdv['id'].toString(),
                    clientName: rdv['_client_name']?.toString() ?? 'Client',
                  )))
              : null,
          onDevis: (showProTools && AgendaContexte.catPro == 'veterinaire')
              ? () async {
                // Devis du RDV pas encore signé par le client : ouvert en modification.
                try {
                  final ex = await Supabase.instance.client.from('devis').select('id')
                      .eq('rdv_id', rdv['id'].toString()).inFilter('statut', ['brouillon', 'envoye'])
                      .order('created_at', ascending: false).limit(1).maybeSingle();
                  if (ex != null) {
                    if (!context.mounted) return;
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => DevisPage(modifierId: ex['id'].toString())));
                    return;
                  }
                } catch (_) {}
                final detail = animauxDetailRdv(rdv);
                final animalDevis = hasAnimal ? animalId : (detail.isNotEmpty ? detail.first['id']?.toString() : null);
                final cc = await coordClientDevis(animalId: animalDevis, rdvId: rdv['id']?.toString(),
                    clientProfileId: rdv['client_profile_id']?.toString(), clientUid: rdv['client_uid']?.toString());
                String? ou(String? a, dynamic b) => (a ?? '').isNotEmpty ? a : ((b?.toString() ?? '').trim().isEmpty ? null : b.toString().trim());
                if (!context.mounted) return;
                await Navigator.push(context, MaterialPageRoute(builder: (_) => DevisPage(prefill: DevisPrefill(
                  animalId: animalDevis,
                  clientUid: rdv['client_uid']?.toString(), clientProfileId: rdv['client_profile_id']?.toString(),
                  clientNom: ou(cc?.nom, rdv['_client_name'] ?? rdv['client_nom_manuel']),
                  clientPrenom: ou(cc?.prenom, null),
                  clientEmail: ou(cc?.email, rdv['client_email_manuel']), clientTel: ou(cc?.tel, rdv['client_telephone_manuel']),
                  clientAdresse: ou(cc?.adresse, null),
                  rdvId: rdv['id']?.toString(),
                  lignes: [if ((rdv['motif']?.toString() ?? '').trim().isNotEmpty)
                    {'description': rdv['motif'].toString().trim(), 'quantite': 1, 'prix_unitaire': 0}],
                ))));
              }
              : null,
          onRdvControle: showProTools && rdv['intervention_type'] != null && rdv['statut'] != 'annule' && rdv['statut'] != 'refuse'
              ? () async {
                  await _showNouveauRdvDialog(animalInit: hasAnimal ? animalId : null,
                      motifInit: 'Contrôle — ${(rdv['motif'] ?? '').toString().isNotEmpty ? rdv['motif'] : libelleIntervention(rdv['intervention_type']?.toString())}');
                }
              : null,
          onProgrammerRdv: showProTools && rdv['statut'] != 'annule' && rdv['statut'] != 'refuse'
              ? () async {
                  await _showNouveauRdvDialog(animalInit: hasAnimal ? animalId : null, motifInit: rdv['motif']?.toString());
                }
              : null,
          onHistorique: (AgendaContexte.catPro == 'veterinaire' && hasAnimal)
              ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => HistoriquePatientPage(
                  animalId: animalId, animalNom: rdv['_animal_nom']?.toString() ?? 'Patient')))
              : null,
          regrouperEnDossier: showProTools && const {'veterinaire', 'sante'}.contains(AgendaContexte.catPro)
              && rdv['statut'] != 'annule' && rdv['statut'] != 'refuse',
          onStatutChange: _loadRdvs,
          onDossier: AgendaContexte.catPro == 'photographe' && rdv['statut'] != 'demande' && rdv['statut'] != 'contre_proposition'
              ? () => showDossierSeance(context, rdv,
                  nomClient: rdv['_client_name']?.toString() ?? 'Client',
                  prestation: (rdv['motif']?.toString() ?? '').trim().isEmpty ? 'Séance photo' : rdv['motif'].toString().trim(),
                  animal: rdv['animal_nom_manuel']?.toString() ?? rdv['_animal_nom']?.toString(),
                  depuisAgenda: true)
              : AgendaContexte.catPro == 'toilettage' && rdv['statut'] != 'demande' && rdv['statut'] != 'contre_proposition'
                  ? () => showDossierToilettage(context, rdv,
                      nomClient: rdv['_client_name']?.toString() ?? 'Client',
                      prestation: (rdv['motif']?.toString() ?? '').trim().isEmpty ? 'Toilettage' : rdv['motif'].toString().trim(),
                      animal: rdv['_animal_nom']?.toString() ?? rdv['animal_nom_manuel']?.toString(),
                      depuisAgenda: true, onChanged: _loadRdvs)
                  // Éducateur : dossier de la séance (compte rendu, exercices, devis, facture, envoi).
                  : AgendaContexte.catPro == 'education' && rdv['statut'] != 'demande' && rdv['statut'] != 'contre_proposition' && hasAnimal
                      ? () async {
                          // Plusieurs animaux : le dossier s'ouvre sur le premier, on passe de
                          // l'un à l'autre en haut du dossier (comme le site).
                          final premier = animauxDetailRdv(rdv).where((a) => a['id']?.toString() == animalId).firstOrNull;
                          final nomDossier = premier?['nom']?.toString() ?? rdv['_animal_nom']?.toString() ?? 'Animal';
                          await Navigator.push(context, MaterialPageRoute(builder: (_) => EducationSuiviPage(
                            animalId: animalId, animalNom: nomDossier,
                            ownerProfileId: rdv['client_profile_id']?.toString(),
                            ownerName: rdv['_client_name']?.toString() ?? 'La famille',
                            rdvId: rdv['id']?.toString(), dossier: true)));
                          _loadRdvs();
                        }
                      // Pet-sitter : dossier de la garde (contrat, devis, acompte, clés, compte rendu, facture).
                      : AgendaContexte.catPro == 'garde' && showProTools && const {'confirme', 'termine'}.contains(rdv['statut'])
                          ? () => showDossierGarde(context, rdv, onChanged: _loadRdvs)
                          : null,
          onFiche: (showProTools && AgendaContexte.catPro == 'toilettage' && hasAnimal)
              ? () => Navigator.push(context, MaterialPageRoute(
                  builder: (_) => ToilettageFicheClientPage(
                    animalId: animalId,
                    animalNom: rdv['_animal_nom']?.toString() ?? rdv['_client_name']?.toString() ?? 'Animal',
                    rdvId: rdv['id'].toString(),
                  )))
              : null,
        );
      },
    );
  }
}

// ── Légende créneaux ──────────────────────────────────────────────────────────

class _LegendDot extends StatelessWidget {
  final Color color;
  final Color border;
  final String label;
  const _LegendDot({required this.color, required this.border, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 14, height: 14,
        decoration: BoxDecoration(
          color: color,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(4),
        ),
      ),
      const SizedBox(width: 5),
      Text(label, style: const TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey)),
    ]);
  }
}

// ── Carte RDV ──────────────────────────────────────────────────────────────────

class _RdvCard extends StatelessWidget {
  final Map<String, dynamic> rdv;
  final String? gardeBadge;
  final bool showActions;
  final bool showCancel;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final VoidCallback onCancel;
  final VoidCallback onDone;
  final VoidCallback onNotes;
  final VoidCallback? onCarnetSante;
  final VoidCallback? onCompteRendu;
  final VoidCallback? onSuiviMorpho;
  /// Ostéo : fin de séance (facture, envoi des documents, facture acquittée).
  final VoidCallback? onFinSeance;
  final VoidCallback? onNouvelles;
  final VoidCallback? onContact;
  final VoidCallback? onDelete;
  final VoidCallback? onModifier;
  final VoidCallback? onContrat;
  final VoidCallback? onFacturer;
  final VoidCallback? onAlbum;
  final VoidCallback? onFiche;
  /// Photographe : dossier de la séance (devis, contrat, galerie, facture).
  final VoidCallback? onDossier;
  /// Vétérinaire / ostéo : compte rendu, contrat, facture, carnet, historique
  /// et fin de séance regroupés dans un seul bouton « Dossier de la séance ».
  final bool regrouperEnDossier;
  /// Animal récupéré / sortie annulée : le RDV change de liste (Terminé ↔ À venir).
  final Future<void> Function()? onStatutChange;
  /// Vétérinaire : historique des consultations du patient.
  final VoidCallback? onHistorique;
  /// Vétérinaire : devis (opération à prévoir) fait avec PetsMatch.
  final VoidCallback? onDevis;
  /// Dossier de la séance : programmer le prochain RDV (facultatif).
  final VoidCallback? onProgrammerRdv;
  /// Intervention : RDV de contrôle (motif « Contrôle — … » prérempli).
  final VoidCallback? onRdvControle;
  /// Tous les pros : mon compte rendu / mon contrat (photo ou PDF).
  final void Function(String mode)? onDocumentPro;
  /// RDV terminé : « Annuler « Terminé » » (clic par erreur).
  final VoidCallback? onRouvrir;

  const _RdvCard({
    required this.rdv,
    this.gardeBadge,
    required this.showActions,
    required this.showCancel,
    required this.onAccept,
    required this.onDecline,
    required this.onCancel,
    required this.onDone,
    required this.onNotes,
    this.onCarnetSante,
    this.onCompteRendu,
    this.onSuiviMorpho,
    this.onFinSeance,
    this.onNouvelles,
    this.onContact,
    this.onDelete,
    this.onModifier,
    this.onContrat,
    this.onFacturer,
    this.onAlbum,
    this.onFiche,
    this.onDossier,
    this.regrouperEnDossier = false,
    this.onStatutChange,
    this.onDevis,
    this.onProgrammerRdv,
    this.onRdvControle,
    this.onHistorique,
    this.onDocumentPro,
    this.onRouvrir,
  });

  Widget _badge(String texte, Color fg, Color bg) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
    child: Text(texte, style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, fontWeight: FontWeight.w700, color: fg)),
  );

  /// Dossier de la séance (vétérinaire / ostéo) : toutes les étapes du RDV.
  Future<void> _dossierSoins(BuildContext context) async {
    const teal = Color(0xFF0C5C6C);
    final veto = onCompteRendu != null;
    Widget etape(BuildContext ctx, int n, String titre, String? aide, List<(String, VoidCallback)> actions) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 12, backgroundColor: teal,
                child: Text('$n', style: const TextStyle(fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white))),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(titre, style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w700)),
              if (aide != null) Padding(padding: const EdgeInsets.only(top: 2),
                  child: Text(aide, style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600))),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final a in actions)
                  OutlinedButton(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      // Action terminée (page refermée) : retour au dossier de la séance.
                      final r = (a.$2 as dynamic)();
                      if (r is Future) {
                        await r;
                        if (context.mounted) await _dossierSoins(context);
                      }
                    },
                    style: OutlinedButton.styleFrom(foregroundColor: teal, side: const BorderSide(color: teal),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6), visualDensity: VisualDensity.compact),
                    child: Text(a.$1, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
              ]),
            ])),
          ]),
        );
    var n = 0;
    // Prochain RDV (facultatif) : programmé tout de suite ou par le client plus tard.
    final prochain = onProgrammerRdv == null ? null : await prochainRdvDate(rdv);
    // RDV « Intervention » : état à jour (admission, sortie, documents).
    Map<String, dynamic>? inter, chir;
    if (veto && rdv['intervention_type'] != null) {
      final supa = Supabase.instance.client;
      try {
        inter = await supa.from('rdv').select('id, motif, animal_id, client_uid, client_profile_id, intervention_type, date_heure, '
            'pro_uid, pro_profile_id, instructeur_profile_id, heure_recuperation, bloc_debut, bloc_fin, chirurgie_id, consignes_preop, '
            'admis_le, reveil_le, pret_le, sortie_le, suivi_hospitalisation')
            .eq('id', rdv['id']).maybeSingle();
        if (inter?['chirurgie_id'] != null) chir = await supa.from('chirurgies').select().eq('id', inter!['chirurgie_id']).maybeSingle();
      } catch (_) {}
    }
    if (!context.mounted) return;
    String hmIso(dynamic iso) {
      final d = DateTime.tryParse(iso?.toString() ?? '')?.toLocal();
      return d == null ? '' : '${d.hour.toString().padLeft(2, '0')}h${d.minute.toString().padLeft(2, '0')}';
    }
    String etatDoc(String cle) => chir?[cle] is Map ? ((chir![cle] as Map)['statut'] == 'valide' ? 'Validé' : 'Brouillon') : 'À faire';
    void snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m, style: const TextStyle(fontFamily: 'Galey'))));
    // Erreurs de cohérence de la base, en clair.
    String lisible(Object e) {
      final m = e.toString();
      if (m.contains('rdv_intervention_horaires')) return 'Horaires incohérents : intervention après le dépôt, récupération après le dépôt et après l\u2019intervention.';
      if (m.contains('rdv_intervention_etapes')) return 'Étapes dans le désordre : l\u2019animal doit d\u2019abord être déposé.';
      return m;
    }
    Future<bool> majRdv(Map<String, dynamic> champs) async {
      try {
        await Supabase.instance.client.from('rdv').update(champs).eq('id', rdv['id']);
        return true;
      } catch (e) {
        snack('Non enregistré : ${lisible(e)}');
        return false;
      }
    }
    final admis = inter?['admis_le'] != null;
    final etapesApres = inter?['reveil_le'] != null || inter?['pret_le'] != null || inter?['sortie_le'] != null;
    DateTime? local(dynamic iso) => DateTime.tryParse(iso?.toString() ?? '')?.toLocal();
    String jourHm(dynamic iso) {
      final d = local(iso), ref = local(inter?['date_heure']);
      if (d == null) return '';
      final memeJour = ref != null && d.year == ref.year && d.month == ref.month && d.day == ref.day;
      return '${memeJour ? '' : 'le ${d.day}/${d.month} '}${hmIso(iso)}';
    }
    Future<void> changerBloc() async {
      final depot = local(inter?['date_heure']);
      if (depot == null) return;
      final actuel = local(inter?['bloc_debut']) ?? depot;
      final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(actuel), helpText: 'Début de l\u2019intervention');
      if (t == null || !context.mounted) return;
      final dureeActuelle = (local(inter?['bloc_debut']) != null && local(inter?['bloc_fin']) != null)
          ? local(inter?['bloc_fin'])!.difference(local(inter?['bloc_debut'])!).inMinutes : 60;
      final duree = await showDialog<int>(context: context, builder: (c) => SimpleDialog(
        title: const Text('Durée de l\u2019intervention', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        children: [for (final m in const [30, 45, 60, 90, 120, 180, 240])
          SimpleDialogOption(onPressed: () => Navigator.pop(c, m),
              child: Text('${m < 60 ? '$m min' : m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60}h${m % 60}'}${m == dureeActuelle ? '  (actuelle)' : ''}',
                  style: const TextStyle(fontFamily: 'Galey')))],
      ));
      if (duree == null) return;
      final bd = DateTime(actuel.year, actuel.month, actuel.day, t.hour, t.minute), bf = bd.add(Duration(minutes: duree));
      final rc = local(inter?['heure_recuperation']);
      if (bd.isBefore(depot)) { snack('L\u2019intervention ne peut pas commencer avant le dépôt.'); return; }
      if (rc != null && bf.isAfter(rc)) { snack('L\u2019intervention doit finir avant la récupération : changez d\u2019abord l\u2019heure de récupération.'); return; }
      final supa = Supabase.instance.client;
      try {
        final occ = await supa.from('occupations_salle').select('id').eq('rdv_id', rdv['id']).limit(1).maybeSingle();
        if (occ != null) {
          await supa.from('occupations_salle').update({'debut': bd.toUtc().toIso8601String(), 'fin': bf.toUtc().toIso8601String()}).eq('id', occ['id']);
        } else {
          final ev = await supa.from('agenda_events').select('id').eq('couleur', 'bloc:${rdv['id']}').limit(1).maybeSingle();
          if (ev != null) {
            await supa.from('agenda_events').update({'date_debut': bd.toUtc().toIso8601String(), 'date_fin': bf.toUtc().toIso8601String()}).eq('id', ev['id']);
          } else {
            await supa.from('agenda_events').insert({
              'uid': inter?['pro_uid'], 'type': 'indisponible',
              'titre': 'Intervention — ${inter?['motif'] ?? libelleIntervention(inter?['intervention_type']?.toString())}',
              'date_debut': bd.toUtc().toIso8601String(), 'date_fin': bf.toUtc().toIso8601String(),
              'pro_profile_id': inter?['pro_profile_id'], if (inter?['instructeur_profile_id'] != null) 'praticien_profile_id': inter?['instructeur_profile_id'],
              'couleur': 'bloc:${rdv['id']}',
            });
          }
        }
      } catch (e) {
        snack('Non enregistré : $e');
        return;
      }
      if (await majRdv({'bloc_debut': bd.toUtc().toIso8601String(), 'bloc_fin': bf.toUtc().toIso8601String()})) {
        snack('Intervention de ${hmIso(bd.toIso8601String())} à ${hmIso(bf.toIso8601String())}.');
      }
    }
    Future<void> ouvrirDocInter(String type) async {
      if (chir == null) { snack('Intervention non rattachée à une fiche animal.'); return; }
      await ouvrirCrChirurgie(context, chir!, type: type);
    }
    // Notification (appli), sinon e-mail, sinon « appelez-le au … » (vétérinaire ou ASV).
    Future<void> prevenir(String message) async => snack(await messageIntervention(rdv['id'].toString(), message));
    // Récupération : jour (hospitalisation de plusieurs jours) puis heure.
    Future<void> changerRecuperation() async {
      final depot = local(inter?['date_heure']) ?? DateTime.now();
      final actuelle = local(inter?['heure_recuperation']) ?? depot;
      final j = await showDatePicker(context: context, initialDate: actuelle.isBefore(depot) ? depot : actuelle,
          firstDate: DateTime(depot.year, depot.month, depot.day), lastDate: depot.add(const Duration(days: 60)),
          helpText: 'Jour de récupération');
      if (j == null || !context.mounted) return;
      final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(actuelle), helpText: 'Heure de récupération');
      if (t == null) return;
      final nouvelle = DateTime(j.year, j.month, j.day, t.hour, t.minute);
      final bf = local(inter?['bloc_fin']);
      if (!nouvelle.isAfter(depot)) { snack('La récupération doit être après le dépôt.'); return; }
      if (bf != null && nouvelle.isBefore(bf)) { snack('La récupération doit être après la fin de l\u2019intervention.'); return; }
      if (!await majRdv({'heure_recuperation': nouvelle.toUtc().toIso8601String()})) return;
      snack('Récupération ${jourHm(nouvelle.toIso8601String())}. ${await messageIntervention(rdv['id'].toString(), 'recuperation')}');
    }
    Future<void> noterSuivi() async {
      final ctrl = TextEditingController(text: inter?['suivi_hospitalisation']?.toString() ?? '');
      final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
        title: const Text('Réveil / hospitalisation', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        content: TextField(controller: ctrl, maxLines: 5, minLines: 3, style: const TextStyle(fontFamily: 'Galey', fontSize: 13),
            decoration: const InputDecoration(hintText: 'Réveil, surveillance, prise d\'eau, miction…', border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('Enregistrer')),
        ],
      ));
      if (ok == true) await majRdv({'suivi_hospitalisation': ctrl.text.trim().isEmpty ? null : ctrl.text.trim()});
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Dossier de la séance', style: TextStyle(fontFamily: 'Galey', fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          // RDV « Intervention » : ses étapes propres en tête.
          if (inter != null) ...[
            Text('Intervention — ${inter['motif'] ?? libelleIntervention(inter['intervention_type']?.toString())}',
                style: const TextStyle(fontFamily: 'Galey', fontSize: 15, fontWeight: FontWeight.w700, color: teal)),
            Padding(padding: const EdgeInsets.only(top: 2, bottom: 12), child: Text([
              if (inter['bloc_debut'] != null) 'au bloc ${hmIso(inter['bloc_debut'])}${inter['bloc_fin'] != null ? '–${hmIso(inter['bloc_fin'])}' : ''}',
              if (inter['sortie_le'] != null) 'récupéré ${jourHm(inter['sortie_le'])}'
              else if (inter['heure_recuperation'] != null) 'récupération prévue ${jourHm(inter['heure_recuperation'])}',
            ].join(' · '), style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600))),
            etape(ctx, ++n, 'Consignes au propriétaire', (inter['consignes_preop'] ?? '').toString().trim().isEmpty ? 'Aucune' : inter['consignes_preop'].toString(), [
              if ((inter['consignes_preop'] ?? '').toString().trim().isNotEmpty)
                ('Renvoyer', () async => snack(await envoyerConsignesPreop(rdv['id'].toString()))),
            ]),
            etape(ctx, ++n, 'Compte rendu préopératoire', '${etatDoc('preop')} — à valider avant l\u2019intervention.', [
              (chir?['preop'] is Map ? 'Ouvrir' : 'Rédiger', () => ouvrirDocInter('preop')),
              // CR pré-op fait lors d'une consultation d'un autre jour : le reprendre.
              if (inter['animal_id'] != null && chir?['operatoire'] == null) ('Choisir un CR pré-op existant', () async {
                final l = (await chirurgiesAnimal(inter!['animal_id'].toString()))
                    .where((c) => c['id'].toString() != inter!['chirurgie_id']?.toString() && c['preop'] != null).toList();
                if (l.isEmpty) { snack('Aucun autre compte rendu préopératoire pour cet animal.'); return; }
                if (!context.mounted) return;
                final choisi = await showDialog<String>(context: context, builder: (c) => SimpleDialog(
                  title: const Text('Reprendre pour cette intervention', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16)),
                  children: [
                    for (final x in l)
                      SimpleDialogOption(onPressed: () => Navigator.pop(c, x['id'].toString()), child: Text(
                          '${x['intitule'] ?? 'Intervention'}${x['date'] != null ? ' · ${x['date'].toString().split('-').reversed.join('/')}' : ''}'
                          ' · CR pré-op ${(x['preop'] as Map?)?['statut'] == 'valide' ? 'validé' : 'brouillon'}',
                          style: const TextStyle(fontFamily: 'Galey'))),
                    SimpleDialogOption(onPressed: () => Navigator.pop(c),
                        child: const Text('Garder un CR neuf', style: TextStyle(fontFamily: 'Galey', color: Colors.grey))),
                  ],
                ));
                if (choisi == null) return;
                final err = await rattacherChirurgie(rdvId: rdv['id'].toString(),
                    dateHeure: DateTime.parse(inter!['date_heure'].toString()), ancienneId: inter!['chirurgie_id']?.toString(), chirurgieId: choisi);
                snack(err == null ? 'Compte rendu préopératoire repris.' : 'Non enregistré : $err');
              }),
            ]),
            etape(ctx, ++n, 'Admission', inter['admis_le'] != null ? 'Déposé à ${hmIso(inter['admis_le'])}' : 'En attente', [
              if (inter['admis_le'] == null) ('Animal déposé', () => majRdv({'admis_le': DateTime.now().toUtc().toIso8601String()}))
              else ('Annuler', () async {
                if (etapesApres) { snack('Réveil, départ ou sortie déjà notés : annulez-les d\u2019abord.'); return; }
                await majRdv({'admis_le': null});
              }),
            ]),
            etape(ctx, ++n, 'Créneau d\u2019intervention',
                inter['bloc_debut'] != null ? '${hmIso(inter['bloc_debut'])}–${hmIso(inter['bloc_fin'])} — salle de bloc / temps du vétérinaire bloqués.' : 'Non fixé', [
              // Animal déjà récupéré : le temps restant a été libéré, plus de créneau à déplacer.
              if (inter['sortie_le'] == null) ('Modifier', changerBloc),
            ]),
            etape(ctx, ++n, 'Compte rendu opératoire', '${etatDoc('operatoire')} — anesthésie, protocole, actes.', [
              (chir?['operatoire'] is Map ? 'Ouvrir' : 'Rédiger', () => ouvrirDocInter('operatoire')),
            ]),
            etape(ctx, ++n, 'Réveil / hospitalisation', (inter['suivi_hospitalisation'] ?? '').toString().trim().isEmpty ? null : inter['suivi_hospitalisation'].toString(), [
              ('Noter', noterSuivi),
              if (admis) ...[
                (inter['reveil_le'] != null ? 'Réveillé à ${hmIso(inter['reveil_le'])}' : 'Prévenir : réveillé', () => prevenir('reveille')),
                (inter['pret_le'] != null ? 'Prêt à ${hmIso(inter['pret_le'])}' : 'Prévenir : prêt à partir', () => prevenir('pret')),
              ],
            ]),
            etape(ctx, ++n, 'Récupération',
                inter['sortie_le'] != null ? 'Récupéré ${jourHm(inter['sortie_le'])}'
                    : inter['heure_recuperation'] != null ? 'Prévue ${jourHm(inter['heure_recuperation'])} — le client est prévenu si vous la changez.' : 'Non fixée', [
              // Déjà récupéré : l'heure prévue n'a plus lieu d'être modifiée (ni le client prévenu).
              if (inter['sortie_le'] == null) ('Modifier', changerRecuperation),
            ]),
            if (inter['animal_id'] != null)
              etape(ctx, ++n, 'Soins après l’intervention', 'Traitements comme en consultation (posologie matin / soir, durée, administré ou prescrit, ordonnance) ; inscrits au carnet et repris dans le CR opératoire.', [
                // Traitements : compte rendu du RDV, comme en consultation (posologie par phases,
                // administré ou prescrit, rappels, ordonnance préparée).
                if (onCompteRendu != null) ('+ Traitement (posologie)', onCompteRendu!),
                for (final (col, l) in const [('vaccinations', 'Vaccin'), ('vermifuges', 'Vermifuge'), ('antiparasitaires', 'Antiparasitaire')])
                  ('+ $l', () => saisirAuCarnet(context, animalId: inter!['animal_id'].toString(), collection: col)),
              ]),
            if (onRdvControle != null)
              etape(ctx, ++n, 'RDV de contrôle', 'Dans votre agenda et celui du propriétaire (s’il a l’appli), avec rappels.', [
                ('Planifier le contrôle', onRdvControle!),
              ]),
            etape(ctx, ++n, 'Sortie', inter['sortie_le'] != null ? 'Récupéré ${jourHm(inter['sortie_le'])} · RDV terminé' : 'Consignes postopératoires (${etatDoc('consignes').toLowerCase()}), puis animal récupéré', [
              ('Consignes post-op', () => ouvrirDocInter('consignes')),
              // Le RDV change de liste (trigger trg_rdv_sortie_statut) : listes rechargées.
              if (inter['sortie_le'] == null && admis) ('Animal récupéré', () async {
                if (await majRdv({'sortie_le': DateTime.now().toUtc().toIso8601String()})) {
                  snack('Animal récupéré : le RDV est dans l’historique.');
                  await onStatutChange?.call();
                }
              })
              else if (inter['sortie_le'] != null) ('Annuler la sortie', () async {
                if (await majRdv({'sortie_le': null})) await onStatutChange?.call();
              }),
            ]),
            const Divider(height: 18),
          ],
          if (onCompteRendu != null || onSuiviMorpho != null || onDocumentPro != null)
            etape(ctx, ++n, veto ? 'Compte rendu et soins' : 'Séance (compte rendu)',
                veto
                    ? 'Avec PetsMatch : compte rendu, ordonnance, vaccins, traitements, produits. Avec votre document chargé, '
                        'rédigez quand même avec PetsMatch pour inscrire les soins (le texte est facultatif) : c\'est votre document qui part au client.'
                    : 'Avec PetsMatch : bilan, points travaillés, conseils. Ou chargez votre propre document.',
                [
                  if (onCompteRendu != null) ('Rédiger avec PetsMatch', onCompteRendu!),
                  if (onSuiviMorpho != null) ('Rédiger avec PetsMatch', onSuiviMorpho!),
                  if (onDocumentPro != null) ('Charger le mien (PDF / photo)', () => onDocumentPro!('compte_rendu')),
                ]),
          if (veto && (onDevis != null || onDocumentPro != null))
            etape(ctx, ++n, 'Devis', 'Pour une opération à prévoir : devis fait avec PetsMatch, ou le vôtre chargé ; le client l\'accepte en ligne.', [
              if (onDevis != null) ('Créer avec PetsMatch', onDevis!),
              if (onDocumentPro != null) ('Charger le mien (PDF / photo)', () => onDocumentPro!('devis')),
            ]),
          if (onContrat != null || onDocumentPro != null)
            etape(ctx, ++n, 'Contrat', null, [
              if (onContrat != null) ('Générer avec PetsMatch', onContrat!),
              if (onDocumentPro != null) ('Charger le mien (PDF / photo)', () => onDocumentPro!('contrat')),
            ]),
          if (onFacturer != null) etape(ctx, ++n, 'Facture', null, [('Facturer', onFacturer!)]),
          if (onProgrammerRdv != null)
            etape(ctx, ++n, 'Prochain rendez-vous', libelleProchainRdv(prochain),
                [(prochain == null ? 'Programmer un RDV' : 'Programmer un autre RDV', onProgrammerRdv!)]),
          if (onCarnetSante != null || onHistorique != null)
            etape(ctx, ++n, 'Dossier de l\'animal', null, [
              if (onCarnetSante != null) ('Carnet de santé', onCarnetSante!),
              if (onHistorique != null) ('Historique', onHistorique!),
            ]),
          if (onFinSeance != null)
            SizedBox(width: double.infinity, child: ElevatedButton.icon(
              onPressed: () { Navigator.pop(ctx); onFinSeance!(); },
              icon: const Icon(Icons.send_outlined, size: 18),
              label: const Text('Terminer la séance et envoyer', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(backgroundColor: teal, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13)),
            ))
          else if (veto)
            Text('Fin de consultation (envoi du compte rendu, de l\'ordonnance et de la facture) : proposée en enregistrant le compte rendu.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600)),
        ]),
      )),
    );
  }

  /// Bouton « Compte rendu » / « Contrat » : un choix entre le document fait
  /// avec PetsMatch et le sien chargé (photo / PDF).
  Widget _menuDocument({required String label, required IconData icon, required List<(String, VoidCallback)> choix}) {
    const teal = Color(0xFF0C5C6C);
    final puce = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: teal)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15, color: teal),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700, color: teal)),
        if (choix.length > 1) const Icon(Icons.arrow_drop_down, size: 16, color: teal),
      ]),
    );
    if (choix.length == 1) return InkWell(onTap: choix.first.$2, borderRadius: BorderRadius.circular(10), child: puce);
    return PopupMenuButton<int>(
      tooltip: label,
      onSelected: (i) => choix[i].$2(),
      itemBuilder: (_) => [
        for (var i = 0; i < choix.length; i++)
          PopupMenuItem(value: i, child: Text(choix[i].$1, style: const TextStyle(fontFamily: 'Galey'))),
      ],
      child: puce,
    );
  }

  @override
  Widget build(BuildContext context) {
    final dateHeure = DateTime.tryParse(rdv['date_heure']?.toString() ?? '')?.toLocal();
    final clientName = rdv['_client_name']?.toString() ?? 'Client';
    final animalNom = rdv['_animal_nom']?.toString() ?? '';
    final motif = rdv['motif']?.toString() ?? '';
    final lieu = rdv['lieu']?.toString() ?? '';
    final duree = (rdv['duree_minutes'] as num?)?.toInt();
    final notes = rdv['notes_pro']?.toString() ?? '';
    final messageClient = rdv['notes_client']?.toString().trim() ?? '';
    final statut = rdv['statut']?.toString() ?? '';
    final hasNotes = notes.isNotEmpty;
    final visitCount = (rdv['_visit_count'] as int?) ?? 0;
    final isFirstVisit = visitCount <= 1;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with date + status badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: _statutColor(statut).withValues(alpha: 0.08),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: Row(children: [
              Icon(Icons.calendar_today_outlined, size: 15, color: _statutColor(statut)),
              const SizedBox(width: 8),
              Text(
                dateHeure != null ? _formatDateTime(dateHeure) : '—',
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700,
                    fontSize: 14, color: _statutColor(statut)),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _statutColor(statut).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(_statutLabel(statut),
                    style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                        color: _statutColor(statut), fontWeight: FontWeight.w600)),
              ),
            ]),
          ),

          // Body
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Client + badge visite
              Row(children: [
                const CircleAvatar(radius: 14, backgroundColor: Color(0xFFE8F5E9),
                    child: Icon(Icons.person_outline, size: 16, color: Color(0xFF0C5C6C))),
                const SizedBox(width: 10),
                Expanded(child: Text(clientName, style: const TextStyle(fontFamily: 'Galey',
                    fontWeight: FontWeight.w600, fontSize: 14))),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isFirstVisit ? Colors.amber.shade50 : Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: isFirstVisit ? Colors.amber.shade300 : Colors.blue.shade200),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(isFirstVisit ? Icons.star_outline : Icons.repeat,
                        size: 12, color: isFirstVisit ? Colors.amber.shade700 : Colors.blue.shade600),
                    const SizedBox(width: 4),
                    Text(
                      isFirstVisit ? 'Première visite' : '$visitCount visites',
                      style: TextStyle(fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w600,
                          color: isFirstVisit ? Colors.amber.shade700 : Colors.blue.shade600),
                    ),
                  ]),
                ),
              ]),
              if (animauxDetailRdv(rdv).isNotEmpty) ...[
                // Plusieurs animaux : motif et durée de chacun.
                const SizedBox(height: 6),
                for (final a in animauxDetailRdv(rdv))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Row(children: [
                      const Icon(Icons.pets, size: 14, color: Color(0xFF6E9E57)),
                      const SizedBox(width: 10),
                      Expanded(child: Text(ligneAnimalRdv(a), style: const TextStyle(fontFamily: 'Galey',
                          fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF6E9E57)))),
                    ]),
                  ),
              ] else if (animalNom.isNotEmpty) ...[
                const SizedBox(height: 6),
                Row(children: [
                  const Icon(Icons.pets, size: 14, color: Color(0xFF6E9E57)),
                  const SizedBox(width: 10),
                  Text(animalNom, style: const TextStyle(fontFamily: 'Galey',
                      fontWeight: FontWeight.w600, fontSize: 13, color: Color(0xFF6E9E57))),
                ]),
              ],
              // Vétérinaire : RDV passé non clôturé / retard estimé en cascade.
              if (statut == 'confirme' && dateHeure != null &&
                  (dateHeure.isBefore(DateTime.now()) || ((rdv['_retard_min'] as int?) ?? 0) >= 5)) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  if (dateHeure.add(Duration(minutes: duree ?? 30)).isBefore(DateTime.now()))
                    _badge('⏳ À clôturer — marquez-le terminé', const Color(0xFF8A5A00), const Color(0xFFFFF4DC)),
                  if (((rdv['_retard_min'] as int?) ?? 0) >= 5)
                    _badge('⏱ Retard estimé +${rdv['_retard_min']} min', const Color(0xFFB3261E), const Color(0xFFFDECEA)),
                ]),
              ],
              const SizedBox(height: 8),

              // Motif + lieu + durée
              if (motif.isNotEmpty)
                Text(motif, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: Color(0xFF555F6A))),
              if (ligneHospitalisation(rdv) != null)
                Text(ligneHospitalisation(rdv)!, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF0C5C6C))),
              if (gardeBadge != null) ...[
                const SizedBox(height: 4),
                Text(gardeBadge!, style: const TextStyle(fontFamily: 'Galey', fontSize: 12,
                    fontWeight: FontWeight.w600, color: Color(0xFF0C5C6C))),
              ],
              if (rdv['_serie_resume'] != null) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: const Color(0xFFE8F3F1), borderRadius: BorderRadius.circular(10)),
                  child: Row(children: [
                    const Icon(Icons.repeat, size: 14, color: Color(0xFF0C5C6C)),
                    const SizedBox(width: 6),
                    Expanded(child: Text('Série : ${rdv['_serie_resume']}', style: const TextStyle(fontFamily: 'Galey',
                        fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF0C5C6C)))),
                  ]),
                ),
              ],
              if (lieu.isNotEmpty) ...[
                const SizedBox(height: 4),
                Row(children: [
                  const Icon(Icons.place_outlined, size: 14, color: Color(0xFF0C5C6C)),
                  const SizedBox(width: 6),
                  Expanded(child: Text(lieu, style: const TextStyle(fontFamily: 'Galey',
                      fontSize: 13, color: Color(0xFF0C5C6C)))),
                  GestureDetector(
                    onTap: () {
                      final lat = rdv['lieu_lat'], lng = rdv['lieu_lng'];
                      final q = (lat != null && lng != null) ? '$lat,$lng' : Uri.encodeComponent(lieu);
                      launchUrl(Uri.parse('https://www.google.com/maps/search/?api=1&query=$q'),
                          mode: LaunchMode.externalApplication);
                    },
                    child: const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.directions_outlined, size: 14, color: Color(0xFF0C5C6C)),
                        SizedBox(width: 3),
                        Text('Itinéraire', style: TextStyle(fontFamily: 'Galey', fontSize: 11,
                            fontWeight: FontWeight.w700, color: Color(0xFF0C5C6C))),
                      ]),
                    ),
                  ),
                ]),
              ],
              const SizedBox(height: 4),
              Text(
                duree != null
                    ? (duree < 60 ? 'Durée : $duree min' : 'Durée : ${duree ~/ 60} h${duree % 60 > 0 ? " ${duree % 60}" : ""}')
                    : 'Durée : à définir par le professionnel',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12,
                    color: duree != null ? Colors.grey : Colors.orange.shade400),
              ),

              // Message laissé par le client à la réservation
              if (messageClient.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0x0C0C5C6C),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0x260C5C6C)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Row(children: [
                      Icon(Icons.chat_bubble_outline, size: 13, color: Color(0xFF0C5C6C)),
                      SizedBox(width: 5),
                      Text('Message du client', style: TextStyle(fontFamily: 'Galey',
                          fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF0C5C6C))),
                    ]),
                    const SizedBox(height: 4),
                    Text(messageClient, style: const TextStyle(fontFamily: 'Galey',
                        fontSize: 12.5, color: Color(0xFF37474F))),
                  ]),
                ),
              ],

              // Notes indicator
              if (hasNotes) ...[
                const SizedBox(height: 6),
                Row(children: [
                  const Icon(Icons.sticky_note_2_outlined, size: 13, color: Colors.orange),
                  const SizedBox(width: 4),
                  Expanded(child: Text(notes, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.orange))),
                ]),
              ],
            ]),
          ),

          // Actions
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            // Colonne : icônes utilitaires en Wrap (passent à la ligne si trop
            // nombreuses) puis, sur sa propre ligne, les actions principales
            // (Terminé/Annuler…) — sur un Row simple, un métier avec plusieurs
            // icônes (ex. ostéo) poussait ces boutons hors écran, invisibles.
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 6, children: [
              // Notes button always visible
              IconButton(
                onPressed: onNotes,
                icon: Icon(Icons.edit_note_outlined,
                    size: 20, color: hasNotes ? Colors.orange : Colors.grey),
                tooltip: 'Notes',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
              // Coordonnées du propriétaire — toujours dispo (même sur une
              // demande en attente : le pro peut vouloir appeler avant de
              // confirmer). Client au téléphone (RDV manuel) : appel direct.
              if ((rdv['client_uid']?.toString().isNotEmpty ?? false) &&
                  (rdv['animal_id']?.toString().isNotEmpty ?? false)) ...[
                const SizedBox(width: 2),
                OwnerContactButton(
                  animalId: rdv['animal_id'].toString(),
                  animalNom: animalNom.isNotEmpty ? animalNom : clientName,
                  ownerUid: rdv['client_uid']?.toString(),
                  size: 20,
                ),
              ] else if ((rdv['client_telephone_manuel']?.toString().trim().isNotEmpty ?? false)) ...[
                const SizedBox(width: 4),
                IconButton(
                  onPressed: () => launchUrl(Uri(scheme: 'tel',
                      path: rdv['client_telephone_manuel'].toString().replaceAll(RegExp(r'[^0-9+]'), '')),
                      mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.call_outlined, size: 20, color: Color(0xFF0C5C6C)),
                  tooltip: 'Appeler ${rdv['client_telephone_manuel']}',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
              // Éducateur : fiche animal en lecture seule sur tous les onglets
              // (les autres cat_pro passent par onCarnetSante ci-dessous).
              if (AgendaContexte.catPro == 'education' &&
                  (rdv['animal_id']?.toString().isNotEmpty ?? false)) ...[
                const SizedBox(width: 4),
                Builder(builder: (ctx) => IconButton(
                  onPressed: () async {
                    var id = rdv['animal_id'].toString();
                    var nom = (rdv['_animal_nom'] ?? rdv['animal_nom_manuel'] ?? 'Animal').toString();
                    if (animauxDetailRdv(rdv).isNotEmpty) {
                      final a = await choisirAnimalRdv(ctx, rdv, color: const Color(0xFF6E9E57), titre: 'Fiche de quel animal ?');
                      if (a == null) return;
                      id = a['id'].toString();
                      nom = a['nom']?.toString() ?? 'Animal';
                    }
                    if (!ctx.mounted) return;
                    await Navigator.push(ctx, MaterialPageRoute(
                      // Fiche éducative (Synthèse · Programme · Séances · Documents).
                      builder: (_) => EducationSuiviPage(
                        animalId: id, animalNom: nom,
                        ownerProfileId: rdv['client_profile_id']?.toString(),
                      ),
                    ));
                  },
                  icon: const Icon(Icons.pets_outlined, size: 20, color: Color(0xFF6E9E57)),
                  tooltip: 'Fiche de l\'animal',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                )),
              ],
              if (onDelete != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline, size: 20, color: Colors.red),
                  tooltip: 'Supprimer',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
              if (!regrouperEnDossier && (onCarnetSante != null)) ...[
                const SizedBox(width: 6),
                IconButton(
                  onPressed: onCarnetSante,
                  icon: const Icon(Icons.medical_information_outlined, size: 20, color: Color(0xFF0C5C6C)),
                  tooltip: 'Carnet de santé',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
              // Compte rendu : le rédiger avec PetsMatch ou charger le sien.
              if (!regrouperEnDossier && (onCompteRendu != null || onSuiviMorpho != null || onDocumentPro != null)) ...[
                const SizedBox(width: 6),
                _menuDocument(
                  label: 'Compte rendu',
                  icon: Icons.description_outlined,
                  choix: [
                    if (onCompteRendu != null) ('Rédiger avec PetsMatch (compte rendu / ordonnance)', onCompteRendu!),
                    if (onSuiviMorpho != null) ('Rédiger la séance avec PetsMatch', onSuiviMorpho!),
                    if (onDocumentPro != null) ('Charger le mien (photo / PDF)', () => onDocumentPro!('compte_rendu')),
                  ],
                ),
              ],
              if (!regrouperEnDossier && (onFinSeance != null)) ...[
                const SizedBox(width: 6),
                IconButton(
                  onPressed: onFinSeance,
                  icon: const Icon(Icons.outgoing_mail, size: 20, color: Color(0xFF0C5C6C)),
                  tooltip: 'Fin de séance : facture, envoi, acquittée',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
              if (onNouvelles != null) ...[
                const SizedBox(width: 6),
                IconButton(
                  onPressed: onNouvelles,
                  icon: const Icon(Icons.photo_camera_outlined, size: 20, color: Color(0xFF6E9E57)),
                  tooltip: 'Envoyer des nouvelles au maître',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
              // Contrat : le générer avec PetsMatch ou charger le sien.
              if (!regrouperEnDossier && (onContrat != null || onDocumentPro != null)) ...[
                const SizedBox(width: 6),
                _menuDocument(
                  label: 'Contrat',
                  icon: Icons.draw_outlined,
                  choix: [
                    if (onContrat != null) ('Générer avec PetsMatch', onContrat!),
                    if (onDocumentPro != null) ('Charger le mien (photo / PDF)', () => onDocumentPro!('contrat')),
                  ],
                ),
              ],
              if (!regrouperEnDossier && (onFacturer != null)) ...[
                const SizedBox(width: 6),
                IconButton(
                  onPressed: onFacturer,
                  icon: const Icon(Icons.receipt_long_outlined, size: 20, color: Color(0xFF90A4AE)),
                  tooltip: 'Facturer',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
              if (onAlbum != null) ...[
                const SizedBox(width: 6),
                IconButton(
                  onPressed: onAlbum,
                  icon: const Icon(Icons.photo_library_outlined, size: 20, color: Color(0xFF90A4AE)),
                  tooltip: 'Galerie de livraison',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
              if (!regrouperEnDossier && (onHistorique != null)) ...[
                const SizedBox(width: 6),
                IconButton(
                  onPressed: onHistorique,
                  icon: const Icon(Icons.history, size: 20, color: Color(0xFF0C5C6C)),
                  tooltip: 'Historique du patient',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
              if (regrouperEnDossier) ...[
                const SizedBox(width: 6),
                InkWell(
                  onTap: () => _dossierSoins(context),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: const Color(0xFF0C5C6C), borderRadius: BorderRadius.circular(10)),
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.folder_open_outlined, size: 15, color: Colors.white),
                      SizedBox(width: 4),
                      Text('Dossier de la séance', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                    ]),
                  ),
                ),
              ],
              if (onDossier != null) ...[
                const SizedBox(width: 6),
                InkWell(
                  onTap: onDossier,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: const Color(0xFF0C5C6C), borderRadius: BorderRadius.circular(10)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.folder_open_outlined, size: 15, color: Colors.white),
                      const SizedBox(width: 4),
                      Text(AgendaContexte.catPro == 'garde' ? 'Dossier de la garde' : 'Dossier de la séance', style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
                    ]),
                  ),
                ),
              ],
              if (onFiche != null) ...[
                const SizedBox(width: 6),
                IconButton(
                  onPressed: onFiche,
                  icon: const Icon(Icons.badge_outlined, size: 20, color: Color(0xFFFFB74D)),
                  tooltip: 'Fiche client',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ]),
            if (statut == 'termine' && onRouvrir != null)
              Align(alignment: Alignment.centerRight, child: TextButton.icon(
                onPressed: onRouvrir,
                icon: const Icon(Icons.undo, size: 18),
                label: const Text('Annuler « Terminé »', style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w700)),
                style: TextButton.styleFrom(foregroundColor: const Color(0xFF0C5C6C)),
              )),
            if (showActions || showCancel) ...[
              const SizedBox(height: 8),
              Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 6, children: [
              if (showActions) ...[
                OutlinedButton(
                  onPressed: onDecline,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red,
                    side: const BorderSide(color: Colors.red),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Refuser', style: TextStyle(fontFamily: 'Galey', fontSize: 13)),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: onAccept,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0C5C6C),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    elevation: 0,
                  ),
                  child: const Text('Accepter', style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w600)),
                ),
              ] else if (showCancel) ...[
                if (onContact != null) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    onPressed: onContact,
                    icon: const Icon(Icons.message_outlined, size: 20, color: Color(0xFF0C5C6C)),
                    tooltip: 'Contacter le client',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
                if (onModifier != null)
                  IconButton(
                    onPressed: onModifier,
                    icon: const Icon(Icons.edit_calendar_outlined, size: 20, color: Color(0xFF0C5C6C)),
                    tooltip: 'Modifier le RDV',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                const SizedBox(width: 4),
                TextButton(
                  onPressed: onDone,
                  style: TextButton.styleFrom(foregroundColor: const Color(0xFF6E9E57)),
                  child: const Text('Terminé', style: TextStyle(fontFamily: 'Galey', fontSize: 13)),
                ),
                OutlinedButton(
                  onPressed: onCancel,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red,
                    side: const BorderSide(color: Colors.red),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Annuler', style: TextStyle(fontFamily: 'Galey', fontSize: 13)),
                ),
              ],
              ]),
            ],
            ]),
          ),
        ],
      ),
    );
  }

  Color _statutColor(String s) => switch (s) {
    'confirme'            => const Color(0xFF0C5C6C),
    'termine'             => const Color(0xFF6E9E57),
    'annule'              => Colors.red,
    'no_show'             => Colors.orange,
    'contre_proposition'  => const Color(0xFF1565C0),
    _                     => const Color(0xFFF59E0B),
  };

  String _statutLabel(String s) => switch (s) {
    'confirme'            => 'Confirmé',
    'termine'             => 'Terminé',
    'annule'              => 'Annulé',
    'no_show'             => 'Non présenté',
    'contre_proposition'  => 'Modif. demandée',
    _                     => 'En attente',
  };

  String _formatDateTime(DateTime d) {
    const jours = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];
    const mois = ['jan', 'fév', 'mar', 'avr', 'mai', 'juin', 'juil', 'août', 'sep', 'oct', 'nov', 'déc'];
    final h = d.hour.toString().padLeft(2, '0');
    final m = d.minute.toString().padLeft(2, '0');
    return '${jours[d.weekday - 1]} ${d.day} ${mois[d.month - 1]} — $h:$m';
  }
}
