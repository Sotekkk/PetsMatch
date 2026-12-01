// Toiletteur — dossier d'une séance (rdv), ouvert depuis l'agenda ou le
// tableau de bord : compte rendu de toilettage (fiche de séance + conseils de
// soin du pelage, partagé au propriétaire), contrat de prestation, facture.
// Pas de compte rendu vétérinaire ni d'ordonnance. Chaque module garde son
// statut. Miroir site : website/src/components/toilettage/DossierToilettageModal.tsx.
import 'package:PetsMatch/utils/prochain_rdv.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:PetsMatch/utils/site_api.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:PetsMatch/main.dart' show User_Info;
import 'package:PetsMatch/config.dart' show kSiteBaseUrl;
import 'package:PetsMatch/services/plan_service.dart';
import 'package:PetsMatch/pages/contrats/contrat_signature_page.dart';
import 'package:PetsMatch/pages/eleveur/admin/facturation.dart' show FacturationPage, CreerFacturePage, FacturePrefillLigne, facturePdfDepuisLigne;
import 'package:PetsMatch/pages/pro/ordonnance_pdf.dart' show compteRenduToilettagePdfBytes;
import 'package:PetsMatch/pages/pro/transmission_document.dart' show envoyerDocumentsParEmail;
import 'package:PetsMatch/pages/pro/toilettage_constantes.dart' show labelTravailToilettage;
import 'package:PetsMatch/utils/signature_pro.dart' show octetsSignature;
import 'dart:typed_data';
import 'package:PetsMatch/pages/pro/pro_agenda.dart';
import 'package:PetsMatch/pages/pro/toilettage_abonnement_page.dart';
import 'package:PetsMatch/pages/pro/toilettage_fiche_client_page.dart';
import 'package:PetsMatch/pages/pro/toilettage_seance_page.dart';
import 'package:PetsMatch/widgets/contact_canaux.dart';
import 'package:PetsMatch/utils/consignes_rdv.dart';
import 'package:PetsMatch/utils/rdv_animaux.dart' show animauxDetailRdv;
import 'package:PetsMatch/pages/pro/education_devis_page.dart' show DevisPage, DevisPrefill;
import 'package:PetsMatch/utils/devis_rdv.dart' show devisDuRdv, titreDevisRdv, sousTitreDevisRdv, envoyerDevisCoches;
import 'package:PetsMatch/pages/rdv_consignes_page.dart';
import 'package:PetsMatch/utils/signature_pro.dart' show maSignaturePro, signerEtEnregistrer;
import 'package:PetsMatch/utils/document_pro.dart' show comptesRendusProDuRdv, lignesCrsPro, ajouterPiecesCrsPro;
import 'package:PetsMatch/utils/forfait_toilettage.dart';

const _teal = Color(0xFF0C5C6C);
const _ink = Color(0xFF1F2A2E);
const _muted = Color(0xFF6B7280);
const _vert = Color(0xFF2E7D5E);
const _ambre = Color(0xFFD97706);

String _jour(DateTime d) => DateFormat('EEE d MMM', 'fr_FR').format(d);
String _hm(DateTime d) => DateFormat('HH:mm').format(d);

/// Coordonnées du client : son profil PetsMatch (à jour), sinon celles saisies
/// sur le rendez-vous. Clés : prenom, nom, tel, email, rue, cp, ville.
Future<Map<String, String>> coordonneesClientRdv(Map<String, dynamic> rdv) async {
  final supa = Supabase.instance.client;
  final out = <String, String>{};
  try {
    final man = await supa.from('rdv').select('client_telephone_manuel, client_email_manuel').eq('id', rdv['id']).maybeSingle();
    final cp = rdv['client_profile_id']?.toString() ?? '';
    final prof = cp.isEmpty ? null
        : await supa.from('user_profiles_complet')
            .select('firstname, lastname, phone_number, phone, email_contact, adresse, rue, code_postal, ville, rue_pro, code_postal_pro, ville_pro')
            .eq('id', cp).maybeSingle();
    // Coordonnées du compte du client (e-mail, téléphone) : réservées au pro
    // du RDV (migration_contact_client_rdv.sql).
    Map? cc;
    try { cc = await supa.rpc('pm_contact_client_rdv', params: {'p_rdv_id': rdv['id'].toString()}) as Map?; } catch (_) {}
    String premier(List<dynamic> v) => v.map((x) => (x ?? '').toString().trim()).firstWhere((x) => x.isNotEmpty, orElse: () => '');
    out['tel'] = premier([prof?['phone_number'], prof?['phone'], cc?['telephone'], man?['client_telephone_manuel']]);
    out['email'] = premier([prof?['email_contact'], cc?['email'], man?['client_email_manuel']]);
    out['prenom'] = premier([prof?['firstname'], cc?['prenom']]);
    out['nom'] = premier([prof?['lastname'], cc?['nom']]);
    out['rue'] = premier([prof?['rue'], prof?['rue_pro'], cc?['rue']]);
    out['cp'] = premier([prof?['code_postal'], prof?['code_postal_pro'], cc?['code_postal']]);
    out['ville'] = premier([prof?['ville'], prof?['ville_pro'], cc?['ville']]);
    // Adresse saisie d'un bloc sur le profil (sans rue détaillée) : reprise
    // entière, sans répéter code postal / ville qu'elle contient déjà.
    final complete = (prof?['adresse']?.toString() ?? '').trim();
    if (out['rue']!.isEmpty && complete.isNotEmpty) {
      out['rue'] = complete;
      if (out['ville']!.isNotEmpty && complete.toLowerCase().contains(out['ville']!.toLowerCase())) { out['cp'] = ''; out['ville'] = ''; }
    }
  } catch (_) {}
  return out;
}

/// Client sans compte : envoie le contrat à signer par e-mail (lien à jeton,
/// sans compte) via /api/contrat/notify-email. Renvoie false si aucune adresse.
Future<bool> envoyerContratParEmail(Map<String, dynamic> rdv, String token, {String? titre, String? nomClient}) async {
  final coord = await coordonneesClientRdv(rdv);
  final email = (coord['email'] ?? '').trim();
  if (email.isEmpty) return false;
  var proNom = '';
  try {
    final p = await Supabase.instance.client.from('user_profiles_complet').select('nom, firstname, lastname')
        .eq('id', rdv['pro_profile_id'] ?? '').maybeSingle();
    proNom = (p?['nom']?.toString() ?? '').trim().isNotEmpty ? p!['nom'].toString().trim() : '${p?['firstname'] ?? ''} ${p?['lastname'] ?? ''}'.trim();
  } catch (_) {}
  try {
    final r = await http.post(Uri.parse('$kSiteBaseUrl/api/contrat/notify-email'), headers: await siteApiHeaders(), body: jsonEncode({
      'email': email,
      'client_nom': [coord['prenom'], coord['nom']].where((x) => (x ?? '').isNotEmpty).join(' ').isNotEmpty
          ? [coord['prenom'], coord['nom']].where((x) => (x ?? '').isNotEmpty).join(' ') : (nomClient ?? rdv['_client_name']?.toString() ?? ''),
      'pro_nom': proNom.isEmpty ? 'Votre professionnel' : proNom,
      if (titre != null) 'titre': titre,
      'signing_url': '$kSiteBaseUrl/signer-contrat/$token',
    }));
    return r.statusCode == 200;
  } catch (_) {
    return false;
  }
}

/// Prix TTC de la prestation : calculé à la réservation (grille espèce /
/// gabarit), sinon prix de base de la prestation.
Future<({String nom, double? prix})> prestationToilettageRdv(Map<String, dynamic> rdv) async {
  String nom = (rdv['motif']?.toString() ?? '').trim();
  double? prix = (rdv['prix_calcule'] as num?)?.toDouble();
  final pid = rdv['prestation_id']?.toString();
  if (pid != null && pid.isNotEmpty) {
    try {
      final p = await Supabase.instance.client.from('prestations_toilettage').select('nom, prix_base').eq('id', pid).maybeSingle();
      if ((p?['nom']?.toString() ?? '').isNotEmpty) nom = p!['nom'].toString();
      prix ??= (p?['prix_base'] as num?)?.toDouble();
    } catch (_) {}
  }
  return (nom: nom.isEmpty ? 'Prestation de toilettage' : nom, prix: prix);
}

/// RDV à plusieurs animaux : une ligne par animal (sa prestation, son prix :
/// détail du RDV, sinon prix de base de sa prestation). Vide pour un seul animal.
/// Miroir site : DossierToilettageModal (lignesAnimaux).
Future<List<({String id, String nom, String prestation, double? prix})>> lignesAnimauxToilettage(Map<String, dynamic> rdv) async {
  final detail = animauxDetailRdv(rdv);
  if (detail.length < 2) return const [];
  final base = await prestationToilettageRdv(rdv);
  final ids = {for (final a in detail) if ((a['prestation_id']?.toString() ?? '').isNotEmpty) a['prestation_id'].toString()};
  final prest = <String, Map<String, dynamic>>{};
  if (ids.isNotEmpty) {
    try {
      final rows = await Supabase.instance.client.from('prestations_toilettage').select('id, nom, prix_base').inFilter('id', ids.toList());
      for (final p in rows as List) { prest[p['id'].toString()] = Map<String, dynamic>.from(p as Map); }
    } catch (_) {}
  }
  return [
    for (final a in detail)
      (
        id: a['id'].toString(),
        nom: (a['nom'] ?? 'Animal').toString(),
        prestation: (a['motif']?.toString() ?? '').trim().isNotEmpty ? a['motif'].toString().trim()
            : (prest[a['prestation_id']?.toString()]?['nom']?.toString() ?? base.nom),
        prix: (a['prix'] as num?)?.toDouble() ?? (prest[a['prestation_id']?.toString()]?['prix_base'] as num?)?.toDouble(),
      ),
  ];
}

/// Génère (ou rouvre) le contrat de prestation toilettage d'une séance et
/// l'envoie au client à la création. Formule payante requise (signature).
Future<void> genererContratToilettage(BuildContext context, Map<String, dynamic> rdv,
    {required String uid, required String profileId, String? clientNom, bool ouvrir = true}) async {
  final planCode = await PlanService.getPlanCode(uid, profilType: 'toilettage');
  if (!context.mounted) return;
  if (planCode == 'free') {
    await showDialog(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Signature — formule payante requise', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
      content: const Text('La signature électronique des contrats est disponible avec les formules payantes.',
          style: TextStyle(fontFamily: 'Galey')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer')),
        FilledButton(onPressed: () {
          Navigator.pop(ctx);
          Navigator.push(context, MaterialPageRoute(builder: (_) => const ToilettageAbonnementPage()));
        }, child: const Text('Voir les formules')),
      ],
    ));
    return;
  }
  final supa = Supabase.instance.client;
  final existing = await supa.from('documents_animaux').select('token')
      .eq('rdv_id', rdv['id']).eq('type', 'contrat_prestation_toilettage').maybeSingle();
  String? token = existing?['token'] as String?;
  if (token == null) {
    final pr = await prestationToilettageRdv(rdv);
    final coord = await coordonneesClientRdv(rdv);
    // Plusieurs animaux : un seul contrat pour tous, prestations de chacun, au
    // total du RDV (ou du devis accepté).
    final lignes = await lignesAnimauxToilettage(rdv);
    double? totalDevis;
    if (lignes.isNotEmpty) {
      try {
        final dv = await supa.from('devis').select('total_ttc').eq('rdv_id', rdv['id']).eq('statut', 'accepte')
            .order('created_at', ascending: false).limit(1).maybeSingle();
        totalDevis = (dv?['total_ttc'] as num?)?.toDouble();
      } catch (_) {}
    }
    final total = lignes.isEmpty ? pr.prix : (totalDevis ?? lignes.fold<double>(0, (t, l) => t + (l.prix ?? 0)));
    final nomClient = clientNom ?? rdv['_client_name']?.toString() ?? '';
    final row = await supa.from('documents_animaux').insert({
      'uid_eleveur': uid,
      if (profileId.isNotEmpty) 'pro_profile_id': profileId,
      'animal_id': rdv['animal_id'],
      'rdv_id': rdv['id'],
      'type': 'contrat_prestation_toilettage',
      'titre': 'Contrat de prestation toilettage — $nomClient',
      'statut': 'en_attente',
      // client_uid / client_profile_id / client_email : le contrat remonte dans
      // « Mes contrats » du client (profil destinataire uniquement).
      'metadata': {
        'client_nom': nomClient,
        'client_uid': rdv['client_uid'],
        'client_profile_id': rdv['client_profile_id'],
        if ((coord['email'] ?? '').isNotEmpty) 'client_email': coord['email'],
        'prestation_nom': lignes.isEmpty ? pr.nom : lignes.map((l) => '${l.prestation} — ${l.nom}').join(' ; '),
        if (total != null && total > 0) 'prix_total': total.toStringAsFixed(2),
        if (lignes.isNotEmpty) 'animaux_ids': [for (final l in lignes) l.id],
        if (lignes.isNotEmpty) 'animaux_noms': [for (final l in lignes) l.nom],
      },
    }).select('id, token').single();
    token = row['token'] as String?;
    // Ma signature apposée d'office (côté professionnel) ; sinon la dessiner.
    if (context.mounted) await signerContratAvecSignaturePro(context, row['id'].toString());
    final clientUid = rdv['client_uid']?.toString() ?? '';
    if (clientUid.isNotEmpty && token != null) {
      try {
        await supa.from('notifications').insert({
          'uid': clientUid,
          'type': 'contrat_invite',
          'title': 'Contrat de prestation à signer',
          'body': 'Votre toiletteur vous envoie le contrat de votre rendez-vous — vérifiez et signez',
          if ((rdv['client_profile_id']?.toString() ?? '').isNotEmpty) 'profile_id': rdv['client_profile_id'],
          'data': {'token': token, 'url': '$kSiteBaseUrl/signer-contrat/$token'},
          'read': false,
        });
      } catch (_) {}
    } else if (token != null) {
      // Client sans compte : contrat à signer par e-mail (lien personnel).
      await envoyerContratParEmail(rdv, token, titre: 'Contrat de prestation toilettage', nomClient: nomClient);
    }
  }
  if (token == null || !ouvrir || !context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => ContratSignaturePage(token: token!)));
}

/// Contrat généré par le pro : sa signature enregistrée (signatures_pro) y est
/// apposée d'office, côté « professionnel » ; à défaut, il la dessine (elle est
/// enregistrée pour les prochains). Miroir site : signerContratAvecSignaturePro.
/// [sansNotification] : le client reçoit déjà l'invitation à signer (évite une
/// 2e notification « le professionnel a signé »).
Future<void> signerContratAvecSignaturePro(BuildContext context, String docId, {bool sansNotification = false}) async {
  var sig = await maSignaturePro();
  if (sig == null && context.mounted) sig = await signerEtEnregistrer(context);
  if (sig == null) return;
  try {
    await http.post(Uri.parse('$kSiteBaseUrl/api/contracts/$docId/sign'),
        headers: {...await siteApiHeaders(), 'Content-Type': 'application/json'},
        body: jsonEncode({'role': 'eleveur', 'signature': sig, 'actorUid': User_Info.uid,
            'actorNom': '${User_Info.firstname} ${User_Info.lastname}'.trim(),
            if (sansNotification) 'sansNotification': true}));
  } catch (_) {}
}

/// Fin de séance du toiletteur (miroir site : FinConsultationModal metier
/// « toilettage ») : compte rendu de toilettage (fiche technique, PDF signé)
/// et facture envoyés au client en un seul e-mail, facture acquittée ;
/// « Préparer la facture » si elle n'existe pas.
Future<void> finSeanceToilettage(BuildContext context, Map<String, dynamic> rdv, {String? nomClient, String? animal}) async {
  final supa = Supabase.instance.client;
  final rdvId = rdv['id'].toString();
  Map<String, dynamic>? facture;
  // Une fiche par animal du RDV (plusieurs animaux).
  var fiches = <Map<String, dynamic>>[];
  try {
    fiches = [for (final x in await supa.from('seances_toilettage').select().eq('rdv_id', rdvId).order('created_at') as List)
        Map<String, dynamic>.from(x as Map)];
  } catch (_) {}
  final nomsAnimaux = <String, String>{};
  final idsFiches = {for (final f in fiches) if ((f['animal_id']?.toString() ?? '').isNotEmpty) f['animal_id'].toString()};
  if (idsFiches.isNotEmpty) {
    try {
      for (final a in await supa.from('animaux').select('id, nom').inFilter('id', idsFiches.toList()) as List) {
        nomsAnimaux[a['id'].toString()] = (a['nom'] ?? 'Animal').toString();
      }
    } catch (_) {}
  }
  try {
    final f = await supa.from('factures').select().eq('source_rdv_id', rdvId).neq('statut', 'annulee')
        .order('created_at', ascending: false).limit(1);
    if ((f as List).isNotEmpty) facture = Map<String, dynamic>.from(f.first as Map);
  } catch (_) {}
  // Séance décomptée d'une carte de séances : pas de facture à la séance.
  var couverte = false;
  try {
    final x = await supa.from('rdv').select('forfait_souscrit_id').eq('id', rdvId).maybeSingle();
    couverte = (x?['forfait_souscrit_id']?.toString() ?? '').isNotEmpty;
  } catch (_) {}
  // Mes comptes rendus chargés (photo / PDF) : envoyés à la place de la fiche technique.
  final crsPro = await comptesRendusProDuRdv(rdvId);
  // Devis du RDV pas encore signé : lien de signature envoyé avec le reste (miroir site).
  final devis = await devisDuRdv(rdvId);
  if (!context.mounted) return;
  final animalNom = (animal ?? '').trim().isEmpty ? 'Animal' : animal!.trim();
  String nomFiche(Map<String, dynamic> f) => nomsAnimaux[f['animal_id']?.toString()] ?? animalNom;
  final coches = <String, bool>{for (final f in fiches) 'toil:${f['id']}': crsPro.isEmpty, if (facture != null) 'fac': true,
    for (final d in crsPro) 'pro:${d['id']}': true,
    for (final d in devis) 'dev:${d['id']}': d['statut'] == 'brouillon'};
  final dejaPayee = facture?['statut'] == 'payee';
  var acquittee = false;
  var mode = 'Carte bancaire';
  final choix = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => StatefulBuilder(builder: (ctx, setM) {
      Widget ligne(String cle, String titre, [String? sous]) => CheckboxListTile(
            value: coches[cle] ?? false, dense: true, activeColor: _teal, contentPadding: EdgeInsets.zero,
            onChanged: (v) => setM(() => coches[cle] = v ?? false),
            title: Text(titre, style: const TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600)),
            subtitle: sous == null ? null : Text(sous, style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
          );
      final nb = coches.values.where((v) => v).length;
      return SafeArea(child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Fin de séance', style: TextStyle(fontFamily: 'Galey', fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('Envoyer au client par e-mail', style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade700)),
          if (fiches.isEmpty && facture == null && crsPro.isEmpty && devis.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('Aucun document pour ce rendez-vous : remplissez d’abord la fiche technique.', style: TextStyle(fontFamily: 'Galey', fontSize: 13))),
          for (final f in fiches) ligne('toil:${f['id']}', 'Compte rendu de toilettage — ${nomFiche(f)}'),
          ...lignesCrsPro(ctx, setM, rdvId: rdvId, crsPro: crsPro, coches: coches, ligne: ligne, estGenere: (k) => k.startsWith('toil:')),
          for (final d in devis) ligne('dev:${d['id']}', titreDevisRdv(d), sousTitreDevisRdv(d)),
          if (facture != null)
            ligne('fac', 'Facture ${facture['numero_affichage'] ?? ''}',
                '${((facture['total_ttc'] as num?) ?? 0).toStringAsFixed(2)} € TTC${dejaPayee ? ' — acquittée' : ''}'),
          if (facture == null && couverte)
            const Padding(padding: EdgeInsets.only(top: 6),
                child: Text('Séance décomptée de la carte de séances du client : pas de facture.',
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: _vert))),
          if (facture == null && !couverte) ...[
            const SizedBox(height: 6),
            SizedBox(width: double.infinity, child: OutlinedButton.icon(
              onPressed: () => Navigator.pop(ctx, 'facture'),
              icon: const Icon(Icons.receipt_long_outlined, size: 18),
              label: const Text('Préparer la facture', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
              style: OutlinedButton.styleFrom(foregroundColor: _teal),
            )),
          ],
          if (facture != null && !dejaPayee) ...[
            const SizedBox(height: 6),
            SwitchListTile(
              value: acquittee, activeThumbColor: _teal, contentPadding: EdgeInsets.zero, dense: true,
              onChanged: (v) => setM(() => acquittee = v),
              title: const Text('Facture acquittée (réglée aujourd’hui)', style: TextStyle(fontFamily: 'Galey', fontSize: 14, fontWeight: FontWeight.w600)),
            ),
            if (acquittee) Wrap(spacing: 6, runSpacing: 6, children: [
              for (final m in const ['Carte bancaire', 'Espèces', 'Chèque', 'Virement'])
                ChoiceChip(label: Text(m, style: const TextStyle(fontFamily: 'Galey', fontSize: 12.5)), selected: mode == m,
                    selectedColor: _teal.withValues(alpha: 0.2), onSelected: (_) => setM(() => mode = m)),
            ]),
          ],
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx),
                child: const Text('Fermer', style: TextStyle(fontFamily: 'Galey')))),
            if (acquittee) ...[
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx, 'acquitter'),
                  child: const Text('Acquitter seulement', style: TextStyle(fontFamily: 'Galey', fontSize: 12.5)))),
            ],
            const SizedBox(width: 8),
            Expanded(flex: 2, child: ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _teal, foregroundColor: Colors.white),
              onPressed: nb == 0 ? null : () => Navigator.pop(ctx, 'envoyer'),
              child: Text('Envoyer ($nb)', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
            )),
          ]),
        ]),
      ));
    }),
  );
  if (choix == null || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  try {
    if (choix == 'facture') {
      await facturerToilettage(context, rdv, nomClient: nomClient, animal: animal);
      // Facture faite : la fin de séance reprend (envoi, acquittée).
      if (context.mounted) await finSeanceToilettage(context, rdv, nomClient: nomClient, animal: animal);
      return;
    }
    if (facture != null && acquittee && !dejaPayee) {
      final maj = {'statut': 'payee', 'mode_paiement': mode, 'date_paiement': DateTime.now().toUtc().toIso8601String()};
      await supa.from('factures').update(maj).eq('id', facture['id']);
      facture = {...facture, ...maj};
    }
    if (choix != 'envoyer') {
      messenger.showSnackBar(const SnackBar(content: Text('Facture acquittée.', style: TextStyle(fontFamily: 'Galey')),
          behavior: SnackBarBehavior.floating));
      return;
    }
    final pieces = <({String type, String nomFichier, Uint8List bytes})>[];
    for (final fiche in fiches) {
      if (coches['toil:${fiche['id']}'] != true) continue;
      String s(dynamic v) => v?.toString().trim() ?? '';
      final pid = s(rdv['pro_profile_id']).isNotEmpty ? s(rdv['pro_profile_id']) : User_Info.activeProfileId;
      final p = pid.isEmpty ? null : await supa.from('user_profiles_complet')
          .select('nom, firstname, lastname, rue_pro, code_postal_pro, ville_pro, rue, code_postal, ville, phone_number, phone, email_contact')
          .eq('id', pid).maybeSingle();
      final idAnimal = s(fiche['animal_id']).isNotEmpty ? s(fiche['animal_id']) : s(rdv['animal_id']);
      final nomA = nomFiche(fiche);
      final a = idAnimal.isEmpty ? null
          : await supa.from('animaux').select('espece, race').eq('id', idAnimal).maybeSingle();
      final adresse = (s(p?['rue_pro']).isNotEmpty || s(p?['ville_pro']).isNotEmpty)
          ? [s(p?['rue_pro']), '${s(p?['code_postal_pro'])} ${s(p?['ville_pro'])}'.trim()]
          : [s(p?['rue']), '${s(p?['code_postal'])} ${s(p?['ville'])}'.trim()];
      final f = fiche;
      pieces.add((type: 'compte_rendu', nomFichier: 'Compte-rendu-toilettage-$nomA.pdf', bytes: await compteRenduToilettagePdfBytes(
        salon: s(p?['nom']).isNotEmpty ? s(p?['nom']) : '${s(p?['firstname'])} ${s(p?['lastname'])}'.trim(),
        adresse: adresse.where((x) => x.isNotEmpty).join(', '),
        tel: s(p?['phone_number']).isNotEmpty ? s(p?['phone_number']) : s(p?['phone']),
        email: s(p?['email_contact']),
        animalNom: nomA,
        especeRace: [s(a?['espece']), s(a?['race'])].where((x) => x.isNotEmpty).join(' · '),
        date: DateTime.tryParse(s(f['date_seance'])),
        rubriques: [
          ('Prestations réalisées', [for (final t in (f['travaux'] as List? ?? const [])) labelTravailToilettage(t.toString())].join(', ')),
          ('Longueur de coupe', s(f['longueur_coupe'])),
          ('Zones', s(f['zones'])),
          ('Finition', s(f['finition'])),
          ('Produits utilisés', s(f['produits'])),
          ('Compte rendu', s(f['compte_rendu'])),
          ('Conseils de soin du pelage', s(f['conseils_pelage'])),
        ],
        signature: octetsSignature(await maSignaturePro()),
      )));
    }
    await ajouterPiecesCrsPro(pieces, crsPro, coches);
    if (facture != null && coches['fac'] == true) {
      pieces.add((type: 'facture', nomFichier: 'Facture-${facture['numero_affichage'] ?? ''}${facture['statut'] == 'payee' ? '-acquittee' : ''}.pdf',
          bytes: await facturePdfDepuisLigne(facture)));
    }
    // Devis : lien de signature par e-mail (+ notification s'il a un compte), au
    // nom du PROFIL toiletteur (jamais celui du compte).
    if (devis.any((d) => coches['dev:${d['id']}'] == true)) {
      final pidPro = (rdv['pro_profile_id']?.toString() ?? '').isNotEmpty ? rdv['pro_profile_id'].toString() : User_Info.activeProfileId;
      String proNom = '';
      try {
        final pp = pidPro.isEmpty ? null : await supa.from('user_profiles_complet').select('nom, firstname, lastname').eq('id', pidPro).maybeSingle();
        proNom = (pp?['nom']?.toString() ?? '').trim().isNotEmpty ? pp!['nom'].toString().trim()
            : '${pp?['firstname'] ?? ''} ${pp?['lastname'] ?? ''}'.trim();
      } catch (_) {}
      final echecsDevis = await envoyerDevisCoches(devis, coches, rdvId: rdvId, proNom: proNom,
          emailSecours: (facture?['email_client'] ?? '').toString().isEmpty ? null : facture!['email_client'].toString());
      messenger.showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(
          echecsDevis > 0 ? 'Devis : e-mail non envoyé (adresse manquante ou erreur).' : 'Devis envoyé au client pour signature.',
          style: const TextStyle(fontFamily: 'Galey'))));
      if (pieces.isEmpty && echecsDevis == 0) await _traceEnvoi(rdvId);
    }
    if (pieces.isEmpty || !context.mounted) return;
    final coord = await coordonneesClientRdv(rdv);
    if (!context.mounted) return;
    final envoye = await envoyerDocumentsParEmail(context, pieces: pieces, animalNom: animalNom, destinataireNom: nomClient,
        emailParDefaut: (coord['email'] ?? '').isNotEmpty ? coord['email'] : ((facture?['email_client'] ?? '').toString().isEmpty ? null : facture!['email_client'].toString()),
        animalId: rdv['animal_id']?.toString());
    // Trace de l'envoi, affichée dans le dossier (comme vétérinaire / éducateur / ostéo).
    if (envoye) await _traceEnvoi(rdvId);
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Impossible : $e', style: const TextStyle(fontFamily: 'Galey')),
        behavior: SnackBarBehavior.floating));
  }
}

/// Fin de séance envoyée au client : rdv.documents_envoyes_le (miroir site FinConsultationModal).
Future<void> _traceEnvoi(String rdvId) async {
  try {
    await Supabase.instance.client.from('rdv').update({'documents_envoyes_le': DateTime.now().toUtc().toIso8601String()}).eq('id', rdvId);
  } catch (_) {}
}

/// Facture de la prestation : prix TTC affiché (HT déduit selon le régime de
/// TVA), client et animal préremplis.
Future<void> facturerToilettage(BuildContext context, Map<String, dynamic> rdv, {String? nomClient, String? animal}) async {
  final pr = await prestationToilettageRdv(rdv);
  final c = await coordonneesClientRdv(rdv);
  final lignesAnimaux = await lignesAnimauxToilettage(rdv);
  // Devis accepté : la facture reprend ses lignes (une par animal).
  Map<String, dynamic>? devis;
  try {
    devis = await Supabase.instance.client.from('devis').select('id, lignes').eq('rdv_id', rdv['id']).eq('statut', 'accepte')
        .order('created_at', ascending: false).limit(1).maybeSingle();
  } catch (_) {}
  // À domicile : supplément déplacement figé à la réservation (rdv.supplement_deplacement).
  double supplement = 0;
  try {
    final r = await Supabase.instance.client.from('rdv').select('supplement_deplacement').eq('id', rdv['id']).maybeSingle();
    supplement = (r?['supplement_deplacement'] as num?)?.toDouble() ?? 0;
  } catch (_) {}
  if (!context.mounted) return;
  final debut = DateTime.tryParse(rdv['date_heure']?.toString() ?? '')?.toLocal();
  final animalNom = (animal ?? rdv['_animal_nom']?.toString() ?? '').trim();
  String? v(String k) => (c[k] ?? '').isEmpty ? null : c[k];
  final dateTxt = debut != null ? ' — ${DateFormat('dd/MM/yyyy').format(debut)}' : '';
  final lignesDevis = [
    for (final l in ((devis?['lignes'] as List?) ?? const []))
      if (l is Map)
        _ligneFactureDepuisDevis(l, lignesAnimaux),
  ];
  await Navigator.push(context, MaterialPageRoute(builder: (_) => CreerFacturePage(
    clientNom: v('nom') ?? nomClient ?? rdv['_client_name']?.toString(),
    clientPrenom: v('prenom'), clientEmail: v('email'), clientTel: v('tel'),
    clientRue: v('rue'), clientCp: v('cp'), clientVille: v('ville'),
    lignesPrefill: [...(lignesDevis.isNotEmpty ? lignesDevis
        : lignesAnimaux.isNotEmpty
            // Plusieurs animaux : une ligne par animal, rattachée à lui (section du PDF).
            ? [for (final l in lignesAnimaux)
                FacturePrefillLigne(designation: '${l.prestation} — ${l.nom}$dateTxt', prixTTC: l.prix ?? 0, quantite: 1, tauxTVA: 20,
                    animalId: l.id, animalNom: l.nom)]
            : [FacturePrefillLigne(
                designation: [pr.nom, if (animalNom.isNotEmpty) animalNom].join(' — ') + dateTxt,
                prixTTC: pr.prix ?? 0, quantite: 1, tauxTVA: 20)]),
        // À domicile : supplément déplacement figé à la réservation.
        if (lignesDevis.isEmpty && supplement > 0)
          FacturePrefillLigne(designation: 'Déplacement à domicile', prixTTC: supplement,
              quantite: 1, tauxTVA: 20, commune: true)],
    devisId: devis?['id']?.toString(),
    animauxIds: [for (final l in lignesAnimaux) l.id],
    sourceRdvId: rdv['id']?.toString(),
    envoiEnFinDeSeance: true,
    sourceAnimalId: rdv['animal_id']?.toString(),
    clientUid: rdv['client_uid']?.toString(),
    clientProfileId: rdv['client_profile_id']?.toString(),
  )));
}

/// Ligne de devis → ligne de facture, rattachée à l'animal (son lien, sinon son nom dans le texte).
FacturePrefillLigne _ligneFactureDepuisDevis(Map l, List<({String id, String nom, String prestation, double? prix})> animaux) {
  final texte = (l['description'] ?? '').toString();
  final bas = texte.toLowerCase();
  final aid = l['animal_id']?.toString();
  final a = animaux.where((x) => x.id == aid).firstOrNull
      ?? animaux.where((x) => x.nom.length > 1 && bas.contains(x.nom.toLowerCase())).firstOrNull;
  return FacturePrefillLigne(designation: texte.isEmpty ? 'Prestation de toilettage' : texte,
      prixTTC: (l['prix_unitaire'] as num?)?.toDouble() ?? 0, quantite: (l['quantite'] as num?)?.toDouble() ?? 1,
      tauxTVA: (l['tva'] as num?)?.toDouble() ?? 20, animalId: a?.id, animalNom: a?.nom);
}

/// Ouvre le dossier d'une séance de toilettage.
Future<void> showDossierToilettage(BuildContext context, Map<String, dynamic> rdv, {
  required String nomClient, required String prestation, String? animal, bool depuisAgenda = false, VoidCallback? onChanged,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _DossierToilettage(rdv: rdv, nomClient: nomClient, prestation: prestation, animal: animal, depuisAgenda: depuisAgenda),
  );
  onChanged?.call();
}

class _DossierToilettage extends StatefulWidget {
  final Map<String, dynamic> rdv;
  final String nomClient, prestation;
  final String? animal;
  final bool depuisAgenda;
  const _DossierToilettage({required this.rdv, required this.nomClient, required this.prestation, this.animal, required this.depuisAgenda});

  @override
  State<_DossierToilettage> createState() => _DossierToilettageState();
}

class _DossierToilettageState extends State<_DossierToilettage> {
  final _supa = Supabase.instance.client;
  bool _loading = true;
  Map<String, dynamic>? _seance, _contrat, _facture, _consignes, _devis;
  // Plusieurs animaux (comme l'éducateur) : animal affiché ; devis, contrat et
  // facture communs, une ligne par animal.
  String? _animalChoisi;
  /// Plusieurs animaux : compte rendu rédigé (true) / fiche commencée (false) par animal.
  Map<String, bool> _crParAnimal = {};
  List<Map<String, dynamic>> get _detail => animauxDetailRdv(r);
  bool get _plusieurs => _detail.length > 1;
  Map<String, String> _coord = {};
  // Carte de séances du client (décompte de cette séance) et catalogue du salon.
  ForfaitToilettageClient? _forfait;
  List<Map<String, dynamic>> _catalogue = const [];

  Map<String, dynamic> get r => widget.rdv;
  // Prochain RDV (facultatif) : programmé tout de suite ou par le client plus tard.
  DateTime? _prochain;
  String get _uid => r['pro_uid']?.toString() ?? '';
  String get _pid => (r['pro_profile_id']?.toString() ?? '').isNotEmpty ? r['pro_profile_id'].toString() : User_Info.activeProfileId;
  DateTime get _debut => DateTime.tryParse(r['date_heure']?.toString() ?? '')?.toLocal() ?? DateTime.now();
  String get _animalId => _plusieurs && _animalChoisi != null && _detail.any((a) => a['id'].toString() == _animalChoisi)
      ? _animalChoisi! : (r['animal_id']?.toString() ?? '');
  String get _animalNom => _plusieurs
      ? (_detail.firstWhere((a) => a['id'].toString() == _animalId, orElse: () => const <String, dynamic>{})['nom']?.toString() ?? 'Animal')
      : (widget.animal ?? r['_animal_nom']?.toString() ?? '').trim();

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    final id = r['id'];
    _coord = await coordonneesClientRdv(r);
    _prochain = await prochainRdvDate(r);
    _forfait = await rattacherForfaitToilettage(r);
    _catalogue = await forfaitsToilettageCatalogue(_pid);
    try { _consignes = await _supa.from('rdv').select('consignes, consignes_le, consignes_demandees_le, animal_id, animaux_detail, documents_envoyes_le').eq('id', id).maybeSingle(); } catch (_) {}
    // Détail des animaux (absent de certaines listes de l'agenda) : repris du RDV.
    if (r['animaux_detail'] == null && _consignes?['animaux_detail'] != null) r['animaux_detail'] = _consignes!['animaux_detail'];
    // Une fiche par animal du RDV (migration_toilettage_seance_par_animal.sql).
    try {
      _seance = _animalId.isNotEmpty
          ? await _supa.from('seances_toilettage').select().eq('rdv_id', id).eq('animal_id', _animalId).maybeSingle()
          : await _supa.from('seances_toilettage').select().eq('rdv_id', id).limit(1).maybeSingle();
    } catch (_) {}
    if (_plusieurs) {
      try {
        final rows = await _supa.from('seances_toilettage').select('animal_id, compte_rendu').eq('rdv_id', id) as List;
        _crParAnimal = {
          for (final x in rows)
            if (x['animal_id'] != null) x['animal_id'].toString(): (x['compte_rendu']?.toString() ?? '').trim().isNotEmpty,
        };
      } catch (_) {}
    }
    try {
      _devis = await _supa.from('devis').select('id, statut, total_ttc').eq('rdv_id', id).order('created_at', ascending: false).limit(1).maybeSingle();
    } catch (_) {}
    try {
      _contrat = await _supa.from('documents_animaux').select('id, token, statut')
          .eq('rdv_id', id).eq('type', 'contrat_prestation_toilettage').maybeSingle();
    } catch (_) {}
    try {
      _facture = await _supa.from('factures').select('id, statut, total_ttc, pdf_url, numero_affichage, numero_facture, date_paiement, mode_paiement')
          .eq('source_rdv_id', id).neq('statut', 'annulee').or('type_facture.is.null,type_facture.not.in.(acompte,avoir)')
          .order('created_at', ascending: false).limit(1).maybeSingle();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  void _snack(String t) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t, style: const TextStyle(fontFamily: 'Galey'))));
  }

  Future<void> _go(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) { setState(() => _loading = true); _charger(); }
  }

  Future<void> _notifier(String type, String titre, String corps, Map<String, dynamic> data) async {
    final clientUid = r['client_uid']?.toString() ?? '';
    if (clientUid.isEmpty) { _snack('Client sans compte PetsMatch : transmettez par e-mail ou téléphone.'); return; }
    try {
      await _supa.from('notifications').insert({
        'uid': clientUid, 'type': type, 'title': titre, 'body': corps,
        if ((r['client_profile_id']?.toString() ?? '').isNotEmpty) 'profile_id': r['client_profile_id'],
        'data': data, 'read': false,
      });
      _snack('Transmis au client');
    } catch (e) {
      _snack('Erreur : $e');
    }
  }

  // ── Compte rendu ──
  Future<void> _ouvrirCompteRendu() async {
    if (_animalId.isEmpty) { _snack('Animal non renseigné sur le rendez-vous.'); return; }
    await _go(ToilettageSeancePage(animalId: _animalId, animalNom: _animalNom.isEmpty ? 'Animal' : _animalNom, rdv: r));
  }

  Future<void> _partagerCompteRendu() async {
    final s = _seance;
    if (s == null) return;
    if ((s['compte_rendu']?.toString() ?? '').trim().isEmpty) { _snack('Rédigez d\'abord le compte rendu.'); return; }
    try {
      await _supa.from('seances_toilettage').update({'partage_proprietaire': true, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', s['id']);
      setState(() => s['partage_proprietaire'] = true);
      await _notifier('toilettage_cr', 'Compte rendu de toilettage',
          'Le compte rendu du toilettage de ${_animalNom.isEmpty ? 'votre animal' : _animalNom} est disponible.',
          {'animalId': _animalId, 'seance_id': s['id']});
    } catch (e) {
      _snack('Erreur : $e');
    }
  }

  // ── Devis (partagé avec l'éducateur) : une ligne par animal ──
  Future<void> _creerDevis() async {
    final lignes = await lignesAnimauxToilettage(r);
    final pr = await prestationToilettageRdv(r);
    if (!mounted) return;
    await _go(DevisPage(prefill: DevisPrefill(
      animalId: r['animal_id']?.toString(),
      clientUid: r['client_uid']?.toString(),
      clientProfileId: r['client_profile_id']?.toString(),
      clientNom: (_coord['nom'] ?? '').isNotEmpty ? _coord['nom'] : widget.nomClient,
      clientPrenom: _coord['prenom'], clientEmail: _coord['email'], clientTel: _coord['tel'],
      rdvId: r['id']?.toString(),
      animauxRdv: [for (final a in _detail) {'id': a['id'].toString(), 'nom': (a['nom'] ?? '').toString()}],
      lignes: lignes.isNotEmpty
          ? [for (final l in lignes) {'description': '${l.prestation} — ${l.nom}', 'quantite': 1, 'prix_unitaire': l.prix ?? 0, 'animal_id': l.id}]
          : [{'description': [pr.nom, if (_animalNom.isNotEmpty) _animalNom].join(' — '), 'quantite': 1, 'prix_unitaire': pr.prix ?? 0}],
    )));
  }

  // ── Consignes du client ──
  Future<void> _demanderConsignes() async {
    try {
      final res = await ConsignesApi.demander(r['id'].toString());
      _snack('Consignes demandées${res.email ? ' par e-mail' : ''}${res.notifie ? '${res.email ? ' et' : ''} par notification' : ''}');
      if (mounted) { setState(() => _loading = true); _charger(); }
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _voirConsignes() {
    // RDV à plusieurs animaux : consignes animal par animal.
    final detail = _consignes == null ? const <Map<String, dynamic>>[] : animauxDetailRdv(_consignes!);
    final blocs = consignesParAnimal('toilettage', _consignes?['consignes'],
        detail.length > 1
            ? [for (final a in detail) (id: a['id'].toString(), nom: (a['nom'] ?? 'Animal').toString())]
            : [(id: _consignes?['animal_id']?.toString() ?? '', nom: _animalNom)]);
    final plusieurs = detail.length > 1;
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Consignes du client${!plusieurs && _animalNom.isNotEmpty ? ' — $_animalNom' : ''}',
              style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16, color: _ink)),
          const SizedBox(height: 10),
          for (final b in blocs) ...[
            if (plusieurs) Padding(padding: const EdgeInsets.only(bottom: 4),
                child: Text(b.nom, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w800, fontSize: 15, color: _ink))),
            if (plusieurs && b.lignes.isEmpty)
              Text('Aucune consigne pour cet animal.', style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: Colors.grey.shade600)),
            for (final (label, valeur) in b.lignes) ...[
              Text(label, style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13, color: _teal)),
              Text(valeur, style: const TextStyle(fontFamily: 'Galey', fontSize: 14, color: _ink)),
              const SizedBox(height: 8),
            ],
            if (plusieurs) const Divider(height: 18),
          ],
          Text('À reporter si besoin dans la fiche toilettage de l\'animal (consignes permanentes du salon).',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
        ]),
      )),
    );
  }

  // ── Carte de séances ──
  Future<void> _vendreForfait() async {
    final pid = r['prestation_id']?.toString() ?? '';
    final offres = [for (final f in _catalogue)
      if ((f['prestation_id']?.toString() ?? '').isEmpty || f['prestation_id'].toString() == pid) f];
    if (offres.isEmpty) { _snack('Aucune carte ne couvre la prestation de ce rendez-vous.'); return; }
    final choisi = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(padding: EdgeInsets.fromLTRB(20, 16, 20, 2),
            child: Text('Vendre une carte de séances', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16))),
        Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: Text('Cette séance sera la première décomptée.', style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, color: Colors.grey.shade600))),
        for (final f in offres)
          ListTile(
            title: Text(f['nom']?.toString() ?? 'Carte', style: const TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600)),
            subtitle: Text(resumeForfaitToilettage(f), style: const TextStyle(fontFamily: 'Galey', fontSize: 12)),
            onTap: () => Navigator.pop(ctx, f),
          ),
      ])),
    );
    if (choisi == null) return;
    try {
      final fc = await vendreForfaitToilettage(r, choisi);
      if (fc != null && mounted) await _facturerForfait(fc);
      if (mounted) { setState(() => _loading = true); _charger(); }
    } catch (e) {
      _snack('Erreur : $e');
    }
  }

  /// Facture de la carte (une fois, à l'achat) : rattachée à la souscription.
  Future<void> _facturerForfait(ForfaitToilettageClient fc) async {
    String? v(String k) => (_coord[k] ?? '').isEmpty ? null : _coord[k];
    await _go(CreerFacturePage(
      clientNom: v('nom') ?? widget.nomClient, clientPrenom: v('prenom'), clientEmail: v('email'), clientTel: v('tel'),
      clientRue: v('rue'), clientCp: v('cp'), clientVille: v('ville'),
      lignesPrefill: [FacturePrefillLigne(
        designation: 'Carte de séances — ${fc.nom}${_animalNom.isNotEmpty ? ' — $_animalNom' : ''}',
        description: '${fc.total} séance${fc.total > 1 ? 's' : ''} de toilettage, décomptées à chaque rendez-vous',
        prixTTC: fc.prix, quantite: 1, tauxTVA: 20, commune: true)],
      forfaitSouscritId: fc.id,
      sourceAnimalId: r['animal_id']?.toString(),
      clientUid: r['client_uid']?.toString(),
      clientProfileId: r['client_profile_id']?.toString(),
    ));
  }

  Future<void> _retirerDeLaCarte(ForfaitToilettageClient fc) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Ne pas décompter cette séance ?', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
      content: Text('La séance est rendue à la carte « ${fc.nom} » et sera facturée à part.', style: const TextStyle(fontFamily: 'Galey')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ne pas décompter')),
      ],
    ));
    if (ok != true) return;
    await detacherForfaitToilettage(r, fc);
    if (mounted) { setState(() => _loading = true); _charger(); }
  }

  // ── Facture ──
  Future<void> _marquerPayee() async {
    final f = _facture;
    if (f == null) return;
    final mode = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text('Réglée par', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 16))),
        for (final m in const ['Carte bancaire', 'Espèces', 'Virement bancaire', 'Chèque'])
          ListTile(title: Text(m, style: const TextStyle(fontFamily: 'Galey')), onTap: () => Navigator.pop(ctx, m)),
      ])),
    );
    if (mode == null) return;
    final maj = {'statut': 'payee', 'mode_paiement': mode, 'date_paiement': DateTime.now().toUtc().toIso8601String()};
    try {
      await _supa.from('factures').update(maj).eq('id', f['id']);
      setState(() => f.addAll(maj));
      _snack('Paiement enregistré : la facture est acquittée');
    } catch (e) {
      _snack('Erreur : $e');
    }
  }

  // Étape du dossier : état, puis de vrais boutons (Relancer, Saisir…).
  Widget _ligne(String titre, String etat, Color c, List<(String, VoidCallback)> actions) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            SizedBox(width: 92, child: Text(titre, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w700, color: _ink))),
            Expanded(child: Text(etat, style: TextStyle(fontFamily: 'Galey', fontSize: 13, color: c))),
          ]),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final a in actions)
                OutlinedButton(
                  onPressed: a.$2,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _teal, side: const BorderSide(color: _teal),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), minimumSize: const Size(0, 34),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                  child: Text(a.$1, style: const TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w700)),
                ),
            ]),
          ],
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final s = _seance, ct = _contrat, f = _facture;
    final aCompte = (r['client_uid']?.toString() ?? '').isNotEmpty;
    final passee = _debut.isBefore(DateTime.now());
    String eur(Object? v) => '${((v as num?) ?? 0).toStringAsFixed(0)} €';
    final crRedige = s != null && (s['compte_rendu']?.toString() ?? '').trim().isNotEmpty;
    final crPartage = s?['partage_proprietaire'] == true;
    final datePaie = DateTime.tryParse(f?['date_paiement']?.toString() ?? '')?.toLocal();
    return SafeArea(child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 12, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconButton(icon: const Icon(Icons.arrow_back, color: _ink), tooltip: 'Retour', visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero, constraints: const BoxConstraints(minWidth: 36, minHeight: 36), onPressed: () => Navigator.pop(context)),
          const SizedBox(width: 4),
          Expanded(child: Text(widget.prestation, style: const TextStyle(fontFamily: 'Galey', fontSize: 17, fontWeight: FontWeight.w700, color: _ink))),
        ]),
        Padding(
          padding: const EdgeInsets.only(left: 40),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${widget.nomClient} · ${_jour(_debut)} à ${_hm(_debut)}', style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: _muted)),
            if (!_plusieurs && _animalNom.isNotEmpty) Text('Animal : $_animalNom', style: const TextStyle(fontFamily: 'Galey', fontSize: 13, color: _ink)),
          ]),
        ),
        if (_plusieurs) ...[
          const SizedBox(height: 8),
          Text('Plusieurs animaux : un compte rendu par animal ; devis, contrat et facture communs, une ligne par animal.',
              style: TextStyle(fontFamily: 'Galey', fontSize: 12, color: Colors.grey.shade600)),
          const SizedBox(height: 6),
          // « Arya fait, reste Luna » : comptes rendus rédigés et restants.
          Builder(builder: (_) {
            final faits = [for (final a in _detail) if (_crParAnimal[a['id'].toString()] == true) (a['nom'] ?? 'Animal').toString()];
            final restent = [for (final a in _detail) if (_crParAnimal[a['id'].toString()] != true) (a['nom'] ?? 'Animal').toString()];
            final texte = restent.isEmpty ? 'Comptes rendus : tous faits'
                : faits.isEmpty ? 'Comptes rendus : à faire pour ${restent.join(', ')}'
                : 'Comptes rendus : ${faits.join(', ')} fait${faits.length > 1 ? 's' : ''}, reste ${restent.join(', ')}';
            return Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(texte,
                style: TextStyle(fontFamily: 'Galey', fontSize: 13, fontWeight: FontWeight.w700, color: restent.isEmpty ? _vert : _ambre)));
          }),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final a in _detail)
              ChoiceChip(
                label: Text([(a['nom'] ?? 'Animal').toString(), if ((a['motif']?.toString() ?? '').trim().isNotEmpty) a['motif'].toString().trim(),
                    _crParAnimal[a['id'].toString()] == true ? 'fait' : 'à faire'].join(' · '),
                    style: TextStyle(fontFamily: 'Galey', fontSize: 12.5, fontWeight: FontWeight.w700,
                        color: a['id'].toString() == _animalId ? Colors.white : _teal)),
                selected: a['id'].toString() == _animalId, showCheckmark: false,
                selectedColor: _teal, backgroundColor: Colors.white, side: const BorderSide(color: _teal),
                onSelected: (_) { setState(() { _animalChoisi = a['id'].toString(); _loading = true; }); _charger(); },
              ),
          ]),
        ],
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE6E8E6))),
          child: _loading
              ? const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator(color: _teal)))
              : Column(children: [
                  _ligne(_plusieurs ? 'Compte rendu — $_animalNom' : 'Compte rendu',
                      s == null ? (passee ? 'À rédiger' : 'Après la séance') : !crRedige ? 'Fiche remplie, compte rendu à rédiger'
                          : crPartage ? 'Partagé avec le client' : 'Rédigé, non partagé',
                      s == null ? (passee ? _ambre : _muted) : crPartage ? _vert : _ambre,
                      [
                        (s == null ? 'Rédiger' : 'Ouvrir', _ouvrirCompteRendu),
                        if (crRedige && !crPartage && aCompte) ('Partager', _partagerCompteRendu),
                      ]),
                  Builder(builder: (_) {
                    final recues = DateTime.tryParse(_consignes?['consignes_le']?.toString() ?? '')?.toLocal();
                    final demandees = DateTime.tryParse(_consignes?['consignes_demandees_le']?.toString() ?? '')?.toLocal();
                    return _ligne('Consignes',
                        recues != null ? 'Reçues le ${DateFormat('dd/MM').format(recues)}'
                            : demandees != null ? 'Demandées le ${DateFormat('dd/MM').format(demandees)}, en attente' : 'Non demandées',
                        recues != null ? _vert : demandees != null ? _ambre : _muted,
                        [
                          if (recues != null) ('Voir', _voirConsignes)
                          else ...[
                            (demandees != null ? 'Relancer' : 'Demander', _demanderConsignes),
                            ('Saisir', () => _go(RdvConsignesPage(rdvId: r['id'].toString()))),
                          ],
                        ]);
                  }),
                  Builder(builder: (_) {
                    final dv = _devis;
                    final st = dv?['statut']?.toString();
                    return _ligne('Devis',
                        dv == null ? 'Aucun' : '${st == 'accepte' ? 'Accepté' : st == 'refuse' ? 'Refusé' : st == 'envoye' ? 'Envoyé' : 'À envoyer à la fin'} · ${eur(dv['total_ttc'])}',
                        dv == null ? _muted : st == 'accepte' ? _vert : _ambre,
                        [
                          if (dv == null) ('Créer', _creerDevis)
                          else if (st == 'brouillon' || st == 'envoye') ('Modifier', () => _go(DevisPage(modifierId: dv['id'].toString())))
                          else ('Voir', () => _go(const DevisPage())),
                        ]);
                  }),
                  _ligne('Contrat',
                      ct == null ? 'Non généré' : ct['statut'] == 'signe' ? 'Signé'
                          : ct['statut'] == 'partiellement_signe' ? 'Signé par une partie' : 'En attente de signature',
                      ct == null ? _muted : ct['statut'] == 'signe' ? _vert : _ambre,
                      [
                        if (ct == null)
                          ('Générer et envoyer', () async {
                            await genererContratToilettage(context, r, uid: _uid, profileId: _pid, clientNom: widget.nomClient, ouvrir: false);
                            if (mounted) { setState(() => _loading = true); _charger(); }
                          })
                        else ...[
                          ('Voir', () => _go(ContratSignaturePage(token: ct['token'].toString()))),
                          if (ct['statut'] != 'signe' && aCompte)
                            ('Renvoyer', () => _notifier('contrat_invite', 'Contrat de prestation à signer',
                                'Votre toiletteur vous envoie le contrat de votre rendez-vous — vérifiez et signez',
                                {'token': ct['token'], 'url': '$kSiteBaseUrl/signer-contrat/${ct['token']}'}))
                          else if (ct['statut'] != 'signe')
                            ('Envoyer par e-mail', () async {
                              final ok = await envoyerContratParEmail(r, ct['token'].toString(), titre: 'Contrat de prestation toilettage', nomClient: widget.nomClient);
                              _snack(ok ? 'Contrat envoyé par e-mail' : 'Adresse e-mail du client inconnue');
                            }),
                        ],
                      ]),
                  if (_forfait != null || _catalogue.isNotEmpty)
                    Builder(builder: (_) {
                      final fc = _forfait;
                      final fin = fc?.valideJusquAu;
                      return _ligne('Carte',
                          fc == null ? 'Aucune carte de séances'
                              : '${fc.libelle}${fin != null ? ' · valable jusqu\'au ${DateFormat('dd/MM/yyyy').format(fin)}' : ''}'
                                '${fc.facture ? '' : ' · à facturer'}',
                          fc == null ? _muted : fc.facture ? _vert : _ambre,
                          [
                            if (fc == null) ('Vendre une carte', _vendreForfait)
                            else ...[
                              if (!fc.facture) ('Facturer la carte', () => _facturerForfait(fc)),
                              if (f == null) ('Ne pas décompter', () => _retirerDeLaCarte(fc)),
                            ],
                          ]);
                    }),
                  _ligne('Facture',
                      f == null && _forfait != null ? 'Séance décomptée de la carte'
                      : f == null ? (passee ? 'À émettre' : 'Non facturée')
                          : f['statut'] == 'payee'
                              ? 'Payée${datePaie != null ? ' le ${DateFormat('dd/MM').format(datePaie)}' : ''} · ${eur(f['total_ttc'])}'
                              : 'Émise, non payée · ${eur(f['total_ttc'])}',
                      f == null && _forfait != null ? _vert
                      : f == null ? (passee ? _ambre : _muted) : f['statut'] == 'payee' ? _vert : _ambre,
                      [
                        if (f == null && _forfait == null)
                          ('Facturer', () async {
                            await facturerToilettage(context, r, nomClient: widget.nomClient, animal: _animalNom);
                            if (mounted) { setState(() => _loading = true); _charger(); }
                          })
                        else if (f != null) ...[
                          if (f['statut'] != 'payee') ('Marquer payée', _marquerPayee),
                          ('Voir', () => _go(const FacturationPage())),
                          if (aCompte)
                            ('Transmettre', () => _notifier('facture_recue', 'Nouvelle facture — votre toiletteur',
                                'Facture n° ${f['numero_affichage'] ?? f['numero_facture'] ?? ''} · ${((f['total_ttc'] as num?) ?? 0).toStringAsFixed(2)} €',
                                {'facture_id': f['id'], if (f['pdf_url'] != null) 'url': f['pdf_url']})),
                        ],
                      ]),
                  _ligne('Prochain RDV', libelleProchainRdv(_prochain), _prochain != null ? _vert : _muted, [
                    (_prochain == null ? 'Programmer' : 'Programmer un autre', () async {
                      // Plusieurs animaux : un ou plusieurs à cocher dans le formulaire.
                      await _go(ProAgendaPage(nouveauRdv: true,
                          nouveauRdvAnimalId: _plusieurs ? _detail.first['id'].toString() : (_animalId.isEmpty ? null : _animalId),
                          nouveauRdvMotif: r['motif']?.toString(),
                          nouveauRdvAnimaux: _plusieurs ? _detail : null));
                      if (mounted) { setState(() => _loading = true); _charger(); }
                    }),
                  ]),
                ]),
        ),
        const SizedBox(height: 4),
        Text('Le compte rendu partagé (avec vos conseils de soin du pelage) apparaît dans l\'onglet Consultations de l\'animal.',
            style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, color: Colors.grey.shade600)),
        // Fin de séance (comme le vétérinaire) : compte rendu + facture par
        // e-mail, facture acquittée.
        const SizedBox(height: 10),
        SizedBox(width: double.infinity, child: ElevatedButton.icon(
          onPressed: () async {
            await finSeanceToilettage(context, r, nomClient: widget.nomClient, animal: _animalNom);
            if (mounted) { setState(() => _loading = true); _charger(); }
          },
          icon: const Icon(Icons.outgoing_mail, size: 18),
          label: const Text('Fin de séance : envoyer et encaisser', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700)),
          style: ElevatedButton.styleFrom(backgroundColor: _teal, foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
        )),
        Builder(builder: (_) {
          final envoyes = DateTime.tryParse(_consignes?['documents_envoyes_le']?.toString() ?? '')?.toLocal();
          return Padding(
            padding: const EdgeInsets.only(top: 6),
            child: SizedBox(width: double.infinity, child: Text(
              envoyes != null
                  ? 'Documents envoyés au client le ${DateFormat('dd/MM/yyyy').format(envoyes)} à ${DateFormat('HH:mm').format(envoyes)}'
                  : 'Comptes rendus (PDF signés), devis et facture, en un seul e-mail.',
              textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'Galey', fontSize: 11.5, fontWeight: envoyes != null ? FontWeight.w700 : FontWeight.w400,
                  color: envoyes != null ? const Color(0xFF2E7D32) : Colors.grey.shade600),
            )),
          );
        }),
        const Padding(padding: EdgeInsets.only(top: 10, bottom: 6),
            child: Text('Contacter le client', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w700, fontSize: 13.5, color: _ink))),
        ContactCanaux(clientUid: r['client_uid']?.toString(), tel: _coord['tel'], email: _coord['email'], monProfilId: _pid,
            sujet: 'Votre rendez-vous toilettage du ${_jour(_debut)}'),
        const SizedBox(height: 6),
        if (_animalId.isNotEmpty)
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: const Icon(Icons.pets_outlined, color: _teal),
              title: const Text('Fiche toilettage de l\'animal', style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, color: _ink)),
              onTap: () => _go(ToilettageFicheClientPage(animalId: _animalId, animalNom: _animalNom.isEmpty ? 'Animal' : _animalNom, rdvId: r['id'].toString()))),
        if (!widget.depuisAgenda)
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: const Icon(Icons.event_note_outlined, color: _teal),
              title: const Text("Voir le rendez-vous dans l'agenda", style: TextStyle(fontFamily: 'Galey', fontWeight: FontWeight.w600, color: _ink)),
              onTap: () => _go(ProAgendaPage(initialTabIndex: 1, focusRdvId: r['id']?.toString()))),
      ]),
    ));
  }
}
