import 'package:PetsMatch/utils/devis_rdv.dart' show devisModifiable, signerDevisPro;
import 'package:PetsMatch/utils/signature_pro.dart' show maSignaturePro, signerEtEnregistrer, octetsSignature;
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/config.dart';
import 'package:PetsMatch/utils/user_lookup.dart';
import 'package:PetsMatch/utils/prestations_education.dart';
import 'package:PetsMatch/utils/tarifs_veto.dart';
import 'package:PetsMatch/utils/contexte_pro.dart';

const _kTeal = Color(0xFF0C5C6C);
const _kPurple = Color(0xFF7B5EA7);

const _kStatutLabels = {
  'brouillon': 'Brouillon', 'envoye': 'Envoyé',
  'accepte': 'Accepté', 'refuse': 'Refusé', 'expire': 'Expiré',
};
const _kStatutColors = {
  'brouillon': Colors.grey, 'envoye': Colors.blue,
  'accepte': Color(0xFF6E9E57), 'refuse': Colors.red, 'expire': Colors.orange,
};

// Un devis envoyé devient un contrat signable (documents_animaux,
// type='contrat_education') — même système que les contrats éleveur/garde :
// le client le lit et le signe via ContratSignaturePage / /signer-contrat
// (token du DOCUMENT, pas token_acceptation du devis — gardé pour compat des
// anciens liens web /devis/[token]). Renvoie le token du document.
Future<String?> _syncContratDocument(Map<String, dynamic> devisRow, String devisId, String statut) async {
  final supa = Supabase.instance.client;
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) return null;
  final docStatut = statut == 'accepte' ? 'signe' : statut == 'refuse' ? 'refuse' : statut == 'brouillon' ? 'brouillon' : 'en_attente';
  final nomClient = '${devisRow['prenom_client'] ?? ''} ${devisRow['nom_client'] ?? ''}'.trim();
  try {
    final existing = await supa.from('documents_animaux').select('id, token, statut, metadata')
        .eq('type', 'contrat_education').contains('metadata', {'devis_id': devisId}).maybeSingle();
    if (existing != null) {
      // Contenu à jour (devis modifié), signatures gardées ; déjà signé par
      // le pro (partiellement_signe) : statut gardé.
      final m = Map<String, dynamic>.from((existing['metadata'] as Map?) ?? const {});
      final statutDoc = docStatut == 'en_attente' && existing['statut'] == 'partiellement_signe' ? 'partiellement_signe' : docStatut;
      await supa.from('documents_animaux').update({
        'statut': statutDoc,
        'titre': 'Devis — ${((devisRow['total_ttc'] as num?) ?? 0).toStringAsFixed(2)} €',
        'metadata': {
          ...m,
          'acquereur_nom': nomClient.isEmpty ? devisRow['nom_client'] : nomClient,
          'acquereur_email': devisRow['email_client'],
          'acquereur_adresse': devisRow['adresse_client'],
          'acquereur_telephone': devisRow['telephone_client'],
          if (devisRow['client_profile_id'] != null) 'client_profile_id': devisRow['client_profile_id'],
          'lignes': devisRow['lignes'], 'total_ttc': devisRow['total_ttc'],
          'date_validite': devisRow['date_validite'], 'notes': devisRow['note'],
        },
      }).eq('id', existing['id']);
      return existing['token'] as String?;
    }
    final inserted = await supa.from('documents_animaux').insert({
      'animal_id': devisRow['animal_id'],
      'uid_eleveur': uid,
      'pro_profile_id': devisRow['pro_profile_id'],
      'type': 'contrat_education',
      'titre': 'Devis — ${(devisRow['total_ttc'] as num).toStringAsFixed(2)} €',
      'statut': docStatut,
      'metadata': {
        'devis_id': devisId,
        'acquereur_nom': nomClient.isEmpty ? devisRow['nom_client'] : nomClient,
        'acquereur_email': devisRow['email_client'],
        if ((devisRow['adresse_client'] ?? '').toString().isNotEmpty) 'acquereur_adresse': devisRow['adresse_client'],
        if ((devisRow['telephone_client'] ?? '').toString().isNotEmpty) 'acquereur_telephone': devisRow['telephone_client'],
        if (devisRow['client_profile_id'] != null) 'client_profile_id': devisRow['client_profile_id'],
        'lignes': devisRow['lignes'],
        'total_ttc': devisRow['total_ttc'],
        'date_validite': devisRow['date_validite'],
        'notes': devisRow['note'],
      },
    }).select('token').single();
    return inserted['token'] as String?;
  } catch (_) {
    return null;
  }
}

/// Pré-remplissage d'un nouveau devis (ex. depuis un bilan comportemental).
/// Coordonnées du client pour un devis : client avec l'appli (particulier,
/// éleveur, association — coordonnées de facturation), sinon client sans compte
/// (fichier clients de la fiche, coordonnées saisies sur le RDV).
Future<({String prenom, String nom, String email, String tel, String adresse})?> coordClientDevis({
  String? animalId, String? rdvId, String? clientProfileId, String? clientUid,
}) async {
  final supa = Supabase.instance.client;
  String v(dynamic x) => x?.toString().trim() ?? '';
  // Toutes les sources, puis champ par champ la première valeur connue.
  final sources = <Map>[];
  try {
    if ((animalId ?? '').isNotEmpty) {
      final j = await supa.rpc('pm_client_facturation', params: {
        'p_animal_id': animalId, if ((clientProfileId ?? '').isNotEmpty) 'p_client_profile_id': clientProfileId,
      });
      if (j is Map) sources.add(j);
    }
  } catch (_) {}
  // Profils du client (celui du RDV, puis son profil principal) : mêmes données
  // que « Chercher un client » (e-mail de contact, téléphone, adresse).
  const champsProfil = 'firstname, lastname, email_contact, phone_number, phone, telephone, rue, code_postal, ville';
  Map versSource(Map p) => {
        'prenom': p['firstname'], 'nom': p['lastname'], 'email': p['email_contact'],
        'telephone': [p['phone_number'], p['phone'], p['telephone']].map(v).firstWhere((x) => x.isNotEmpty, orElse: () => ''),
        'rue': p['rue'], 'code_postal': p['code_postal'], 'ville': p['ville'],
      };
  try {
    if ((clientProfileId ?? '').isNotEmpty) {
      final p = await supa.from('user_profiles_complet').select(champsProfil).eq('id', clientProfileId!).maybeSingle();
      if (p != null) sources.add(versSource(p));
    }
    if ((clientUid ?? '').isNotEmpty) {
      final p = await supa.from('user_profiles_complet').select(champsProfil).eq('uid', clientUid!).eq('is_main', true).maybeSingle();
      if (p != null) sources.add(versSource(p));
    }
  } catch (_) {}
  try {
    if ((rdvId ?? '').isNotEmpty) {
      final j = await supa.rpc('pm_contact_client_rdv', params: {'p_rdv_id': rdvId});
      if (j is Map) sources.add(j);
    }
  } catch (_) {}
  try {
    if ((animalId ?? '').isNotEmpty) {
      final a = await supa.from('animaux').select('client_clinique_id').eq('id', animalId!).maybeSingle();
      if (v(a?['client_clinique_id']).isNotEmpty) {
        final cc = await supa.from('clients_clinique').select('nom, prenom, email, telephone, adresse, code_postal, ville')
            .eq('id', a!['client_clinique_id']).maybeSingle();
        if (cc != null) sources.add({...cc, 'rue': cc['adresse']});
      }
    }
  } catch (_) {}
  if (sources.isEmpty) return null;
  String premier(String k) => sources.map((x) => v(x[k])).firstWhere((x) => x.isNotEmpty, orElse: () => '');
  // Adresse complète d'une même source (comme la facture : rue, code postal,
  // ville) — d'abord une source qui a la rue, sinon le code postal / la ville.
  Map? src;
  for (final x in sources) { if (v(x['rue']).isNotEmpty) { src = x; break; } }
  if (src == null) {
    for (final x in sources) { if (v(x['ville']).isNotEmpty || v(x['code_postal']).isNotEmpty) { src = x; break; } }
  }
  final adresse = src == null ? ''
      : [v(src['rue']), '${v(src['code_postal'])} ${v(src['ville'])}'.trim()].where((e) => e.isNotEmpty).join(', ');
  final societe = sources.first['societe'] == true;
  return (prenom: societe ? '' : premier('prenom'), nom: premier('nom'), email: premier('email'), tel: premier('telephone'), adresse: adresse);
}

class DevisPrefill {
  final String? animalId;
  final String? clientUid;
  final String? clientProfileId;
  final String? clientNom;
  final String? clientPrenom;
  final String? clientEmail;
  final String? clientTel;
  final String? clientAdresse;
  final List<Map<String, dynamic>> lignes; // {description, quantite, prix_unitaire, animal_id?}
  /// Chiens du RDV (séance à plusieurs) : un forfait ajouté crée une ligne par chien.
  final List<Map<String, dynamic>> animauxRdv; // {id, nom}
  final String? note;
  /// Séance (rdv) à laquelle le devis est rattaché (photographe…).
  final String? rdvId;
  const DevisPrefill({
    this.animalId, this.clientUid, this.clientProfileId,
    this.clientNom, this.clientPrenom, this.clientEmail, this.clientTel, this.clientAdresse,
    this.lignes = const [], this.animauxRdv = const [], this.note, this.rdvId,
  });
}

class DevisPage extends StatefulWidget {
  final DevisPrefill? prefill;
  /// Devis à ouvrir en modification (depuis le dossier du RDV).
  final String? modifierId;
  const DevisPage({super.key, this.prefill, this.modifierId});
  @override
  State<DevisPage> createState() => _DevisPageState();
}

class _DevisPageState extends State<DevisPage> {
  final _supa = Supabase.instance.client;
  List<Map<String, dynamic>> _devis = [];
  Map<String, String> _docTokens = {}; // devisId -> token du contrat rattaché
  bool _loading = true;
  bool _modifOuverte = false;

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.prefill != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openCreate(widget.prefill));
    }
  }

  Future<void> _load() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      // Scopé au profil pro actif — un même compte peut avoir plusieurs
      // profils pro (ex. éducateur + garde), le devis doit rester dans le
      // profil qui l'a créé (pro_profile_id, déjà résolu à la création).
      final pid = User_Info.activeProfileId;
      var q = _supa.from('devis').select().eq('pro_uid', uid);
      if (pid.isNotEmpty) q = q.eq('pro_profile_id', pid);
      final rows = await q.order('created_at', ascending: false);

      // Tokens des contrats (documents_animaux) déjà rattachés aux devis
      // envoyés/répondus — pour "Voir le lien" / partage.
      Map<String, String> docTokens = {};
      try {
        final docs = await _supa.from('documents_animaux')
            .select('token, metadata').eq('uid_eleveur', uid).eq('type', 'contrat_education');
        for (final doc in List<Map<String, dynamic>>.from(docs as List)) {
          final meta = doc['metadata'] as Map?;
          final devisId = meta?['devis_id'] as String?;
          final tok = doc['token'] as String?;
          if (devisId != null && tok != null) docTokens[devisId] = tok;
        }
      } catch (_) {}

      if (mounted) {
        setState(() {
          _devis = List<Map<String, dynamic>>.from(rows as List);
          _docTokens = docTokens;
          _loading = false;
        });
        final aModifier = widget.modifierId;
        if (aModifier != null && !_modifOuverte) {
          _modifOuverte = true;
          final d = _devis.where((x) => x['id'] == aModifier).firstOrNull;
          if (d != null && devisModifiable(d['statut'])) _openEdit(d);
        }
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Modification d'un devis pas encore signé par le client.
  Future<void> _openEdit(Map<String, dynamic> d) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _DevisFormSheet(existing: d, prefill: DevisPrefill(
        animalId: d['animal_id']?.toString(),
        clientUid: d['client_uid']?.toString(), clientProfileId: d['client_profile_id']?.toString(),
        clientNom: d['nom_client']?.toString(), clientPrenom: d['prenom_client']?.toString(),
        clientEmail: d['email_client']?.toString(), clientTel: d['telephone_client']?.toString(),
        clientAdresse: d['adresse_client']?.toString(),
        lignes: List<Map<String, dynamic>>.from(((d['lignes'] as List?) ?? const []).map((l) => Map<String, dynamic>.from(l as Map))),
        note: d['note']?.toString(), rdvId: d['rdv_id']?.toString(),
      )),
    );
    if (saved == true) _load();
  }

  Future<void> _openCreate([DevisPrefill? prefill]) async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _DevisFormSheet(prefill: prefill),
    );
    if (created == true) _load();
  }

  Future<void> _send(Map<String, dynamic> d) async {
    await _supa.from('devis').update({
      'statut': 'envoye', 'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('id', d['id']);
    final docToken = await _syncContratDocument(d, d['id'] as String, 'envoye');
    if (docToken != null) setState(() => _docTokens[d['id'] as String] = docToken);
    await signerDevisPro(d['id'] as String);
    final signingToken = docToken ?? (d['token_acceptation'] as String);
    final clientUid = d['client_uid'] as String?;
    if (clientUid != null) {
      await _supa.from('notifications').insert({
        'uid': clientUid, 'type': 'devis_recu',
        'title': 'Vous avez reçu un devis',
        'body': 'Un devis de ${(d['total_ttc'] as num).toStringAsFixed(2)} € vous a été envoyé.',
        if (d['client_profile_id'] != null) 'profile_id': d['client_profile_id'],
        'data': {
          'devis_id': d['id'], 'token': signingToken,
          'url': docToken != null ? '/signer-contrat/$docToken' : '/devis/${d['token_acceptation']}',
        },
        'read': false,
      });
    }
    _load();
    if (mounted) _shareLink(d['id'] as String, docToken ?? d['token_acceptation'] as String);
  }

  void _shareLink(String devisId, String token) {
    final docToken = _docTokens[devisId];
    final url = docToken != null
        ? '$kSiteBaseUrl/signer-contrat/$docToken'
        : '$kSiteBaseUrl/devis/$token';
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Future<void> _delete(String id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Supprimer ce devis ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Supprimer', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    await _supa.from('devis').delete().eq('id', id).neq('statut', 'accepte');
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8F8F6),
      appBar: AppBar(
        backgroundColor: _kTeal, foregroundColor: Colors.white,
        title: const Text('Devis', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openCreate,
        backgroundColor: _kTeal,
        icon: const Icon(Icons.add),
        label: const Text('Nouveau devis', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _kTeal))
          : _devis.isEmpty
              ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.request_quote_outlined, size: 56, color: Colors.grey.shade300),
                  const SizedBox(height: 10),
                  Text('Aucun devis', style: TextStyle(fontFamily: 'Galey', color: Colors.grey.shade500)),
                ]))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
                  itemCount: _devis.length,
                  itemBuilder: (_, i) {
                    final d = _devis[i];
                    final statut = d['statut']?.toString() ?? 'brouillon';
                    final lignes = (d['lignes'] as List?) ?? [];
                    final total = (d['total_ttc'] as num?)?.toDouble() ?? 0;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white, borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.grey.shade200),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text(
                              '${d['prenom_client'] ?? ''} ${d['nom_client'] ?? ''}'.trim(),
                              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 14))),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: (_kStatutColors[statut] ?? Colors.grey).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(_kStatutLabels[statut] ?? statut,
                                style: TextStyle(fontFamily: 'Galey', fontSize: 11, fontWeight: FontWeight.w600,
                                    color: _kStatutColors[statut] ?? Colors.grey)),
                          ),
                        ]),
                        const SizedBox(height: 4),
                        Text('${lignes.length} ligne(s) — ${total.toStringAsFixed(2)} €',
                            style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
                        const SizedBox(height: 10),
                        Row(children: [
                          if (devisModifiable(statut))
                            TextButton.icon(
                              onPressed: () => _openEdit(d),
                              icon: const Icon(Icons.edit_outlined, size: 15),
                              label: const Text('Modifier', style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
                              style: TextButton.styleFrom(foregroundColor: _kTeal),
                            ),
                          if (statut == 'brouillon')
                            TextButton.icon(
                              onPressed: () => _send(d),
                              icon: const Icon(Icons.send, size: 15),
                              label: const Text('Envoyer', style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
                              style: TextButton.styleFrom(foregroundColor: _kTeal),
                            )
                          else
                            TextButton.icon(
                              onPressed: () => _shareLink(d['id'] as String, d['token_acceptation'] as String),
                              icon: const Icon(Icons.link, size: 15),
                              label: const Text('Voir le lien', style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
                              style: TextButton.styleFrom(foregroundColor: _kTeal),
                            ),
                          const Spacer(),
                          if (statut != 'accepte')
                            IconButton(
                              onPressed: () => _delete(d['id'] as String),
                              icon: const Icon(Icons.delete_outline, size: 18, color: Colors.grey),
                            ),
                        ]),
                      ]),
                    );
                  },
                ),
    );
  }
}

// ── Formulaire création ──────────────────────────────────────────────────────

class _Ligne {
  String description;
  int quantite;
  double prixUnitaire;
  /// Chien concerné (séance à plusieurs) : son forfait est activé à la signature.
  final String? animalId;
  final TextEditingController descCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController prixCtrl;
  _Ligne({this.description = '', this.quantite = 1, this.prixUnitaire = 0, this.animalId})
      : descCtrl = TextEditingController(text: description),
        qtyCtrl = TextEditingController(text: quantite.toString()),
        prixCtrl = TextEditingController(text: prixUnitaire == 0 ? '' : prixUnitaire.toString());
  double get total => quantite * prixUnitaire;
  Map<String, dynamic> toMap() => {
        'description': description, 'quantite': quantite,
        'prix_unitaire': prixUnitaire, 'total': total,
        if (animalId != null) 'animal_id': animalId,
      };
  void dispose() { descCtrl.dispose(); qtyCtrl.dispose(); prixCtrl.dispose(); }
}

class _DevisFormSheet extends StatefulWidget {
  final DevisPrefill? prefill;
  /// Devis modifié (pas encore signé par le client).
  final Map<String, dynamic>? existing;
  const _DevisFormSheet({this.prefill, this.existing});
  @override
  State<_DevisFormSheet> createState() => _DevisFormSheetState();
}

class _DevisFormSheetState extends State<_DevisFormSheet> {
  final _supa = Supabase.instance.client;
  final _searchCtrl = TextEditingController();
  final _nomCtrl = TextEditingController();
  final _prenomCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _telCtrl = TextEditingController();
  final _adresseCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  bool _searching = false;
  List<Map<String, dynamic>> _searchResults = [];
  String? _clientUid;
  String? _clientProfileId;

  Map<String, dynamic> _tarifs = {};
  Map<String, dynamic> _tarifsBase = {};
  List<Map<String, dynamic>> _tarifsExtra = []; // éducateur : options tarifaires
  /// Vétérinaire : mes tarifs (grille) et ma pharmacie (prix de vente), en liste déroulante sur chaque ligne.
  List<({String groupe, String label, double prix})> _tarifsVeto = [];
  bool get _veto => AgendaContexte.catPro == 'veterinaire' || User_Info.catPro == 'veterinaire';
  // Éducateur : cours du catalogue « Prestations & tarifs » (source des prix).
  List<Map<String, dynamic>> _coursCatalogue = [];
  List<Map<String, dynamic>> _forfaits = [];
  List<Map<String, dynamic>> _animaux = [];
  String? _animalId;
  final List<_Ligne> _lignes = [_Ligne()];
  bool _saving = false;
  String? _error;
  // Ma signature (comme sur les ordonnances) : apposée sur le devis à l'envoi.
  String? _maSig;
  bool get _dejaEnvoye => widget.existing?['statut'] == 'envoye';

  @override
  void initState() {
    super.initState();
    maSignaturePro().then((v) { if (mounted) setState(() => _maSig = v); });
    _loadTarifsForfaits();
    _loadAnimaux();
    final p = widget.prefill;
    if (p != null) {
      _animalId = p.animalId;
      _clientUid = p.clientUid;
      _clientProfileId = p.clientProfileId;
      _nomCtrl.text = p.clientNom ?? '';
      _prenomCtrl.text = p.clientPrenom ?? '';
      _emailCtrl.text = p.clientEmail ?? '';
      if ((p.clientTel ?? '').isNotEmpty) _telCtrl.text = p.clientTel!;
      if ((p.clientAdresse ?? '').isNotEmpty) _adresseCtrl.text = p.clientAdresse!;
      if ((p.clientNom ?? '').isNotEmpty) {
        _searchCtrl.text = '${p.clientPrenom ?? ''} ${p.clientNom ?? ''}'.trim();
      }
      _noteCtrl.text = p.note ?? '';
      if (p.lignes.isNotEmpty) {
        _lignes.clear();
        for (final l in p.lignes) {
          _lignes.add(_Ligne(
            description: l['description']?.toString() ?? '',
            quantite: (l['quantite'] as num?)?.toInt() ?? 1,
            prixUnitaire: (l['prix_unitaire'] as num?)?.toDouble() ?? 0,
            animalId: l['animal_id']?.toString(),
          ));
        }
      }
    }
  }

  Future<void> _loadAnimaux() async {
    final pid = User_Info.activeProfileId;
    if (pid.isEmpty) return;
    try {
      final access = await _supa.from('animal_access').select('animal_id')
          .eq('pro_profile_id', pid).inFilter('statut', ['active', 'active_write']);
      final ids = List<Map<String, dynamic>>.from(access)
          .map((a) => a['animal_id'] as String).toSet().toList();
      // Inclure l'animal pré-rempli même s'il n'a pas de partage explicite (RDV).
      final pre = widget.prefill?.animalId;
      if (pre != null && !ids.contains(pre)) ids.add(pre);
      if (ids.isEmpty) return;
      final animaux = await _supa.from('animaux').select('id,nom,espece').inFilter('id', ids);
      if (mounted) setState(() => _animaux = List<Map<String, dynamic>>.from(animaux));
    } catch (_) {}
  }

  @override
  void dispose() {
    _searchCtrl.dispose(); _nomCtrl.dispose(); _prenomCtrl.dispose();
    _emailCtrl.dispose(); _telCtrl.dispose(); _adresseCtrl.dispose(); _noteCtrl.dispose();
    for (final l in _lignes) { l.dispose(); }
    super.dispose();
  }

  String get _tarifsCol => User_Info.catPro == 'garde' ? 'tarifs_garde' : 'tarifs_education';

  /// Toiletteur : prestations du catalogue (prix de base, ou le plus bas de
  /// la grille par espèce / gabarit) proposées comme lignes de devis.
  List<Map<String, dynamic>> _catalogueToilettage = [];

  Future<void> _loadTarifsForfaits() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final pid = User_Info.activeProfileId;
    if (_veto) {
      final pro = AgendaContexte.profileId.isNotEmpty ? AgendaContexte.profileId : pid;
      try {
        final row = pro.isEmpty ? null : await _supa.from('user_profiles_complet').select('tarifs_veto, tarifs_veto_extra').eq('id', pro).maybeSingle();
        final tv = (row?['tarifs_veto'] as Map?) ?? const {};
        double prixDe(dynamic x) => double.tryParse((x ?? '').toString().replaceAll(',', '.')) ?? 0;
        final ph = pro.isEmpty ? const [] : await _supa.from('inventaire_items').select('nom, prix_vente')
            .eq('eleveur_profile_id', pro).gt('prix_vente', 0).order('nom') as List;
        if (mounted) {
          setState(() => _tarifsVeto = [
                for (final g in kTarifsVetoGroupes)
                  for (final it in g.$2)
                    if (prixDe(tv[it.$1]) > 0)
                      (groupe: g.$1.replaceAll(' (selon le poids)', ''), label: libelleTarifVeto(g.$1, it.$2), prix: prixDe(tv[it.$1])),
                for (final e in (row?['tarifs_veto_extra'] as List? ?? const []))
                  if (e is Map && (e['label']?.toString().trim() ?? '').isNotEmpty && prixDe(e['prix']) > 0)
                    (groupe: 'Mes autres tarifs', label: e['label'].toString().trim(), prix: prixDe(e['prix'])),
                for (final x in ph)
                  (groupe: 'Pharmacie', label: (x['nom'] ?? '').toString(), prix: prixDe(x['prix_vente'])),
              ]);
        }
      } catch (_) {}
      return;
    }
    if (User_Info.catPro == 'toilettage') {
      try {
        var q = _supa.from('prestations_toilettage').select('nom, prix_base, grille_prix').eq('pro_uid', uid).eq('actif', true);
        if (pid.isNotEmpty) q = q.eq('pro_profile_id', pid);
        final rows = await q.order('nom');
        if (mounted) {
          setState(() => _catalogueToilettage = [
                for (final r in rows as List)
                  () {
                    final grille = (r['grille_prix'] as List? ?? const []).map((t) => ((t as Map)['prix'] as num?)?.toDouble() ?? 0).where((x) => x > 0).toList();
                    final prix = grille.isNotEmpty ? grille.reduce((a, b) => a < b ? a : b) : ((r['prix_base'] as num?)?.toDouble() ?? 0);
                    return {'nom': r['nom']?.toString() ?? 'Prestation', 'prix': prix};
                  }(),
              ]);
        }
      } catch (_) {}
      return;
    }
    try {
      final forfaitsTable = User_Info.catPro == 'garde' ? 'forfaits_garde' : 'forfaits_education';
      final isEducation = User_Info.catPro == 'education';
      final selectCols = isEducation ? '$_tarifsCol,tarifs_education_extra' : _tarifsCol;
      final tarifsRow = pid.isNotEmpty
          ? await _supa.from('user_profiles_complet').select(selectCols).eq('id', pid).maybeSingle()
          : null;
      final forfaitsRows = await _supa.from(forfaitsTable)
          .select('id,nom,prix').eq('pro_uid', uid).eq('actif', true);
      final cours = isEducation
          ? await chargerPrestationsEducation(uid, profileId: pid, reservablesSeulement: true)
          : <Map<String, dynamic>>[];
      if (mounted) {
        setState(() {
          _coursCatalogue = cours.where((c) => ((c['prix'] as num?) ?? 0) > 0).toList();
          _tarifsBase = (tarifsRow?[_tarifsCol] as Map?)?.cast<String, dynamic>() ?? {};
          _tarifs = _tarifsBase;
          _tarifsExtra = [
            for (final e in (tarifsRow?['tarifs_education_extra'] as List? ?? []))
              if (e is Map && (e['label']?.toString().trim() ?? '').isNotEmpty)
                {'label': e['label'].toString().trim(), 'prix': (e['prix'] as num?)?.toDouble() ?? 0},
          ];
          _forfaits = List<Map<String, dynamic>>.from(forfaitsRows);
        });
      }
    } catch (_) {}
  }

  // Surcharge tarifs personnalisés pour le client sélectionné (garde uniquement) —
  // fusionne au-dessus du catalogue de base pour les chips de saisie rapide.
  Future<void> _loadTarifsClient() async {
    if (User_Info.catPro != 'garde') return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final pid = User_Info.activeProfileId;
    if (uid == null || pid.isEmpty || _clientProfileId == null || _clientProfileId!.isEmpty) {
      if (mounted) setState(() => _tarifs = _tarifsBase);
      return;
    }
    try {
      final overrides = await _supa.from('tarifs_clients_garde').select('prestation_type, prix')
          .eq('pro_uid', uid).eq('pro_profile_id', pid).eq('owner_profile_id', _clientProfileId!);
      final merged = Map<String, dynamic>.from(_tarifsBase);
      for (final o in List<Map<String, dynamic>>.from(overrides as List)) {
        merged[o['prestation_type'] as String] = o['prix'];
      }
      if (mounted) setState(() => _tarifs = merged);
    } catch (_) {}
  }

  Future<void> _searchUsers(String q) async {
    final query = q.trim();
    if (query.length < 2) { setState(() => _searchResults = []); return; }
    setState(() => _searching = true);
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
      const cpFields = 'id,uid,firstname,lastname,phone_number';
      List<Map<String, dynamic>> results;
      if (query.contains('@')) {
        final users = await rechercherUtilisateurs(query, exclureUid: uid, limit: 6);
        final emailByUid = { for (final u in (users as List)) u['uid'] as String: u['email'] as String? };
        final uids = emailByUid.keys.toList();
        final List cps = uids.isEmpty ? [] : await _supa.from('user_profiles_complet')
            .select(cpFields).inFilter('uid', uids).eq('is_main', true);
        results = List<Map<String, dynamic>>.from(cps).map((cp) => {
          'uid': cp['uid'], 'firstname': cp['firstname'], 'lastname': cp['lastname'],
          'email': emailByUid[cp['uid']] ?? '', 'phone_number': cp['phone_number'],
          'profile_id': cp['id'],
        }).toList();
      } else {
        final cps = await _supa.from('user_profiles_complet').select('$cpFields,email_contact')
            .or('firstname.ilike.%$query%,lastname.ilike.%$query%')
            .neq('uid', uid).eq('is_main', true).limit(6);
        results = List<Map<String, dynamic>>.from(cps as List).map((cp) => {
          'uid': cp['uid'], 'firstname': cp['firstname'], 'lastname': cp['lastname'],
          'email': cp['email_contact'] ?? '', 'phone_number': cp['phone_number'],
          'profile_id': cp['id'],
        }).toList();
      }
      if (mounted) setState(() => _searchResults = results);
    } catch (_) {} finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _prefillUser(Map<String, dynamic> u) {
    _nomCtrl.text = u['lastname']?.toString() ?? '';
    _prenomCtrl.text = u['firstname']?.toString() ?? '';
    _emailCtrl.text = u['email']?.toString() ?? '';
    _telCtrl.text = u['phone_number']?.toString() ?? '';
    _clientUid = u['uid']?.toString();
    _clientProfileId = u['profile_id']?.toString();
    _searchCtrl.text = '${u['firstname'] ?? ''} ${u['lastname'] ?? ''}'.trim();
    setState(() => _searchResults = []);
    _loadTarifsClient();
  }

  void _addLigne(String description, num prix) {
    final chiens = widget.prefill?.animauxRdv ?? const <Map<String, dynamic>>[];
    if (chiens.length > 1 && _forfaits.any((f) => f['nom']?.toString() == description)) {
      setState(() {
        _lignes.removeWhere((l) => l.description.trim().isEmpty);
        for (final a in chiens) {
          _lignes.add(_Ligne(description: '$description — ${a['nom'] ?? ''}', prixUnitaire: prix.toDouble(), animalId: a['id']?.toString()));
        }
      });
      return;
    }
    setState(() => _lignes.add(_Ligne(description: description, prixUnitaire: prix.toDouble())));
  }

  double get _total => _lignes.fold(0.0, (s, l) => s + l.total);

  Future<void> _save(bool envoyer) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final validLignes = _lignes.where((l) => l.description.trim().isNotEmpty).toList();
    if (_nomCtrl.text.trim().isEmpty || _emailCtrl.text.trim().isEmpty) {
      setState(() => _error = 'Nom et email du client sont obligatoires.');
      return;
    }
    if (validLignes.isEmpty) {
      setState(() => _error = 'Ajoutez au moins une ligne de prestation.');
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      final token = DateTime.now().microsecondsSinceEpoch.toRadixString(36) +
          UniqueKey().toString().replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
      final pid = User_Info.activeProfileId;
      final row = {
        'pro_uid': uid,
        'pro_profile_id': pid.isNotEmpty ? pid : null,
        'date_devis': DateTime.now().toIso8601String().split('T').first,
        'client_uid': _clientUid,
        'client_profile_id': _clientProfileId,
        'animal_id': _animalId,
        'nom_client': _nomCtrl.text.trim(),
        'prenom_client': _prenomCtrl.text.trim(),
        'email_client': _emailCtrl.text.trim(),
        'telephone_client': _telCtrl.text.trim().isEmpty ? null : _telCtrl.text.trim(),
        'adresse_client': _adresseCtrl.text.trim().isEmpty ? null : _adresseCtrl.text.trim(),
        'lignes': validLignes.map((l) => l.toMap()).toList(),
        'total_ttc': _total,
        'note': _noteCtrl.text.trim().isEmpty ? null : _noteCtrl.text.trim(),
        'statut': envoyer ? 'envoye' : 'brouillon',
        'token_acceptation': token,
        if (widget.prefill?.rdvId != null) 'rdv_id': widget.prefill!.rdvId,
      };
      final avant = widget.existing;
      if (avant != null) {
        // Modification : numéro / lien gardés ; un devis déjà envoyé le reste
        // (le client voit la version modifiée sur le même lien).
        final statut = avant['statut'] == 'envoye' ? 'envoye' : row['statut'] as String;
        final maj = Map<String, dynamic>.from(row)..remove('token_acceptation')..remove('date_devis');
        maj['statut'] = statut;
        maj['updated_at'] = DateTime.now().toUtc().toIso8601String();
        final upd = await _supa.from('devis').update(maj).eq('id', avant['id'])
            .inFilter('statut', ['brouillon', 'envoye']).select().maybeSingle();
        if (upd == null) {
          setState(() => _error = 'Devis déjà signé par le client : modification impossible.');
          return;
        }
        final tok = await _syncContratDocument(upd, avant['id'] as String, statut);
        if (statut == 'envoye') await signerDevisPro(avant['id'] as String, signature: _maSig);
        if (envoyer && avant['statut'] == 'brouillon' && _clientUid != null) {
          await _supa.from('notifications').insert({
            'uid': _clientUid, 'type': 'devis_recu',
            'title': 'Vous avez reçu un devis',
            'body': 'Un devis de ${_total.toStringAsFixed(2)} € vous a été envoyé.',
            if (_clientProfileId != null) 'profile_id': _clientProfileId,
            'data': {
              'devis_id': avant['id'], 'token': tok ?? avant['token_acceptation'],
              'url': tok != null ? '/signer-contrat/$tok' : '/devis/${avant['token_acceptation']}',
            },
            'read': false,
          });
        }
        if (mounted) Navigator.pop(context, true);
        return;
      }
      final inserted = await _supa.from('devis').insert(row).select().single();
      final docToken = await _syncContratDocument(row, inserted['id'] as String, row['statut'] as String);
      if (envoyer) await signerDevisPro(inserted['id'] as String, signature: _maSig);
      if (envoyer && _clientUid != null) {
        await _supa.from('notifications').insert({
          'uid': _clientUid, 'type': 'devis_recu',
          'title': 'Vous avez reçu un devis',
          'body': 'Un devis de ${_total.toStringAsFixed(2)} € vous a été envoyé.',
          if (_clientProfileId != null) 'profile_id': _clientProfileId,
          'data': {
            'devis_id': inserted['id'], 'token': docToken ?? token,
            'url': docToken != null ? '/signer-contrat/$docToken' : '/devis/$token',
          },
          'read': false,
        });
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = 'Erreur : $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.9, minChildSize: 0.5, maxChildSize: 0.95, expand: false,
      builder: (_, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFFF8F8F6),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: ListView(controller: scrollCtrl, padding: const EdgeInsets.fromLTRB(20, 16, 20, 32), children: [
          Center(child: Container(width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 16),
          Text(widget.existing != null ? 'Modifier le devis' : 'Nouveau devis', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 17)),
          const SizedBox(height: 16),

          if (_error != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(10)),
              child: Text(_error!, style: const TextStyle(fontFamily: 'Galey', color: Colors.red, fontSize: 12)),
            ),

          const Text('Client', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
          const SizedBox(height: 6),
          TextField(
            controller: _searchCtrl,
            onChanged: _searchUsers,
            decoration: InputDecoration(
              hintText: 'Rechercher un utilisateur PetsMatch (optionnel)…',
              suffixIcon: _searching ? const Padding(padding: EdgeInsets.all(12),
                  child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))) : null,
              filled: true, fillColor: Colors.white,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
          ),
          if (_searchResults.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 4),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
              child: Column(children: _searchResults.map((u) => ListTile(
                dense: true,
                title: Text('${u['firstname'] ?? ''} ${u['lastname'] ?? ''}', style: const TextStyle(fontFamily: 'Galey', fontSize: 13)),
                subtitle: Text(u['email']?.toString() ?? '', style: const TextStyle(fontFamily: 'Galey', fontSize: 11)),
                onTap: () => _prefillUser(u),
              )).toList()),
            ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: TextField(controller: _nomCtrl,
                decoration: const InputDecoration(labelText: 'Nom *', filled: true, fillColor: Colors.white, border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: _prenomCtrl,
                decoration: const InputDecoration(labelText: 'Prénom', filled: true, fillColor: Colors.white, border: OutlineInputBorder()))),
          ]),
          const SizedBox(height: 8),
          TextField(controller: _emailCtrl,
              decoration: const InputDecoration(labelText: 'Email *', filled: true, fillColor: Colors.white, border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: _telCtrl,
              decoration: const InputDecoration(labelText: 'Téléphone', filled: true, fillColor: Colors.white, border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(controller: _adresseCtrl,
              decoration: const InputDecoration(labelText: 'Adresse', hintText: 'Rue, code postal, ville',
                  filled: true, fillColor: Colors.white, border: OutlineInputBorder())),

          const SizedBox(height: 20),
          const Text('Prestations', style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: Colors.grey)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (User_Info.catPro == 'education')
              for (final c in _coursCatalogue)
                _quickAddChip(c['nom']?.toString() ?? 'Cours', c['prix'] as num),
            if (User_Info.catPro == 'education' && (_tarifs['domicile_supplement'] as num? ?? 0) > 0)
              _quickAddChip('Supplément à domicile', _tarifs['domicile_supplement'] as num),
            if (User_Info.catPro == 'education')
              for (final e in _tarifsExtra)
                _quickAddChip(e['label'] as String, (e['prix'] as num?) ?? 0),
            if (User_Info.catPro == 'garde' && (_tarifs['promenade_30min'] as num? ?? 0) > 0)
              _quickAddChip('Promenade (30 min)', _tarifs['promenade_30min'] as num),
            if (User_Info.catPro == 'garde' && (_tarifs['promenade_1h'] as num? ?? 0) > 0)
              _quickAddChip('Promenade (1h)', _tarifs['promenade_1h'] as num),
            if (User_Info.catPro == 'garde' && (_tarifs['promenade_2h'] as num? ?? 0) > 0)
              _quickAddChip('Promenade (2h)', _tarifs['promenade_2h'] as num),
            if (User_Info.catPro == 'garde' && (_tarifs['garde_journee'] as num? ?? 0) > 0)
              _quickAddChip('Garde à domicile (journée)', _tarifs['garde_journee'] as num),
            if (User_Info.catPro == 'toilettage')
              for (final p in _catalogueToilettage)
                _quickAddChip(p['nom'] as String, (p['prix'] as num?) ?? 0),
            for (final f in _forfaits)
              _quickAddChip(f['nom']?.toString() ?? '', (f['prix'] as num?) ?? 0, purple: true),
          ]),
          const SizedBox(height: 10),
          for (var i = 0; i < _lignes.length; i++) _ligneRow(i),
          TextButton.icon(
            onPressed: () => setState(() => _lignes.add(_Ligne())),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('Ajouter une ligne', style: TextStyle(fontFamily: 'Galey', fontSize: 12)),
            style: TextButton.styleFrom(foregroundColor: _kTeal),
          ),
          const Divider(height: 24),
          Align(alignment: Alignment.centerRight,
              child: Text('Total : ${_total.toStringAsFixed(2)} €',
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16))),

          if (_animaux.isNotEmpty) ...[
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _animalId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Animal concerné (optionnel)',
                  filled: true, fillColor: Colors.white, border: OutlineInputBorder()),
              items: [
                const DropdownMenuItem(value: null, child: Text('—', style: TextStyle(fontFamily: 'Galey'))),
                for (final a in _animaux)
                  DropdownMenuItem(
                    value: a['id'] as String,
                    child: Text('${a['nom']}${a['espece'] != null ? ' (${a['espece']})' : ''}',
                        style: const TextStyle(fontFamily: 'Galey')),
                  ),
              ],
              onChanged: (v) => setState(() => _animalId = v),
            ),
          ],

          const SizedBox(height: 16),
          TextField(controller: _noteCtrl, maxLines: 2,
              decoration: const InputDecoration(labelText: 'Notes internes', filled: true, fillColor: Colors.white, border: OutlineInputBorder())),

          const SizedBox(height: 16),
          // Ma signature : apposée sur le devis à l'envoi (comme sur les ordonnances).
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.grey.shade300)),
            child: Row(children: [
              if (_maSig != null && octetsSignature(_maSig) != null) ...[
                Image.memory(octetsSignature(_maSig)!, height: 44),
                const SizedBox(width: 10),
              ],
              Expanded(child: Text(
                  _maSig != null
                      ? 'Votre signature est apposée sur le devis à l\u2019envoi.'
                      : 'Aucune signature enregistrée : signez une fois, elle sera apposée sur vos devis.',
                  style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade700))),
              TextButton(
                onPressed: () async {
                  final v = await signerEtEnregistrer(context);
                  if (v != null && mounted) setState(() => _maSig = v);
                },
                style: TextButton.styleFrom(foregroundColor: _kTeal),
                child: Text(_maSig != null ? 'Changer' : 'Signer', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
          if (_dejaEnvoye)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text(
                'Devis déjà envoyé : le client verra la version modifiée avec le même lien, tant qu\u2019il ne l\u2019a pas signé.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600))),
          const SizedBox(height: 16),
          if (_dejaEnvoye)
            SizedBox(width: double.infinity, child: ElevatedButton(
              onPressed: _saving ? null : () => _save(false),
              style: ElevatedButton.styleFrom(backgroundColor: _kTeal, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13)),
              child: Text(_saving ? '…' : 'Enregistrer les modifications',
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            ))
          // Depuis le RDV : le devis part avec le reste à « Terminer et envoyer ».
          else if (widget.prefill?.rdvId != null) ...[
            SizedBox(width: double.infinity, child: ElevatedButton(
              onPressed: _saving ? null : () => _save(false),
              style: ElevatedButton.styleFrom(backgroundColor: _kTeal, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13)),
              child: Text(_saving ? '…' : 'Enregistrer — envoyé à la fin de la consultation', textAlign: TextAlign.center,
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            )),
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, child: OutlinedButton(
              onPressed: _saving ? null : () => _save(true),
              style: OutlinedButton.styleFrom(foregroundColor: _kTeal, side: const BorderSide(color: _kTeal),
                  padding: const EdgeInsets.symmetric(vertical: 13)),
              child: const Text('Envoyer maintenant', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
            )),
          ] else Row(children: [
            Expanded(child: OutlinedButton(
              onPressed: _saving ? null : () => _save(false),
              style: OutlinedButton.styleFrom(foregroundColor: _kTeal, side: const BorderSide(color: _kTeal),
                  padding: const EdgeInsets.symmetric(vertical: 13)),
              child: const Text('Brouillon', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
            )),
            const SizedBox(width: 10),
            Expanded(child: ElevatedButton(
              onPressed: _saving ? null : () => _save(true),
              style: ElevatedButton.styleFrom(backgroundColor: _kTeal, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13)),
              child: Text(_saving ? '…' : 'Créer et envoyer', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            )),
          ]),
        ]),
      ),
    );
  }

  Widget _quickAddChip(String label, num prix, {bool purple = false}) {
    final color = purple ? _kPurple : _kTeal;
    return GestureDetector(
      onTap: () => _addLigne(label, prix),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: color.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text('+ $label ($prix €)', style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: color, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _ligneRow(int i) {
    final l = _lignes[i];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        // Vétérinaire : liste déroulante de mes tarifs (la ligne reste modifiable).
        if (_tarifsVeto.isNotEmpty)
          PopupMenuButton<int>(
            tooltip: 'Choisir dans mes tarifs',
            icon: const Icon(Icons.arrow_drop_down_circle_outlined, color: _kTeal),
            onSelected: (k) {
              final t = _tarifsVeto[k];
              setState(() {
                l.description = t.label; l.descCtrl.text = t.label;
                l.prixUnitaire = t.prix; l.prixCtrl.text = t.prix.toStringAsFixed(2);
              });
            },
            itemBuilder: (_) => [
              for (var k = 0; k < _tarifsVeto.length; k++) ...[
                if (k == 0 || _tarifsVeto[k - 1].groupe != _tarifsVeto[k].groupe)
                  PopupMenuItem<int>(enabled: false, height: 28,
                      child: Text(_tarifsVeto[k].groupe, style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700))),
                PopupMenuItem<int>(value: k,
                    child: Text('${_tarifsVeto[k].label} (${_tarifsVeto[k].prix.toStringAsFixed(2)} €)', style: const TextStyle(fontFamily: 'Galey'))),
              ],
            ],
          ),
        Expanded(flex: 3, child: TextField(
          controller: l.descCtrl,
          onChanged: (v) => l.description = v,
          decoration: const InputDecoration(hintText: 'Description', isDense: true, filled: true, fillColor: Colors.white, border: OutlineInputBorder()),
        )),
        const SizedBox(width: 6),
        Expanded(child: TextField(
          controller: l.qtyCtrl,
          keyboardType: TextInputType.number,
          onChanged: (v) => setState(() => l.quantite = int.tryParse(v) ?? 1),
          decoration: const InputDecoration(isDense: true, filled: true, fillColor: Colors.white, border: OutlineInputBorder()),
        )),
        const SizedBox(width: 6),
        Expanded(child: TextField(
          controller: l.prixCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (v) => setState(() => l.prixUnitaire = double.tryParse(v.replaceAll(',', '.')) ?? 0),
          decoration: const InputDecoration(isDense: true, filled: true, fillColor: Colors.white, border: OutlineInputBorder()),
        )),
        IconButton(
          onPressed: () => setState(() { l.dispose(); _lignes.removeAt(i); }),
          icon: const Icon(Icons.close, size: 16, color: Colors.grey),
        ),
      ]),
    );
  }
}
