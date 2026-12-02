import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

const _teal = PdfColor.fromInt(0xFF0C5C6C);
const _grey = PdfColor.fromInt(0xFF888888);
const _dark = PdfColor.fromInt(0xFF1F2A2E);

// ─── Helpers ──────────────────────────────────────────────────────────────────

pw.MemoryImage? _sigImage(String? dataUrl) {
  if (dataUrl == null || dataUrl.isEmpty) return null;
  try {
    final b64 = dataUrl.contains(',') ? dataUrl.substring(dataUrl.indexOf(',') + 1) : dataUrl;
    return pw.MemoryImage(base64Decode(b64));
  } catch (_) {
    return null;
  }
}

/// Termes juridiques par espèce (aligné sur website/src/lib/contrat-vente.ts).
/// Termes du contrat par espèce. `pedigree` vide = pas de livre généalogique
/// officiel → le n° d'identification devient obligatoire dans le contrat.
/// ⚠️ Garder identique à `animalTerms()` du site (website/src/lib/contrat-vente.ts).
Map<String, String> _termes(String? espece) {
  switch ((espece ?? '').toLowerCase()) {
    case 'chien':
      return {
        'jeune': 'chiot', 'pedigree': 'LOF ou n° de pedigree (autre club)',
        'vices': 'maladie de Carré, hépatite contagieuse (maladie de Rubarth), parvovirose, '
            'dysplasie coxo-fémorale, atrophie rétinienne, ectopie testiculaire (uniquement si cédé âgé de plus de six mois)',
        'sterilM': '12 mois à compter de la date de naissance pour un mâle',
        'sterilF': '12 mois à compter de la date de naissance pour une femelle (ou après ses premières chaleurs)',
      };
    case 'chat':
      return {
        'jeune': 'chaton', 'pedigree': 'LOOF n°',
        'vices': 'leucopénie infectieuse (typhus), péritonite infectieuse féline (PIF), '
            'virus leucémogène félin (FeLV), virus de l\'immunodéficience féline (FIV)',
        'sterilM': '6 mois à compter de la date de naissance',
        'sterilF': '6 mois à compter de la date de naissance (ou après les premières chaleurs)',
      };
    case 'lapin':
      return {'jeune': 'lapereau', 'pedigree': '',
        'vices': 'myxomatose, maladie hémorragique virale (VHD)', 'sterilM': '5 mois', 'sterilF': '5 mois'};
    case 'cheval':
      return {'jeune': 'poulain', 'pedigree': '',
        'vices': 'cornage chronique, emphysème pulmonaire, immobilité, tic proprement dit avec ou sans usure des dents, boiterie intermittente (stringhalt), uvéite isolée',
        'sterilM': 'à convenir', 'sterilF': 'à convenir'};
    case 'ovin':
      return {'jeune': 'agneau', 'pedigree': '', 'vices': 'clavelée, piétin chronique', 'sterilM': 'à convenir', 'sterilF': 'à convenir'};
    case 'caprin':
      return {'jeune': 'chevreau', 'pedigree': '', 'vices': 'arthrite encéphalite caprine (CAEV), brucellose', 'sterilM': 'à convenir', 'sterilF': 'à convenir'};
    default:
      return {'jeune': 'animal', 'pedigree': '',
        'vices': 'vices rédhibitoires définis aux articles L.213-1 et suivants du code rural', 'sterilM': 'à convenir', 'sterilF': 'à convenir'};
  }
}

String _fmt(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

/// « Nom (puce XXX) » — puce optionnelle.
String? _avecPuce(dynamic nom, dynamic puce) {
  final n = '${nom ?? ''}'.trim();
  if (n.isEmpty) return null;
  final p = '${puce ?? ''}'.trim();
  return p.isEmpty ? n : '$n (puce $p)';
}

pw.TextStyle _body()  => pw.TextStyle(fontSize: 9, color: _dark, lineSpacing: 2.5);
pw.TextStyle _small() => pw.TextStyle(fontSize: 7.5, color: _grey);
pw.TextStyle _bold()  => pw.TextStyle(fontSize: 9, color: _dark, fontWeight: pw.FontWeight.bold);
pw.TextStyle _artTitle() => pw.TextStyle(fontSize: 10, color: _teal, fontWeight: pw.FontWeight.bold, letterSpacing: 0.3);

/// « Label : » (gras) + valeur, une info par ligne.
/// Ligne **omise** si la valeur est vide (pas de tiret ni de blanc à remplir).
/// Acquéreur personne morale (élevage, refuge, société) : la structure est la
/// partie, prénom / nom désignent son représentant (miroir site : contrat-vente.ts).
List<pw.Widget> _structureAcheteur(String rs, String siret, String rna) => rs.trim().isEmpty
    ? const []
    : [_line('Raison sociale', rs), _line('SIRET', siret), _line('RNA', rna)];

/// Nom de signature : « Structure, représentée par Prénom Nom ».
String _signataireAcheteur(String rs, String personne) {
  final r = rs.trim();
  if (r.isEmpty) return personne;
  return personne.trim().isEmpty ? r : '$r, représentée par $personne';
}

pw.Widget _line(String label, String? value) {
  if (value == null || value.trim().isEmpty) return pw.SizedBox();
  return pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 2),
    child: pw.RichText(text: pw.TextSpan(children: [
      pw.TextSpan(text: '$label : ', style: _bold()),
      pw.TextSpan(text: value.trim(), style: _body()),
    ])),
  );
}

pw.Widget _para(String text) => pw.Padding(
  padding: const pw.EdgeInsets.only(bottom: 4),
  child: pw.Text(text, style: _body(), textAlign: pw.TextAlign.justify),
);

/// Un article : titre + corps, rendu uniquement si non désactivé.
pw.Widget? _art(String key, Set<String> off, String titre, List<pw.Widget> corps) {
  if (off.contains(key)) return null;
  return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    pw.SizedBox(height: 9),
    pw.Text(titre, style: _artTitle()),
    pw.SizedBox(height: 3),
    ...corps,
  ]);
}

/// Case à cocher dessinée (pas de police spéciale) : carré bordé, rempli en teal
/// quand coché. + libellé.
pw.Widget _checkbox(bool checked, String label) => pw.Row(
  crossAxisAlignment: pw.CrossAxisAlignment.center,
  children: [
    pw.Container(
      width: 8, height: 8,
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: _dark, width: 0.8),
        color: checked ? _teal : null,
      ),
    ),
    pw.SizedBox(width: 4),
    pw.Text(label, style: pw.TextStyle(fontSize: 8, color: _dark)),
  ],
);

pw.Widget _signBlock(String role, String nom, {String? signature}) {
  final img = _sigImage(signature);
  return pw.Expanded(
    child: pw.Padding(
      padding: const pw.EdgeInsets.only(top: 4, right: 8),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text('$role : $nom', style: pw.TextStyle(fontSize: 8, color: _dark, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 4),
        _checkbox(img != null, 'Lu et approuvé'),
        img != null
            ? pw.Container(height: 46, alignment: pw.Alignment.centerLeft,
                child: pw.Image(img, height: 44, fit: pw.BoxFit.contain))
            : pw.SizedBox(height: 46),
        pw.Container(width: 150, height: 0.6, color: PdfColors.grey500),
        pw.SizedBox(height: 2),
        pw.Text('Date et signature', style: _small()),
      ]),
    ),
  );
}

pw.Widget _copyBanner(String text) => pw.Padding(
  padding: const pw.EdgeInsets.symmetric(vertical: 6),
  child: pw.Text(text, style: pw.TextStyle(fontSize: 8, color: _grey, fontStyle: pw.FontStyle.italic)),
);

// ─── Police PDF ───────────────────────────────────────────────────────────────
// Les polices base-14 du paquet `pdf` ne rendent pas correctement tirets longs,
// guillemets « », apostrophes typographiques… (carrés « tofu »). On embarque
// Noto Sans (via `printing`, mis en cache après le 1er téléchargement).

pw.ThemeData? _cachedTheme;
Future<pw.ThemeData> _pdfTheme() async {
  if (_cachedTheme != null) return _cachedTheme!;
  try {
    Future<pw.Font> load(String p) async =>
        pw.Font.ttf(await rootBundle.load('assets/font/$p'));
    _cachedTheme = pw.ThemeData.withFont(
      base:   await load('NotoSans-Regular.ttf'),
      bold:   await load('NotoSans-Bold.ttf'),
      italic: await load('NotoSans-Italic.ttf'),
    );
  } catch (_) {
    try {
      _cachedTheme = pw.ThemeData.withFont(
        base:   await PdfGoogleFonts.notoSansRegular(),
        bold:   await PdfGoogleFonts.notoSansBold(),
        italic: await PdfGoogleFonts.notoSansItalic(),
      );
    } catch (_) {
      _cachedTheme = pw.ThemeData();
    }
  }
  return _cachedTheme!;
}

// ─── Données communes ─────────────────────────────────────────────────────────

class _Parties {
  final String eleveurNom, eleveurAdresse, eleveurSiret, eleveurTel, eleveurEmail;
  _Parties(this.eleveurNom, this.eleveurAdresse, this.eleveurSiret, this.eleveurTel, this.eleveurEmail);
}

_Parties _parties(Map<String, dynamic> eleveur) {
  final nom = (eleveur['name_elevage'] as String?)?.trim().isNotEmpty == true
      ? eleveur['name_elevage'] as String
      : '${eleveur['firstname'] ?? ''} ${eleveur['lastname'] ?? ''}'.trim();
  final adresse = (eleveur['adress_elevage'] as String?) ?? (eleveur['adress'] as String?) ?? '';
  final siret = (eleveur['siret'] as String?) ?? '';
  var tel = '${eleveur['code_iso_elevage'] ?? '+33'} ${eleveur['numero_elevage'] ?? ''}'.trim();
  tel = tel.replaceAll(RegExp(r'^\+33\s*$'), '');
  // Pros sans numéro d'élevage (pet-sitter…) : téléphone du profil.
  if (tel.isEmpty) tel = (eleveur['phone_number'] ?? eleveur['phone'] ?? '').toString().trim();
  final email = (eleveur['email'] as String?) ?? (eleveur['email_contact'] as String?) ?? '';
  return _Parties(nom, adresse, siret, tel, email);
}

// ─── CONTRAT DE VENTE ─────────────────────────────────────────────────────────

Future<void> genererContratPDF({
  required BuildContext context,
  required Map<String, dynamic> animal,
  required Map<String, dynamic> eleveur,
  String acquereurNom = '', String acquereurAdresse = '', String acquereurEmail = '',
  String acquereurTel = '', String prix = '0', DateTime? dateCession, String notes = '',
}) async {
  final doc = await _contratVenteDoc(animal: animal, eleveur: eleveur, acquereurNom: acquereurNom,
      acquereurAdresse: acquereurAdresse, acquereurEmail: acquereurEmail, acquereurTel: acquereurTel,
      prix: prix, dateCession: dateCession, notes: notes);
  await Printing.layoutPdf(onLayout: (_) => doc.save());
}

Future<Uint8List> contratVentePdfBytes({
  required Map<String, dynamic> animal,
  required Map<String, dynamic> eleveur,
  String acquereurNom = '', String acquereurAdresse = '', String acquereurEmail = '',
  String acquereurTel = '', String prix = '0', DateTime? dateCession, String notes = '',
  String? sigVendeur, String? sigAcheteur,
  String civiliteAcheteur = '', String prenomAcheteur = '', String nomAcheteur = '',
  String cpAcheteur = '', String villeAcheteur = '', String villeNaissance = '',
  String acompte = '', String tranche1 = '', String tva = '', String tvaTaux = '', String modePaiement = '',
  String montantTranche2 = '2 000',
  String mediateurNom = 'Yves Legeay', String mediateurUrl = 'https://snpcc.com/',
  String? sterilisationClause, String villeSignature = '',
  Set<String> clausesOff = const {},
  String raisonSocialeAcheteur = '', String siretAcheteur = '', String rnaAcheteur = '',
}) async => (await _contratVenteDoc(
      animal: animal, eleveur: eleveur, acquereurNom: acquereurNom, acquereurAdresse: acquereurAdresse,
      acquereurEmail: acquereurEmail, acquereurTel: acquereurTel, prix: prix, dateCession: dateCession,
      notes: notes, sigVendeur: sigVendeur, sigAcheteur: sigAcheteur,
      civiliteAcheteur: civiliteAcheteur, prenomAcheteur: prenomAcheteur, nomAcheteur: nomAcheteur,
      cpAcheteur: cpAcheteur, villeAcheteur: villeAcheteur, villeNaissance: villeNaissance,
      acompte: acompte, tranche1: tranche1, tva: tva, tvaTaux: tvaTaux, modePaiement: modePaiement,
      mediateurNom: mediateurNom, mediateurUrl: mediateurUrl,
      montantTranche2: montantTranche2, sterilisationClause: sterilisationClause,
      villeSignature: villeSignature, clausesOff: clausesOff,
      raisonSocialeAcheteur: raisonSocialeAcheteur, siretAcheteur: siretAcheteur, rnaAcheteur: rnaAcheteur,
    )).save();

Future<pw.Document> _contratVenteDoc({
  required Map<String, dynamic> animal,
  required Map<String, dynamic> eleveur,
  String acquereurNom = '', String acquereurAdresse = '', String acquereurEmail = '',
  String acquereurTel = '', String prix = '0', DateTime? dateCession, String notes = '',
  String? sigVendeur, String? sigAcheteur,
  String civiliteAcheteur = '', String prenomAcheteur = '', String nomAcheteur = '',
  String cpAcheteur = '', String villeAcheteur = '', String villeNaissance = '',
  String acompte = '', String tranche1 = '', String tva = '', String tvaTaux = '', String modePaiement = '',
  String montantTranche2 = '2 000',
  String mediateurNom = 'Yves Legeay', String mediateurUrl = 'https://snpcc.com/',
  String? sterilisationClause, String villeSignature = '',
  Set<String> clausesOff = const {},
  String raisonSocialeAcheteur = '', String siretAcheteur = '', String rnaAcheteur = '',
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final t = _termes(animal['espece'] as String?);
  final p = _parties(eleveur);
  final today = _fmt(DateTime.now());
  final dateVente = dateCession != null ? _fmt(dateCession) : today;
  final isMasculin = ['male', 'mâle', 'm'].contains((animal['sexe'] as String? ?? '').toLowerCase());
  final prixDouble = double.tryParse(prix.replaceAll(',', '.').replaceAll(' ', '')) ?? 0;
  final isGratuit = prixDouble == 0;
  final dn = animal['date_naissance'] != null
      ? _fmt(DateTime.tryParse(animal['date_naissance'] as String) ?? DateTime.now()) : '';
  final tranche1Str = tranche1.trim().isNotEmpty
      ? tranche1
      : (isGratuit ? 'néant (cession gratuite)' : prixDouble.toStringAsFixed(0));
  final acheteurNomComplet = [civiliteAcheteur, prenomAcheteur, nomAcheteur]
      .where((s) => s.trim().isNotEmpty).join(' ').trim();
  final acheteurLabel = acheteurNomComplet.isNotEmpty ? acheteurNomComplet : acquereurNom;
  final steril = sterilisationClause ??
      (isMasculin ? t['sterilM'] : t['sterilF']);

  final vices = t['vices'];
  final jeune = t['jeune'];

  final articles = <pw.Widget?>[
    // ── Article 1 ──
    pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.SizedBox(height: 9),
      pw.Text('Article 1 - Objet de la vente', style: _artTitle()),
      pw.SizedBox(height: 3),
      _line('Un $jeune du nom', animal['nom'] as String?),
      _line('De race', animal['race'] as String?),
      _line('Né le', dn.isEmpty ? null : '$dn${villeNaissance.trim().isNotEmpty ? ' à ${villeNaissance.trim()}' : ''}'),
      _line('Sexe', isMasculin ? 'Mâle' : 'Femelle'),
      _line('Couleur / robe', animal['couleur'] as String?),
      _line('Couleur des yeux', animal['couleur_yeux'] as String?),
      _line(
        (t['pedigree'] ?? '').isEmpty
            ? 'Numéro d\'identification (obligatoire)'
            : 'Identification (transpondeur / puce) n°',
        animal['identification'] as String?),
      if ((t['pedigree'] ?? '').isNotEmpty)
        _line('${t['pedigree']}',
            (animal['pedigree_lof'] as String?)?.trim().isNotEmpty == true
                ? animal['pedigree_lof'] as String?
                : animal['pedigree_numero'] as String?),
      _line('Nom du père', _avecPuce(animal['nom_pere'], animal['puce_pere'])),
      _line('Nom de la mère', _avecPuce(animal['nom_mere'], animal['puce_mere'])),
      pw.SizedBox(height: 3),
      _para('L\'animal est cédé avec : un certificat vétérinaire de bonne santé, un carnet de santé '
          'ou passeport, un certificat provisoire d\'identification, un certificat d\'engagement et de '
          'connaissance signé au moins 7 jours avant le départ, et un document d\'information sur '
          'l\'accueil d\'un $jeune.'),
    ]),
    // ── Article 2 ──
    pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.SizedBox(height: 9),
      pw.Text('Article 2 - Prix de vente${steril != null ? ' - Stérilisation' : ''}', style: _artTitle()),
      pw.SizedBox(height: 3),
      _line('Acompte déjà versé', acompte.trim().isEmpty ? null : '${acompte.trim()} €'),
      _line('Tranche 1 (payable au départ effectif de l\'animal)',
          isGratuit && tranche1.trim().isEmpty ? 'néant (cession gratuite)' : '$tranche1Str €'),
      _line('Dont TVA${tvaTaux.trim().isEmpty ? '' : ' (${tvaTaux.trim()} %)'}',
          tva.trim().isEmpty ? null : '${tva.trim()} €'),
      _line('Payé par', modePaiement.trim().isEmpty ? null : modePaiement.trim()),
      if (steril != null) ...[
        pw.SizedBox(height: 3),
        _para('Tranche 2 (payable au terme du délai de stérilisation ($steril) en cas de '
            'non-présentation du certificat de stérilisation établi par un vétérinaire agréé) : '
            '${montantTranche2.trim().isEmpty ? '2 000' : montantTranche2.trim()} euros.'),
        _para('La Tranche 2 n\'est pas due par l\'Acheteur si la stérilisation a été effectuée par le '
            'Vendeur avant la livraison effective de l\'animal.'),
      ],
    ]),
    // ── Articles 3 à 8 (désactivables) ──
    _art('art3', clausesOff, 'Article 3 - Les conditions de la vente', [
      _para('L\'Acheteur s\'engage à détenir l\'animal dans des conditions compatibles avec ses besoins '
          'biologiques et comportementaux et à lui donner des soins attentifs conformément aux obligations '
          'légales (art. D.214-32-1 du code rural).'),
      _para('Responsabilité de l\'Acheteur : en adoptant un animal, l\'Acheteur assume la responsabilité '
          'de son bien-être, ce qui inclut les soins quotidiens et les soins vétérinaires nécessaires. '
          'Si l\'Acheteur souhaite se séparer de l\'animal, il s\'engage à prévenir le Vendeur '
          'prioritairement et dans les plus brefs délais afin que celui-ci l\'aide à trouver une nouvelle famille.'),
      _para('Obligations financières : dès le premier jour, l\'Acheteur est responsable financièrement de '
          'l\'animal (entretien, nourriture, soins vétérinaires et autres besoins).'),
      _para('Proposition d\'une assurance santé animale : le Vendeur peut proposer une mutuelle partenaire '
          'pour aider à couvrir les frais vétérinaires. Le Vendeur n\'est toutefois pas responsable des '
          'frais médicaux de l\'animal après la vente ; la prise en charge médicale relève entièrement de '
          'la responsabilité de l\'Acheteur à compter de la vente.'),
    ]),
    _art('art4', clausesOff, 'Article 4 - Le transfert de propriété', [
      _para('L\'Acheteur déclare avoir été informé et accepter que, quel que soit le mode de règlement, '
          'le Vendeur conserve la propriété de l\'animal jusqu\'à encaissement de la totalité de la somme '
          'convenue, et que cet encaissement conditionne le transfert de propriété. L\'Acheteur convient '
          'qu\'en compensation de la jouissance immédiate de l\'animal il assumera, pendant cette période, '
          'l\'entière responsabilité de tous les risques de perte, vol, accident, décès ou maladie, quelle '
          'qu\'en soit la cause, y compris cas fortuit ou force majeure, à l\'exception de ceux mentionnés '
          'au paragraphe garantie. Le « volet B » de la carte d\'identification I-CAD ne sera adressé au '
          'fichier national qu\'après encaissement de la totalité du prix.'),
    ]),
    _art('art5', clausesOff, 'Article 5 - Les garanties', [
      _para('L\'Acheteur admet avoir été informé de ce que ne sont garantis que les maladies et défauts '
          'définis comme vices rédhibitoires par les articles L.213-1 à L.213-9 du code rural ($vices), '
          'qui surviendraient dans les conditions, modalités et délais déterminés par les articles R.213-3 '
          'à R.213-7 du code rural. Cette garantie donne droit, dans les conditions de ce code, à une '
          'réduction de prix si l\'animal est conservé par l\'Acheteur, ou à un remboursement intégral '
          'contre restitution de l\'animal.'),
      _para('L\'Acheteur ne bénéficie pas de la garantie des vices cachés des articles 1641 et suivants du '
          'code civil ; la vente est assortie de la seule garantie légale des vices rédhibitoires.'),
      _para('L\'Acheteur, ayant le jour de la livraison examiné les caractéristiques de l\'animal, atteste '
          'que celles-ci ne soulèvent de sa part ni réserve ni objection. La vente ne peut être assortie '
          'd\'aucune garantie de confirmation ultérieure, de réussite en élevage, concours, dressage, '
          'expositions ou de conformité au standard.'),
      _para('Préalablement à toute action au titre des garanties, le vétérinaire de l\'Acheteur devra se '
          'rapprocher de celui du Vendeur et lui communiquer par écrit ses constats et diagnostic. Dans '
          'l\'attente de la réponse du Vendeur, l\'animal sera autant que possible conservé en vie et dans '
          'un état permettant les contre-expertises. Toute euthanasie ou intervention non motivée par un '
          'pronostic vital effectuée sans accord écrit du Vendeur décharge ce dernier de toute obligation '
          'de garantie. Le Vendeur ne prend en charge aucun frais vétérinaire qui ne serait du fait de son '
          'propre vétérinaire, sauf accord exprès et écrit préalable.'),
    ]),
    _art('art6', clausesOff, 'Article 6 - Clause de confidentialité', [
      _para('Toutes les informations, de quelque nature que ce soit, que l\'une des Parties a pu recueillir '
          'sur l\'autre, par écrit ou oralement, sont confidentielles. Chaque Partie s\'engage à ne pas les '
          'divulguer ni les communiquer à quiconque, à prendre toute disposition pour en préserver la '
          'confidentialité, et à n\'en faire aucun usage dans un but autre que l\'exécution du présent contrat.'),
    ]),
    _art('art7', clausesOff, 'Article 7 - Droit de rétractation - Non applicable', [
      _para('Lorsque la vente ou la réservation s\'est réalisée à distance, l\'Acheteur reconnaît que '
          'l\'animal entre dans la catégorie visée par l\'article L.221-28 3° du code de la consommation '
          '(« biens confectionnés selon les spécifications du consommateur ou nettement personnalisés »). '
          'Un $jeune est un être vivant unique et irremplaçable, destiné à recevoir l\'affection de son '
          'maître, sans vocation économique. L\'Acheteur reconnaît en conséquence qu\'il ne pourra invoquer '
          'le droit de rétractation issu de l\'article L.221-18 du code de la consommation.'),
    ]),
    _art('art8', clausesOff, 'Article 8 - Clause de règlement amiable préalable obligatoire', [
      _para('En cas de litige ou réclamation relatif au présent contrat (formation, validité, '
          'interprétation, exécution, violation), les Parties tenteront d\'abord de le résoudre à l\'amiable '
          'préalablement à toute instance judiciaire, notamment par la saisine du médiateur '
          '${mediateurNom.trim().isEmpty ? 'de la consommation compétent' : mediateurNom.trim()}'
          '${mediateurUrl.trim().isEmpty ? '' : ' (${mediateurUrl.trim()})'}.'),
    ]),
    if (notes.trim().isNotEmpty)
      pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.SizedBox(height: 9),
        pw.Text('Conditions particulières', style: _artTitle()),
        pw.SizedBox(height: 3),
        _para(notes.trim()),
      ]),
  ].whereType<pw.Widget>().toList();

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    build: (ctx) => [
      pw.Center(child: pw.Text('CONTRAT DE VENTE',
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: _dark, letterSpacing: 1.5))),
      pw.SizedBox(height: 16),

      pw.Text('ENTRE :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Vendeur', p.eleveurNom),
      _line('Demeurant à', p.eleveurAdresse),
      _line('Téléphone', p.eleveurTel),
      _line('SIRET', p.eleveurSiret),
      _line('Email', p.eleveurEmail),
      pw.Text('Le Vendeur', style: pw.TextStyle(fontSize: 8, color: _grey, fontStyle: pw.FontStyle.italic)),
      pw.SizedBox(height: 10),

      pw.Text('ET :', style: _bold()),
      pw.SizedBox(height: 3),
      ..._structureAcheteur(raisonSocialeAcheteur, siretAcheteur, rnaAcheteur),
      _line(raisonSocialeAcheteur.trim().isEmpty ? 'Acheteur' : 'Représentée par', acheteurLabel.isEmpty ? null : acheteurLabel),
      _line(raisonSocialeAcheteur.trim().isEmpty ? 'Demeurant à' : 'Siège', acquereurAdresse),
      _line('Ville, code postal', [cpAcheteur, villeAcheteur].where((s) => s.trim().isNotEmpty).join(' ')),
      _line('Téléphone', acquereurTel),
      _line('Email', acquereurEmail),
      pw.Text('L\'Acheteur', style: pw.TextStyle(fontSize: 8, color: _grey, fontStyle: pw.FontStyle.italic)),

      pw.SizedBox(height: 8),
      pw.Text('Désignés séparément comme la « Partie » et collectivement comme les « Parties ».',
          style: _body()),
      pw.SizedBox(height: 4),
      pw.Text('Il a été convenu ce qui suit :', style: pw.TextStyle(fontSize: 9, color: _dark, fontStyle: pw.FontStyle.italic)),
      pw.SizedBox(height: 4),
      pw.Divider(color: PdfColors.grey300, thickness: 0.5),

      ...articles,

      pw.SizedBox(height: 12),
      pw.Text(villeSignature.trim().isEmpty ? 'Le $dateVente.' : 'Fait à ${villeSignature.trim()}, le $dateVente.', style: _body()),

      pw.SizedBox(height: 8),
      _copyBanner('Contrat établi en deux exemplaires originaux, un pour chaque partie.'),
      pw.Row(children: [
        _signBlock('Le Vendeur', p.eleveurNom, signature: sigVendeur),
        pw.SizedBox(width: 16),
        _signBlock('L\'Acheteur', _signataireAcheteur(raisonSocialeAcheteur, acheteurLabel), signature: sigAcheteur),
      ]),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text('$today · PetsMatch', style: _small())),
    ],
  ));

  return pdf;
}

// ─── CERTIFICAT DE CESSION ────────────────────────────────────────────────────

Future<void> genererCertificatCessionPDF({
  required BuildContext context,
  required Map<String, dynamic> animal,
  required Map<String, dynamic> eleveur,
  String acquereurNom = '', String acquereurAdresse = '', String acquereurEmail = '',
  String acquereurTel = '', String prix = '', DateTime? dateCession, String notes = '',
}) async {
  final doc = await _certificatCessionDoc(animal: animal, eleveur: eleveur, acquereurNom: acquereurNom,
      acquereurAdresse: acquereurAdresse, acquereurEmail: acquereurEmail, acquereurTel: acquereurTel,
      prix: prix, dateCession: dateCession, notes: notes);
  await Printing.layoutPdf(onLayout: (_) => doc.save());
}

Future<Uint8List> certificatCessionPdfBytes({
  required Map<String, dynamic> animal,
  required Map<String, dynamic> eleveur,
  String acquereurNom = '', String acquereurAdresse = '', String acquereurEmail = '',
  String acquereurTel = '', String prix = '', DateTime? dateCession, String notes = '',
  String? sigVendeur, String? sigAcheteur,
  String civiliteAcheteur = '', String prenomAcheteur = '', String nomAcheteur = '',
  String cpAcheteur = '', String villeAcheteur = '',
  String modePaiement = '', String tva = '', String tvaTaux = '',
  String? sterilisationClause, String villeSignature = '',
  String raisonSocialeAcheteur = '', String siretAcheteur = '', String rnaAcheteur = '',
}) async => (await _certificatCessionDoc(
      animal: animal, eleveur: eleveur, acquereurNom: acquereurNom, acquereurAdresse: acquereurAdresse,
      acquereurEmail: acquereurEmail, acquereurTel: acquereurTel, prix: prix, dateCession: dateCession,
      notes: notes, sigVendeur: sigVendeur, sigAcheteur: sigAcheteur,
      civiliteAcheteur: civiliteAcheteur, prenomAcheteur: prenomAcheteur, nomAcheteur: nomAcheteur,
      cpAcheteur: cpAcheteur, villeAcheteur: villeAcheteur, modePaiement: modePaiement,
      tva: tva, tvaTaux: tvaTaux,
      sterilisationClause: sterilisationClause, villeSignature: villeSignature,
      raisonSocialeAcheteur: raisonSocialeAcheteur, siretAcheteur: siretAcheteur, rnaAcheteur: rnaAcheteur,
    )).save();

Future<pw.Document> _certificatCessionDoc({
  required Map<String, dynamic> animal,
  required Map<String, dynamic> eleveur,
  String acquereurNom = '', String acquereurAdresse = '', String acquereurEmail = '',
  String acquereurTel = '', String prix = '', DateTime? dateCession, String notes = '',
  String? sigVendeur, String? sigAcheteur,
  String civiliteAcheteur = '', String prenomAcheteur = '', String nomAcheteur = '',
  String cpAcheteur = '', String villeAcheteur = '',
  String modePaiement = '', String tva = '', String tvaTaux = '',
  String? sterilisationClause, String villeSignature = '',
  String raisonSocialeAcheteur = '', String siretAcheteur = '', String rnaAcheteur = '',
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final t = _termes(animal['espece'] as String?);
  final p = _parties(eleveur);
  final today = _fmt(DateTime.now());
  final dateVente = dateCession != null ? _fmt(dateCession) : today;
  final dn = animal['date_naissance'] != null
      ? _fmt(DateTime.tryParse(animal['date_naissance'] as String) ?? DateTime.now()) : '';
  final isMasculin = ['male', 'mâle', 'm'].contains((animal['sexe'] as String? ?? '').toLowerCase());
  final espece = (animal['espece'] as String? ?? '');
  final especeLabel = espece.isNotEmpty ? (espece[0].toUpperCase() + espece.substring(1)) : '';
  final acheteurLabel = [civiliteAcheteur, prenomAcheteur, nomAcheteur]
      .where((s) => s.trim().isNotEmpty).join(' ').trim();
  final acqLabel = acheteurLabel.isNotEmpty ? acheteurLabel : acquereurNom;

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    build: (ctx) => [
      pw.Center(child: pw.Text('CERTIFICAT DE CESSION',
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: _teal, letterSpacing: 1))),
      pw.SizedBox(height: 3),
      pw.Center(child: pw.Text('Établi conformément aux articles L.214-8 et suivants du code rural', style: _small())),
      pw.SizedBox(height: 16),

      pw.Text('ENTRE :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Vendeur / Cédant', p.eleveurNom),
      _line('Demeurant à', p.eleveurAdresse),
      _line('Téléphone', p.eleveurTel),
      _line('SIRET', p.eleveurSiret),
      _line('Email', p.eleveurEmail),
      pw.SizedBox(height: 8),
      pw.Text('ET :', style: _bold()),
      pw.SizedBox(height: 3),
      ..._structureAcheteur(raisonSocialeAcheteur, siretAcheteur, rnaAcheteur),
      _line(raisonSocialeAcheteur.trim().isEmpty ? 'Acquéreur' : 'Représentée par', acqLabel.isEmpty ? null : acqLabel),
      _line(raisonSocialeAcheteur.trim().isEmpty ? 'Demeurant à' : 'Siège', acquereurAdresse),
      _line('Ville, code postal', [cpAcheteur, villeAcheteur].where((s) => s.trim().isNotEmpty).join(' ')),
      _line('Téléphone', acquereurTel),
      _line('Email', acquereurEmail),

      pw.SizedBox(height: 12),
      pw.Text('Article 1 : Animal cédé', style: _artTitle()),
      pw.SizedBox(height: 3),
      _line('Espèce', especeLabel),
      _line('Race', animal['race'] as String?),
      _line('Sexe', isMasculin ? 'Mâle' : 'Femelle'),
      _line('Nom de l\'animal', animal['nom'] as String?),
      _line('Date de naissance', dn.isEmpty ? null : dn),
      _line(
        (t['pedigree'] ?? '').isEmpty
            ? 'Numéro d\'identification (obligatoire)'
            : 'N° d\'identification (puce / tatouage)',
        animal['identification'] as String?),
      if ((t['pedigree'] ?? '').isNotEmpty)
        _line('${t['pedigree']}',
            (animal['pedigree_lof'] as String?)?.trim().isNotEmpty == true
                ? animal['pedigree_lof'] as String?
                : animal['pedigree_numero'] as String?),
      _line('Nom du père', _avecPuce(animal['nom_pere'], animal['puce_pere'])),
      _line('Nom de la mère', _avecPuce(animal['nom_mere'], animal['puce_mere'])),

      pw.SizedBox(height: 10),
      pw.Text('Article 2 : Conditions de cession', style: _artTitle()),
      pw.SizedBox(height: 3),
      _line('Date effective de cession', dateVente),
      if (prix.trim().isNotEmpty) _line('Prix de cession', '${prix.trim()} euros TTC'),
      _line('Dont TVA${tvaTaux.trim().isEmpty ? '' : ' (${tvaTaux.trim()} %)'}',
          tva.trim().isEmpty ? null : '${tva.trim()} €'),
      _line('Mode de règlement', modePaiement.trim().isEmpty ? null : modePaiement.trim()),
      if (sterilisationClause != null) ...[
        pw.SizedBox(height: 3),
        _para(sterilisationClause),
      ],
      if (notes.trim().isNotEmpty) ...[
        pw.SizedBox(height: 3),
        _para('Conditions particulières : ${notes.trim()}'),
      ],

      pw.SizedBox(height: 10),
      pw.Text('Article 3 : Garanties légales', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le cédant certifie que l\'animal est, à sa connaissance, en bonne santé au jour de la cession. '
          'La cession est soumise aux garanties légales contre les vices rédhibitoires suivants : ${t['vices']}. '
          'Délai de garantie légale : 30 jours à compter de la livraison.'),

      pw.SizedBox(height: 10),
      pw.Text('Article 4 : Documents remis à l\'acquéreur', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Carte d\'identification I-CAD, carnet de santé / passeport européen, certificat vétérinaire de '
          'bonne santé, certificat d\'engagement et de connaissance'
          '${(animal['pedigree_lof'] as String?)?.isNotEmpty == true ? ', document de filiation (${t['pedigree']})' : ''}.'),

      pw.SizedBox(height: 16),
      pw.Text(villeSignature.trim().isEmpty
          ? 'Le ${dateCession != null ? dateVente : today}.'
          : 'Fait à ${villeSignature.trim()}, le ${dateCession != null ? dateVente : today}.', style: _body()),
      pw.SizedBox(height: 8),
      _copyBanner('Document établi en deux exemplaires originaux, un pour chaque partie.'),
      pw.Row(children: [
        _signBlock('Le Vendeur', p.eleveurNom, signature: sigVendeur),
        pw.SizedBox(width: 16),
        _signBlock('L\'Acquéreur', _signataireAcheteur(raisonSocialeAcheteur, acqLabel), signature: sigAcheteur),
      ]),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text('$today - PetsMatch. Ne remplace pas les obligations légales d\'identification (I-CAD)', style: _small())),
    ],
  ));

  return pdf;
}

// ─── CONTRAT DE PRESTATION — GARDE / PET-SITTING ──────────────────────────────

/// Contrat de prestation pet-sitting / promenade (module garde). Mêmes
/// mécanismes de signature que les contrats éleveur (deux blocs signature,
/// image base64). [prestataire] = map profil du pet-sitter (clés `_parties`).
Future<Uint8List> contratGardePdfBytes({
  Map<String, dynamic>? animal,
  required Map<String, dynamic> prestataire,
  String clientNom = '', String clientAdresse = '', String clientEmail = '', String clientTel = '',
  String prestation = '', DateTime? datePrestation, String tarif = '', String notes = '',
  /// Sans tarif convenu : tarifs renseignés par le pet-sitter (déjà mis en forme).
  String grilleTarifs = '',
  String? sigPrestataire, String? sigClient, String villeSignature = '',
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final p = _parties(prestataire);
  final today = _fmt(DateTime.now());
  final dateP = datePrestation != null ? _fmt(datePrestation) : '';
  final espece = (animal?['espece'] as String? ?? '').trim();
  final race = (animal?['race'] as String? ?? '').trim();
  final animalDesc = [
    if (espece.isNotEmpty) espece[0].toUpperCase() + espece.substring(1),
    if (race.isNotEmpty) race,
  ].join(' — ');
  final tarifLabel = tarif.trim().isNotEmpty ? '${tarif.trim()} €'
      : grilleTarifs.trim().isNotEmpty ? grilleTarifs.trim() : 'à convenir';

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    build: (ctx) => [
      pw.Center(child: pw.Text('CONTRAT DE PRESTATION PET-SITTING / PROMENADE',
          style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _teal, letterSpacing: 0.8))),
      pw.SizedBox(height: 16),

      pw.Text('ENTRE LES SOUSSIGNÉS :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Prestataire', p.eleveurNom),
      _line('Demeurant à', p.eleveurAdresse),
      _line('Téléphone', p.eleveurTel),
      _line('SIRET', p.eleveurSiret),
      _line('Email', p.eleveurEmail),
      pw.SizedBox(height: 8),
      pw.Text('ET :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Client', clientNom.trim().isEmpty ? null : clientNom.trim()),
      _line('Demeurant à', clientAdresse.trim().isEmpty ? null : clientAdresse.trim()),
      _line('Téléphone', clientTel.trim().isEmpty ? null : clientTel.trim()),
      _line('Email', clientEmail.trim().isEmpty ? null : clientEmail.trim()),

      pw.SizedBox(height: 10),
      pw.Text('Article 1 : Objet du contrat', style: _artTitle()),
      pw.SizedBox(height: 3),
      if (animal != null) ...[
        _line((animal['nom']?.toString() ?? '').contains(',') ? 'Animaux confiés' : 'Animal confié', animal['nom'] as String?),
        _line('Espèce / race', animalDesc.isEmpty ? null : animalDesc),
        _line('Identification', animal['identification'] as String?),
        _line('Date de naissance', DateTime.tryParse(animal['date_naissance']?.toString() ?? '') == null
            ? null : _fmt(DateTime.parse(animal['date_naissance'].toString()))),
      ] else
        _para('Le présent contrat encadre l\'ensemble des prestations de garde, visite ou '
            'promenade confiées ponctuellement par le Client au Prestataire. Chaque intervention '
            'fait l\'objet d\'une réservation précisant l\'animal concerné, les dates et le tarif.'),
      _line('Prestation', prestation.trim().isEmpty ? 'Garde / visite / promenade' : prestation.trim()),
      _line('Date de la prestation', dateP.isEmpty ? null : dateP),
      _line('Tarif', tarifLabel),

      pw.Text('Article 2 : Conditions d\'accès au domicile', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Client s\'engage à fournir au Prestataire les moyens d\'accès nécessaires (clés, codes) à la '
          'réalisation de la prestation, et à signaler toute consigne particulière de sécurité (alarme, animaux '
          'additionnels, accès restreint).'),

      pw.Text('Article 3 : Soins vétérinaires d\'urgence', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('En cas d\'urgence médicale constatée pendant la prestation, le Prestataire est autorisé à faire appel '
          'au vétérinaire de garde sans délai. Les frais vétérinaires engagés sont intégralement à la charge du '
          'Client et feront l\'objet d\'une facturation. Le Client sera contacté dès que possible.'),

      pw.Text('Article 4 : Responsabilité civile', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Prestataire est couvert par une assurance responsabilité civile professionnelle. Le Client demeure '
          'seul responsable des dommages causés par son animal à des tiers ou à des biens durant la prestation, '
          'dans la limite d\'une garde normalement diligente par le Prestataire.'),

      pw.Text('Article 5 : Comportement & sécurité de l\'animal', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Client certifie que l\'animal est sociable et ne présente pas de comportement agressif connu. '
          'Tout antécédent de morsure, d\'attaque ou de comportement dangereux doit être déclaré avant la première '
          'prestation.'),

      pw.Text('Article 6 : Modalités financières', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le règlement de la prestation est dû selon les modalités convenues entre les parties. En cas '
          'd\'annulation moins de 24 h avant la prestation prévue, celle-ci pourra être facturée en tout ou partie '
          'selon les conditions du Prestataire.'),

      pw.Text('Article 7 : Force majeure & responsabilité médicale', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Prestataire ne peut être tenu responsable du décès ou de la maladie d\'un animal survenant malgré '
          'les soins appropriés, ni en cas de force majeure. Le Prestataire s\'engage à mettre tout en œuvre pour '
          'assurer le bien-être et la sécurité de l\'animal confié.'),

      if (notes.trim().isNotEmpty) ...[
        pw.SizedBox(height: 9),
        pw.Text('Article 8 : Notes complémentaires', style: _artTitle()),
        pw.SizedBox(height: 3),
        _para(notes.trim()),
      ],

      pw.SizedBox(height: 16),
      pw.Text(villeSignature.trim().isEmpty
          ? 'Fait le $today.'
          : 'Fait à ${villeSignature.trim()}, le $today.', style: _body()),
      pw.SizedBox(height: 8),
      _copyBanner('Contrat établi en deux exemplaires originaux, un pour chaque partie.'),
      pw.Row(children: [
        _signBlock('Le Prestataire', p.eleveurNom, signature: sigPrestataire),
        pw.SizedBox(width: 16),
        _signBlock('Le Client', clientNom, signature: sigClient),
      ]),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text('$today - PetsMatch', style: _small())),
    ],
  ));

  return pdf.save();
}

// ─── CONTRAT DE PRESTATION PHOTO ──────────────────────────────────────────────
// ⚠️ Contenu à garder aligné sur website/src/lib/contrat-photographe.ts.

/// Clause de diffusion des images selon le choix du photographe (metadata.autorisation_images).
String clauseDiffusionPhoto(String choix) {
  switch (choix) {
    case 'aucune':
      return "Le Photographe s'interdit toute diffusion des photos réalisées (book, site, réseaux sociaux, portfolio PetsMatch).";
    case 'book_reseaux':
      return "Le Client autorise le Photographe à présenter une sélection des photos dans son book professionnel, sur son site, "
          "ses réseaux sociaux et son portfolio PetsMatch. Toute photo sur laquelle une personne est identifiable ne sera diffusée "
          "qu'avec l'autorisation écrite de cette personne.";
    default:
      return "Le Photographe conserve le droit de présenter les photos dans son book professionnel et son portfolio PetsMatch, "
          "sauf refus exprès du Client. Toute photo sur laquelle une personne est identifiable ne sera diffusée qu'avec "
          "l'autorisation écrite de cette personne.";
  }
}

Future<Uint8List> contratPhotoPdfBytes({
  required Map<String, dynamic> photographe,
  String clientNom = '', String clientContact = '',
  String animaux = '', DateTime? dateShooting, String lieu = '',
  String prestationNom = '', double prixTotal = 0, int acomptePourcentage = 30, int? delaiLivraisonJours,
  String autorisationImages = '', String notes = '',
  String? sigPhotographe, String? sigClient, String villeSignature = '',
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final p = _parties(photographe);
  final today = _fmt(DateTime.now());
  String eur(double v) => '${v.toStringAsFixed(2).replaceAll('.', ',')} €';
  final montantAcompte = (prixTotal * acomptePourcentage).round() / 100;
  final solde = ((prixTotal - montantAcompte) * 100).round() / 100;

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    build: (ctx) => [
      pw.Center(child: pw.Text('CONTRAT DE PRESTATION PHOTOGRAPHIQUE ANIMALIÈRE',
          style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _teal, letterSpacing: 0.8))),
      pw.SizedBox(height: 16),

      pw.Text('ENTRE LES SOUSSIGNÉS :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Photographe', p.eleveurNom),
      _line('Demeurant à', p.eleveurAdresse),
      _line('Téléphone', p.eleveurTel),
      _line('SIRET', p.eleveurSiret),
      _line('Email', p.eleveurEmail),
      pw.SizedBox(height: 8),
      pw.Text('ET :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Client', clientNom.trim().isEmpty ? null : clientNom.trim()),
      _line('Contact', clientContact.trim().isEmpty ? null : clientContact.trim()),

      pw.SizedBox(height: 10),
      pw.Text('Objet du contrat', style: _artTitle()),
      pw.SizedBox(height: 3),
      _line('Prestation', prestationNom.trim().isEmpty ? 'à définir' : prestationNom.trim()),
      _line('Animal(aux)', animaux.trim().isEmpty ? null : animaux.trim()),
      _line('Date du shooting', dateShooting != null ? _fmt(dateShooting) : null),
      _line('Lieu', lieu.trim().isEmpty ? 'à convenir' : lieu.trim()),
      _line('Délai de livraison', delaiLivraisonJours != null && delaiLivraisonJours > 0 ? '$delaiLivraisonJours jours' : 'à convenir'),
      _line('Prix total', eur(prixTotal)),
      _line('Acompte ($acomptePourcentage %)', eur(montantAcompte)),
      _line('Solde à la livraison', eur(solde)),

      pw.Text('Article 1 : Déroulement de la prestation', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Le Photographe s'engage à réaliser la prestation décrite ci-dessus à la date et au lieu convenus. Le Client "
          "s'engage à assurer la présence et la sécurité de l'animal pendant toute la durée de la séance."),

      pw.Text('Article 2 : Livraison des photos', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Les photos retenues sont livrées dans le délai indiqué ci-dessus, via une galerie numérique en ligne. Le nombre "
          "de photos livrées est celui convenu dans la prestation choisie ; des photos supplémentaires peuvent être proposées "
          "en option moyennant supplément."),

      pw.Text("Article 3 : Droits d'usage des photos", style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Le Client bénéficie d'un droit d'usage privé et non commercial des photos livrées (impression, réseaux sociaux "
          "personnels). Toute utilisation commerciale requiert l'accord écrit préalable du Photographe. "
          "${clauseDiffusionPhoto(autorisationImages)}"),

      pw.Text('Article 4 : Modalités financières', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Un acompte de $acomptePourcentage % du montant total est exigé à la réservation pour confirmer la prestation. "
          "Le solde est dû à la livraison des photos. En cas d'annulation moins de 48 h avant la date convenue, l'acompte "
          "est conservé. Un déplacement au-delà du forfait inclus donne lieu à un supplément kilométrique facturé en sus."),

      pw.Text('Article 5 : Responsabilité', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Le Photographe ne peut être tenu responsable en cas d'annulation liée au comportement de l'animal rendant la "
          "séance impossible ; l'acompte reste dans ce cas acquis. Le Client demeure seul responsable des dommages causés "
          "par son animal pendant la séance."),

      if (notes.trim().isNotEmpty) ...[
        pw.Text('Article 6 : Notes complémentaires', style: _artTitle()),
        pw.SizedBox(height: 3),
        _para(notes.trim()),
      ],

      pw.SizedBox(height: 16),
      pw.Text(villeSignature.trim().isEmpty
          ? 'Fait le $today.'
          : 'Fait à ${villeSignature.trim()}, le $today.', style: _body()),
      pw.SizedBox(height: 8),
      _copyBanner('Contrat établi en deux exemplaires originaux, un pour chaque partie.'),
      pw.Row(children: [
        _signBlock('Le Photographe', p.eleveurNom, signature: sigPhotographe),
        pw.SizedBox(width: 16),
        _signBlock('Le Client', clientNom, signature: sigClient),
      ]),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text('$today - PetsMatch', style: _small())),
    ],
  ));

  return pdf.save();
}

// ─── CONTRAT DE PRESTATION TOILETTAGE ─────────────────────────────────────────
// ⚠️ Contenu à garder aligné sur website/src/lib/contrat-toilettage.ts.

Future<Uint8List> contratToilettagePdfBytes({
  required Map<String, dynamic> prestataire,
  String clientNom = '', String clientContact = '',
  String clientAdresse = '', String clientTel = '', String clientEmail = '',
  String animal = '',
  /// Animaux concernés (fiches) : nom, espece, race, identification, date_naissance.
  List<Map<String, dynamic>> animaux = const [],
  DateTime? datePrestation, String lieu = '',
  String prestationNom = '', double prixTotal = 0, String notes = '',
  String? sigPrestataire, String? sigClient, String villeSignature = '',
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final p = _parties(prestataire);
  final today = _fmt(DateTime.now());
  final prix = prixTotal > 0 ? '${prixTotal.toStringAsFixed(2).replaceAll('.', ',')} €' : 'à convenir';
  String sv(dynamic v) => (v ?? '').toString().trim();
  String espRace(Map<String, dynamic> a) {
    final e = sv(a['espece']);
    return [if (e.isNotEmpty) '${e[0].toUpperCase()}${e.substring(1)}', if (sv(a['race']).isNotEmpty) sv(a['race'])].join(' — ');
  }
  String naiss(Map<String, dynamic> a) {
    final d = DateTime.tryParse(sv(a['date_naissance']));
    return d == null ? '' : _fmt(d);
  }
  final fiches = animaux.where((a) => sv(a['nom']).isNotEmpty).toList();
  // Sans contact détaillé : ancien « Contact » (e-mail · téléphone).
  final sansDetail = clientAdresse.trim().isEmpty && clientTel.trim().isEmpty && clientEmail.trim().isEmpty;

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    build: (ctx) => [
      pw.Center(child: pw.Text('CONTRAT DE PRESTATION DE TOILETTAGE',
          style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _teal, letterSpacing: 0.8))),
      pw.SizedBox(height: 16),

      pw.Text('ENTRE LES SOUSSIGNÉS :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Prestataire', p.eleveurNom),
      _line('Demeurant à', p.eleveurAdresse),
      _line('Téléphone', p.eleveurTel),
      _line('SIRET', p.eleveurSiret),
      _line('Email', p.eleveurEmail),
      pw.SizedBox(height: 8),
      pw.Text('ET :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Client', clientNom.trim().isEmpty ? null : clientNom.trim()),
      _line('Demeurant à', clientAdresse.trim().isEmpty ? null : clientAdresse.trim()),
      _line('Téléphone', clientTel.trim().isEmpty ? null : clientTel.trim()),
      _line('Email', clientEmail.trim().isEmpty ? null : clientEmail.trim()),
      if (sansDetail) _line('Contact', clientContact.trim().isEmpty ? null : clientContact.trim()),

      pw.SizedBox(height: 10),
      pw.Text('Objet du contrat', style: _artTitle()),
      pw.SizedBox(height: 3),
      _line('Prestation', prestationNom.trim().isEmpty ? 'à définir' : prestationNom.trim()),
      if (fiches.length > 1)
        _line('Animaux', fiches.map((a) {
          final d = [espRace(a), if (sv(a['identification']).isNotEmpty) 'puce ${sv(a['identification'])}',
              if (naiss(a).isNotEmpty) 'né(e) le ${naiss(a)}'].where((x) => x.isNotEmpty).join(', ');
          return d.isEmpty ? sv(a['nom']) : '${sv(a['nom'])} ($d)';
        }).join(' ; '))
      else if (fiches.length == 1) ...[
        _line('Animal', sv(fiches.first['nom'])),
        _line('Espèce / race', espRace(fiches.first).isEmpty ? null : espRace(fiches.first)),
        _line('Identification', sv(fiches.first['identification']).isEmpty ? null : sv(fiches.first['identification'])),
        _line('Date de naissance', naiss(fiches.first).isEmpty ? null : naiss(fiches.first)),
      ] else
        _line('Animal', animal.trim().isEmpty ? null : animal.trim()),
      _line('Date de la prestation', datePrestation != null ? _fmt(datePrestation) : null),
      _line('Lieu', lieu.trim().isEmpty ? 'à convenir' : lieu.trim()),
      _line('Prix', prix),

      pw.Text('Article 1 : Déroulement de la prestation', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Le Prestataire s'engage à réaliser la prestation de toilettage décrite ci-dessus dans les règles de l'art, avec le "
          "souci du bien-être et de la sécurité de l'animal. Le Client s'engage à récupérer l'animal à l'heure convenue."),

      pw.Text("Article 2 : État de santé et comportement de l'animal", style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Le Client s'engage à signaler au Prestataire, avant toute prestation, tout problème de santé, allergie, traitement en "
          "cours, antécédent comportemental (agressivité, anxiété) ou toute particularité de l'animal susceptible d'affecter le "
          "déroulement de la séance. Le Prestataire se réserve le droit d'interrompre ou de refuser une prestation si l'état de "
          "l'animal le justifie, sans que cela ne donne lieu à remboursement de l'acompte le cas échéant."),

      pw.Text("Article 3 : Constat de l'état de l'animal", style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Le Prestataire examine l'animal à son arrivée et signale au Client toute anomalie constatée (nœuds importants, "
          "lésions cutanées, parasites, etc.) pouvant nécessiter une prestation adaptée ou un tarif complémentaire, accepté "
          "préalablement par le Client."),

      pw.Text('Article 4 : Modalités financières', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Le prix indiqué ci-dessus est dû à l'issue de la prestation, sauf acompte convenu à la réservation. En cas "
          "d'annulation moins de 24 h avant le rendez-vous, un acompte éventuellement versé peut être conservé par le Prestataire."),

      pw.Text('Article 5 : Responsabilité', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Le Prestataire met en œuvre tous les moyens nécessaires pour assurer la sécurité de l'animal pendant la prestation. "
          "Le Client demeure responsable des informations transmises sur l'état de santé et le comportement de son animal ; "
          "toute omission engageant sa responsabilité en cas d'incident."),

      if (notes.trim().isNotEmpty) ...[
        pw.Text('Article 6 : Notes complémentaires', style: _artTitle()),
        pw.SizedBox(height: 3),
        _para(notes.trim()),
      ],

      pw.SizedBox(height: 16),
      pw.Text(villeSignature.trim().isEmpty
          ? 'Fait le $today.'
          : 'Fait à ${villeSignature.trim()}, le $today.', style: _body()),
      pw.SizedBox(height: 8),
      _copyBanner('Contrat établi en deux exemplaires originaux, un pour chaque partie.'),
      pw.Row(children: [
        _signBlock('Le Prestataire', p.eleveurNom, signature: sigPrestataire),
        pw.SizedBox(width: 16),
        _signBlock('Le Client', clientNom, signature: sigClient),
      ]),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text('$today - PetsMatch', style: _small())),
    ],
  ));

  return pdf.save();
}

// ─── CONTRAT D'HÉBERGEMENT EN PENSION ─────────────────────────────────────────
// ⚠️ Contenu à garder aligné sur website/src/lib/contrat-pension.ts.

Future<Uint8List> contratPensionPdfBytes({
  required Map<String, dynamic> prestataire,
  String clientNom = '', String clientContact = '', String clientAdresse = '',
  String animal = '', String puce = '', String logement = '',
  DateTime? dateEntree, DateTime? dateSortie,
  double tarifNuit = 0, int? nbNuits, double reductionPct = 0, double prixTotal = 0,
  int arrhesPourcentage = 0, double arrhesMontant = 0, String soldeMoment = 'arrivee', String notes = '',
  String? sigPrestataire, String? sigClient, String villeSignature = '',
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final p = _parties(prestataire);
  final today = _fmt(DateTime.now());
  String euros(double v) => '${v.toStringAsFixed(2).replaceAll('.', ',')} €';
  final moment = soldeMoment == 'depart' ? "au départ de l'animal" : "à l'arrivée de l'animal";
  final total = prixTotal > 0
      ? '${euros(prixTotal)}${nbNuits != null ? ' ($nbNuits nuit${nbNuits > 1 ? 's' : ''}${reductionPct > 0 ? ', réduction ${reductionPct.toStringAsFixed(0)} %' : ''})' : ''}'
      : null;

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    build: (ctx) => [
      pw.Center(child: pw.Text("CONTRAT D'HÉBERGEMENT EN PENSION ANIMALIÈRE",
          style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _teal, letterSpacing: 0.8))),
      pw.SizedBox(height: 16),

      pw.Text('ENTRE LES SOUSSIGNÉS :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('La Pension', p.eleveurNom),
      _line('Demeurant à', p.eleveurAdresse),
      _line('Téléphone', p.eleveurTel),
      _line('SIRET', p.eleveurSiret),
      _line('Email', p.eleveurEmail),
      pw.SizedBox(height: 8),
      pw.Text('ET :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Propriétaire', clientNom.trim().isEmpty ? null : clientNom.trim()),
      _line('Adresse', clientAdresse.trim().isEmpty ? null : clientAdresse.trim()),
      _line('Contact', clientContact.trim().isEmpty ? null : clientContact.trim()),

      pw.SizedBox(height: 10),
      pw.Text('Objet du contrat', style: _artTitle()),
      pw.SizedBox(height: 3),
      _line('Animal', animal.trim().isEmpty ? null : animal.trim()),
      _line('Identification', puce.trim().isEmpty ? null : puce.trim()),
      _line('Logement', logement.trim().isEmpty ? "à définir à l'admission" : logement.trim()),
      _line("Date d'entrée", dateEntree != null ? _fmt(dateEntree) : null),
      _line('Date de sortie prévue', dateSortie != null ? _fmt(dateSortie) : null),
      _line('Tarif', tarifNuit > 0 ? '${euros(tarifNuit)} / nuit' : 'à convenir'),
      _line('Montant du séjour', total),
      _line('Arrhes à la réservation', arrhesPourcentage > 0
          ? '$arrhesPourcentage % du montant total${arrhesMontant > 0 ? ', soit ${euros(arrhesMontant)}' : ''}' : 'aucune'),
      _line(arrhesPourcentage > 0 ? 'Solde' : 'Règlement du séjour', moment),

      pw.Text("Article 1 : Conditions d'admission", style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("L'animal est admis sous réserve d'être à jour de ses vaccinations obligatoires et traitements antiparasitaires. "
          "Le propriétaire s'engage à fournir tout document sanitaire demandé par la pension à l'admission. En cas de maladie "
          "contagieuse déclarée, la pension se réserve le droit de refuser l'accueil."),
      pw.Text("Article 2 : Soins vétérinaires d'urgence", style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("En cas d'urgence médicale, la pension est autorisée à faire appel au vétérinaire de garde sans délai. Les frais "
          "vétérinaires engagés sont intégralement à la charge du propriétaire et feront l'objet d'une facturation. Le "
          "propriétaire sera contacté dès que possible."),
      pw.Text('Article 3 : Responsabilité civile', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("La pension est couverte par une assurance responsabilité civile professionnelle. Le propriétaire demeure seul "
          "responsable des dommages causés par son animal à des tiers, à d'autres animaux ou aux installations de la pension."),
      pw.Text('Article 4 : Comportement et sécurité', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Le propriétaire certifie que l'animal est sociable et ne présente pas de comportement agressif connu. Tout "
          "antécédent de morsure, d'attaque ou de comportement dangereux doit être déclaré à l'admission."),
      pw.Text('Article 5 : Alimentation', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("L'alimentation standard est assurée par la pension. Tout régime spécifique doit être signalé à l'admission et "
          "accompagné des aliments nécessaires fournis par le propriétaire."),
      pw.Text('Article 6 : Modalités financières', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para(arrhesPourcentage > 0
          ? "Des arrhes de $arrhesPourcentage % du montant total${arrhesMontant > 0 ? ' (${euros(arrhesMontant)})' : ''} sont versées à la "
            "réservation pour confirmer le séjour. En cas d'annulation par le propriétaire, elles restent acquises à la pension ; "
            "en cas d'annulation par la pension, elles sont restituées au double (article L214-1 du Code de la consommation). "
            "Le solde est réglé $moment. Tout séjour commencé est dû dans son intégralité."
          : "Le montant du séjour est réglé $moment. Tout séjour commencé est dû dans son intégralité."),
      pw.Text('Article 7 : Prolongation et sortie', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("Toute prolongation de séjour doit être signalée au préalable et fera l'objet d'une facturation complémentaire. "
          "L'animal non récupéré dans les 72 h suivant la date de sortie prévue, sans contact du propriétaire, pourra être "
          "confié à la SPA ou à une autorité compétente aux frais du propriétaire."),
      pw.Text('Article 8 : Force majeure et responsabilité médicale', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para("La pension ne peut être tenue responsable du décès ou de la maladie d'un animal survenant malgré les soins "
          "appropriés, ni en cas de force majeure. La pension s'engage à mettre tout en œuvre pour assurer le bien-être et la "
          "sécurité de l'animal confié."),
      if (notes.trim().isNotEmpty) ...[
        pw.Text('Article 9 : Notes complémentaires', style: _artTitle()),
        pw.SizedBox(height: 3),
        _para(notes.trim()),
      ],

      pw.SizedBox(height: 16),
      pw.Text(villeSignature.trim().isEmpty
          ? 'Fait le $today.'
          : 'Fait à ${villeSignature.trim()}, le $today.', style: _body()),
      pw.SizedBox(height: 8),
      _copyBanner('Contrat établi en deux exemplaires originaux, un pour chaque partie.'),
      pw.Row(children: [
        _signBlock('La Pension', p.eleveurNom, signature: sigPrestataire),
        pw.SizedBox(width: 16),
        _signBlock('Le Propriétaire', clientNom, signature: sigClient),
      ]),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text('$today - PetsMatch', style: _small())),
    ],
  ));

  return pdf.save();
}

// ─── CONTRAT DE PRESTATION D'ÉDUCATION ────────────────────────────────────────
// ⚠️ Contenu à garder aligné sur website/src/lib/contrat-education.ts.

pw.Widget _ligneRow(String desc, String qte, String pu, String total, {bool header = false}) {
  final style = header
      ? pw.TextStyle(fontSize: 8, color: _teal, fontWeight: pw.FontWeight.bold)
      : _body();
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 3),
    child: pw.Row(children: [
      pw.Expanded(flex: 5, child: pw.Text(desc, style: style)),
      pw.Expanded(flex: 2, child: pw.Text(qte, style: style, textAlign: pw.TextAlign.right)),
      pw.Expanded(flex: 2, child: pw.Text(pu, style: style, textAlign: pw.TextAlign.right)),
      pw.Expanded(flex: 2, child: pw.Text(total, style: style, textAlign: pw.TextAlign.right)),
    ]),
  );
}

Future<Uint8List> contratEducationPdfBytes({
  Map<String, dynamic>? animal,
  required Map<String, dynamic> prestataire,
  String clientNom = '', String clientEmail = '', String clientTel = '', String clientAdresse = '',
  /// Forfait de séances (intitulé) : le montant est celui de la formule complète.
  String forfait = '',
  List<Map<String, dynamic>> lignes = const [],
  double totalTtc = 0,
  DateTime? datePrestation, DateTime? dateValidite,
  String notes = '',
  String? sigPrestataire, String? sigClient, String villeSignature = '',
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final p = _parties(prestataire);
  final today = _fmt(DateTime.now());
  final dateP = datePrestation != null ? _fmt(datePrestation) : '';
  final dateV = dateValidite != null ? _fmt(dateValidite) : '';
  final espece = (animal?['espece'] as String? ?? '').trim();
  final race = (animal?['race'] as String? ?? '').trim();
  final animalDesc = [
    if (espece.isNotEmpty) espece[0].toUpperCase() + espece.substring(1),
    if (race.isNotEmpty) race,
  ].join(' — ');
  String eur(num v) => '${v.toStringAsFixed(2).replaceAll('.', ',')} €';
  final total = totalTtc > 0
      ? totalTtc
      : lignes.fold<double>(0, (s, l) => s + ((l['total'] as num?)?.toDouble() ?? 0));

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    build: (ctx) => [
      pw.Center(child: pw.Text('CONTRAT DE PRESTATION D\'ÉDUCATION CANINE',
          style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _teal, letterSpacing: 0.8))),
      pw.SizedBox(height: 16),

      pw.Text('ENTRE LES SOUSSIGNÉS :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Prestataire', p.eleveurNom),
      _line('Demeurant à', p.eleveurAdresse),
      _line('Téléphone', p.eleveurTel),
      _line('SIRET', p.eleveurSiret),
      _line('Email', p.eleveurEmail),
      pw.SizedBox(height: 8),
      pw.Text('ET :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Client', clientNom.trim().isEmpty ? null : clientNom.trim()),
      _line('Demeurant à', clientAdresse.trim().isEmpty ? null : clientAdresse.trim()),
      _line('Téléphone', clientTel.trim().isEmpty ? null : clientTel.trim()),
      _line('Email', clientEmail.trim().isEmpty ? null : clientEmail.trim()),
      if (forfait.trim().isNotEmpty) ...[pw.SizedBox(height: 6), _line('Formule', forfait.trim())],

      pw.SizedBox(height: 10),
      pw.Text('Article 1 : Objet du contrat', style: _artTitle()),
      pw.SizedBox(height: 3),
      if (animal != null) ...[
        _line((animal['nom']?.toString() ?? '').contains(',') ? 'Animaux' : 'Animal', animal['nom'] as String?),
        _line('Espèce / race', animalDesc.isEmpty ? null : animalDesc),
        _line('N° de puce', (animal['identification']?.toString() ?? '').trim().isEmpty ? null : animal['identification'].toString().trim()),
        _line('Date de naissance', DateTime.tryParse(animal['date_naissance']?.toString() ?? '') == null
            ? null : _fmt(DateTime.parse(animal['date_naissance'].toString()))),
      ],
      _line('Date de la prestation', dateP.isEmpty ? null : dateP),
      _line('Devis valable jusqu\'au', dateV.isEmpty ? null : dateV),
      if (animal == null)
        _para('Le Prestataire s\'engage à réaliser, pour le compte du Client, la ou les séances '
            'd\'éducation canine / comportementalisme décrites ci-dessous, selon les modalités '
            'convenues entre les parties.'),

      pw.SizedBox(height: 8),
      pw.Text('Détail de la prestation', style: _bold()),
      pw.SizedBox(height: 4),
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF1F5F4)),
        child: _ligneRow('Prestation', 'Qté', 'P.U.', 'Total', header: true),
      ),
      if (lignes.isNotEmpty)
        ...lignes.map((l) => _ligneRow(
              (l['description'] ?? '').toString(),
              '${l['quantite'] ?? 1}',
              eur((l['prix_unitaire'] as num?) ?? 0),
              eur((l['total'] as num?) ?? 0),
            ))
      else
        _ligneRow('Prestation d\'éducation canine', '1', eur(total), eur(total)),
      pw.Divider(color: PdfColors.grey300, height: 12),
      pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Total TTC : ${eur(total)}', style: _bold()),
      ),

      pw.SizedBox(height: 10),
      pw.Text('Article 2 : Engagement du Client', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Client s\'engage à être présent (ou à faire présenter l\'animal par une personne '
          'majeure de son entourage) aux séances convenues, et à appliquer les consignes de suivi '
          'transmises par le Prestataire entre les séances.'),

      pw.Text('Article 3 : Comportement & sécurité de l\'animal', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Client certifie que l\'animal est à jour de ses vaccins et déclare tout antécédent '
          'de morsure, d\'attaque ou de comportement dangereux avant la première séance. Le '
          'Prestataire se réserve le droit d\'interrompre une séance en cas de danger pour les '
          'personnes présentes.'),

      pw.Text('Article 4 : Responsabilité civile', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Prestataire est couvert par une assurance responsabilité civile professionnelle. '
          'Le Client demeure seul responsable des dommages causés par son animal à des tiers ou à '
          'des biens durant la prestation.'),

      pw.Text('Article 5 : Modalités financières & annulation', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le règlement de la prestation est dû selon les modalités convenues entre les parties. '
          'En cas d\'annulation moins de 24 h avant une séance prévue, celle-ci pourra être '
          'facturée en tout ou partie selon les conditions du Prestataire.'),

      pw.Text('Article 6 : Résultats & obligation de moyens', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Prestataire s\'engage à mettre en œuvre les moyens professionnels appropriés à '
          'l\'éducation ou la rééducation comportementale de l\'animal. Les résultats dépendent '
          'également de l\'implication du Client et de facteurs propres à l\'animal ; le '
          'Prestataire est tenu à une obligation de moyens, non de résultat.'),

      if (notes.trim().isNotEmpty) ...[
        pw.SizedBox(height: 9),
        pw.Text('Article 7 : Notes complémentaires', style: _artTitle()),
        pw.SizedBox(height: 3),
        _para(notes.trim()),
      ],

      pw.SizedBox(height: 16),
      pw.Text(villeSignature.trim().isEmpty
          ? 'Fait le $today.'
          : 'Fait à ${villeSignature.trim()}, le $today.', style: _body()),
      pw.SizedBox(height: 8),
      _copyBanner('Contrat établi en deux exemplaires originaux, un pour chaque partie.'),
      pw.Row(children: [
        _signBlock('Le Prestataire', p.eleveurNom, signature: sigPrestataire),
        pw.SizedBox(width: 16),
        _signBlock('Le Client', clientNom, signature: sigClient),
      ]),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text('$today - PetsMatch', style: _small())),
    ],
  ));

  return pdf.save();
}

// ─── CONTRAT DE PRESTATION SANTÉ (OSTÉOPATHIE / KINÉSITHÉRAPIE) ───────────────
// Même structure que contratEducationPdfBytes, wording adapté aux soins
// para-médicaux (ostéo/kiné) — profils santé/maréchal-ferrant.

Future<Uint8List> contratSantePdfBytes({
  Map<String, dynamic>? animal,
  required Map<String, dynamic> prestataire,
  String clientNom = '', String clientEmail = '', String clientTel = '',
  List<Map<String, dynamic>> lignes = const [],
  double totalTtc = 0,
  DateTime? datePrestation, DateTime? dateValidite,
  String notes = '',
  String? sigPrestataire, String? sigClient, String villeSignature = '',
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final p = _parties(prestataire);
  final today = _fmt(DateTime.now());
  final dateP = datePrestation != null ? _fmt(datePrestation) : '';
  final dateV = dateValidite != null ? _fmt(dateValidite) : '';
  final espece = (animal?['espece'] as String? ?? '').trim();
  final race = (animal?['race'] as String? ?? '').trim();
  final animalDesc = [
    if (espece.isNotEmpty) espece[0].toUpperCase() + espece.substring(1),
    if (race.isNotEmpty) race,
  ].join(' — ');
  String eur(num v) => '${v.toStringAsFixed(2).replaceAll('.', ',')} €';
  final total = totalTtc > 0
      ? totalTtc
      : lignes.fold<double>(0, (s, l) => s + ((l['total'] as num?)?.toDouble() ?? 0));

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    build: (ctx) => [
      pw.Center(child: pw.Text('CONTRAT DE PRESTATION DE SOINS PARA-MÉDICAUX',
          style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _teal, letterSpacing: 0.8))),
      pw.Center(child: pw.Text('(ostéopathie / kinésithérapie animale)',
          style: pw.TextStyle(fontSize: 9, color: _grey))),
      pw.SizedBox(height: 16),

      pw.Text('ENTRE LES SOUSSIGNÉS :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Prestataire', p.eleveurNom),
      _line('Demeurant à', p.eleveurAdresse),
      _line('Téléphone', p.eleveurTel),
      _line('SIRET', p.eleveurSiret),
      _line('Email', p.eleveurEmail),
      pw.SizedBox(height: 8),
      pw.Text('ET :', style: _bold()),
      pw.SizedBox(height: 3),
      _line('Le Client', clientNom.trim().isEmpty ? null : clientNom.trim()),
      _line('Téléphone', clientTel.trim().isEmpty ? null : clientTel.trim()),
      _line('Email', clientEmail.trim().isEmpty ? null : clientEmail.trim()),

      pw.SizedBox(height: 10),
      pw.Text('Article 1 : Objet du contrat', style: _artTitle()),
      pw.SizedBox(height: 3),
      if (animal != null) ...[
        _line('Animal', animal['nom'] as String?),
        _line('Espèce / race', animalDesc.isEmpty ? null : animalDesc),
      ],
      _line('Date de la prestation', dateP.isEmpty ? null : dateP),
      _line('Devis valable jusqu\'au', dateV.isEmpty ? null : dateV),
      if (animal == null)
        _para('Le Prestataire s\'engage à réaliser, pour le compte du Client, la ou les '
            'consultations / séances de soins para-médicaux décrites ci-dessous, selon les '
            'modalités convenues entre les parties.'),

      pw.SizedBox(height: 8),
      pw.Text('Détail de la prestation', style: _bold()),
      pw.SizedBox(height: 4),
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF1F5F4)),
        child: _ligneRow('Prestation', 'Qté', 'P.U.', 'Total', header: true),
      ),
      if (lignes.isNotEmpty)
        ...lignes.map((l) => _ligneRow(
              (l['description'] ?? '').toString(),
              '${l['quantite'] ?? 1}',
              eur((l['prix_unitaire'] as num?) ?? 0),
              eur((l['total'] as num?) ?? 0),
            ))
      else
        _ligneRow('Consultation / séance de suivi', '1', eur(total), eur(total)),
      pw.Divider(color: PdfColors.grey300, height: 12),
      pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Total TTC : ${eur(total)}', style: _bold()),
      ),

      pw.SizedBox(height: 10),
      pw.Text('Article 2 : Nature de la prestation', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Prestataire intervient à titre de soin para-médical non conventionnel '
          '(ostéopathie et/ou kinésithérapie animale). Il ne se substitue pas à un acte '
          'vétérinaire et ne pose aucun diagnostic médical ni ne prescrit de traitement. '
          'Le Client est invité à consulter un vétérinaire en cas de suspicion de pathologie.'),

      pw.Text('Article 3 : Comportement & sécurité de l\'animal', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Client certifie que l\'animal ne présente pas de contre-indication médicale '
          'connue aux soins pratiqués et déclare tout antécédent de morsure, d\'attaque ou de '
          'comportement dangereux avant la première séance. Le Prestataire se réserve le droit '
          'd\'interrompre une séance en cas de danger pour les personnes présentes.'),

      pw.Text('Article 4 : Responsabilité civile', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Prestataire est couvert par une assurance responsabilité civile professionnelle. '
          'Le Client demeure seul responsable des dommages causés par son animal à des tiers ou à '
          'des biens durant la prestation.'),

      pw.Text('Article 5 : Modalités financières & annulation', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le règlement de la prestation est dû selon les modalités convenues entre les parties. '
          'En cas d\'annulation moins de 24 h avant une séance prévue, celle-ci pourra être '
          'facturée en tout ou partie selon les conditions du Prestataire.'),

      pw.Text('Article 6 : Résultats & obligation de moyens', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para('Le Prestataire s\'engage à mettre en œuvre les moyens professionnels appropriés aux '
          'soins pratiqués. Les résultats dépendent également de l\'état de l\'animal et de '
          'facteurs qui lui sont propres ; le Prestataire est tenu à une obligation de moyens, '
          'non de résultat.'),

      if (notes.trim().isNotEmpty) ...[
        pw.SizedBox(height: 9),
        pw.Text('Article 7 : Notes complémentaires', style: _artTitle()),
        pw.SizedBox(height: 3),
        _para(notes.trim()),
      ],

      pw.SizedBox(height: 16),
      pw.Text(villeSignature.trim().isEmpty
          ? 'Fait le $today.'
          : 'Fait à ${villeSignature.trim()}, le $today.', style: _body()),
      pw.SizedBox(height: 8),
      _copyBanner('Contrat établi en deux exemplaires originaux, un pour chaque partie.'),
      pw.Row(children: [
        _signBlock('Le Prestataire', p.eleveurNom, signature: sigPrestataire),
        pw.SizedBox(width: 16),
        _signBlock('Le Client', clientNom, signature: sigClient),
      ]),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text('$today - PetsMatch', style: _small())),
    ],
  ));

  return pdf.save();
}

// ─── FACTURE ──────────────────────────────────────────────────────────────────

/// Facture de vente d'un animal. Montants TTC ; si [tvaTaux] > 0, la TVA est
/// considérée incluse dans [montantTtc] et détaillée (HT / TVA / TTC).
Future<Uint8List> factureVentePdfBytes({
  required Map<String, dynamic> eleveur,
  required Map<String, dynamic> animal,
  required String numero,
  required double montantTtc,
  double acompte = 0,
  double tvaTaux = 0,
  String acquereurNom = '',
  String acquereurAdresse = '',
  String acquereurEmail = '',
  String acquereurTel = '',
  String modePaiement = '',
  DateTime? date,
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final p = _parties(eleveur);
  final d = date ?? DateTime.now();
  final dateStr = '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  String eur(double v) => '${v.toStringAsFixed(2).replaceAll('.', ',')} €';

  final assujetti = tvaTaux > 0;
  final ht = assujetti ? montantTtc / (1 + tvaTaux / 100) : montantTtc;
  final tva = montantTtc - ht;
  final reste = montantTtc - acompte;

  final especeRace = [animal['espece'], animal['race']]
      .where((e) => e != null && '$e'.trim().isNotEmpty).join(' — ');
  final design = [
    if ('${animal['nom'] ?? ''}'.trim().isNotEmpty) 'Animal : ${animal['nom']}',
    if (especeRace.isNotEmpty) especeRace,
    if ('${animal['identification'] ?? ''}'.trim().isNotEmpty) 'Puce n° ${animal['identification']}',
    if ('${animal['date_naissance'] ?? ''}'.toString().length >= 10)
      'Né(e) le ${'${animal['date_naissance']}'.substring(8, 10)}/${'${animal['date_naissance']}'.substring(5, 7)}/${'${animal['date_naissance']}'.substring(0, 4)}',
  ].join('  ·  ');

  pw.Widget totLine(String label, String value, {bool bold = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
        child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.Text(label, style: bold ? _bold() : _body()),
          pw.Text(value, style: bold ? _bold() : _body()),
        ]),
      );

  pdf.addPage(pw.Page(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 44, 40, 44),
    build: (context) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text('FACTURE', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: _dark, letterSpacing: 1.5)),
      pw.SizedBox(height: 2),
      pw.Text('N° $numero   ·   $dateStr', style: _small()),
      pw.SizedBox(height: 16),

      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text('Émetteur', style: _bold()),
          pw.SizedBox(height: 2),
          _line('Nom', p.eleveurNom),
          _line('Adresse', p.eleveurAdresse),
          _line('SIRET', p.eleveurSiret),
          _line('Téléphone', p.eleveurTel),
          _line('Email', p.eleveurEmail),
        ])),
        pw.SizedBox(width: 20),
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text('Client', style: _bold()),
          pw.SizedBox(height: 2),
          _line('Nom', acquereurNom.trim().isEmpty ? null : acquereurNom.trim()),
          _line('Adresse', acquereurAdresse.trim().isEmpty ? null : acquereurAdresse.trim()),
          _line('Téléphone', acquereurTel.trim().isEmpty ? null : acquereurTel.trim()),
          _line('Email', acquereurEmail.trim().isEmpty ? null : acquereurEmail.trim()),
        ])),
      ]),
      pw.SizedBox(height: 18),

      pw.Text('Désignation', style: _bold()),
      pw.SizedBox(height: 3),
      _para(design.isEmpty ? 'Cession d\'un animal de compagnie' : 'Cession d\'un animal de compagnie — $design'),
      pw.SizedBox(height: 14),

      pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400, width: 0.6)),
        child: pw.Column(children: [
          if (assujetti) ...[
            totLine('Total HT', eur(ht)),
            totLine('TVA (${tvaTaux.toString().replaceAll('.', ',')} %)', eur(tva)),
          ],
          totLine('Total TTC', eur(montantTtc), bold: true),
          if (acompte > 0) ...[
            pw.Divider(color: PdfColors.grey300, height: 10),
            totLine('Acompte déjà versé', '- ${eur(acompte)}'),
            totLine('Reste à payer', eur(reste), bold: true),
          ],
        ]),
      ),
      pw.SizedBox(height: 10),
      if (modePaiement.trim().isNotEmpty) _line('Mode de règlement', modePaiement.trim()),
      if (!assujetti)
        pw.Text('TVA non applicable, art. 293 B du CGI.', style: _small()),

      pw.Spacer(),
      pw.Center(child: pw.Text('Facture générée via PetsMatch le $dateStr', style: _small())),
    ]),
  ));

  return pdf.save();
}

// ─── CERTIFICAT D'ENGAGEMENT ET DE CONNAISSANCE ───────────────────────────────
// Loi n° 2021-1539 · Décret n° 2022-1012 du 18 juillet 2022.
// ⚠️ Contenu par espèce à garder identique au rendu web
// (website/src/app/certificat/[token]/page.tsx — objet CONTENT).

class _CertContent {
  final String intro;
  final List<List<String>> physio; // [titre, contenu]
  final List<List<String>> psycho;
  final List<String> sante;
  final List<String> documents;
  final List<List<String>> budget; // [poste, montant]
  final String identNote;
  const _CertContent(this.intro, this.physio, this.psycho, this.sante,
      this.documents, this.budget, this.identNote);
}

const Map<String, _CertContent> _kCertContent = {
  'chien': _CertContent(
    "Ce certificat a pour objectif de vous donner toutes les informations pour accueillir votre chien au mieux, et de vous engager à respecter ses besoins. Il est établi conformément à la Loi n° 2021-1539 et au décret n° 2022-1012 du 18 juillet 2022.",
    [
      ['Boire', "Votre animal doit avoir en permanence de l'eau fraîche et propre à sa disposition. Adaptez la hauteur et la forme des gamelles à la taille de votre chien."],
      ['Dormir', "Un chien dort en moyenne 12h/jour en discontinu. Prévoyez-lui un coin calme et sécurisé (panier, coussin) où il sera respecté dans son repos."],
      ['Manger', "Le chien est carnivore. Prévoyez une alimentation adaptée à son âge, son poids et sa dépense physique. Deux repas par jour minimum sont recommandés pour limiter le risque de torsion d'estomac. Consultez votre vétérinaire pour toute transition alimentaire."],
    ],
    [
      ['Mastiquer et renifler', "Ces comportements instinctifs permettent au chien de canaliser son énergie et de réduire son stress. Encouragez-les avec des promenades variées, tapis de fouille, jouets et friandises naturelles."],
      ['Socialiser', "Le chien est une espèce sociale. Il a besoin d'interactions positives avec d'autres chiens et avec des humains tout au long de sa vie. Un chiot exposé à des environnements variés dès ses premiers mois sera plus équilibré."],
      ['Sortir et se dépenser', "Au-delà de la dépense physique quotidienne indispensable, le chien a besoin de stimulation mentale. Jouets, jeux de recherche, éducation positive : variez les activités pour prévenir l'ennui."],
      ['Éducation', "Instaurez des règles cohérentes dès l'arrivée du chien. Les commandements essentiels (stop, rappel) sont indispensables pour sa sécurité. Évitez toute méthode coercitive (art. R214-24 du Code rural)."],
    ],
    [
      "Vaccination : première injection dès 7-8 semaines, rappels annuels selon le protocole vétérinaire.",
      "Visite annuelle chez le vétérinaire même en l'absence de problèmes apparents.",
      "Nettoyage régulier des oreilles et des yeux avec des produits adaptés à l'espèce.",
      "Entretien du pelage adapté au type de poil (brossage, tonte si nécessaire).",
      "Contrôle du tartre dentaire ; brossage, friandises à mâcher recommandés.",
      "Vérification et taille des griffes si elles ne s'usent pas naturellement.",
      "Antiparasitaires (puces, tiques, vers) selon les recommandations de votre vétérinaire.",
      "Stérilisation recommandée sauf projet d'élevage (à discuter avec votre vétérinaire).",
    ],
    [
      "Carnet de santé à jour avec les vaccinations effectuées",
      "Certificat de cession (présent document)",
      "Justificatif d'identification (puce électronique ou tatouage — obligatoire avant cession)",
      "Certificat de naissance / livre des origines si chien de race inscrit au LOF",
      "Passeport européen si déplacements à l'étranger prévus",
    ],
    [
      ['Alimentation', '50 à 150 € / mois selon la taille'],
      ['Soins vétérinaires (suivi courant)', '200 € / an minimum'],
      ['Antiparasitaires & vaccins', '100 à 200 € / an'],
      ['Matériel (panier, laisse, jouets)', "150 à 300 € à l'arrivée"],
      ['Assurance santé animale', '20 à 60 € / mois (recommandée)'],
      ['Toilettage (selon la race)', '30 à 80 € toutes les 6 à 8 semaines'],
    ],
    "En cas de changement d'adresse ou de propriétaire, signalez-le à I-CAD : 09 77 40 30 77 ou i-cad.fr",
  ),
  'chat': _CertContent(
    "Ce certificat a pour objectif de vous donner toutes les informations pour accueillir votre chat au mieux, et de vous engager à respecter ses besoins. Il est établi conformément à la Loi n° 2021-1539 et au décret n° 2022-1012 du 18 juillet 2022.",
    [
      ['Boire', "Le chat boit peu et préfère l'eau courante ou une fontaine. Éloignez la gamelle d'eau de la gamelle de nourriture. Une alimentation humide (pâtée) contribue à son hydratation."],
      ['Dormir', "Le chat dort entre 12 et 16h par jour. Prévoyez plusieurs zones de repos en hauteur où il se sentira en sécurité. Respectez ses périodes de sommeil."],
      ['Manger', "Le chat est un carnivore strict. Son alimentation doit être riche en protéines animales. Plusieurs petits repas par jour sont préférables. Évitez les aliments interdits (oignon, ail, chocolat, raisins)."],
    ],
    [
      ['Chasser et jouer', "L'instinct de chasse est fondamental chez le chat. Prévoyez des sessions de jeu quotidiennes avec des jouets stimulant cet instinct (cannes à plumes, souris). Cela prévient l'ennui et l'obésité."],
      ['Griffer', "Le griffage est un besoin naturel permettant de marquer son territoire et d'entretenir ses griffes. Mettez à disposition des griffoirs adaptés à la taille de votre chat."],
      ['Environnement enrichi', "Le chat a besoin d'explorer, grimper et se cacher. Arbres à chat, cachettes, fenêtres accessibles sont essentiels. Pour un chat d'intérieur, l'enrichissement est encore plus important."],
      ['Socialisation', "L'exposition à l'humain dès les premières semaines de vie est déterminante pour son sociabilité. Respectez son rythme et évitez de le forcer à des interactions non désirées."],
    ],
    [
      "Vaccination : typhus, coryza, leucose si sorties — rappels annuels.",
      "Visite vétérinaire annuelle, plus fréquente à partir de 7 ans (chat senior).",
      "Nettoyage des oreilles et des yeux si nécessaire (sécrétions, cérumen).",
      "Entretien du pelage (brossage régulier, surtout pour les chats à poils longs).",
      "Contrôle dentaire ; tartres fréquents chez le chat.",
      "Antiparasitaires (puces, tiques, vers intestinaux) selon protocole vétérinaire.",
      "Stérilisation recommandée entre 4 et 6 mois sauf projet d'élevage.",
    ],
    [
      "Carnet de santé avec vaccinations à jour",
      "Certificat de cession (présent document)",
      "Justificatif d'identification (puce ou tatouage — obligatoire avant cession)",
      "Pedigree LOOF si chat de race",
    ],
    [
      ['Alimentation', '30 à 80 € / mois'],
      ['Soins vétérinaires (suivi courant)', '150 à 300 € / an'],
      ['Litière', '20 à 50 € / mois'],
      ['Matériel (griffoir, jouets, arbre à chat)', "100 à 250 € à l'arrivée"],
      ['Assurance santé animale', '15 à 40 € / mois'],
    ],
    "En cas de changement de propriétaire, signalez-le à I-CAD : 09 77 40 30 77 ou i-cad.fr",
  ),
  'lapin': _CertContent(
    "Ce certificat vous informe des besoins essentiels de votre lapin et formalise vos engagements envers son bien-être, conformément à la Loi n° 2021-1539.",
    [
      ['Alimentation', "Le lapin est herbivore strict. Le foin doit représenter 80% de son alimentation (disponible à volonté). Complétez avec des légumes verts frais (persil, roquette, endive) et limitez les granulés. Évitez les laitues iceberg, les choux en grande quantité et tout aliment sucré."],
      ['Eau', "Eau fraîche disponible en permanence. Le biberon ou la gamelle sont tous deux adaptés ; nettoyez-les quotidiennement."],
      ['Espace', "Un lapin a besoin d'un minimum de 4 m² d'espace de vie. Le confinement permanent dans une cage est contraire à son bien-être. Prévoyez des sorties quotidiennes dans un espace sécurisé."],
    ],
    [
      ['Enrichissement', "Le lapin a besoin de mâcher, creuser et explorer. Mettez à sa disposition des jouets adaptés (blocs de bois non traité, tunnels, cartons). Cela prévient les stéréotypies."],
      ['Vie en duo', "Le lapin est grégaire. Il souffre de la solitude. Il est fortement recommandé d'adopter des lapins par paires (stérilisés ou de même sexe)."],
    ],
    [
      "Vaccination contre la myxomatose et la VHD (VHD1 + VHD2) — rappels annuels obligatoires.",
      "Visite vétérinaire annuelle et en urgence à la moindre modification du transit intestinal.",
      "Stérilisation recommandée (prévient les cancers de l'utérus chez la femelle, fréquents après 4 ans).",
      "Contrôle des dents (les incisives et molaires poussent en continu ; le foin les use naturellement).",
      "Entretien des griffes toutes les 4 à 8 semaines.",
    ],
    [
      "Certificat de cession (présent document)",
      "Carnet de santé avec vaccinations si débutées",
    ],
    [
      ['Alimentation (foin, légumes, granulés)', '20 à 40 € / mois'],
      ['Soins vétérinaires + vaccins', '100 à 200 € / an'],
      ['Litière', '15 à 30 € / mois'],
      ['Matériel (cage, jouets, accessoires)', "100 à 200 € à l'arrivée"],
    ],
    "",
  ),
  'default': _CertContent(
    "Ce certificat vous informe des besoins essentiels de votre animal et formalise vos engagements envers son bien-être, conformément à la Loi n° 2021-1539 du 30 novembre 2021.",
    [
      ['Alimentation', "Fournissez une alimentation adaptée à l'espèce, à l'âge et au poids de l'animal. Consultez un vétérinaire ou un spécialiste pour établir une ration équilibrée."],
      ['Eau', "Eau fraîche disponible en permanence, renouvelée quotidiennement."],
      ['Espace et logement', "Prévoyez un espace de vie suffisant et adapté aux besoins spécifiques de l'espèce (température, humidité, lumière)."],
    ],
    [
      ['Enrichissement', "Offrez à votre animal des stimulations adaptées à son espèce : jeux, exploration, activité physique. L'ennui peut générer des troubles comportementaux."],
      ['Socialisation', "Respectez les besoins sociaux propres à l'espèce. Certains animaux vivent en groupe, d'autres sont solitaires. Renseignez-vous auprès d'un spécialiste."],
    ],
    [
      "Consultez un vétérinaire spécialisé dans l'espèce dès l'arrivée de l'animal et au minimum une fois par an.",
      "Respectez le protocole de vaccination et de vermifugation adapté à l'espèce.",
      "Surveillez tout changement de comportement, d'appétit ou d'aspect physique.",
      "Prévenez ou faites traiter tout parasitisme interne ou externe.",
    ],
    [
      "Certificat de cession (présent document)",
      "Carnet de santé ou document sanitaire si disponible",
    ],
    [
      ['Alimentation', "Variable selon l'espèce"],
      ['Soins vétérinaires', '100 à 300 € / an minimum'],
      ['Matériel et logement', "Variable selon l'espèce"],
    ],
    "",
  ),
};

_CertContent _certContent(String? espece) =>
    _kCertContent[(espece ?? '').toLowerCase()] ?? _kCertContent['default']!;

pw.Widget _certHeading(String lettre, String titre) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 12, bottom: 4),
      child: pw.Row(children: [
        pw.Container(
          width: 14, height: 14, alignment: pw.Alignment.center,
          decoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFE8F4F6), shape: pw.BoxShape.circle),
          child: pw.Text(lettre, style: pw.TextStyle(fontSize: 8, color: _teal, fontWeight: pw.FontWeight.bold)),
        ),
        pw.SizedBox(width: 6),
        pw.Text(titre, style: _artTitle()),
      ]),
    );

pw.Widget _certBesoin(List<String> item) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 3),
      child: pw.RichText(text: pw.TextSpan(children: [
        pw.TextSpan(text: '${item[0]} — ', style: _bold()),
        pw.TextSpan(text: item[1], style: _body()),
      ])),
    );

pw.Widget _certPuce(String texte, {String marque = '•'}) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2),
      child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text('$marque ', style: _body()),
        pw.Expanded(child: pw.Text(texte, style: _body())),
      ]),
    );

/// PDF du certificat d'engagement — `cert` = ligne `certificats_engagement`,
/// `eleveur` = map profil (cf. `_mapEleveur` de contrat_signature_page.dart).
Future<Uint8List> certificatEngagementPdfBytes({
  required Map<String, dynamic> cert,
  required Map<String, dynamic> eleveur,
  String? sigAcheteur,
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final p = _parties(eleveur);
  final espece = (cert['espece'] as String? ?? '');
  final especeLabel = espece.isNotEmpty ? (espece[0].toUpperCase() + espece.substring(1)) : '—';
  final c = _certContent(espece);
  final today = _fmt(DateTime.now());
  final dateRemise = cert['date_remise'] != null
      ? _fmt(DateTime.tryParse('${cert['date_remise']}')?.toLocal() ?? DateTime.now())
      : today;
  final dateLimite = cert['date_limite_signature'] != null
      ? DateTime.tryParse('${cert['date_limite_signature']}')?.toLocal()
      : null;
  final dateSig = cert['date_signature_acquereur'] != null
      ? _fmt(DateTime.tryParse('${cert['date_signature_acquereur']}')?.toLocal() ?? DateTime.now())
      : null;
  final acqNom = '${cert['acquereur_prenom'] ?? ''} ${cert['acquereur_nom'] ?? ''}'.trim();
  final dnA = cert['date_naissance_animal'] != null
      ? _fmt(DateTime.tryParse('${cert['date_naissance_animal']}') ?? DateTime.now())
      : '';
  final prix = cert['prix'];
  final prixStr = (prix != null && '$prix'.trim().isNotEmpty)
      ? '${(prix is num ? prix.toStringAsFixed(prix % 1 == 0 ? 0 : 2) : '$prix')} €'
      : null;
  final modalite = (cert['modalite_cession'] as String? ?? 'vente');
  final idClean = '${cert['id'] ?? ''}'.replaceAll('-', '');
  final ref = 'CERT-${(idClean.length >= 8 ? idClean.substring(0, 8) : idClean).toUpperCase()}';

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    build: (ctx) => [
      pw.Center(child: pw.Text('CERTIFICAT D\'ENGAGEMENT ET DE CONNAISSANCE',
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold, color: _teal, letterSpacing: 0.6))),
      pw.SizedBox(height: 3),
      pw.Center(child: pw.Text('Loi n° 2021-1539 · Décret n° 2022-1012 du 18 juillet 2022 · Réf. $ref', style: _small())),
      pw.SizedBox(height: 10),
      _para(c.intro),

      _certHeading('A', 'Parties'),
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text('Cédant', style: _bold()),
          _line('Nom', p.eleveurNom),
          _line('Adresse', p.eleveurAdresse),
          _line('SIRET', p.eleveurSiret),
          _line('Téléphone', p.eleveurTel),
          _line('Email', p.eleveurEmail),
          _line('Date de remise', dateRemise),
        ])),
        pw.SizedBox(width: 20),
        pw.Expanded(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text('Acquéreur', style: _bold()),
          _line('Nom', acqNom.isEmpty ? null : acqNom),
          _line('Email', cert['acquereur_email'] as String?),
          _line('Téléphone', cert['acquereur_telephone'] as String?),
          _line('Adresse', cert['acquereur_adresse'] as String?),
        ])),
      ]),

      _certHeading('B', 'Animal concerné'),
      _line('Nom', cert['nom_animal'] as String?),
      _line('Espèce', especeLabel),
      _line('Race', cert['race'] as String?),
      _line('Date de naissance', dnA.isEmpty ? null : dnA),
      _line('Identification', cert['num_identification'] as String?),
      _line('Modalité', modalite == 'gratuit' ? 'Cession gratuite' : modalite == 'adoption' ? 'Adoption' : 'Vente'),
      if (prixStr != null) _line('Prix', prixStr),

      _certHeading('C', 'Besoins physiologiques'),
      ...c.physio.map(_certBesoin),

      _certHeading('D', 'Besoins comportementaux et psychologiques'),
      ...c.psycho.map(_certBesoin),

      _certHeading('E', 'Santé'),
      ...c.sante.map((s) => _certPuce(s, marque: '☑')),

      _certHeading('F', 'Dépenses à prévoir'),
      ...c.budget.map((b) => pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 1.5),
            child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              pw.Expanded(child: pw.Text(b[0], style: _body())),
              pw.Text(b[1], style: _bold()),
            ]),
          )),
      if (c.identNote.isNotEmpty) ...[
        pw.SizedBox(height: 3),
        pw.Text(c.identNote, style: _small()),
      ],

      _certHeading('G', 'Documents remis avec l\'animal'),
      ...c.documents.map((d) => _certPuce(d, marque: '□')),

      if (dateLimite != null) ...[
        _certHeading('H', 'Délai de réflexion légal ($especeLabel)'),
        _para('Pour les ${espece}s, l\'acquéreur dispose de 7 jours calendaires à compter de la remise du '
            'certificat ($dateRemise) avant de pouvoir le signer. Signature possible à partir du '
            '${_fmt(dateLimite)}. Aucune somme ne peut être perçue pendant ce délai.'),
      ],

      _certHeading('I', 'Signatures'),
      pw.Row(children: [
        pw.Expanded(child: pw.Padding(
          padding: const pw.EdgeInsets.only(top: 4, right: 8),
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('Le Cédant : ${p.eleveurNom}', style: pw.TextStyle(fontSize: 8, color: _dark, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 4),
            pw.Text('Remis le $dateRemise', style: _small()),
            pw.SizedBox(height: 46),
            pw.Container(width: 150, height: 0.6, color: PdfColors.grey500),
            pw.SizedBox(height: 2),
            pw.Text('Signature électronique PetsMatch', style: _small()),
          ]),
        )),
        pw.SizedBox(width: 16),
        _signBlock('L\'Acquéreur', cert['signataire_nom'] as String? ?? acqNom, signature: sigAcheteur),
      ]),
      pw.SizedBox(height: 4),
      if (dateSig != null)
        pw.Text('Signé le $dateSig — « Je m\'engage à respecter les besoins de l\'animal. »',
            style: pw.TextStyle(fontSize: 8, color: _teal, fontStyle: pw.FontStyle.italic)),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text('$today · Document généré via PetsMatch · Réf. ${cert['id'] ?? ''}', style: _small())),
    ],
  ));

  return pdf.save();
}


// ─── CONTRAT DE RÉSERVATION ───────────────────────────────────────────────────
// Modèle fourni par l'éleveuse (Pomsky de la Luna), généralisé : le nom de
// l'élevage remplace « POMSKY DE LA LUNA », vendeur et futur acheteur sont
// remplis depuis les profils / la fiche. Variante association : réservation
// d'adoption (participation aux frais, pas de tranche de stérilisation).
// Miroir : website/src/lib/contrat-reservation.ts.

Future<Uint8List> contratReservationPdfBytes({
  required Map<String, dynamic> animal,
  required Map<String, dynamic> eleveur,
  bool isAssociation = false,
  String acquereurNom = '', String acquereurAdresse = '', String acquereurEmail = '', String acquereurTel = '',
  String civiliteAcheteur = '', String prenomAcheteur = '', String nomAcheteur = '',
  String cpAcheteur = '', String villeAcheteur = '',
  String acompte = '', String modePaiementAcompte = '', String prixTotal = '',
  bool clauseSterilisation = false, String montantTranche2 = '', String delaiSterilisation = '',
  String ageMinimumVente = '12 semaines', String delaiRecuperation = '6 mois',
  DateTime? dateReservation, String notes = '',
  String? sigVendeur, String? sigAcheteur, String villeSignature = '',
  String raisonSocialeAcheteur = '', String siretAcheteur = '', String rnaAcheteur = '',
}) async {
  final pdf = pw.Document(theme: await _pdfTheme());
  final t = _termes(animal['espece'] as String?);
  final p = _parties(eleveur);
  final jeune = t['jeune'] ?? 'animal';
  final today = _fmt(DateTime.now());
  final dateStr = dateReservation != null ? _fmt(dateReservation) : today;
  final dn = animal['date_naissance'] != null
      ? _fmt(DateTime.tryParse(animal['date_naissance'].toString()) ?? DateTime.now()) : '';
  final representant = '${eleveur['firstname'] ?? ''} ${eleveur['lastname'] ?? ''}'.trim();
  final nomStructure = p.eleveurNom.toUpperCase();
  final acheteurNomComplet = [civiliteAcheteur, prenomAcheteur, nomAcheteur]
      .where((s) => s.trim().isNotEmpty).join(' ').trim();
  final acheteurLabel = acheteurNomComplet.isNotEmpty ? acheteurNomComplet : acquereurNom;
  double num(String s) => double.tryParse(s.replaceAll(',', '.').replaceAll(' ', '')) ?? 0;
  String eur(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  final prix = num(prixTotal);
  final ac = num(acompte);
  final tranche1 = prix > 0 ? prix - ac : 0.0;

  final vendeurLbl = isAssociation ? 'L\'Association' : 'Le Vendeur';
  final acheteurLbl = isAssociation ? 'Le Futur Adoptant' : 'Le Futur Acheteur';
  final contratFinal = isAssociation ? 'contrat d\'adoption' : 'contrat de vente';
  final prixLbl = isAssociation ? 'participation aux frais' : 'prix';
  final acheteurDu = isAssociation ? 'du Futur Adoptant' : 'du Futur Acheteur';
  final acheteurAu = isAssociation ? 'au Futur Adoptant' : 'au Futur Acheteur';

  final articles = <pw.Widget>[
    pw.SizedBox(height: 9),
    pw.Text('Article 1 - Objet du contrat', style: _artTitle()),
    pw.SizedBox(height: 3),
    _para('$acheteurLbl réserve auprès ${isAssociation ? 'de l\'Association' : 'du Vendeur'}, pour en devenir '
        'le futur propriétaire, le $jeune désigné :'),
    _line('Nom', animal['nom'] as String?),
    _line('Race', animal['race'] as String?),
    _line('Né le', dn.isEmpty ? null : dn),
    _line('Identification', animal['identification'] as String?),
    _line('Père', _avecPuce(animal['nom_pere'], animal['puce_pere'])),
    _line('Mère', _avecPuce(animal['nom_mere'], animal['puce_mere'])),

    pw.SizedBox(height: 9),
    pw.Text('Article 2 - Réservation', style: _artTitle()),
    pw.SizedBox(height: 3),
    _para('Le présent contrat de réservation devient valide une fois complété, signé et retourné '
        '${isAssociation ? 'à l\'Association' : 'au Vendeur'} et accompagné du règlement de l\'acompte à hauteur de '
        '${ac > 0 ? '${eur(ac)} euros' : '………… euros'}, qui viendra en déduction du $prixLbl final.'),

    pw.SizedBox(height: 9),
    pw.Text('Article 3 - Paiement', style: _artTitle()),
    pw.SizedBox(height: 3),
    pw.Row(children: [
      pw.Text('L\'acompte sera versé par : ', style: _body()),
      _checkbox(modePaiementAcompte == 'virement', 'Virement'),
      pw.SizedBox(width: 10),
      _checkbox(modePaiementAcompte == 'cheque', 'Chèque'),
      pw.SizedBox(width: 10),
      _checkbox(modePaiementAcompte == 'especes', 'Espèces'),
      if (modePaiementAcompte.isNotEmpty && !const ['virement', 'cheque', 'especes'].contains(modePaiementAcompte)) ...[
        pw.SizedBox(width: 10),
        _checkbox(true, modePaiementAcompte),
      ],
    ]),
    _para('Le solde sera réglé comme décrit à l\'article 6.'),

    pw.SizedBox(height: 9),
    pw.Text('Article 4 - Annulation', style: _artTitle()),
    pw.SizedBox(height: 3),
    _para('En cas d\'annulation du contrat de réservation par $acheteurLbl avant la signature du $contratFinal '
        'final, l\'acompte ne sera en aucun cas restitué.'),
    _para('$nomStructure peut se prévaloir de mettre fin à une réservation dans un ou plusieurs des cas suivants : '
        'i) problème de santé du $jeune découvert après le jour de la réservation, ii) décès du $jeune, '
        'iii) découverte d\'une difficulté liée aux futures conditions d\'accueil du $jeune qui pourrait mettre en '
        'péril sa santé ou son équilibre.'),
    _para('Dans ces cas-là, $nomStructure procèdera, au choix $acheteurDu, soit au remboursement total de l\'acompte, '
        'soit proposera un autre $jeune suivant disponibilité.'),

    pw.SizedBox(height: 9),
    pw.Text('Article 5 - Information', style: _artTitle()),
    pw.SizedBox(height: 3),
    _para('$nomStructure s\'engage à donner $acheteurAu des nouvelles régulières '
        'du $jeune ${isAssociation ? 'jusqu\'à son départ' : 'tout au long du sevrage'}.'),

    pw.SizedBox(height: 9),
    pw.Text('Article 6 - ${isAssociation ? 'Contrat d\'adoption' : 'Contrat de vente'}', style: _artTitle()),
    pw.SizedBox(height: 3),
    _para(isAssociation
        ? 'L\'Association et le Futur Adoptant finaliseront l\'adoption par la signature du contrat d\'adoption '
          'définitif. La réservation pourra être annulée au-delà de $delaiRecuperation si l\'animal n\'a pas été '
          'récupéré par sa famille ; dans ce cas, aucun acompte ne sera restitué.'
        : 'Le Vendeur et le Futur Acheteur finaliseront la vente par la signature du contrat définitif de vente '
          'de l\'animal, au plus tôt à ses $ageMinimumVente. La vente pourra être annulée au-delà des '
          '$delaiRecuperation du $jeune si celui-ci n\'a pas été récupéré par sa famille ; dans ce cas, aucun '
          'acompte ne sera restitué.'),
    _para('Un certificat d\'engagement et de connaissance des besoins de l\'animal devra être signé par '
        '${acheteurLbl.replaceFirst('Le ', 'le ')} au moins 7 jours avant le départ de l\'animal.'),

    pw.SizedBox(height: 9),
    pw.Text('Article 7 - ${isAssociation ? 'Participation aux frais' : 'Prix${clauseSterilisation ? ' - Stérilisation' : ''}'}',
        style: _artTitle()),
    pw.SizedBox(height: 3),
    _para('Le $prixLbl ${isAssociation ? 'est fixée' : 'du $jeune est fixé'} à '
        '${prix > 0 ? '${eur(prix)} euros' : '………… euros'}. ${isAssociation ? 'Elle' : 'Le prix'} est décomposé${isAssociation ? 'e' : ''} comme suit :'),
    _line('Acompte', ac > 0 ? '${eur(ac)} €' : null),
    _line(isAssociation ? 'Solde (payable au départ de l\'animal)' : 'Tranche 1 (payable au départ effectif du $jeune)',
        prix > 0 ? '${eur(tranche1)} €' : null),
    if (!isAssociation && clauseSterilisation) ...[
      _para('Tranche 2 (payable au terme du délai de stérilisation '
          '[${delaiSterilisation.trim().isEmpty ? 'à compter de la date de naissance' : delaiSterilisation.trim()}] '
          'en cas de non-présentation du certificat de stérilisation par un vétérinaire agréé) : '
          '${montantTranche2.trim().isEmpty ? '………… ' : '${montantTranche2.trim()} '}euros.'),
      _para('La Tranche 2 n\'est pas due par l\'Acheteur si la stérilisation a été effectuée par le Vendeur '
          'avant la livraison effective de l\'animal.'),
    ],
    if (notes.trim().isNotEmpty) ...[
      pw.SizedBox(height: 9),
      pw.Text('Conditions particulières', style: _artTitle()),
      pw.SizedBox(height: 3),
      _para(notes.trim()),
    ],
  ];

  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    build: (ctx) => [
      pw.Center(child: pw.Text(isAssociation ? 'CONTRAT DE RÉSERVATION D\'ADOPTION' : 'CONTRAT DE RÉSERVATION',
          style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: _dark, letterSpacing: 1.5))),
      pw.SizedBox(height: 16),
      pw.Text('ENTRE :', style: _bold()),
      pw.SizedBox(height: 3),
      _line(isAssociation ? 'Association' : 'Vendeur',
          representant.isNotEmpty && representant != p.eleveurNom ? '${p.eleveurNom}, représenté par $representant' : p.eleveurNom),
      _line('Demeurant à', p.eleveurAdresse),
      _line(isAssociation ? 'RNA / SIRET' : 'SIRET', p.eleveurSiret),
      _line('Téléphone', p.eleveurTel),
      _line('Email', p.eleveurEmail),
      pw.Text(vendeurLbl, style: pw.TextStyle(fontSize: 8, color: _grey, fontStyle: pw.FontStyle.italic)),
      pw.SizedBox(height: 10),
      pw.Text('ET :', style: _bold()),
      pw.SizedBox(height: 3),
      ..._structureAcheteur(raisonSocialeAcheteur, siretAcheteur, rnaAcheteur),
      _line(raisonSocialeAcheteur.trim().isEmpty ? 'Nom' : 'Représentée par', acheteurLabel.isEmpty ? null : acheteurLabel),
      _line(raisonSocialeAcheteur.trim().isEmpty ? 'Demeurant à' : 'Siège', acquereurAdresse),
      _line('Ville, code postal', [cpAcheteur, villeAcheteur].where((s) => s.trim().isNotEmpty).join(' ')),
      _line('Téléphone', acquereurTel),
      _line('Email', acquereurEmail),
      pw.Text(acheteurLbl, style: pw.TextStyle(fontSize: 8, color: _grey, fontStyle: pw.FontStyle.italic)),
      pw.SizedBox(height: 8),
      pw.Text('Désignés séparément comme la « Partie » et collectivement comme les « Parties ».', style: _body()),
      pw.SizedBox(height: 4),
      pw.Text('Il a été convenu ce qui suit :', style: pw.TextStyle(fontSize: 9, color: _dark, fontStyle: pw.FontStyle.italic)),
      pw.SizedBox(height: 4),
      pw.Divider(color: PdfColors.grey300, thickness: 0.5),
      ...articles,
      pw.SizedBox(height: 12),
      pw.Text(villeSignature.trim().isEmpty ? 'Le $dateStr.' : 'Fait à ${villeSignature.trim()}, le $dateStr.', style: _body()),
      pw.SizedBox(height: 8),
      _copyBanner('« Lu et approuvé » — contrat établi en deux exemplaires, un pour chaque partie.'),
      pw.Row(children: [
        _signBlock(vendeurLbl, p.eleveurNom, signature: sigVendeur),
        pw.SizedBox(width: 16),
        _signBlock(acheteurLbl, _signataireAcheteur(raisonSocialeAcheteur, acheteurLabel), signature: sigAcheteur),
      ]),
      pw.SizedBox(height: 6),
      pw.Center(child: pw.Text('$today · PetsMatch', style: _small())),
    ],
  ));
  return pdf.save();
}
