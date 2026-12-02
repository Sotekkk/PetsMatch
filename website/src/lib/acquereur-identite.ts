/**
 * Identité de l'acquéreur d'une cession selon sa qualité — règle commune au
 * site (CessionModal) et à l'appli (lib/utils/acquereur_identite.dart).
 *
 * - Particulier : personne physique (prénom + nom).
 * - Éleveur, Refuge / Association : personne morale — l'identité principale
 *   est la structure (raison sociale), `prenom` / `nom` désignent alors son
 *   responsable ou représentant.
 * - Autre : au choix, personne physique ou personne morale.
 *
 * Stockage (compatible avec les anciennes cessions) : `destinataire_nom` /
 * `nom_acquereur` reçoivent le nom affiché (raison sociale pour une personne
 * morale) ; le détail complet est gardé dans `animaux.acquereur_contact_manuel`
 * et dans les métadonnées des documents.
 */

export type TypePersonne = 'physique' | 'morale';

export interface IdentiteAcquereur {
  qualite: string;
  /** Choix fait pour « Autre » ; ignoré pour les autres qualités. */
  typePersonne?: TypePersonne;
  prenom: string;
  nom: string;
  raisonSociale: string;
  siret: string;
  rna: string;
  email: string;
  tel: string;
  adresse: string;
}

export function typePersonneDe(qualite: string, choixAutre?: TypePersonne | null): TypePersonne {
  if (qualite === 'eleveur' || qualite === 'refuge') return 'morale';
  if (qualite === 'autre') return choixAutre === 'morale' ? 'morale' : 'physique';
  return 'physique';
}

export const estPersonneMorale = (i: Pick<IdentiteAcquereur, 'qualite' | 'typePersonne'>) =>
  typePersonneDe(i.qualite, i.typePersonne) === 'morale';

export interface LibellesIdentite {
  structure: string;
  structurePh: string;
  representant: string;
  numeros: string;
  adresse: string;
  /** Champs d'immatriculation proposés (SIRET, RNA). */
  siret: boolean;
  rna: boolean;
}

export function libellesIdentite(qualite: string, choixAutre?: TypePersonne | null): LibellesIdentite {
  if (qualite === 'eleveur') return {
    structure: "Nom de l'élevage ou raison sociale", structurePh: "Élevage des Grands Prés",
    representant: 'Responsable', numeros: 'Numéro SIRET, si applicable',
    adresse: 'Adresse professionnelle', siret: true, rna: false,
  };
  if (qualite === 'refuge') return {
    structure: "Nom du refuge ou de l'association", structurePh: 'Refuge des Collines',
    representant: 'Représentant de la structure', numeros: 'Numéro RNA et / ou SIRET, si applicable',
    adresse: 'Adresse de la structure', siret: true, rna: true,
  };
  if (typePersonneDe(qualite, choixAutre) === 'morale') return {
    structure: 'Raison sociale', structurePh: 'Nom de la structure',
    representant: 'Représentant légal', numeros: 'Numéro SIRET ou RNA, si applicable',
    adresse: 'Adresse du siège', siret: true, rna: true,
  };
  return {
    structure: '', structurePh: '', representant: '', numeros: '',
    adresse: 'Adresse postale', siret: false, rna: false,
  };
}

const propre = (s?: string | null) => (s ?? '').trim();

/** Prénom + nom de la personne (acquéreur physique, ou représentant). */
export const nomPersonne = (i: Pick<IdentiteAcquereur, 'prenom' | 'nom'>) =>
  [propre(i.prenom), propre(i.nom)].filter(Boolean).join(' ');

/** Identité principale : raison sociale d'une personne morale, sinon prénom + nom. */
export function nomAffiche(i: IdentiteAcquereur): string {
  if (estPersonneMorale(i)) return propre(i.raisonSociale) || nomPersonne(i);
  return nomPersonne(i);
}

/** « Représenté(e) par … · SIRET … · RNA … » — complément du registre. */
export function mentionsComplementaires(i: IdentiteAcquereur): string {
  if (!estPersonneMorale(i)) return '';
  const rep = nomPersonne(i);
  return [
    rep ? `Représenté par ${rep}` : '',
    propre(i.siret) ? `SIRET ${propre(i.siret)}` : '',
    propre(i.rna) ? `RNA ${propre(i.rna)}` : '',
  ].filter(Boolean).join(' · ');
}

export const siretValide = (s: string) => /^\d{14}$/.test(s.replace(/\s/g, ''));
export const rnaValide = (s: string) => /^W\d{9}$/i.test(s.replace(/\s/g, ''));
/** Adresse complète : un code postal (rue + code postal + ville). */
export const adresseAvecCodePostal = (s: string) => /\b\d{4,5}\b/.test(s);

/**
 * Premier champ manquant ou invalide (null si tout est bon). `reCession` :
 * don / abandon par un particulier — seule l'identité principale est exigée.
 */
export function erreurIdentite(i: IdentiteAcquereur, { reCession = false } = {}): string | null {
  const morale = estPersonneMorale(i);
  const lib = libellesIdentite(i.qualite, i.typePersonne);
  if (morale) {
    if (!propre(i.raisonSociale)) return `${lib.structure} : champ obligatoire.`;
  } else if (!propre(i.nom) || (!reCession && !propre(i.prenom))) {
    return reCession ? "Le nom de l'acquéreur est requis." : "Le prénom et le nom de l'acquéreur sont requis.";
  }
  if (propre(i.siret) && !siretValide(i.siret)) return 'Le numéro SIRET doit comporter 14 chiffres.';
  if (propre(i.rna) && !rnaValide(i.rna)) return 'Le numéro RNA commence par W suivi de 9 chiffres.';
  if (reCession) return null;
  if (morale && (!propre(i.prenom) || !propre(i.nom))) return `${lib.representant} : prénom et nom requis.`;
  if (!propre(i.email)) return "L'email est requis.";
  if (!propre(i.tel)) return 'Le téléphone est requis.';
  if (!propre(i.adresse)) return `${lib.adresse} : champ obligatoire.`;
  if (!adresseAvecCodePostal(i.adresse)) return `${lib.adresse} incomplète : indiquez aussi le code postal et la ville.`;
  return null;
}

/** Fiche de contact gardée sur l'animal (`acquereur_contact_manuel`). */
export function contactDepuisIdentite(i: IdentiteAcquereur): Record<string, string | boolean> {
  const morale = estPersonneMorale(i);
  return Object.fromEntries(Object.entries({
    qualite: i.qualite,
    type_personne: morale ? 'morale' : 'physique',
    raison_sociale: morale ? propre(i.raisonSociale) : '',
    siret: morale ? propre(i.siret).replace(/\s/g, '') : '',
    rna: morale ? propre(i.rna).replace(/\s/g, '').toUpperCase() : '',
    prenom: propre(i.prenom), nom: propre(i.nom),
    tel: propre(i.tel), email: propre(i.email), adresse: propre(i.adresse),
  }).filter(([, v]) => v));
}

/** Métadonnées des documents (contrat, certificat) pour un acquéreur. */
export function metadataIdentite(i: IdentiteAcquereur): Record<string, string | boolean | null> {
  const morale = estPersonneMorale(i);
  return {
    qualite: i.qualite,
    acquereur_personne_morale: morale,
    acquereur_raison_sociale: morale ? propre(i.raisonSociale) || null : null,
    acquereur_siret: morale ? propre(i.siret).replace(/\s/g, '') || null : null,
    acquereur_rna: morale ? propre(i.rna).replace(/\s/g, '').toUpperCase() || null : null,
    acquereur_prenom: propre(i.prenom) || null,
    acquereur_nom_famille: propre(i.nom) || null,
    acquereur_nom: nomAffiche(i),
  };
}

/**
 * Identité reprise d'une ancienne saisie (réservation, cession antérieure) :
 * les anciennes données d'un éleveur / refuge mettaient le nom de la
 * structure dans `nom` sans prénom.
 */
export function identiteDepuisAncienne(qualite: string, prenom?: string | null, nom?: string | null): Pick<IdentiteAcquereur, 'prenom' | 'nom' | 'raisonSociale'> {
  const p = propre(prenom), n = propre(nom);
  if (typePersonneDe(qualite) === 'morale' && !p) return { prenom: '', nom: '', raisonSociale: n };
  return { prenom: p, nom: n, raisonSociale: '' };
}
