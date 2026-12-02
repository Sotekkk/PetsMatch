/// Identité de l'acquéreur d'une cession selon sa qualité — miroir de
/// `website/src/lib/acquereur-identite.ts` (garder les deux identiques).
///
/// - Particulier : personne physique (prénom + nom).
/// - Éleveur, Refuge / Association : personne morale — l'identité principale
///   est la structure (raison sociale), `prenom` / `nom` désignent alors son
///   responsable ou représentant.
/// - Autre : au choix, personne physique ou personne morale.
///
/// Stockage (compatible avec les anciennes cessions) : `destinataire_nom` /
/// `nom_acquereur` reçoivent le nom affiché (raison sociale pour une personne
/// morale) ; le détail complet est gardé dans `animaux.acquereur_contact_manuel`
/// et dans les métadonnées des documents.
library;

class IdentiteAcquereur {
  final String qualite;

  /// Choix fait pour « Autre » ('physique' | 'morale') ; ignoré sinon.
  final String typePersonne;
  final String prenom, nom, raisonSociale, siret, rna, email, tel, adresse;

  const IdentiteAcquereur({
    required this.qualite,
    this.typePersonne = 'physique',
    this.prenom = '',
    this.nom = '',
    this.raisonSociale = '',
    this.siret = '',
    this.rna = '',
    this.email = '',
    this.tel = '',
    this.adresse = '',
  });

  bool get morale => typePersonneDe(qualite, typePersonne) == 'morale';
}

String typePersonneDe(String qualite, [String? choixAutre]) {
  if (qualite == 'eleveur' || qualite == 'refuge') return 'morale';
  if (qualite == 'autre') return choixAutre == 'morale' ? 'morale' : 'physique';
  return 'physique';
}

class LibellesIdentite {
  final String structure, structurePh, representant, numeros, adresse;
  final bool siret, rna;
  const LibellesIdentite({
    required this.structure,
    required this.structurePh,
    required this.representant,
    required this.numeros,
    required this.adresse,
    required this.siret,
    required this.rna,
  });
}

LibellesIdentite libellesIdentite(String qualite, [String? choixAutre]) {
  if (qualite == 'eleveur') {
    return const LibellesIdentite(
      structure: "Nom de l'élevage ou raison sociale", structurePh: 'Élevage des Grands Prés',
      representant: 'Responsable', numeros: 'Numéro SIRET, si applicable',
      adresse: 'Adresse professionnelle', siret: true, rna: false,
    );
  }
  if (qualite == 'refuge') {
    return const LibellesIdentite(
      structure: "Nom du refuge ou de l'association", structurePh: 'Refuge des Collines',
      representant: 'Représentant de la structure', numeros: 'Numéro RNA et / ou SIRET, si applicable',
      adresse: 'Adresse de la structure', siret: true, rna: true,
    );
  }
  if (typePersonneDe(qualite, choixAutre) == 'morale') {
    return const LibellesIdentite(
      structure: 'Raison sociale', structurePh: 'Nom de la structure',
      representant: 'Représentant légal', numeros: 'Numéro SIRET ou RNA, si applicable',
      adresse: 'Adresse du siège', siret: true, rna: true,
    );
  }
  return const LibellesIdentite(
    structure: '', structurePh: '', representant: '', numeros: '',
    adresse: 'Adresse postale', siret: false, rna: false,
  );
}

String _p(String? s) => (s ?? '').trim();

/// Prénom + nom de la personne (acquéreur physique, ou représentant).
String nomPersonne(IdentiteAcquereur i) =>
    [_p(i.prenom), _p(i.nom)].where((s) => s.isNotEmpty).join(' ');

/// Identité principale : raison sociale d'une personne morale, sinon prénom + nom.
String nomAffiche(IdentiteAcquereur i) {
  if (i.morale && _p(i.raisonSociale).isNotEmpty) return _p(i.raisonSociale);
  return nomPersonne(i);
}

/// « Représenté par … · SIRET … · RNA … » — complément du registre.
String mentionsComplementaires(IdentiteAcquereur i) {
  if (!i.morale) return '';
  final rep = nomPersonne(i);
  return [
    if (rep.isNotEmpty) 'Représenté par $rep',
    if (_p(i.siret).isNotEmpty) 'SIRET ${_p(i.siret)}',
    if (_p(i.rna).isNotEmpty) 'RNA ${_p(i.rna)}',
  ].join(' · ');
}

bool siretValide(String s) => RegExp(r'^\d{14}$').hasMatch(s.replaceAll(RegExp(r'\s'), ''));
bool rnaValide(String s) => RegExp(r'^W\d{9}$', caseSensitive: false).hasMatch(s.replaceAll(RegExp(r'\s'), ''));

/// Adresse complète : un code postal (rue + code postal + ville).
bool adresseAvecCodePostal(String s) => RegExp(r'\b\d{4,5}\b').hasMatch(s);

/// Premier champ manquant ou invalide (null si tout est bon). [reCession] :
/// don / abandon par un particulier — seule l'identité principale est exigée.
String? erreurIdentite(IdentiteAcquereur i, {bool reCession = false}) {
  final lib = libellesIdentite(i.qualite, i.typePersonne);
  if (i.morale) {
    if (_p(i.raisonSociale).isEmpty) return '${lib.structure} : champ obligatoire.';
  } else if (_p(i.nom).isEmpty || (!reCession && _p(i.prenom).isEmpty)) {
    return reCession ? "Le nom de l'acquéreur est requis." : "Le prénom et le nom de l'acquéreur sont requis.";
  }
  if (_p(i.siret).isNotEmpty && !siretValide(i.siret)) return 'Le numéro SIRET doit comporter 14 chiffres.';
  if (_p(i.rna).isNotEmpty && !rnaValide(i.rna)) return 'Le numéro RNA commence par W suivi de 9 chiffres.';
  if (reCession) return null;
  if (i.morale && (_p(i.prenom).isEmpty || _p(i.nom).isEmpty)) return '${lib.representant} : prénom et nom requis.';
  if (_p(i.email).isEmpty) return "L'email est requis.";
  if (_p(i.tel).isEmpty) return 'Le téléphone est requis.';
  if (_p(i.adresse).isEmpty) return '${lib.adresse} : champ obligatoire.';
  if (!adresseAvecCodePostal(i.adresse)) return '${lib.adresse} incomplète : indiquez aussi le code postal et la ville.';
  return null;
}

String _sansEspaces(String s) => _p(s).replaceAll(RegExp(r'\s'), '');

/// Fiche de contact gardée sur l'animal (`acquereur_contact_manuel`).
Map<String, dynamic> contactDepuisIdentite(IdentiteAcquereur i) {
  final m = i.morale;
  final out = <String, String>{
    'qualite': i.qualite,
    'type_personne': m ? 'morale' : 'physique',
    'raison_sociale': m ? _p(i.raisonSociale) : '',
    'siret': m ? _sansEspaces(i.siret) : '',
    'rna': m ? _sansEspaces(i.rna).toUpperCase() : '',
    'prenom': _p(i.prenom), 'nom': _p(i.nom),
    'tel': _p(i.tel), 'email': _p(i.email), 'adresse': _p(i.adresse),
  };
  out.removeWhere((_, v) => v.isEmpty);
  return out;
}

/// Métadonnées des documents (contrat, certificat) pour un acquéreur.
Map<String, dynamic> metadataIdentite(IdentiteAcquereur i) {
  final m = i.morale;
  String? ouNull(String s) => s.isEmpty ? null : s;
  return {
    'qualite': i.qualite,
    'acquereur_personne_morale': m,
    'acquereur_raison_sociale': m ? ouNull(_p(i.raisonSociale)) : null,
    'acquereur_siret': m ? ouNull(_sansEspaces(i.siret)) : null,
    'acquereur_rna': m ? ouNull(_sansEspaces(i.rna).toUpperCase()) : null,
    'acquereur_prenom': ouNull(_p(i.prenom)),
    'acquereur_nom_famille': ouNull(_p(i.nom)),
    'acquereur_nom': nomAffiche(i),
  };
}

/// Identité reprise d'une ancienne saisie (réservation, cession antérieure) :
/// les anciennes données d'un éleveur / refuge mettaient le nom de la
/// structure dans `nom` sans prénom. Renvoie (prenom, nom, raisonSociale).
(String, String, String) identiteDepuisAncienne(String qualite, String? prenom, String? nom) {
  final p = _p(prenom), n = _p(nom);
  if (typePersonneDe(qualite) == 'morale' && p.isEmpty) return ('', '', n);
  return (p, n, '');
}
