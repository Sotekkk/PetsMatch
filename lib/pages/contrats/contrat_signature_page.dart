import 'dart:convert';
import 'package:PetsMatch/utils/ages_plausibles.dart';
import 'package:PetsMatch/utils/storage_helper.dart' as stockage;
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:intl/intl.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:printing/printing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:PetsMatch/utils/document_prive.dart';
import 'package:PetsMatch/utils/document_pro.dart' show kTypeContratPro, contratProSigne;

import 'package:PetsMatch/config.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/pages/contrats/contrat_finalize.dart';
import 'package:PetsMatch/pages/eleveur/animaux/contrat_pdf.dart';
import 'package:PetsMatch/widgets/signature_pad.dart';
import 'package:PetsMatch/utils/signature_pro.dart' show maSignaturePro, signerEtEnregistrer;
import 'package:PetsMatch/utils/site_api.dart';
import 'package:PetsMatch/utils/user_lookup.dart';
import 'package:PetsMatch/pages/pro/transmission_document.dart' show envoyerDocumentsParEmail;

const _teal  = Color(0xFF0C5C6C);
const _green = Color(0xFF6E9E57);
const _dark  = Color(0xFF1F2A2E);

/// Signature d'un contrat `documents_animaux` (vente, réservation, certificat de
/// cession, adoption, hébergement…), du récap de cession `cessions`, OU du
/// certificat d'engagement `certificats_engagement`, directement dans l'appli.
/// Les écritures sont identiques au site → synchro automatique.
class ContratSignaturePage extends StatefulWidget {
  /// Token du document `documents_animaux`.
  final String? token;
  /// Id du document `documents_animaux` (alternative au token).
  final String? documentId;
  /// Token d'un récap de cession `cessions` (mode « signer-cession »).
  final String? cessionToken;
  /// Token d'un certificat d'engagement `certificats_engagement`.
  final String? certificatEngagementToken;
  /// Id d'un certificat d'engagement (alternative au token).
  final String? certificatEngagementId;

  const ContratSignaturePage({
    super.key,
    this.token,
    this.documentId,
    this.cessionToken,
    this.certificatEngagementToken,
    this.certificatEngagementId,
  });

  bool get isCession => cessionToken != null;
  bool get isCertificatEngagement =>
      certificatEngagementToken != null || certificatEngagementId != null;

  @override
  State<ContratSignaturePage> createState() => _ContratSignaturePageState();
}

class _ContratSignaturePageState extends State<ContratSignaturePage> {
  final _supa = Supabase.instance.client;

  bool _loading = true;
  String? _error;

  Map<String, dynamic>? _doc;      // documents_animaux OU cessions
  Map<String, dynamic>? _animal;
  Map<String, dynamic>? _eleveur;  // map mise en forme pour le PDF

  Uint8List? _pdfBytes;            // null → carte récap
  int _pdfRev = 0;                 // incrémenté à chaque régénération → force PdfPreview
  bool _saving = false;
  bool _uploading = false;
  String? _importedPdfUrl;         // PDF importé par l'utilisateur (remplace le généré)

  String get _myUid => FirebaseAuth.instance.currentUser?.uid ?? '';
  String? get _myEmail => FirebaseAuth.instance.currentUser?.email?.toLowerCase();

  // Cogérance (elevage_cogerants) : un cogérant actif a exactement les mêmes
  // droits que le gérant principal sur ses contrats — lire, éditer, relancer,
  // signer "pour le compte de" l'élevage. Sa signature reste identifiée comme
  // la sienne (signataire_eleveur_uid/nom, cf. _signerDocument) : seule
  // l'AUTORISATION de signer est élargie, jamais l'identité du signataire.
  bool _isCogerantActif = false;

  Future<void> _checkCogerance(String? gerantUid) async {
    if (gerantUid == null || gerantUid.isEmpty || gerantUid == _myUid) return;
    try {
      final row = await _supa.from('elevage_cogerants').select('id')
          .eq('uid_gerant', gerantUid).eq('uid_cogerant', _myUid)
          .eq('statut', 'actif').isFilter('date_fin', null).maybeSingle();
      if (mounted) setState(() => _isCogerantActif = row != null);
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  // ── Chargement ────────────────────────────────────────────────────────────

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      if (widget.isCession) {
        await _loadCession();
      } else if (widget.isCertificatEngagement) {
        await _loadCertificatEngagement();
      } else {
        await _loadDocument();
      }
      final gerantUid = widget.isCertificatEngagement
          ? (_cert?['cedant_uid'] as String?)
          : (_doc?['uid_eleveur'] as String?);
      await _checkCogerance(gerantUid);
    } catch (e) {
      _error = 'Impossible de charger le contrat : $e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Contrat de pet-sitter sans tarif convenu : tarifs renseignés par le pro
  /// (grille tarifs_garde, sur mesure tarifs_garde_extra, tarifs propres au
  /// client tarifs_clients_garde). Miroir site : grilleTarifsGarde.
  Future<String> _grilleTarifsGarde(String? proPid, String clientPid) async {
    if (proPid == null || proPid.isEmpty) return '';
    const libelles = [
      ('promenade_30min', 'Promenade (30 min)'), ('promenade_1h', 'Promenade (1h)'), ('promenade_2h', 'Promenade (2h)'),
      ('visite', 'Visite à domicile'), ('garde_journee', 'Garde à domicile (journée)'),
      ('animal_supplementaire', 'Animal supplémentaire (par passage)'), ('autre', 'Autre prestation'),
    ];
    String eur(num n) => '${n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(2).replaceAll('.', ',')} €';
    try {
      final p = await _supa.from('user_profiles_complet').select('tarifs_garde, tarifs_garde_extra').eq('id', proPid).maybeSingle();
      final grille = (p?['tarifs_garde'] as Map?) ?? const {};
      final prix = <String, num>{};
      for (final (k, _) in libelles) {
        final v = num.tryParse('${grille[k] ?? ''}') ?? 0;
        if (v > 0) prix[k] = v;
      }
      if (clientPid.isNotEmpty) {
        try {
          final perso = await _supa.from('tarifs_clients_garde').select('prestation_type, prix')
              .eq('pro_profile_id', proPid).eq('owner_profile_id', clientPid);
          for (final t in perso as List) {
            final v = (t['prix'] as num?) ?? 0;
            if (v > 0) prix[t['prestation_type'].toString()] = v;
          }
        } catch (_) {}
      }
      final lignes = [for (final (k, l) in libelles) if ((prix[k] ?? 0) > 0) '$l : ${eur(prix[k]!)}'];
      for (final e in (p?['tarifs_garde_extra'] as List?) ?? const []) {
        final l = (e is Map ? e['label']?.toString() : null)?.trim() ?? '';
        final v = e is Map ? ((e['prix'] as num?) ?? 0) : 0;
        if (l.isNotEmpty && v > 0) lignes.add('$l : ${eur(v)}');
      }
      return lignes.join(' · ');
    } catch (_) {
      return '';
    }
  }

  Map<String, dynamic> _mapEleveur(Map<String, dynamic>? up) {
    up ??= {};
    // Pros : adresse professionnelle si renseignée.
    final adressePro = [up['rue_pro'], [up['code_postal_pro'], up['ville_pro']].where((e) => e != null && '$e'.isNotEmpty).join(' ')]
        .where((e) => e != null && '$e'.isNotEmpty).join(', ');
    final adresse = adressePro.isNotEmpty ? adressePro : (up['adresse'] as String?) ??
        [up['rue'], up['code_postal'], up['ville']].where((e) => e != null && '$e'.isNotEmpty).join(', ');
    return {
      'name_elevage': up['nom'],
      'firstname': up['firstname'], 'lastname': up['lastname'],
      'adress_elevage': adresse, 'adress': adresse,
      'ville': up['ville'], 'ville_pro': up['ville_pro'],
      'siret': up['siret'],
      'email': up['email_contact'],
      'code_iso_elevage': '+33',
      // Téléphone pro du profil (phone_number ; associations : phone).
      'numero_elevage': up['numero_elevage'] ?? up['phone_number'] ?? up['phone'],
      'phone_number': up['phone_number'] ?? up['phone'],
    };
  }

  /// Clause de stérilisation issue de la condition posée à la cession
  /// (`animaux.sterilisation_requise` + `sterilisation_echeance`).
  String? _sterilisationClause() {
    final a = _animal;
    if (a == null || a['sterilisation_requise'] != true) return null;
    final ech = a['sterilisation_echeance'] != null
        ? DateTime.tryParse('${a['sterilisation_echeance']}') : null;
    final dn = a['date_naissance'] != null
        ? DateTime.tryParse('${a['date_naissance']}') : null;
    int? mois;
    if (ech != null && dn != null) {
      mois = (ech.year - dn.year) * 12 + (ech.month - dn.month);
    }
    final echStr = ech != null ? DateFormat('dd/MM/yyyy').format(ech) : null;
    final buf = StringBuffer('L\'Acheteur s\'engage à faire stériliser l\'animal ');
    if (mois != null && mois > 0) {
      buf.write('avant l\'âge de $mois mois');
      if (echStr != null) buf.write(' (soit au plus tard le $echStr)');
    } else if (echStr != null) {
      buf.write('au plus tard le $echStr');
    } else {
      buf.write('dans le délai convenu entre les parties');
    }
    buf.write(' et à transmettre le certificat vétérinaire de stérilisation au Vendeur.');
    return buf.toString();
  }

  Future<void> _loadDocument() async {
    final q = _supa.from('documents_animaux').select('*');
    final res = widget.token != null
        ? await q.eq('token', widget.token!).setHeader('x-pm-token', widget.token!).maybeSingle()
        : await q.eq('id', widget.documentId!).maybeSingle();
    if (res == null) { _error = 'Lien invalide ou expiré.'; return; }
    _doc = Map<String, dynamic>.from(res);

    final u = (_doc!['url'] as String?)?.trim();
    if (u != null && (u.startsWith('http'))) _importedPdfUrl = u;

    final animalId = _doc!['animal_id'] as String?;
    if (animalId != null) {
      final a = await _supa.from('animaux').select('*').eq('id', animalId).maybeSingle();
      if (a != null) _animal = Map<String, dynamic>.from(a);
    }
    // Profil vendeur : celui indiqué sur le doc (pro_profile_id), sinon le
    // profil éleveur du compte, sinon is_main — pour prendre le bon
    // téléphone / adresse / email.
    const upFields = 'id, nom, firstname, lastname, adresse, rue, ville, ville_pro, code_postal, siret, numero_elevage, phone_number, phone, email_contact, rue_pro, code_postal_pro';
    final elvUid = _doc!['uid_eleveur'] as String;
    final proPid = _doc!['pro_profile_id'] as String?;
    Map<String, dynamic>? up;
    if (proPid != null && proPid.isNotEmpty) {
      up = await _supa.from('user_profiles_complet').select(upFields).eq('id', proPid).maybeSingle();
    }
    up ??= await _supa.from('user_profiles_complet').select(upFields)
        .eq('uid', elvUid).eq('profile_type', 'eleveur').maybeSingle();
    up ??= await _supa.from('user_profiles_complet').select(upFields)
        .eq('uid', elvUid).eq('is_main', true).maybeSingle();
    _eleveur = _mapEleveur(up != null ? Map<String, dynamic>.from(up) : null);
    // Sans e-mail / téléphone pro sur le profil : ceux du compte du prestataire.
    final sansTel = (_eleveur!['phone_number']?.toString() ?? '').trim().isEmpty
        && (_eleveur!['numero_elevage']?.toString() ?? '').trim().isEmpty;
    if ((_eleveur!['email']?.toString() ?? '').trim().isEmpty || sansTel) {
      try {
        final u = await _supa.from('users_complet').select('email, phone_number').eq('uid', elvUid).maybeSingle();
        final e = u?['email']?.toString().trim() ?? '';
        final t = u?['phone_number']?.toString().trim() ?? '';
        if (e.isNotEmpty && (_eleveur!['email']?.toString() ?? '').trim().isEmpty) _eleveur!['email'] = e;
        if (t.isNotEmpty && sansTel) { _eleveur!['phone_number'] = t; _eleveur!['numero_elevage'] = t; }
      } catch (_) {}
    }

    await _buildPdf();
    // Pré-charger les signatures existantes dans les pads (lecture seule via existingSignature)
  }

  Future<void> _loadCession() async {
    final res = await _supa.from('cessions').select('*')
        .eq('token', widget.cessionToken!)
        .setHeader('x-pm-token', widget.cessionToken!).maybeSingle();
    if (res == null) { _error = 'Lien invalide ou expiré.'; return; }
    _doc = Map<String, dynamic>.from(res);
    final animalId = _doc!['animal_id'] as String?;
    if (animalId != null) {
      final a = await _supa.from('animaux').select('*').eq('id', animalId).maybeSingle();
      if (a != null) _animal = Map<String, dynamic>.from(a);
    }
    final up = await _supa.from('user_profiles_complet')
        .select('nom, firstname, lastname')
        .eq('uid', _doc!['uid_eleveur'] as String)
        .eq('is_main', true).maybeSingle();
    _eleveur = up != null ? Map<String, dynamic>.from(up) : {};
  }

  // ── Certificat d'engagement (certificats_engagement) ─────────────────────
  Map<String, dynamic>? _cert; // ligne certificats_engagement

  Future<void> _loadCertificatEngagement() async {
    final q = _supa.from('certificats_engagement').select('*');
    final res = widget.certificatEngagementToken != null
        ? await q.eq('token_signature', widget.certificatEngagementToken!)
            .setHeader('x-pm-token', widget.certificatEngagementToken!).maybeSingle()
        : await q.eq('id', widget.certificatEngagementId!).maybeSingle();
    if (res == null) { _error = 'Certificat introuvable ou lien expiré.'; return; }
    _cert = Map<String, dynamic>.from(res);

    final animalId = _cert!['animal_id']?.toString();
    if (animalId != null && animalId.isNotEmpty) {
      final a = await _supa.from('animaux').select('*').eq('id', animalId).maybeSingle();
      if (a != null) _animal = Map<String, dynamic>.from(a);
    }
    final cedantUid = _cert!['cedant_uid'] as String?;
    Map<String, dynamic>? up;
    if (cedantUid != null) {
      const f = 'nom, firstname, lastname, siret, phone_number, numero_elevage, '
          'email_contact, adresse, rue, ville, code_postal, rue_pro, ville_pro, '
          'code_postal_pro';
      // Profil ÉMETTEUR (association ou élevage, cf. profil_source) — pas
      // is_main : un compte élevage + association affichait l'élevage sur
      // le certificat d'une adoption.
      up = await _supa.from('user_profiles_complet').select(f)
          .eq('uid', cedantUid).eq('profile_type', _certProfileType).maybeSingle()
        ?? await _supa.from('user_profiles_complet').select(f)
          .eq('uid', cedantUid).eq('is_main', true).maybeSingle();
    }
    // Adapte les colonnes *_pro vers ce que _mapEleveur attend.
    final upn = up == null ? <String, dynamic>{} : {
      ...Map<String, dynamic>.from(up),
      'rue': up['rue'] ?? up['rue_pro'],
      'ville': up['ville'] ?? up['ville_pro'],
      'code_postal': up['code_postal'] ?? up['code_postal_pro'],
    };
    _eleveur = _mapEleveur(upn);

    await _buildPdf();
  }

  Future<void> _buildCertificatPdf() async {
    if (_cert == null || _eleveur == null) { _pdfBytes = null; return; }
    try {
      _pdfBytes = await certificatEngagementPdfBytes(
        cert: _cert!,
        eleveur: _eleveur!,
        sigAcheteur: _cert!['signature_acquereur'] as String?,
      );
    } catch (_) {
      _pdfBytes = null;
    }
    _pdfRev++;
  }

  Future<void> _buildPdf() async {
    if (widget.isCertificatEngagement) { await _buildCertificatPdf(); return; }
    // PDF importé par l'utilisateur → il prime sur celui généré.
    if (_importedPdfUrl != null) {
      try {
        final resp = await http.get(Uri.parse(_importedPdfUrl!));
        _pdfBytes = (resp.statusCode == 200 &&
                (resp.headers['content-type']?.contains('pdf') ?? _importedPdfUrl!.toLowerCase().contains('.pdf')))
            ? resp.bodyBytes
            : null;
      } catch (_) {
        _pdfBytes = null;
      }
      return;
    }
    final type = _doc?['type'] as String? ?? '';
    final meta = (_doc?['metadata'] as Map?)?.cast<String, dynamic>() ?? {};
    // Le contrat de garde « cadre » (par client) et certains contrats d'éducation
    // / santé (prestation générale, sans animal précisé) ne sont pas rattachés à un animal.
    final animalRequired = type != 'contrat_garde' && type != 'contrat_education' && type != 'contrat_sante'
        && type != 'contrat_prestation_photo' && type != 'contrat_prestation_toilettage'
        && type != 'contrat_hebergement' && type != kTypeContratPro;
    if ((animalRequired && _animal == null) || _eleveur == null) { _pdfBytes = null; return; }
    final sigElv = meta['signature_eleveur'] as String?;
    final sigAcq = meta['signature_acquereur'] as String?;
    String m(String k) => (meta[k]?.toString() ?? '');

    final dateCession = m('date_cession').isNotEmpty ? DateTime.tryParse(m('date_cession')) : null;
    final sterilClause = _sterilisationClause();
    final villeEleveur = (_eleveur?['ville'] as String?) ?? (_eleveur?['ville_pro'] as String?) ?? '';
    final ville = m('ville_signature').isNotEmpty ? m('ville_signature') : villeEleveur;
    final clausesOff = ((meta['clauses_off'] as List?)?.map((e) => e.toString()).toSet()) ?? <String>{};
    final tvaTaux = (meta['tva_assujetti'] == true || m('tva_assujetti') == 'true')
        ? m('tva_taux') : '';
    // Champs animal éditables dans le formulaire → priment sur la fiche animale.
    final animalPdf = <String, dynamic>{
      ...?_animal,
      if (m('animal_nom').isNotEmpty) 'nom': m('animal_nom'),
      if (m('animal_race').isNotEmpty) 'race': m('animal_race'),
      if (m('animal_couleur').isNotEmpty) 'couleur': m('animal_couleur'),
      if (m('animal_couleur_yeux').isNotEmpty) 'couleur_yeux': m('animal_couleur_yeux'),
      if (m('animal_sexe').isNotEmpty) 'sexe': m('animal_sexe'),
      if (m('animal_date_naissance').isNotEmpty) 'date_naissance': m('animal_date_naissance'),
      if (m('animal_identification').isNotEmpty) 'identification': m('animal_identification'),
      if (m('animal_pedigree').isNotEmpty) 'pedigree_lof': m('animal_pedigree'),
      if (m('animal_nom_pere').isNotEmpty) 'nom_pere': m('animal_nom_pere'),
      if (m('animal_puce_pere').isNotEmpty) 'puce_pere': m('animal_puce_pere'),
      if (m('animal_nom_mere').isNotEmpty) 'nom_mere': m('animal_nom_mere'),
      if (m('animal_puce_mere').isNotEmpty) 'puce_mere': m('animal_puce_mere'),
    };

    try {
      if (type == 'contrat_reservation') {
        // Modèle dédié (avant : le contrat de VENTE était généré pour une
        // réservation). Association = réservation d'adoption.
        _pdfBytes = await contratReservationPdfBytes(
          animal: animalPdf, eleveur: _eleveur!,
          isAssociation: _animal?['is_association'] == true,
          acquereurNom: m('acquereur_nom'),
          acquereurAdresse: m('acquereur_adresse'),
          acquereurEmail: m('acquereur_email'),
          acquereurTel: m('acquereur_tel'),
          civiliteAcheteur: m('acquereur_civilite'),
          prenomAcheteur: m('acquereur_prenom'),
          nomAcheteur: m('acquereur_nom_famille'),
          raisonSocialeAcheteur: m('acquereur_raison_sociale'),
          siretAcheteur: m('acquereur_siret'),
          rnaAcheteur: m('acquereur_rna'),
          cpAcheteur: m('acquereur_cp'),
          villeAcheteur: m('acquereur_ville'),
          acompte: m('acompte').isNotEmpty ? m('acompte') : m('prix'),
          modePaiementAcompte: m('mode_paiement_acompte'),
          prixTotal: m('prix_total'),
          clauseSterilisation: m('clause_sterilisation') == 'true',
          montantTranche2: m('montant_tranche2'),
          delaiSterilisation: m('delai_sterilisation'),
          ageMinimumVente: m('age_vente').isEmpty ? '12 semaines' : m('age_vente'),
          delaiRecuperation: m('delai_recuperation').isEmpty ? '6 mois' : m('delai_recuperation'),
          dateReservation: dateCession, notes: m('notes'),
          sigVendeur: sigElv, sigAcheteur: sigAcq, villeSignature: ville,
        );
      } else if (type == 'contrat_vente') {
        _pdfBytes = await contratVentePdfBytes(
          animal: animalPdf, eleveur: _eleveur!,
          acquereurNom: m('acquereur_nom'),
          acquereurAdresse: m('acquereur_adresse'),
          acquereurEmail: m('acquereur_email'),
          acquereurTel: m('acquereur_tel'),
          prix: m('prix').isEmpty ? '0' : m('prix'),
          dateCession: dateCession, notes: m('notes'),
          sigVendeur: sigElv, sigAcheteur: sigAcq,
          civiliteAcheteur: m('acquereur_civilite'),
          prenomAcheteur: m('acquereur_prenom'),
          nomAcheteur: m('acquereur_nom_famille'),
          raisonSocialeAcheteur: m('acquereur_raison_sociale'),
          siretAcheteur: m('acquereur_siret'),
          rnaAcheteur: m('acquereur_rna'),
          cpAcheteur: m('acquereur_cp'),
          villeAcheteur: m('acquereur_ville'),
          villeNaissance: m('ville_naissance').isNotEmpty ? m('ville_naissance') : villeEleveur,
          acompte: m('acompte'),
          tranche1: m('tranche1').isNotEmpty ? m('tranche1') : m('prix'),
          tva: m('tva'),
          tvaTaux: tvaTaux,
          modePaiement: m('mode_paiement'),
          montantTranche2: m('montant_tranche2').isEmpty ? '2 000' : m('montant_tranche2'),
          mediateurNom: m('mediateur_nom'),
          mediateurUrl: m('mediateur_url'),
          sterilisationClause: sterilClause, villeSignature: ville,
          clausesOff: clausesOff,
        );
      } else if (type == 'certificat_cession') {
        _pdfBytes = await certificatCessionPdfBytes(
          animal: animalPdf, eleveur: _eleveur!,
          acquereurNom: m('acquereur_nom'),
          acquereurAdresse: m('acquereur_adresse'),
          acquereurEmail: m('acquereur_email'),
          acquereurTel: m('acquereur_tel'),
          prix: m('prix'), dateCession: dateCession, notes: m('notes'),
          sigVendeur: sigElv, sigAcheteur: sigAcq,
          civiliteAcheteur: m('acquereur_civilite'),
          prenomAcheteur: m('acquereur_prenom'),
          nomAcheteur: m('acquereur_nom_famille'),
          raisonSocialeAcheteur: m('acquereur_raison_sociale'),
          siretAcheteur: m('acquereur_siret'),
          rnaAcheteur: m('acquereur_rna'),
          cpAcheteur: m('acquereur_cp'),
          villeAcheteur: m('acquereur_ville'),
          modePaiement: m('mode_paiement'),
          tva: m('tva'), tvaTaux: tvaTaux,
          sterilisationClause: sterilClause, villeSignature: ville,
        );
      } else if (type == 'contrat_garde') {
        // Contrat créé avant la reprise des coordonnées : profil du client.
        var cp = <String, dynamic>{};
        final cpid = m('client_profile_id');
        if (cpid.isNotEmpty) {
          try {
            cp = Map<String, dynamic>.from(await _supa.from('user_profiles_complet')
                .select('firstname, lastname, email_contact, phone_number, phone, adresse, rue, code_postal, ville')
                .eq('id', cpid).maybeSingle() ?? {});
          } catch (_) {}
        }
        // Compte du client : RPC réservée au pro du RDV, ou mon propre compte.
        if (m('client_email').isEmpty || m('client_tel').isEmpty) {
          // Contrat cadre sans RDV : un RDV de ce client avec ce pet-sitter.
          var rdvContact = m('rdv_id').isNotEmpty ? m('rdv_id') : (_doc?['rdv_id']?.toString() ?? '');
          if (rdvContact.isEmpty && m('client_uid').isNotEmpty) {
            try {
              final r1 = await _supa.from('rdv').select('id').eq('pro_uid', _doc!['uid_eleveur'].toString())
                  .eq('client_uid', m('client_uid')).order('date_heure', ascending: false).limit(1).maybeSingle();
              rdvContact = r1?['id']?.toString() ?? '';
            } catch (_) {}
          }
          if (rdvContact.isNotEmpty) {
            try {
              final cc = await _supa.rpc('pm_contact_client_rdv', params: {'p_rdv_id': rdvContact}) as Map?;
              if ((cp['email_contact'] ?? '').toString().isEmpty && cc?['email'] != null) cp['email_contact'] = cc!['email'];
              if ((cp['phone_number'] ?? '').toString().isEmpty && cc?['telephone'] != null) cp['phone_number'] = cc!['telephone'];
            } catch (_) {}
          }
          if ((cp['email_contact'] ?? '').toString().isEmpty && m('client_uid') == _myUid) cp['email_contact'] = _myEmail ?? '';
        }
        String p(String k) => (cp[k] ?? '').toString().trim();
        final adresseProfil = p('rue').isNotEmpty
            ? [p('rue'), [p('code_postal'), p('ville')].where((x) => x.isNotEmpty).join(' ')].where((x) => x.isNotEmpty).join(', ')
            : p('adresse').isNotEmpty ? p('adresse') : [p('code_postal'), p('ville')].where((x) => x.isNotEmpty).join(' ');
        // Adresse la plus complète connue (un ancien contrat n'a parfois gardé que la ville).
        final adresseClient = m('client_adresse').length >= adresseProfil.length ? m('client_adresse') : adresseProfil;
        // Animaux confiés : plusieurs (contrat cadre) → leurs noms, sinon la fiche.
        final nomsGarde = ((meta['animal_noms'] as List?) ?? const []).map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
        final animalGarde = nomsGarde.length > 1
            ? <String, dynamic>{'nom': nomsGarde.join(', ')}
            : _animal != null ? animalPdf
            : nomsGarde.length == 1 ? <String, dynamic>{'nom': nomsGarde.first} : null;
        _pdfBytes = await contratGardePdfBytes(
          animal: animalGarde, prestataire: _eleveur!,
          clientNom: m('client_nom'),
          clientAdresse: adresseClient,
          clientEmail: m('client_email').isNotEmpty ? m('client_email') : p('email_contact'),
          clientTel: m('client_tel').isNotEmpty ? m('client_tel') : (p('phone_number').isNotEmpty ? p('phone_number') : p('phone')),
          prestation: m('prestation'),
          datePrestation: m('date_visite').isNotEmpty
              ? DateTime.tryParse(m('date_visite'))
              : (m('date_prestation').isNotEmpty ? DateTime.tryParse(m('date_prestation')) : null),
          tarif: m('tarif'),
          grilleTarifs: m('tarif').isEmpty ? await _grilleTarifsGarde(_doc?['pro_profile_id']?.toString(), m('client_profile_id')) : '',
          notes: m('notes'),
          sigPrestataire: sigElv, sigClient: sigAcq,
          villeSignature: ville,
        );
      } else if (type == 'contrat_education') {
        final lignesRaw = (meta['lignes'] as List?) ?? const [];
        // Animaux du contrat : ceux de la séance (plusieurs chiens possibles).
        Map<String, dynamic>? animalEdu = _animal == null ? null : animalPdf;
        var noms = '';
        final ids = ((meta['animaux_ids'] as List?) ?? const []).map((e) => e.toString()).toList();
        try {
          if (ids.length > 1) {
            final rows = await _supa.from('animaux').select('nom').inFilter('id', ids);
            noms = (rows as List).map((r) => (r['nom'] ?? '').toString().trim()).where((n) => n.isNotEmpty).join(', ');
          } else if (_animal == null && m('rdv_id').isNotEmpty) {
            final rdv = await _supa.from('rdv').select('animal_nom_manuel').eq('id', m('rdv_id')).maybeSingle();
            noms = (rdv?['animal_nom_manuel']?.toString() ?? '').split('+').map((x) => x.trim()).where((x) => x.isNotEmpty).join(', ');
          }
        } catch (_) {}
        if (noms.isNotEmpty && (noms.contains(',') || animalEdu == null)) animalEdu = {'nom': noms};
        _pdfBytes = await contratEducationPdfBytes(
          animal: animalEdu,
          // Éducateur : son téléphone (pas le numéro d'élevage).
          prestataire: {..._eleveur!, if ((_eleveur!['phone_number']?.toString() ?? '').isNotEmpty) 'numero_elevage': _eleveur!['phone_number']},
          clientNom: m('acquereur_nom'),
          clientEmail: m('acquereur_email'),
          clientTel: m('acquereur_tel'),
          clientAdresse: m('acquereur_adresse'),
          forfait: m('forfait'),
          lignes: lignesRaw.map((l) => Map<String, dynamic>.from(l as Map)).toList(),
          totalTtc: (meta['total_ttc'] as num?)?.toDouble() ?? 0,
          datePrestation: m('date_prestation').isNotEmpty ? DateTime.tryParse(m('date_prestation')) : null,
          dateValidite: m('date_validite').isNotEmpty ? DateTime.tryParse(m('date_validite')) : null,
          notes: m('notes'),
          sigPrestataire: sigElv, sigClient: sigAcq,
          villeSignature: ville,
        );
      } else if (type == 'contrat_sante') {
        final lignesRaw = (meta['lignes'] as List?) ?? const [];
        _pdfBytes = await contratSantePdfBytes(
          animal: _animal == null ? null : animalPdf, prestataire: _eleveur!,
          clientNom: m('acquereur_nom'),
          clientEmail: m('acquereur_email'),
          clientTel: m('acquereur_tel'),
          lignes: lignesRaw.map((l) => Map<String, dynamic>.from(l as Map)).toList(),
          totalTtc: (meta['total_ttc'] as num?)?.toDouble() ?? 0,
          datePrestation: m('date_prestation').isNotEmpty ? DateTime.tryParse(m('date_prestation')) : null,
          dateValidite: m('date_validite').isNotEmpty ? DateTime.tryParse(m('date_validite')) : null,
          notes: m('notes'),
          sigPrestataire: sigElv, sigClient: sigAcq,
          villeSignature: ville,
        );
      } else if (type == 'contrat_prestation_photo') {
        // Séance (rdv) + prestation : date, lieu, animaux, prix, acompte, délai.
        Map<String, dynamic>? rdv;
        Map<String, dynamic>? prest;
        final rdvId = _doc?['rdv_id']?.toString();
        if (rdvId != null && rdvId.isNotEmpty) {
          try {
            rdv = await _supa.from('rdv').select('date_heure, adresse_depart, animal_nom_manuel, prestation_id, client_email_manuel, client_telephone_manuel')
                .eq('id', rdvId).maybeSingle();
            final pid = rdv?['prestation_id']?.toString();
            if (pid != null && pid.isNotEmpty) {
              prest = await _supa.from('prestations_photographe').select('nom, prix, delai_livraison_jours, acompte_pourcentage').eq('id', pid).maybeSingle();
            }
          } catch (_) {}
        }
        var animaux = (rdv?['animal_nom_manuel']?.toString() ?? '').trim();
        if (animaux.isEmpty) animaux = (_animal?['nom']?.toString() ?? '').trim();
        final contact = [m('client_email'), rdv?['client_email_manuel']?.toString() ?? '', rdv?['client_telephone_manuel']?.toString() ?? '']
            .map((x) => x.trim()).where((x) => x.isNotEmpty).toSet().join(' · ');
        final adresse = (rdv?['adresse_depart']?.toString() ?? '').trim();
        _pdfBytes = await contratPhotoPdfBytes(
          photographe: _eleveur!,
          clientNom: m('client_nom'),
          clientContact: contact,
          animaux: animaux.replaceAll(' + ', ', '),
          dateShooting: DateTime.tryParse(rdv?['date_heure']?.toString() ?? m('date_shooting'))?.toLocal(),
          lieu: adresse.isNotEmpty ? adresse : m('lieu'),
          prestationNom: m('prestation_nom').isNotEmpty ? m('prestation_nom') : (prest?['nom']?.toString() ?? ''),
          prixTotal: double.tryParse(m('prix_total').replaceAll(',', '.')) ?? (prest?['prix'] as num?)?.toDouble() ?? 0,
          acomptePourcentage: int.tryParse(m('acompte_pourcentage')) ?? (prest?['acompte_pourcentage'] as num?)?.toInt() ?? 30,
          delaiLivraisonJours: (prest?['delai_livraison_jours'] as num?)?.toInt(),
          autorisationImages: m('autorisation_images'),
          notes: m('notes'),
          sigPhotographe: sigElv, sigClient: sigAcq,
          villeSignature: ville,
        );
      } else if (type == 'contrat_hebergement') {
        // Photographie du contrat (route /api/pension/contrat) ; séjour en repli
        // (lisible par la pension seulement).
        Map<String, dynamic>? entree;
        final entreeId = _doc?['pension_entree_id']?.toString();
        if (entreeId != null && entreeId.isNotEmpty) {
          try {
            entree = await _supa.from('pension_entrees')
                .select('animal_nom, espece, race, puce, proprietaire_nom, proprietaire_contact, date_entree, date_sortie_prevue')
                .eq('id', entreeId).maybeSingle();
          } catch (_) {}
        }
        String v(String metaKey, [String? entreeKey]) {
          final x = m(metaKey);
          return x.isNotEmpty ? x : (entree?[entreeKey ?? metaKey]?.toString() ?? '').trim();
        }
        double d(String k) => double.tryParse(m(k).replaceAll(',', '.')) ?? 0;
        // Contrat groupé (plusieurs animaux) : espèces déjà dans le nom.
        final groupe = (_doc?['metadata'] as Map?)?['entree_ids'] != null;
        final esp = groupe ? m('espece') : v('espece'), race = groupe ? m('race') : v('race');
        var animal = v('animal_nom');
        if (animal.isNotEmpty && esp.isNotEmpty) animal = '$animal ($esp${race.isNotEmpty ? ' — $race' : ''})';
        final contact = [m('client_tel'), m('client_email').isNotEmpty ? m('client_email') : (entree?['proprietaire_contact']?.toString() ?? '')]
            .map((x) => x.trim()).where((x) => x.isNotEmpty).toSet().join(' · ');
        _pdfBytes = await contratPensionPdfBytes(
          prestataire: _eleveur!,
          clientNom: v('client_nom', 'proprietaire_nom'),
          clientContact: contact,
          clientAdresse: m('client_adresse'),
          animal: animal,
          puce: v('puce'),
          logement: m('logement_nom'),
          dateEntree: DateTime.tryParse(v('date_entree')),
          dateSortie: DateTime.tryParse(v('date_sortie_prevue')),
          tarifNuit: d('tarif_nuit'),
          nbNuits: int.tryParse(m('nb_nuits')),
          reductionPct: d('reduction_pct'),
          prixTotal: d('prix_total'),
          arrhesPourcentage: d('arrhes_pourcentage').round(),
          arrhesMontant: d('arrhes_montant'),
          soldeMoment: m('solde_moment'),
          notes: m('notes'),
          sigPrestataire: sigElv, sigClient: sigAcq,
          villeSignature: ville,
        );
      } else if (type == 'contrat_prestation_toilettage') {
        // Séance (rdv) + prestation : date, lieu, animal, prix.
        Map<String, dynamic>? rdv;
        Map<String, dynamic>? prest;
        final rdvId = _doc?['rdv_id']?.toString();
        if (rdvId != null && rdvId.isNotEmpty) {
          try {
            rdv = await _supa.from('rdv').select('date_heure, adresse_depart, animal_nom_manuel, prestation_id, prix_calcule, client_email_manuel, client_telephone_manuel')
                .eq('id', rdvId).maybeSingle();
            final pid = rdv?['prestation_id']?.toString();
            if (pid != null && pid.isNotEmpty) {
              prest = await _supa.from('prestations_toilettage').select('nom, prix_base').eq('id', pid).maybeSingle();
            }
          } catch (_) {}
        }
        final esp = (_animal?['espece']?.toString() ?? '').trim();
        var animal = (_animal?['nom']?.toString() ?? '').trim();
        if (animal.isEmpty) animal = (rdv?['animal_nom_manuel']?.toString() ?? '').trim();
        if (animal.isNotEmpty && esp.isNotEmpty) animal = '$animal ($esp)';
        final contact = [m('client_email'), rdv?['client_email_manuel']?.toString() ?? '', rdv?['client_telephone_manuel']?.toString() ?? '']
            .map((x) => x.trim()).where((x) => x.isNotEmpty).toSet().join(' · ');
        // Coordonnées complètes, séance et animaux lus côté serveur (fiche du
        // client masquée selon le lecteur) — même source que le site.
        Map<String, dynamic> k = const {};
        try {
          final r = await http.get(Uri.parse('$kSiteBaseUrl/api/contracts/${_doc!['id']}/coordonnees-client'),
              headers: await siteApiHeaders());
          if (r.statusCode == 200) k = Map<String, dynamic>.from(jsonDecode(r.body) as Map);
        } catch (_) {}
        String ks(dynamic v) => (v ?? '').toString().trim();
        final kr = k['rdv'] is Map ? Map<String, dynamic>.from(k['rdv'] as Map) : const <String, dynamic>{};
        final kpro = k['pro'] is Map ? Map<String, dynamic>.from(k['pro'] as Map) : const <String, dynamic>{};
        final animauxK = [for (final a in (k['animaux'] as List?) ?? const []) if (a is Map) Map<String, dynamic>.from(a)];
        final prestataire = Map<String, dynamic>.from(_eleveur!);
        if (ks(prestataire['email']).isEmpty && ks(kpro['email']).isNotEmpty) prestataire['email'] = ks(kpro['email']);
        if (ks(prestataire['phone_number']).isEmpty && ks(prestataire['numero_elevage']).isEmpty && ks(kpro['tel']).isNotEmpty) {
          prestataire['phone_number'] = ks(kpro['tel']);
        }
        final adresseMeta = m('client_adresse');
        final adresseClient = adresseMeta.length >= ks(k['adresse']).length ? adresseMeta : ks(k['adresse']);
        var adresse = (rdv?['adresse_depart']?.toString() ?? '').trim();
        if (adresse.isEmpty) adresse = ks(kr['lieu']);
        final villePro = (_eleveur?['adress_elevage']?.toString() ?? '').trim();
        _pdfBytes = await contratToilettagePdfBytes(
          prestataire: prestataire,
          clientNom: m('client_nom').isNotEmpty ? m('client_nom') : ks(k['nom']),
          clientContact: contact,
          clientAdresse: adresseClient,
          clientTel: m('client_tel').isNotEmpty ? m('client_tel')
              : ks(k['tel']).isNotEmpty ? ks(k['tel']) : (rdv?['client_telephone_manuel']?.toString() ?? '').trim(),
          clientEmail: m('client_email').isNotEmpty ? m('client_email')
              : ks(k['email']).isNotEmpty ? ks(k['email']) : (rdv?['client_email_manuel']?.toString() ?? '').trim(),
          animal: animal,
          animaux: animauxK.isNotEmpty ? animauxK : (_animal != null && ks(_animal!['nom']).isNotEmpty ? [_animal!] : const []),
          datePrestation: DateTime.tryParse(rdv?['date_heure']?.toString() ?? (ks(kr['date_heure']).isNotEmpty ? ks(kr['date_heure']) : m('date_prestation')))?.toLocal(),
          lieu: adresse.isNotEmpty ? adresse : (m('lieu').isNotEmpty ? m('lieu') : (villePro.isNotEmpty ? 'Au salon — $villePro' : '')),
          prestationNom: m('prestation_nom').isNotEmpty ? m('prestation_nom')
              : (prest?['nom']?.toString() ?? '').isNotEmpty ? prest!['nom'].toString() : ks(kr['prestation_nom']),
          prixTotal: double.tryParse(m('prix_total').replaceAll(',', '.'))
              ?? (rdv?['prix_calcule'] as num?)?.toDouble() ?? (prest?['prix_base'] as num?)?.toDouble()
              ?? (kr['prix'] as num?)?.toDouble() ?? 0,
          notes: m('notes'),
          sigPrestataire: sigElv, sigClient: sigAcq,
          villeSignature: ville,
        );
      } else if (type == kTypeContratPro) {
        // Contrat chargé par le pro : son PDF + une page de signatures à la fin.
        final original = (_doc?['pdf_original_url'] ?? _doc?['url'])?.toString() ?? '';
        final res = await http.get(Uri.parse(await lienDocument(original, lienSecret: widget.token)));
        _pdfBytes = res.statusCode == 200
            ? await contratProSigne(res.bodyBytes, titre: _doc?['titre']?.toString() ?? 'Contrat',
                proNom: m('signataire_eleveur_nom'), clientNom: m('client_nom'),
                sigPro: sigElv, sigClient: sigAcq, signeLePro: m('signe_eleveur_le'), signeLeClient: m('signe_acquereur_le'))
            : null;
      } else {
        _pdfBytes = null; // autres types → carte récap
      }
    } catch (_) {
      _pdfBytes = null;
    }
    _pdfRev++;
  }

  // ── Rôle courant ──────────────────────────────────────────────────────────

  bool get _isEleveur {
    // Priorité au rôle d'acquéreur : un cogérant a les mêmes droits que le
    // gérant sur TOUS les contrats de l'élevage, mais si CE contrat précis
    // le désigne aussi comme acquéreur (ex. il achète lui-même un animal à
    // l'élevage qu'il co-gère), on ne doit jamais lui montrer les actions
    // réservées au vendeur (« Relancer l'acquéreur »…) sur sa propre
    // transaction — il reste "l'acquéreur" pour ce document-là.
    if (_isAcquereur) return false;
    if (widget.isCertificatEngagement) {
      return (_cert != null && _myUid == (_cert!['cedant_uid'] as String?)) || _isCogerantActif;
    }
    return (_doc != null && _myUid == (_doc!['uid_eleveur'] as String?)) || _isCogerantActif;
  }

  bool get _isAcquereur {
    if (widget.isCertificatEngagement) {
      if (_cert == null) return false;
      final acqEmail = (_cert!['acquereur_email'] as String?)?.toLowerCase();
      if (acqEmail != null && acqEmail.isNotEmpty && acqEmail == _myEmail) return true;
      return _myUid == (_cert!['acquereur_uid'] as String?);
    }
    if (_doc == null) return false;
    if (widget.isCession) {
      return _myUid == (_doc!['uid_acquereur'] as String?);
    }
    final meta = (_doc!['metadata'] as Map?) ?? {};
    final acqEmail = (meta['acquereur_email'] as String?)?.toLowerCase();
    if (acqEmail != null && acqEmail.isNotEmpty && acqEmail == _myEmail) return true;
    // Contrat de garde / prestation : le client est identifié par client_uid /
    // client_email dans les métadonnées (pas d'acquéreur au sens cession).
    final clientUid = meta['client_uid'] as String?;
    // Même compte que le pro (profils différents) : client seulement depuis
    // le profil client, jamais depuis le profil qui a émis le contrat.
    final clientPid = meta['client_profile_id']?.toString() ?? '';
    final actif = User_Info.activeProfileId;
    if (clientUid == _myUid && _myUid == _doc!['uid_eleveur']) {
      return clientPid.isNotEmpty && actif.isNotEmpty && actif == clientPid;
    }
    if (clientUid != null && clientUid.isNotEmpty && clientUid == _myUid) return true;
    final clientEmail = (meta['client_email'] as String?)?.toLowerCase();
    if (clientEmail != null && clientEmail.isNotEmpty && clientEmail == _myEmail) return true;
    if (_animal != null && _myUid == (_animal!['uid_acquereur'] as String?)) return true;
    return _myUid == (_doc!['uid_acquereur'] as String?);
  }

  /// Libellés des deux signataires selon le type de contrat (« éleveur /
  /// acquéreur » ne convient pas à une garde, une adoption, une saillie…).
  /// `vendeurDe` / `acquereurDe` : forme génitive (« Signature … »).
  /// `acquereurA` : forme datif (« Envoyer … »).
  /// `vendeurLabel` / `acquereurLabel` : nom court (étiquette de champ).
  ({String vendeurDe, String acquereurDe, String acquereurA, String vendeurLabel, String acquereurLabel})
      get _signerRoles {
    if (widget.isCertificatEngagement) {
      return (
        vendeurDe: 'du cédant', acquereurDe: 'du futur propriétaire', acquereurA: 'au futur propriétaire',
        vendeurLabel: 'Cédant', acquereurLabel: 'Futur propriétaire',
      );
    }
    switch (_doc?['type'] as String? ?? '') {
      case 'contrat_garde':
      case 'contrat_hebergement':
      case 'contrat_prestation':
      case 'contrat_prestation_photo':
      case 'contrat_prestation_toilettage':
      case 'contrat_prestation_marechal':
      case 'contrat_education':
      case 'contrat_sante':
      case kTypeContratPro:
        return (
          vendeurDe: 'du prestataire', acquereurDe: 'du client', acquereurA: 'au client',
          vendeurLabel: 'Prestataire', acquereurLabel: 'Client',
        );
      case 'contrat_adoption':
        return (
          vendeurDe: 'de l\'association', acquereurDe: 'de l\'adoptant·e', acquereurA: 'à l\'adoptant·e',
          vendeurLabel: 'Association', acquereurLabel: 'Adoptant·e',
        );
      case 'contrat_saillie':
        return (
          vendeurDe: 'du propriétaire de l\'étalon', acquereurDe: 'du propriétaire de la femelle',
          acquereurA: 'au propriétaire de la femelle',
          vendeurLabel: 'Propriétaire étalon', acquereurLabel: 'Propriétaire femelle',
        );
      default:
        return (
          vendeurDe: 'de l\'éleveur / vendeur', acquereurDe: 'de l\'acquéreur', acquereurA: 'à l\'acquéreur',
          vendeurLabel: 'Vendeur', acquereurLabel: 'Acquéreur',
        );
    }
  }

  /// « Modifier les informations » ouvre un formulaire de VENTE d'animal
  /// (TVA, acompte/tranches, médiateur, clauses « Transfert de propriété »…)
  /// — n'a de sens que pour un contrat de cession éleveur, jamais pour une
  /// prestation de service (garde/éducation/santé/toilettage…). On se base
  /// sur `_signerRoles` (même classification que les libellés Vendeur/
  /// Acquéreur) plutôt que de dupliquer la liste des types.
  bool get _isEleveurVenteContract => !widget.isCertificatEngagement && _signerRoles.vendeurLabel == 'Vendeur';

  // ── Signature — documents_animaux ─────────────────────────────────────────

  Future<void> _signerDocument(String role, String dataUrl) async {
    setState(() => _saving = true);
    try {
      // Client / acquéreur : signature enregistrée par le serveur (route du
      // site, comme /signer-contrat). Une écriture directe était refusée sans
      // erreur par la sécurité de la table pour un client de prestation
      // (metadata.client_uid) : notification partie, contrat resté « en
      // attente ». La route notifie elle-même le professionnel.
      if (role != 'eleveur') {
        final r = await http.post(Uri.parse('$kSiteBaseUrl/api/contracts/${_doc!['id']}/sign'),
            headers: await siteApiHeaders(), body: jsonEncode({'role': 'acquereur', 'signature': dataUrl}));
        Map<String, dynamic> j;
        try {
          j = jsonDecode(r.body) as Map<String, dynamic>;
        } on FormatException {
          j = {'error': 'Service momentanément indisponible (${r.statusCode}).'};
        }
        if (r.statusCode != 200) throw Exception(j['error'] ?? 'Signature impossible');
        _doc!['metadata'] = Map<String, dynamic>.from((j['metadata'] as Map?) ?? {});
        _doc!['statut'] = j['statut'];
        if (j['signe_le'] != null) _doc!['signe_le'] = j['signe_le'];
        await _buildPdf();
        if (mounted) {
          setState(() {});
          _snack(j['statut'] == 'signe' ? '✅ Contrat signé par les deux parties.' : '✍️ Signature enregistrée');
        }
        return;
      }
      // Relire la version en base pour ne pas écraser la signature de l'autre
      // partie si elle a signé entre-temps (métadonnées locales périmées).
      final fresh = await _supa.from('documents_animaux')
          .select('metadata').eq('id', _doc!['id']).maybeSingle();
      final meta = Map<String, dynamic>.from(
          (fresh?['metadata'] as Map?) ?? (_doc!['metadata'] as Map?) ?? {});
      final now = DateTime.now().toIso8601String();
      final sigField  = role == 'eleveur' ? 'signature_eleveur' : 'signature_acquereur';
      final dateField = role == 'eleveur' ? 'signe_eleveur_le'  : 'signe_acquereur_le';
      meta[sigField] = dataUrl;
      meta[dateField] = now;
      // Identité réelle du signataire, distincte du uid_eleveur du contrat —
      // un cogérant (elevage_cogerants) signe POUR le compte de l'élevage,
      // mais reste identifié comme lui-même dans l'audit (jamais anonymisé
      // en "le gérant"). Toujours renseigné, y compris quand c'est le gérant
      // lui-même qui signe, pour rester cohérent.
      if (role == 'eleveur') {
        meta['signataire_eleveur_uid'] = _myUid;
        meta['signataire_eleveur_nom'] = '${User_Info.firstname} ${User_Info.lastname}'.trim();
      }
      bool notBlank(dynamic v) => v != null && '$v'.trim().isNotEmpty;
      final hasElv = notBlank(meta['signature_eleveur']);
      final hasAcq = notBlank(meta['signature_acquereur']);
      final bothSigned = hasElv && hasAcq;
      final statut = bothSigned
          ? 'signe'
          : (hasElv || hasAcq) ? 'partiellement_signe' : 'en_attente';

      await _supa.from('documents_animaux').update({
        'metadata': meta,
        'statut': statut,
        if (bothSigned) 'signe_le': now,
      }).eq('id', _doc!['id']);

      _doc!['metadata'] = meta;
      _doc!['statut'] = statut;

      // Une cession/vente n'est plus JAMAIS finalisée automatiquement à la
      // signature, quel que soit l'ordre — l'éleveur doit confirmer
      // explicitement (bandeau « Confirmer la cession », fiche animal).
      // Les autres contrats (prestation, adoption...) restent finalisés dès
      // que les deux parties ont signé.
      final docType = _doc!['type'] as String? ?? '';
      final isCessionType = docType == 'contrat_vente' || docType == 'certificat_cession';
      final finalized = bothSigned && !isCessionType;
      if (bothSigned) {
        if (isCessionType) {
          await markCessionSigneePendingConfirmation(doc: _doc!);
        } else {
          await finalizeContratSigne(doc: _doc!, animal: _animal);
        }
      }
      await notifierContratSignature(
        doc: _doc!, role: role, bothSigned: bothSigned, finalized: finalized);

      await _buildPdf();
      if (mounted) {
        setState(() {});
        _snack(bothSigned
            ? (isCessionType
                ? '✅ Contrat signé — confirmez la cession pour finaliser le transfert.'
                : '✅ Contrat signé par les deux parties.')
            : '✍️ Signature enregistrée');
      }
    } catch (e) {
      _snack('Erreur : $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── Signature — récap cession ────────────────────────────────────────────

  Future<void> _signerCession(String dataUrl) async {
    setState(() => _saving = true);
    try {
      final now = DateTime.now().toIso8601String();
      await _supa.from('cessions').update({
        'signature_acquereur': dataUrl,
        'statut': 'signe_acquereur',
        'signed_acquereur_at': now,
      }).eq('id', _doc!['id']);
      _doc!['statut'] = 'signe_acquereur';
      _doc!['signature_acquereur'] = dataUrl;

      // Notifier l'éleveur
      final eleveurUid = _doc!['uid_eleveur'] as String?;
      if (eleveurUid != null) {
        final prof = await _supa.from('user_profiles_complet')
            .select('id').eq('uid', eleveurUid).eq('profile_type', 'eleveur').maybeSingle();
        await _supa.from('notifications').insert({
          'uid': eleveurUid,
          'type': 'cession_signee_acquereur',
          'title': '✍️ ${_doc!['nom_acquereur'] ?? 'L\'acquéreur'} a signé — ${_animal?['nom'] ?? 'Animal'}',
          'body': 'L\'acquéreur a signé le récap de cession. Vous pouvez maintenant confirmer le transfert.',
          if (prof?['id'] != null) 'profile_id': prof!['id'],
          'data': {'animalId': _doc!['animal_id'], 'token': _doc!['token']},
          'read': false,
        });
      }
      if (mounted) { setState(() {}); _snack('✅ Signature enregistrée'); }
    } catch (e) {
      _snack('Erreur : $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── Certificat d'engagement ──────────────────────────────────────────────

  // Particulier qui re-cède / confie son animal : profil 'particulier'.
  String get _certProfileType {
    final src = _cert?['profil_source'] as String?;
    return src == 'association' || src == 'particulier' ? src! : 'eleveur';
  }

  DateTime? get _certDelaiLimite {
    final v = _cert?['date_limite_signature'];
    return v == null ? null : DateTime.tryParse('$v')?.toLocal();
  }

  bool get _certDelaiEcoule {
    final l = _certDelaiLimite;
    return l == null || !DateTime.now().isBefore(l);
  }

  /// Génère le PDF signé, l'archive (bucket `media`) avec son empreinte SHA-256.
  Future<String?> _archiverCertificat() async {
    try {
      final bytes = await certificatEngagementPdfBytes(
        cert: _cert!, eleveur: _eleveur!,
        sigAcheteur: _cert!['signature_acquereur'] as String?,
      );
      final cedantUid = _cert!['cedant_uid'] as String? ?? 'inconnu';
      final path = 'certificats/$cedantUid/${_cert!['id']}.pdf';
      await _supa.storage.from('media').uploadBinary(
        path, bytes,
        fileOptions: const FileOptions(contentType: 'application/pdf', upsert: true),
      );
      final url = _supa.storage.from('media').getPublicUrl(path);
      await _supa.from('certificats_engagement').update({
        'pdf_url': url,
        'pdf_hash': sha256.convert(bytes).toString(),
      }).eq('id', _cert!['id']);
      _cert!['pdf_url'] = url;
      return url;
    } catch (_) {
      return null;
    }
  }

  Future<void> _signerCertificatEngagement(String dataUrl, String nom) async {
    // Loi 2021-1539 : le délai de 7 jours court APRÈS la signature du
    // certificat (la cession ne peut intervenir qu'ensuite) — la signature
    // elle-même n'est pas différée. Contrôle du délai : à la cession.
    setState(() => _saving = true);
    try {
      final now = DateTime.now().toIso8601String();
      await _supa.from('certificats_engagement').update({
        'signature_acquereur': dataUrl,
        'signataire_nom': nom.trim().isEmpty ? null : nom.trim(),
        'signe_le': now,
        'date_signature_acquereur': now,
        'statut': 'signe',
      }).eq('token_signature', _cert!['token_signature']);
      _cert!['signature_acquereur'] = dataUrl;
      _cert!['signataire_nom'] = nom.trim();
      _cert!['statut'] = 'signe';
      _cert!['date_signature_acquereur'] = now;

      await _archiverCertificat();

      // Notifier le cédant.
      final cedantUid = _cert!['cedant_uid'] as String?;
      if (cedantUid != null) {
        // Notif sur le profil émetteur (association / élevage), pas is_main.
        final prof = await _supa.from('user_profiles_complet')
            .select('id').eq('uid', cedantUid).eq('profile_type', _certProfileType).maybeSingle()
          ?? await _supa.from('user_profiles_complet')
            .select('id').eq('uid', cedantUid).eq('is_main', true).maybeSingle();
        final who = (nom.trim().isNotEmpty ? nom.trim()
            : '${_cert!['acquereur_prenom'] ?? ''} ${_cert!['acquereur_nom'] ?? ''}'.trim());
        await _supa.from('notifications').insert({
          'uid': cedantUid,
          'type': 'certificat_signe',
          'title': '✅ Certificat d\'engagement signé — ${_cert!['nom_animal'] ?? 'Animal'}',
          'body': '${who.isEmpty ? 'L\'acquéreur' : who} a signé le certificat d\'engagement.',
          if (prof?['id'] != null) 'profile_id': prof!['id'],
          'data': {
            'token': _cert!['token_signature'],
            'url': '$kSiteBaseUrl/certificat/${_cert!['token_signature']}',
          },
          'read': false,
        });
      }

      await _buildPdf();
      if (mounted) { setState(() {}); _snack('✅ Certificat signé'); }
    } catch (e) {
      _snack('Erreur : $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Transmet le certificat au futur propriétaire : notif in-app si compte
  /// PetsMatch + e-mail. Calqué sur `_envoyerAcquereur`.
  /// Client sans l'appli (ou e-mail non reçu) : partager soi-même le lien de
  /// signature par SMS / WhatsApp / e-mail.
  Widget _boutonPartagerLien(String? url, String sujet) {
    if (url == null) return const SizedBox.shrink();
    return SizedBox(
      width: double.infinity,
      child: TextButton.icon(
        onPressed: () => Share.share('$sujet\n$url', subject: sujet),
        icon: const Icon(Icons.share_outlined, size: 16),
        label: const Text('Partager le lien de signature (SMS, WhatsApp…)',
            style: TextStyle(fontSize: 12, fontFamily: 'Galey', fontWeight: FontWeight.w600)),
        style: TextButton.styleFrom(foregroundColor: _teal),
      ),
    );
  }

  Future<void> _envoyerCertificatEngagement() async {
    setState(() => _saving = true);
    try {
      final token = _cert!['token_signature'] as String?;
      final url = token != null ? '$kSiteBaseUrl/certificat/$token' : null;
      final email = (_cert!['acquereur_email'] as String?)?.trim();
      final animalNom = _cert!['nom_animal'] as String? ?? 'Animal';

      // Résoudre l'uid de l'acquéreur si absent.
      var acqUid = _cert!['acquereur_uid'] as String?;
      if ((acqUid == null || acqUid.isEmpty) && email != null && email.isNotEmpty) {
        final u = await trouverUtilisateurParEmail(email.toLowerCase());
        acqUid = u?['uid'] as String?;
        if (acqUid != null) {
          await _supa.from('certificats_engagement')
              .update({'acquereur_uid': acqUid}).eq('id', _cert!['id']);
          _cert!['acquereur_uid'] = acqUid;
        }
      }

      if (acqUid != null && acqUid.isNotEmpty) {
        final destPid = await _destinataireProfileId(acqUid, const {});
        await _supa.from('notifications').insert({
          'uid': acqUid,
          'type': 'certificat_a_signer',
          'title': '📋 Certificat d\'engagement à signer — $animalNom',
          'body': 'Le cédant vous transmet le certificat d\'engagement et de connaissance à lire et signer.',
          if (destPid != null) 'profile_id': destPid,
          'data': {
            if (token != null) 'token': token,
            if (url != null) 'url': url,
          },
          'read': false,
        });
      }

      if (email != null && email.isNotEmpty) {
        try {
          await http.post(
            Uri.parse('$kSiteBaseUrl/api/certificat/notify-email'),
            headers: await siteApiHeaders(),
            body: jsonEncode({
              'email': email,
              'animal_nom': animalNom,
              'signing_url': url ?? '',
            }),
          );
        } catch (_) {}
      }

      if (mounted) {
        _snack(acqUid != null && acqUid.isNotEmpty
            ? '📤 Certificat transmis (notification + e-mail)'
            : email != null && email.isNotEmpty
                ? '📧 Certificat envoyé par e-mail'
                : 'Aucun e-mail renseigné pour l\'acquéreur');
      }
    } catch (e) {
      _snack('Erreur : $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  /// Profil du destinataire (acquéreur / client) pour scoper la notification.
  /// Multi-profil : `is_main` renvoie souvent le profil éleveur/pro d'un compte
  /// — un contrat de vente/garde/certificat s'adresse au profil PARTICULIER.
  /// Priorité : profil enregistré sur le doc (metadata) → profil particulier →
  /// is_main en dernier recours.
  Future<String?> _destinataireProfileId(String uid, Map<String, dynamic> meta) async {
    final recorded = (meta['client_profile_id'] ?? meta['acquereur_profile_id']) as String?;
    if (recorded != null && recorded.isNotEmpty) return recorded;
    try {
      final part = await _supa.from('user_profiles_complet')
          .select('id').eq('uid', uid).eq('profile_type', 'particulier')
          .order('is_main', ascending: false).limit(1).maybeSingle();
      if (part?['id'] != null) return part!['id'] as String;
    } catch (_) {}
    try {
      final main = await _supa.from('user_profiles_complet')
          .select('id').eq('uid', uid).eq('is_main', true).maybeSingle();
      return main?['id'] as String?;
    } catch (_) {}
    return null;
  }

  /// Envoie (ou renvoie) le contrat à l'acquéreur : notification in-app + lien.
  Future<void> _envoyerAcquereur() async {
    setState(() => _saving = true);
    try {
      final meta = (_doc!['metadata'] as Map?)?.cast<String, dynamic>() ?? {};
      final token = _doc!['token'] as String?;
      final url = token != null ? '$kSiteBaseUrl/signer-contrat/$token' : null;

      // Résoudre l'uid de l'acquéreur (contrat de garde : client_uid)
      var acqUid = (meta['acquereur_uid'] as String?)
          ?? (_doc!['uid_acquereur'] as String?)
          ?? (meta['client_uid'] as String?);
      final email = ((meta['acquereur_email'] ?? meta['client_email']) as String?)?.trim();
      if ((acqUid == null || acqUid.isEmpty) && email != null && email.isNotEmpty) {
        final u = await trouverUtilisateurParEmail(email);
        acqUid = u?['uid'] as String?;
        if (acqUid != null) {
          meta['acquereur_uid'] = acqUid;
          await _supa.from('documents_animaux')
              .update({'metadata': meta, 'uid_acquereur': acqUid}).eq('id', _doc!['id']);
          _doc!['metadata'] = meta;
        }
      }

      if ((_doc!['statut'] as String?) == 'brouillon') {
        await _supa.from('documents_animaux').update({'statut': 'en_attente'}).eq('id', _doc!['id']);
        _doc!['statut'] = 'en_attente';
      }

      if (acqUid != null && acqUid.isNotEmpty) {
        final destPid = await _destinataireProfileId(acqUid, meta);
        final docType = (_doc!['type'] as String?) ?? '';
        final isPresta = docType == 'contrat_garde' || docType == 'contrat_pension'
            || docType == 'contrat_education' || docType == 'contrat_photographe'
            || docType == 'contrat_sante';
        final emetteur = isPresta ? 'Votre prestataire' : 'L\'éleveur';
        final titreDoc = (_doc!['titre'] as String?)?.trim();
        final animalPart = _animal?['nom'] != null
            ? ' — ${_animal!['nom']}'
            : (meta['animal_nom'] != null ? ' — ${meta['animal_nom']}' : '');
        await _supa.from('notifications').insert({
          'uid': acqUid,
          'type': 'contrat_signe_eleveur',
          'title': isPresta && (titreDoc?.isNotEmpty ?? false)
              ? '📄 $titreDoc'
              : '📄 Contrat à signer$animalPart',
          'body': '$emetteur vous a transmis ${titreDoc?.isNotEmpty == true ? titreDoc : 'un contrat'} — vérifiez et signez.',
          if (destPid != null) 'profile_id': destPid,
          'data': {
            if (token != null) 'token': token,
            'documentId': _doc!['id'],
            if (url != null) 'url': url,
            if (url != null) 'signingUrl': url,
          },
          'read': false,
        });
      }

      if (email != null && email.isNotEmpty) {
        try {
          await http.post(
            Uri.parse('$kSiteBaseUrl/api/contrat/notify-email'),
            headers: await siteApiHeaders(),
            body: '{"email":"$email","signing_url":"${url ?? ''}","titre":"${_doc!['titre'] ?? 'Contrat'}"}',
          );
        } catch (_) {}
      }

      if (mounted) {
        setState(() {});
        if (url != null) {
          await Clipboard.setData(ClipboardData(text: url));
          _snack(acqUid != null
              ? '📤 Envoyé ${_signerRoles.acquereurA} — lien copié'
              : '🔗 Lien copié (${_signerRoles.acquereurDe} non inscrit·e)');
        } else {
          _snack('📤 Contrat transmis');
        }
      }
    } catch (e) {
      _snack('Erreur : $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Contrat signé envoyé au client (pièce jointe), compte PetsMatch ou non.
  Future<void> _envoyerPdfSigne() async {
    final bytes = _pdfBytes;
    if (bytes == null) return;
    final meta = (_doc?['metadata'] as Map?) ?? const {};
    String v(Object? x) => (x?.toString() ?? '').trim();
    final email = v(meta['client_email']).isNotEmpty ? v(meta['client_email']) : v(meta['acquereur_email']);
    final nom = v(meta['client_nom']).isNotEmpty ? v(meta['client_nom']) : v(meta['acquereur_nom']);
    final titre = v(_doc?['titre']).isEmpty ? 'Contrat' : v(_doc?['titre']);
    await envoyerDocumentsParEmail(
      context,
      pieces: [(type: 'contrat', nomFichier: '${titre.replaceAll(RegExp(r'[^A-Za-z0-9À-ÿ -]+'), '-')}.pdf', bytes: bytes)],
      animalNom: v(meta['animal_nom']),
      expediteur: User_Info.nameElevage,
      emailParDefaut: email.isEmpty ? null : email,
      destinataireNom: nom.isEmpty ? null : nom,
      animalId: v(_doc?['animal_id']).isEmpty ? null : v(_doc?['animal_id']),
    );
  }

  Future<void> _supprimerDocument() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Supprimer ce contrat ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 15)),
        content: const Text('Le document sera définitivement supprimé pour les deux parties.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler', style: TextStyle(color: Colors.grey))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Supprimer', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _supa.from('documents_animaux').delete().eq('id', _doc!['id']);
      if (mounted) { Navigator.pop(context); _snack('Contrat supprimé'); }
    } catch (e) {
      _snack('Erreur : $e');
    }
  }

  Future<void> _ouvrirWeb() async {
    final String? token;
    final String path;
    if (widget.isCertificatEngagement) {
      token = _cert?['token_signature'] as String?;
      path = 'certificat';
    } else {
      token = _doc?['token'] as String?;
      path = widget.isCession ? 'signer-cession' : 'signer-contrat';
    }
    if (token == null) return;
    final url = Uri.parse('$kSiteBaseUrl/$path/$token');
    if (await canLaunchUrl(url)) {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6F7F9),
      appBar: AppBar(
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        title: Text(
            widget.isCession
                ? 'Cession — signature'
                : widget.isCertificatEngagement
                    ? 'Certificat d\'engagement'
                    : 'Contrat — signature',
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        actions: [
          if (!widget.isCession && !widget.isCertificatEngagement && !_loading
              && _error == null && _isEleveur
              // Contrat signé, même en partie : conservé (preuve de l'accord).
              && !const {'signe', 'partiellement_signe'}.contains(_doc?['statut'] as String?))
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 20),
              tooltip: 'Supprimer ce contrat',
              onPressed: _supprimerDocument,
            ),
          // Contrat signé : PDF au client par e-mail (avec ou sans compte).
          if (!widget.isCession && !widget.isCertificatEngagement && !_loading && _error == null && _isEleveur
              && _doc?['statut'] == 'signe' && _pdfBytes != null)
            IconButton(
              icon: const Icon(Icons.forward_to_inbox_outlined, size: 20),
              tooltip: 'Envoyer le PDF signé par e-mail',
              onPressed: _envoyerPdfSigne,
            ),
          if (_doc?['token'] != null || _cert?['token_signature'] != null)
            IconButton(
              icon: const Icon(Icons.open_in_new, size: 20),
              tooltip: 'Ouvrir sur le web',
              onPressed: _ouvrirWeb,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _teal))
          : _error != null
              ? _errorView()
              : widget.isCession
                  ? _cessionView()
                  : widget.isCertificatEngagement
                      ? _certificatView()
                      : _documentView(),
    );
  }

  // ── Certificat d'engagement ──────────────────────────────────────────────

  Widget _certificatView() {
    final statut = _cert?['statut'] as String? ?? 'envoye';
    final sig = _cert?['signature_acquereur'] as String?;
    final isSigned = statut == 'signe' || sig != null;
    final acqNom = '${_cert?['acquereur_prenom'] ?? ''} ${_cert?['acquereur_nom'] ?? ''}'.trim();
    final limite = _certDelaiLimite;
    // La signature n'est plus différée (cf. _signerCertificatEngagement).
    const delaiBloque = false;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        if (_pdfBytes != null) _pdfCard() else _recapCard(),

        // Vue cédant : transmettre au futur propriétaire.
        if (_isEleveur && !isSigned) ...[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _saving ? null : _envoyerCertificatEngagement,
              icon: const Icon(Icons.send_outlined, size: 16),
              label: Text(
                statut == 'envoye'
                    ? 'Envoyer au futur propriétaire'
                    : 'Relancer le futur propriétaire',
                style: const TextStyle(fontSize: 12, fontFamily: 'Galey', fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: _teal, side: const BorderSide(color: _teal),
                minimumSize: const Size(0, 42),
              ),
            ),
          ),
          const SizedBox(height: 6),
          _boutonPartagerLien(
            _cert?['token_signature'] == null ? null : '$kSiteBaseUrl/certificat/${_cert!['token_signature']}',
            'Certificat d\'engagement à lire et signer — ${_cert?['nom_animal'] ?? 'Animal'}',
          ),
          const SizedBox(height: 4),
          Text(
            'Le futur propriétaire reçoit une notification dans l\'appli (s\'il a un '
            'compte PetsMatch) et un e-mail avec le lien de signature.',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
          ),
        ],

        // Vue acquéreur : lire + signer.
        if (delaiBloque && _isAcquereur) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0x33FFB300)),
            ),
            child: Text(
              'Délai de réflexion légal — signature possible à partir du '
              '${DateFormat('dd/MM/yyyy').format(limite!)}. Aucune somme ne peut '
              'être perçue avant cette date.',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFF8A6D3B), height: 1.5),
            ),
          ),
        ],

        // Acquéreur sur son appareil, OU cédant qui fait signer l'acquéreur en
        // sa présence sur cet appareil (comme les contrats).
        if (!isSigned && (_isAcquereur || _isEleveur) && !delaiBloque) ...[
          if (!_isAcquereur) ...[
            const SizedBox(height: 14),
            const Text("Faire signer l'acquéreur sur cet appareil",
                style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13, color: _dark)),
            const SizedBox(height: 2),
            Text('À faire en présence du futur propriétaire. La cession pourra intervenir 7 jours après la signature.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 11, color: Colors.grey.shade600)),
          ],
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF8E1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0x33FFB300)),
            ),
            child: const Text(
              'En signant, je certifie avoir lu ce certificat et je m\'engage à '
              'respecter les besoins de l\'animal.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFF8A6D3B), height: 1.5),
            ),
          ),
          const SizedBox(height: 14),
          Text(_isAcquereur ? 'Votre signature' : "Signature de l'acquéreur",
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 15, color: _dark)),
          const SizedBox(height: 6),
          _CertNomField(
            initial: acqNom,
            onSign: (nom, d) => _signerCertificatEngagement(d, nom),
            saving: _saving,
          ),
        ],

        if (isSigned) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _green.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '✅ Certificat signé'
              '${_cert?['date_signature_acquereur'] != null ? ' le ${DateFormat('dd/MM/yyyy').format(DateTime.parse('${_cert!['date_signature_acquereur']}').toLocal())}' : ''}.',
              style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFF2E5A1E)),
            ),
          ),
          if (_pdfBytes != null) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => Printing.sharePdf(
                  bytes: _pdfBytes!, filename: 'certificat-engagement.pdf'),
              icon: const Icon(Icons.ios_share, size: 16),
              label: const Text('Partager / Imprimer'),
              style: OutlinedButton.styleFrom(
                foregroundColor: _teal,
                minimumSize: const Size(double.infinity, 44),
                side: const BorderSide(color: _teal),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _errorView() => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('❌', style: TextStyle(fontSize: 36)),
            const SizedBox(height: 12),
            Text(_error!, textAlign: TextAlign.center,
                style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: _dark)),
          ]),
        ),
      );

  // ── Document ──────────────────────────────────────────────────────────────

  Widget _documentView() {
    final statut = _doc?['statut'] as String? ?? 'en_attente';
    final type = _doc?['type'] as String? ?? '';
    final isFacture = type == 'facture';
    final meta = (_doc?['metadata'] as Map?) ?? {};
    final sigElv = meta['signature_eleveur'] as String?;
    final sigAcq = meta['signature_acquereur'] as String?;
    final isFinal = statut == 'signe' || statut == 'annule' || statut == 'refuse' || statut == 'expire';
    // Modifiable uniquement tant que rien n'est transmis / signé.
    final canEdit = _isEleveur && !isFacture && statut == 'brouillon'
        && sigElv == null && sigAcq == null;

    return Column(children: [
      _statutBanner(statut),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            if (_importedPdfUrl != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _teal.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(children: [
                  const Icon(Icons.attach_file, size: 14, color: _teal),
                  const SizedBox(width: 6),
                  const Expanded(child: Text('Contrat importé (PDF)',
                      style: TextStyle(fontSize: 11, color: _teal, fontWeight: FontWeight.w600))),
                  if (canEdit)
                    TextButton(
                      onPressed: _uploading ? null : _retirerImport,
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 28)),
                      child: const Text('Utiliser celui de l\'appli', style: TextStyle(fontSize: 11)),
                    ),
                ]),
              ),
              const SizedBox(height: 8),
            ],

            // Corps du contrat
            if (_pdfBytes != null)
              _pdfCard()
            else if (_importedPdfUrl != null)
              _pdfIndispo()
            else
              _recapCard(),

            if (canEdit) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 12, children: [
                if (_importedPdfUrl == null && _isEleveurVenteContract)
                  TextButton.icon(
                    onPressed: () { _editerInfos(); },
                    icon: const Icon(Icons.edit_outlined, size: 15),
                    label: const Text('Modifier les informations', style: TextStyle(fontSize: 12)),
                    style: TextButton.styleFrom(foregroundColor: _teal, padding: EdgeInsets.zero),
                  ),
                TextButton.icon(
                  onPressed: _uploading ? null : _importerPdf,
                  icon: _uploading
                      ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.upload_file_outlined, size: 15),
                  label: Text(_importedPdfUrl == null ? 'Importer mon PDF' : 'Remplacer le PDF', style: const TextStyle(fontSize: 12)),
                  style: TextButton.styleFrom(foregroundColor: _teal, padding: EdgeInsets.zero),
                ),
              ]),
            ] else if (_isEleveur && !isFacture) ...[
              const SizedBox(height: 6),
              Text(
                statut == 'brouillon'
                    ? 'Signé — non modifiable.'
                    : 'Transmis au client — non modifiable.',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade500, fontStyle: FontStyle.italic),
              ),
            ],

            // Envoyer / relancer l'acquéreur (contrat non finalisé)
            if (_isEleveur && !isFacture && !isFinal && sigAcq == null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _saving ? null : _envoyerAcquereur,
                  icon: const Icon(Icons.send_outlined, size: 16),
                  label: Text(
                    '${statut == 'brouillon' ? 'Envoyer' : 'Relancer'} ${_signerRoles.acquereurA}',
                    style: const TextStyle(fontSize: 12, fontFamily: 'Galey', fontWeight: FontWeight.w600),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _teal, side: const BorderSide(color: _teal),
                    minimumSize: const Size(0, 42),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              _boutonPartagerLien(
                _doc?['token'] == null ? null : '$kSiteBaseUrl/signer-contrat/${_doc!['token']}',
                '${_doc?['titre'] ?? 'Contrat'} — à lire et signer',
              ),
            ],

            if (!isFacture) ...[
              const SizedBox(height: 16),
              const Text('Signatures',
                  style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 15, color: _dark)),
              const SizedBox(height: 10),
              _sigZone(
                label: 'Signature ${_signerRoles.vendeurDe}',
                existing: sigElv,
                canSign: !isFinal && _isEleveur && sigElv == null,
                signedAt: meta['signe_eleveur_le'] as String?,
                onSign: (d) => _signerDocument('eleveur', d),
                signaturePro: _signatureProAuto,
                signataireNom: (meta['signataire_eleveur_uid'] != null &&
                        meta['signataire_eleveur_uid'] != _doc?['uid_eleveur'])
                    ? meta['signataire_eleveur_nom'] as String?
                    : null,
              ),
              const SizedBox(height: 12),
              _sigZone(
                label: 'Signature ${_signerRoles.acquereurDe}',
                existing: sigAcq,
                canSign: !isFinal && _isAcquereur && sigAcq == null,
                signedAt: meta['signe_acquereur_le'] as String?,
                onSign: (d) => _signerDocument('acquereur', d),
              ),
            ],

            if ((isFinal || isFacture) && _pdfBytes != null) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => Printing.sharePdf(
                    bytes: _pdfBytes!, filename: isFacture ? 'facture.pdf' : 'contrat.pdf'),
                icon: const Icon(Icons.ios_share, size: 16),
                label: const Text('Partager / Imprimer'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _teal,
                  minimumSize: const Size(double.infinity, 44),
                  side: const BorderSide(color: _teal),
                ),
              ),
            ],
          ],
        ),
      ),
    ]);
  }

  // ── Cession ───────────────────────────────────────────────────────────────

  Widget _cessionView() {
    final statut = _doc?['statut'] as String? ?? '';
    final hasSigned = statut == 'signe_acquereur' || statut == 'confirme';
    final sig = _doc?['signature_acquereur'] as String?;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        _recapCard(),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF8E1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0x33FFB300)),
          ),
          child: const Text(
            'En signant, vous confirmez :\n'
            '• avoir lu et accepté les conditions de cession\n'
            '• prendre la responsabilité de l\'animal dès la remise\n'
            '• avoir été informé des conditions légales de détention\n'
            '• disposer des moyens d\'assurer son bien-être',
            style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFF8A6D3B), height: 1.5),
          ),
        ),
        const SizedBox(height: 14),
        const Text('Votre signature',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 15, color: _dark)),
        const SizedBox(height: 10),
        _sigZone(
          label: _doc?['nom_acquereur'] as String? ?? 'Acquéreur',
          existing: sig,
          canSign: !hasSigned && _isAcquereur && sig == null,
          signedAt: _doc?['signed_acquereur_at'] as String?,
          onSign: _signerCession,
        ),
        if (hasSigned) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _green.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text('✅ Signature enregistrée — en attente de confirmation par le vendeur.',
                style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Color(0xFF2E5A1E))),
          ),
        ],
      ],
    );
  }

  // ── Widgets partagés ─────────────────────────────────────────────────────

  Widget _statutBanner(String statut) {
    final (label, color) = switch (statut) {
      'signe'                => ('✅ Contrat signé par les deux parties', _green),
      'partiellement_signe'  => ('✍️ Une signature reçue — en attente de la seconde', const Color(0xFF2563EB)),
      'refuse'               => ('❌ Contrat refusé', Colors.red),
      'annule'               => ('🚫 Contrat annulé', Colors.grey),
      'expire'               => ('⏰ Contrat expiré', Colors.orange),
      _                      => ('⏳ En attente des signatures', const Color(0xFFB45309)),
    };
    return Container(
      width: double.infinity,
      color: color,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      child: Text(label, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 12)),
    );
  }

  Widget _recapCard() {
    final meta = (_doc?['metadata'] as Map?) ?? {};
    final a = _animal ?? {};
    final elvNom = (_eleveur?['name_elevage'] as String?) ?? (_eleveur?['nom'] as String?) ??
        '${_eleveur?['firstname'] ?? ''} ${_eleveur?['lastname'] ?? ''}'.trim();
    final acqNom = widget.isCession
        ? (_doc?['nom_acquereur'] as String? ?? '—')
        : (meta['acquereur_nom'] as String? ?? '—');
    final prix = widget.isCession
        ? (_doc?['prix'] as num?)?.toString()
        : (meta['prix'] as String?);
    final dateStr = widget.isCession
        ? (_doc?['date_cession'] as String?)
        : (meta['date_cession'] as String?);
    final dn = a['date_naissance'] != null
        ? DateFormat('dd/MM/yyyy').format(DateTime.tryParse('${a['date_naissance']}') ?? DateTime.now())
        : null;

    Widget row(String k, String? v) => (v == null || v.isEmpty)
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 96, child: Text(k, style: TextStyle(fontSize: 11, color: Colors.grey.shade600))),
              Expanded(child: Text(v, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _dark))),
            ]),
          );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text((_doc?['titre'] as String?) ?? 'Récapitulatif',
            style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 14, color: _dark)),
        const SizedBox(height: 10),
        row('Animal', a['nom'] as String?),
        row('Espèce', a['espece'] as String?),
        row('Race', a['race'] as String?),
        row('Né le', dn),
        row('Puce', a['identification'] as String?),
        row(_signerRoles.vendeurLabel, elvNom.isEmpty ? null : elvNom),
        row(_signerRoles.acquereurLabel, acqNom),
        row('Prix', prix == null || prix.isEmpty || prix == '0' ? 'Gratuit' : '$prix €'),
        row('Date', dateStr != null && dateStr.isNotEmpty
            ? DateFormat('dd/MM/yyyy').format(DateTime.tryParse(dateStr) ?? DateTime.now())
            : null),
        // Devis d'éducation : détail des prestations
        if (meta['lignes'] is List && (meta['lignes'] as List).isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('Détail de la prestation',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 12, color: _dark)),
          const SizedBox(height: 4),
          ...(meta['lignes'] as List).map((l) {
            final m = (l as Map);
            final q = m['quantite'];
            final pu = m['prix_unitaire'];
            final tot = m['total'];
            return Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Text(
                    '${m['description'] ?? ''}${(q != null && q != 1) ? '  ×$q' : ''}'
                    '${pu != null ? '  (${(pu as num).toStringAsFixed(2)} €)' : ''}',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 12, color: _dark),
                  ),
                ),
                if (tot != null)
                  Text('${(tot as num).toStringAsFixed(2)} €',
                      style: const TextStyle(
                          fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w600, color: _dark)),
              ]),
            );
          }),
          if (meta['total_ttc'] != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const Text('Total TTC',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700, color: _dark)),
                Text('${(meta['total_ttc'] as num).toStringAsFixed(2)} €',
                    style: const TextStyle(fontFamily: 'Galey', fontSize: 12, fontWeight: FontWeight.w700, color: _teal)),
              ]),
            ),
          const SizedBox(height: 4),
        ],
        if ((meta['notes'] as String?)?.isNotEmpty == true) row('Notes', meta['notes'] as String?),
        if (widget.isCession && _doc?['sterilisation_requise'] == true)
          row('Stérilisation', 'Requise avant le '
              '${_doc?['sterilisation_echeance'] != null ? DateFormat('dd/MM/yyyy').format(DateTime.parse('${_doc!['sterilisation_echeance']}')) : "l'âge fixé"}'),
        if (_pdfBytes == null && !widget.isCession && _doc?['token'] != null) ...[
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: _ouvrirWeb,
            icon: const Icon(Icons.open_in_new, size: 15),
            label: const Text('Voir la version complète (web)', style: TextStyle(fontSize: 12)),
            style: TextButton.styleFrom(foregroundColor: _teal, padding: EdgeInsets.zero),
          ),
        ],
      ]),
    );
  }

  /// Pet-sitter : contrat de garde signé avec sa signature enregistrée
  /// (signatures_pro, comme les comptes rendus du vétérinaire) ; la première
  /// fois, il la dessine et elle est gardée pour les suivants.
  bool get _signatureProAuto {
    final t = _doc?['type']?.toString() ?? '';
    return (t == 'contrat_garde' || t.startsWith('contrat_prestation'))
        && _myUid.isNotEmpty && _myUid == _doc?['uid_eleveur'];
  }
  String? _maSignature;
  bool _maSignatureLue = false;

  Future<void> _lireMaSignature() async {
    if (_maSignatureLue || !_signatureProAuto) return;
    _maSignatureLue = true;
    final s = await maSignaturePro();
    if (mounted && s != null) setState(() => _maSignature = s);
  }

  Future<void> _signerAvecSignaturePro(Future<void> Function(String) onSign) async {
    var sig = _maSignature ?? await maSignaturePro();
    if (sig == null && mounted) sig = await signerEtEnregistrer(context);
    if (sig == null) return;
    _maSignature = sig;
    await onSign(sig);
  }

  Future<void> _ouvrirSignatureFullScreen(String label, Future<void> Function(String) onSign) async {
    final dataUrl = await Navigator.push<String?>(context, MaterialPageRoute(
      builder: (_) => SignatureFullScreen(titre: label),
    ));
    if (dataUrl != null && dataUrl.isNotEmpty) await onSign(dataUrl);
  }

  Widget _sigZone({
    required String label,
    required String? existing,
    required bool canSign,
    required String? signedAt,
    required Future<void> Function(String) onSign,
    String? signataireNom,
    bool signaturePro = false,
  }) {
    final signed = existing != null;
    if (signaturePro && canSign && !signed) _lireMaSignature();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: signed ? _green.withValues(alpha: 0.4) : Colors.grey.shade200),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label,
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 12, color: _dark))),
          if (signed)
            Text(signedAt != null
                ? '✅ ${DateFormat('dd/MM/yyyy').format(DateTime.tryParse(signedAt) ?? DateTime.now())}'
                : '✅ Signé', style: const TextStyle(fontSize: 11, color: _green, fontWeight: FontWeight.w600)),
        ]),
        if (signed && signataireNom != null && signataireNom.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text('Signé par $signataireNom pour le compte de l\'élevage',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontStyle: FontStyle.italic)),
          ),
        const SizedBox(height: 8),
        if (signed)
          SignatureView(existing)
        else if (canSign)
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _saving ? null : () => signaturePro
                  ? _signerAvecSignaturePro(onSign)
                  : _ouvrirSignatureFullScreen(label, onSign),
              icon: _saving
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.draw_outlined, size: 18),
              label: Text(signaturePro && _maSignature != null ? 'Signer avec ma signature enregistrée' : 'Signer',
                  style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
              style: ElevatedButton.styleFrom(
                backgroundColor: _green, foregroundColor: Colors.white, elevation: 0,
                minimumSize: const Size(0, 46),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          )
        else
          Container(
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFF6F7F9),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Text(
              widget.isCession ? 'Réservé à l\'acquéreur' : 'En attente — cette partie signera de son côté',
              style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
            ),
          ),
      ]),
    );
  }

  // ── Aperçu PDF ────────────────────────────────────────────────────────────

  Widget _pdfCard() => Column(children: [
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _pdfFullScreen,
            icon: const Icon(Icons.description_outlined, size: 18),
            label: const Text('Lire le contrat', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
            style: ElevatedButton.styleFrom(
              backgroundColor: _teal, foregroundColor: Colors.white, elevation: 0,
              minimumSize: const Size(0, 46),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 300,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade200),
          ),
          clipBehavior: Clip.antiAlias,
          child: PdfPreview(
            key: ValueKey(_pdfRev),
            build: (_) => _pdfBytes!,
            useActions: false,
            canChangePageFormat: false,
            canChangeOrientation: false,
            canDebug: false,
            scrollViewDecoration: const BoxDecoration(color: Color(0xFFECEEF0)),
          ),
        ),
        const SizedBox(height: 4),
        Text('Aperçu — appuyez sur « Lire le contrat » pour zoomer',
            style: TextStyle(fontSize: 10, color: Colors.grey.shade500)),
      ]);

  Widget _pdfIndispo() => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Column(children: [
          const Icon(Icons.picture_as_pdf_outlined, size: 32, color: _teal),
          const SizedBox(height: 8),
          const Text('Contrat importé', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, color: _dark)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () {
              final u = _importedPdfUrl;
              if (u != null) ouvrirDocument(context, u);
            },
            icon: const Icon(Icons.open_in_new, size: 15),
            label: const Text('Ouvrir le document'),
            style: OutlinedButton.styleFrom(foregroundColor: _teal, side: const BorderSide(color: _teal)),
          ),
        ]),
      );

  void _pdfFullScreen() {
    if (_pdfBytes == null) return;
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => _PdfZoomViewer(
        bytes: _pdfBytes!,
        titre: (_doc?['titre'] as String?) ?? 'Contrat',
      ),
    ));
  }

  // ── Import d'un PDF existant (remplace le contrat généré) ─────────────────

  Future<void> _importerPdf() async {
    final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
    if (res == null || res.files.isEmpty || res.files.first.path == null) return;
    setState(() => _uploading = true);
    try {
      final file = File(res.files.first.path!);
      final path = 'contrats/${_doc!['uid_eleveur']}/${_doc!['id']}/import_${DateTime.now().millisecondsSinceEpoch}.pdf';
      // Stockage privé Supabase : ouverture via lien temporaire (lien-document)
      final url = await stockage.uploadDocument(file, path);
      await _supa.from('documents_animaux').update({'url': url}).eq('id', _doc!['id']);
      _doc!['url'] = url;
      _importedPdfUrl = url;
      await _buildPdf();
      if (mounted) { setState(() {}); _snack('📎 PDF importé — c\'est ce document qui sera signé'); }
    } catch (e) {
      _snack('Erreur import : $e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _retirerImport() async {
    setState(() => _uploading = true);
    try {
      await _supa.from('documents_animaux').update({'url': null}).eq('id', _doc!['id']);
      _doc!['url'] = null;
      _importedPdfUrl = null;
      await _buildPdf();
      if (mounted) { setState(() {}); _snack('Contrat de l\'appli réactivé'); }
    } catch (e) {
      _snack('Erreur : $e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  // ── Édition des informations du contrat (éleveur) ─────────────────────────

  Future<void> _editerInfos() async {
    try {
      final rawMeta = _doc?['metadata'];
      final meta = <String, dynamic>{};
      if (rawMeta is Map) {
        rawMeta.forEach((k, v) => meta['$k'] = v);
      }
      final villeEleveur = (_eleveur?['ville'] as String?)
          ?? (_eleveur?['ville_pro'] as String?) ?? '';
      final updated = await Navigator.of(context, rootNavigator: true)
          .push<Map<String, dynamic>?>(MaterialPageRoute(
        builder: (_) => _ContratInfosForm(
          meta: meta,
          villeEleveur: villeEleveur,
          sterilisationRequise: _animal?['sterilisation_requise'] == true,
          isCertificat: (_doc?['type'] as String?) == 'certificat_cession',
          animal: _animal ?? {},
        ),
      ));
      if (updated == null) return;
      // Clause de stérilisation calculée → stockée pour que le site affiche
      // exactement le même texte que l'appli.
      final sc = _sterilisationClause();
      if (sc != null) updated['sterilisation_clause'] = sc;
      await _supa.from('documents_animaux').update({
        'metadata': updated,
      }).eq('id', _doc!['id']);
      _doc!['metadata'] = updated;
      await _buildPdf();
      if (mounted) { setState(() {}); _snack('Contrat mis à jour'); }
    } catch (e) {
      _snack('Erreur : $e');
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Formulaire complet des informations du contrat (éleveur, avant signature).
// ═══════════════════════════════════════════════════════════════════════════

const _kClauses = [
  ('art3', 'Article 3 — Conditions de la vente'),
  ('art4', 'Article 4 — Transfert de propriété'),
  ('art5', 'Article 5 — Garanties'),
  ('art6', 'Article 6 — Confidentialité'),
  ('art7', 'Article 7 — Droit de rétractation'),
  ('art8', 'Article 8 — Règlement amiable / médiation'),
];

class _ContratInfosForm extends StatefulWidget {
  final Map<String, dynamic> meta;
  final String villeEleveur;
  final bool sterilisationRequise;
  final bool isCertificat;
  final Map<String, dynamic> animal;

  const _ContratInfosForm({
    required this.meta,
    required this.villeEleveur,
    required this.sterilisationRequise,
    required this.isCertificat,
    required this.animal,
  });

  @override
  State<_ContratInfosForm> createState() => _ContratInfosFormState();
}

class _ContratInfosFormState extends State<_ContratInfosForm> {
  late final Map<String, TextEditingController> _c;
  late String _civilite;
  late String _modePaiement;
  late Set<String> _clausesOff;
  late bool _tvaAssujetti;
  late double _tvaTaux;
  String _sexeAnimal = '';        // 'male' | 'femelle' | ''
  DateTime? _dateNaissanceAnimal;

  static const _paiements = ['virement', 'espèces', 'chèque', 'Oney', 'autre'];
  static const _tauxTva = [20.0, 10.0, 5.5];

  double _parseNum(String s) =>
      double.tryParse(s.replaceAll(RegExp(r'[^0-9,.]'), '').replaceAll(',', '.')) ?? 0;

  /// Base TTC : acompte + tranche 1 (vente) ou prix (certificat).
  double get _baseTtc => widget.isCertificat
      ? _parseNum(_c['prix']!.text)
      : _parseNum(_c['acompte']!.text) + _parseNum(_c['tranche1']!.text);

  /// TVA incluse dans le prix TTC au taux choisi.
  double get _tvaCalculee =>
      _tvaAssujetti && _baseTtc > 0 ? _baseTtc - _baseTtc / (1 + _tvaTaux / 100) : 0;

  void _syncTva() {
    if (_tvaAssujetti) {
      _c['tva']!.text = _tvaCalculee.toStringAsFixed(2).replaceAll('.', ',');
    }
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    final m = widget.meta;
    String v(String k, [String d = '']) => m[k]?.toString().trim().isNotEmpty == true ? m[k].toString() : d;
    // Pré-remplissage prénom/nom à partir de acquereur_nom si champs séparés vides
    final full = v('acquereur_nom');
    final parts = full.split(' ');
    // Découpe l'adresse « rue … 93160 Noisy le Grand » → rue / CP / ville
    var rue = v('acquereur_adresse');
    var cp = v('acquereur_cp');
    var ville = v('acquereur_ville');
    if (cp.isEmpty && ville.isEmpty && rue.isNotEmpty) {
      final match = RegExp(r'\b(\d{5})\b').firstMatch(rue);
      if (match != null) {
        cp = match.group(1)!;
        ville = rue.substring(match.end).replaceFirst(RegExp(r'^[\s,]+'), '').trim();
        rue = rue.substring(0, match.start).replaceFirst(RegExp(r'[\s,]+$'), '').trim();
      }
    }
    _c = {
      'acquereur_prenom': TextEditingController(text: v('acquereur_prenom', parts.length > 1 ? parts.first : '')),
      'acquereur_nom_famille': TextEditingController(text: v('acquereur_nom_famille', parts.length > 1 ? parts.sublist(1).join(' ') : full)),
      'acquereur_adresse': TextEditingController(text: rue),
      'acquereur_cp': TextEditingController(text: cp),
      'acquereur_ville': TextEditingController(text: ville),
      'acquereur_tel': TextEditingController(text: v('acquereur_tel')),
      'acquereur_email': TextEditingController(text: v('acquereur_email')),
      'ville_naissance': TextEditingController(text: v('ville_naissance', widget.villeEleveur)),
      'animal_nom': TextEditingController(text: v('animal_nom', '${widget.animal['nom'] ?? ''}')),
      'animal_race': TextEditingController(text: v('animal_race', '${widget.animal['race'] ?? ''}')),
      'animal_couleur': TextEditingController(text: v('animal_couleur', '${widget.animal['couleur'] ?? ''}')),
      'animal_couleur_yeux': TextEditingController(text: v('animal_couleur_yeux', '${widget.animal['couleur_yeux'] ?? ''}')),
      'animal_identification': TextEditingController(text: v('animal_identification', '${widget.animal['identification'] ?? ''}')),
      'animal_pedigree': TextEditingController(text: v('animal_pedigree',
          '${widget.animal['pedigree_lof'] ?? widget.animal['pedigree_numero'] ?? ''}')),
      'animal_nom_pere': TextEditingController(text: v('animal_nom_pere', '${widget.animal['nom_pere'] ?? ''}')),
      'animal_puce_pere': TextEditingController(text: v('animal_puce_pere', '${widget.animal['puce_pere'] ?? ''}')),
      'animal_nom_mere': TextEditingController(text: v('animal_nom_mere', '${widget.animal['nom_mere'] ?? ''}')),
      'animal_puce_mere': TextEditingController(text: v('animal_puce_mere', '${widget.animal['puce_mere'] ?? ''}')),
      'prix': TextEditingController(text: v('prix')),
      'acompte': TextEditingController(text: v('acompte')),
      'tranche1': TextEditingController(text: v('tranche1')),
      'tva': TextEditingController(text: v('tva')),
      'montant_tranche2': TextEditingController(text: v('montant_tranche2', '2 000')),
      'mediateur_nom': TextEditingController(text: v('mediateur_nom', 'Yves Legeay')),
      'mediateur_url': TextEditingController(text: v('mediateur_url', 'https://snpcc.com/')),
      'ville_signature': TextEditingController(text: v('ville_signature', widget.villeEleveur)),
      'notes': TextEditingController(text: v('notes')),
    };
    _civilite = v('acquereur_civilite');
    _modePaiement = v('mode_paiement');
    final rawClauses = m['clauses_off'];
    _clausesOff = rawClauses is List
        ? rawClauses.map((e) => e.toString()).toSet()
        : <String>{};
    _tvaAssujetti = m['tva_assujetti'] == true || v('tva_assujetti') == 'true';
    _tvaTaux = double.tryParse(v('tva_taux', '20').replaceAll(',', '.')) ?? 20;
    if (!_tauxTva.contains(_tvaTaux)) _tvaTaux = 20;
    final sx = v('animal_sexe', '${widget.animal['sexe'] ?? ''}').toLowerCase();
    _sexeAnimal = ['male', 'mâle', 'm'].contains(sx) ? 'male'
        : ['femelle', 'female', 'f'].contains(sx) ? 'femelle' : '';
    final dnStr = v('animal_date_naissance', '${widget.animal['date_naissance'] ?? ''}');
    _dateNaissanceAnimal = dnStr.isNotEmpty ? DateTime.tryParse(dnStr) : null;
  }

  @override
  void dispose() {
    for (final ctrl in _c.values) { ctrl.dispose(); }
    super.dispose();
  }

  void _enregistrer() {
    final m = Map<String, dynamic>.from(widget.meta);
    for (final e in _c.entries) { m[e.key] = e.value.text.trim(); }
    m['acquereur_civilite'] = _civilite;
    m['mode_paiement'] = _modePaiement;
    m['tva_assujetti'] = _tvaAssujetti;
    m['tva_taux'] = _tvaTaux;
    if (_tvaAssujetti) m['tva'] = _tvaCalculee.toStringAsFixed(2).replaceAll('.', ',');
    m['animal_sexe'] = _sexeAnimal;
    m['animal_date_naissance'] = _dateNaissanceAnimal?.toIso8601String().split('T').first ?? '';
    // acquereur_nom = « Prénom Nom » recomposé (cohérence listes / notifs)
    final complet = [_c['acquereur_prenom']!.text.trim(), _c['acquereur_nom_famille']!.text.trim()]
        .where((s) => s.isNotEmpty).join(' ').trim();
    if (complet.isNotEmpty) m['acquereur_nom'] = complet;
    m['clauses_off'] = _clausesOff.toList();
    Navigator.pop(context, m);
  }

  /// Champ numérique (€) — recalcule la TVA à chaque frappe.
  Widget _numField(String key, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: _c[key],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => _syncTva(),
          decoration: InputDecoration(
            labelText: label,
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      );

  Widget _field(String key, String label, {TextInputType? kb, int lines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: _c[key],
          keyboardType: kb,
          maxLines: lines,
          decoration: InputDecoration(
            labelText: label,
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      );

  Widget _section(String t) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Text(t, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 13, color: _teal)),
      );

  @override
  Widget build(BuildContext context) {
    const num = TextInputType.numberWithOptions(decimal: true);
    return Scaffold(
      backgroundColor: const Color(0xFFF6F7F9),
      appBar: AppBar(
        backgroundColor: _teal, foregroundColor: Colors.white,
        title: const Text('Informations du contrat',
            style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
        actions: [
          TextButton(
            onPressed: _enregistrer,
            child: const Text('Enregistrer', style: TextStyle(color: Colors.white, fontFamily: 'Galey', fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          _section('Acquéreur'),
          Row(children: [
            const Text('Civilité  ', style: TextStyle(fontSize: 13, color: _dark)),
            ...['M.', 'Mme'].map((c) => Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text(c),
                selected: _civilite == c,
                onSelected: (_) => setState(() => _civilite = _civilite == c ? '' : c),
              ),
            )),
          ]),
          const SizedBox(height: 10),
          _field('acquereur_prenom', 'Prénom'),
          _field('acquereur_nom_famille', 'Nom'),
          _field('acquereur_adresse', 'Adresse'),
          Row(children: [
            SizedBox(width: 110, child: _field('acquereur_cp', 'Code postal', kb: TextInputType.number)),
            const SizedBox(width: 8),
            Expanded(child: _field('acquereur_ville', 'Ville')),
          ]),
          _field('acquereur_tel', 'Téléphone', kb: TextInputType.phone),
          _field('acquereur_email', 'Email', kb: TextInputType.emailAddress),

          _section('Animal'),
          _field('animal_nom', 'Nom de l\'animal'),
          _field('animal_race', 'Race'),
          _field('animal_couleur', 'Couleur / robe'),
          _field('animal_couleur_yeux', 'Couleur des yeux'),
          _field('animal_identification', 'N° d\'identification (puce / transpondeur) *'),
          _field('animal_pedigree', 'N° de pedigree (LOF / LOOF / autre club) — si applicable'),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              const Text('Sexe  ', style: TextStyle(fontSize: 13, color: _dark)),
              ...[('male', 'Mâle'), ('femelle', 'Femelle')].map((s) => Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(s.$2),
                  selected: _sexeAnimal == s.$1,
                  onSelected: (_) => setState(() => _sexeAnimal = _sexeAnimal == s.$1 ? '' : s.$1),
                ),
              )),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: InkWell(
              onTap: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: borner(_dateNaissanceAnimal ?? DateTime.now(), premiereNaissanceAnimal(null), DateTime.now()),
                  firstDate: premiereNaissanceAnimal(null),
                  lastDate: DateTime.now(),
                );
                if (d != null) setState(() => _dateNaissanceAnimal = d);
              },
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Date de naissance',
                  isDense: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: Text(
                  _dateNaissanceAnimal != null
                      ? DateFormat('dd/MM/yyyy').format(_dateNaissanceAnimal!)
                      : '—',
                  style: const TextStyle(fontSize: 14),
                ),
              ),
            ),
          ),
          _field('ville_naissance', 'Ville de naissance de l\'animal'),
          const SizedBox(height: 2),
          Text('Filiation (parents)', style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(flex: 3, child: _field('animal_nom_pere', 'Nom du père')),
            const SizedBox(width: 8),
            Expanded(flex: 2, child: _field('animal_puce_pere', 'Puce père')),
          ]),
          Row(children: [
            Expanded(flex: 3, child: _field('animal_nom_mere', 'Nom de la mère')),
            const SizedBox(width: 8),
            Expanded(flex: 2, child: _field('animal_puce_mere', 'Puce mère')),
          ]),

          _section('Prix'),
          if (!widget.isCertificat) ...[
            _numField('acompte', 'Acompte déjà versé (€)'),
            _numField('tranche1', 'Tranche 1 — au départ (€)'),
          ] else
            _numField('prix', 'Prix de cession (€)'),

          // ── TVA ─────────────────────────────────────────────────────────
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Assujetti à la TVA', style: TextStyle(fontSize: 13)),
            subtitle: const Text('Le prix saisi est TTC — la TVA est calculée automatiquement',
                style: TextStyle(fontSize: 11)),
            value: _tvaAssujetti,
            onChanged: (v) { _tvaAssujetti = v; _syncTva(); },
          ),
          if (_tvaAssujetti) ...[
            Row(children: [
              const Text('Taux  ', style: TextStyle(fontSize: 13)),
              ..._tauxTva.map((t) => Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(t == t.roundToDouble() ? '${t.toInt()} %' : '${t.toString().replaceAll('.', ',')} %'),
                  selected: _tvaTaux == t,
                  onSelected: (_) { _tvaTaux = t; _syncTva(); },
                ),
              )),
            ]),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: _teal.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Base TTC : ${_baseTtc.toStringAsFixed(2).replaceAll('.', ',')} €   ·   '
                'TVA (${_tvaTaux.toString().replaceAll('.', ',')} %) : ${_tvaCalculee.toStringAsFixed(2).replaceAll('.', ',')} €   ·   '
                'HT : ${(_baseTtc - _tvaCalculee).toStringAsFixed(2).replaceAll('.', ',')} €',
                style: const TextStyle(fontSize: 11, color: _teal, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 10),
          ] else
            _numField('tva', 'Dont TVA (€)'),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: DropdownButtonFormField<String>(
              initialValue: _paiements.contains(_modePaiement) ? _modePaiement : null,
              decoration: InputDecoration(
                labelText: 'Mode de paiement', isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
              items: _paiements.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
              onChanged: (v) => setState(() => _modePaiement = v ?? ''),
            ),
          ),
          if (!widget.isCertificat)
            _field('montant_tranche2', 'Montant Tranche 2 — pénalité si non-stérilisation / repro (€)', kb: num),

          _section('Signature'),
          _field('ville_signature', 'Fait à (ville)'),
          _field('notes', 'Conditions particulières', lines: 3),

          if (!widget.isCertificat) ...[
            _section('Médiation (Article 8)'),
            _field('mediateur_nom', 'Médiateur'),
            _field('mediateur_url', 'Site / contact du médiateur'),
            _section('Articles à inclure'),
            for (final (key, label) in _kClauses)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: !_clausesOff.contains(key),
                title: Text(label, style: const TextStyle(fontSize: 12)),
                onChanged: (v) => setState(() {
                  if (v == true) { _clausesOff.remove(key); } else { _clausesOff.add(key); }
                }),
              ),
          ],
        ],
      ),
    );
  }
}

// ── Champ nom + signature du certificat d'engagement ───────────────────────

class _CertNomField extends StatefulWidget {
  final String initial;
  final bool saving;
  final void Function(String nom, String dataUrl) onSign;
  const _CertNomField({required this.initial, required this.saving, required this.onSign});

  @override
  State<_CertNomField> createState() => _CertNomFieldState();
}

class _CertNomFieldState extends State<_CertNomField> {
  late final TextEditingController _ctrl = TextEditingController(text: widget.initial);

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  Future<void> _signer() async {
    final dataUrl = await Navigator.push<String?>(context, MaterialPageRoute(
      builder: (_) => const SignatureFullScreen(titre: 'Signature de l\'acquéreur'),
    ));
    if (dataUrl != null && dataUrl.isNotEmpty && mounted) {
      widget.onSign(_ctrl.text.trim(), dataUrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextField(
        controller: _ctrl,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(
          labelText: 'Votre nom complet',
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 10),
      SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          onPressed: (widget.saving || _ctrl.text.trim().isEmpty) ? null : _signer,
          icon: widget.saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
              : const Icon(Icons.draw_outlined, size: 18),
          label: const Text('Signer le certificat',
              style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, fontSize: 13)),
          style: ElevatedButton.styleFrom(
            backgroundColor: _green, foregroundColor: Colors.white, elevation: 0,
            minimumSize: const Size(0, 46),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ),
    ]);
  }
}

// ── Visionneuse PDF plein écran avec pincer-zoom ────────────────────────────
// Rasterise chaque page en image puis l'affiche dans un PhotoViewGallery :
// pincer-zoom natif fiable (le zoom de `PdfPreview` demande un tap préalable
// que l'utilisatrice ne découvrait pas).
class _PdfZoomViewer extends StatefulWidget {
  final Uint8List bytes;
  final String titre;
  const _PdfZoomViewer({required this.bytes, required this.titre});

  @override
  State<_PdfZoomViewer> createState() => _PdfZoomViewerState();
}

class _PdfZoomViewerState extends State<_PdfZoomViewer> {
  final List<Uint8List> _pages = [];
  bool _loading = true;
  String? _error;
  int _current = 0;

  @override
  void initState() {
    super.initState();
    _raster();
  }

  Future<void> _raster() async {
    try {
      await for (final page in Printing.raster(widget.bytes, dpi: 200)) {
        final png = await page.toPng();
        if (!mounted) return;
        setState(() => _pages.add(png));
      }
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) setState(() { _error = '$e'; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFECEEF0),
      appBar: AppBar(
        backgroundColor: _teal, foregroundColor: Colors.white,
        title: Text(
          widget.titre,
          style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.ios_share),
            tooltip: 'Partager',
            onPressed: () => Printing.sharePdf(bytes: widget.bytes, filename: 'contrat.pdf'),
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Aperçu indisponible\n$_error',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey.shade600)),
              ),
            )
          : _pages.isEmpty
              ? const Center(child: CircularProgressIndicator(color: _teal))
              : Stack(
                  children: [
                    PhotoViewGallery.builder(
                      itemCount: _pages.length,
                      backgroundDecoration: const BoxDecoration(color: Color(0xFFECEEF0)),
                      scrollDirection: Axis.vertical,
                      onPageChanged: (i) => setState(() => _current = i),
                      builder: (context, i) => PhotoViewGalleryPageOptions(
                        imageProvider: MemoryImage(_pages[i]),
                        minScale: PhotoViewComputedScale.contained,
                        maxScale: PhotoViewComputedScale.covered * 4,
                        initialScale: PhotoViewComputedScale.contained,
                        heroAttributes: PhotoViewHeroAttributes(tag: 'pdf_page_$i'),
                      ),
                    ),
                    if (_pages.length > 1)
                      Positioned(
                        bottom: 16, left: 0, right: 0,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              'Page ${_current + 1} / ${_pages.length}'
                              '${_loading ? ' …' : ''}',
                              style: const TextStyle(color: Colors.white, fontSize: 12),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
    );
  }
}
