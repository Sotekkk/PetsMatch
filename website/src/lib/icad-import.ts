// Import I-CAD (exports « actuellement détenus » / « anciennement détenus »,
// CSV séparé par « ; ») → fiches animaux du profil actif.
// Rapprochement : numéro de puce, sinon prénom identique + même date de
// naissance. Rien n'est écrit sans validation : nouvelles fiches et mises à
// jour sont proposées, l'utilisateur coche ce qu'il applique.
// Le registre d'entrées / sorties suit (statut, date_entree, date_sortie,
// destinataire) ; l'historique de propriété aussi (animaux_proprietes).
// Miroir appli : lib/utils/icad_import.dart.

export interface IcadAnimal {
  puce: string; tatouage: string; nom: string; espece: string; sexe: 'male' | 'femelle' | '';
  race: string; couleur: string; dateNaissance: string; dateEntree: string; dateCession: string;
  /** Détenteur actuel (export « anciennement détenus » : l'acquéreur). */
  acquereur: { nom: string; prenom: string; adresse: string; email: string; tel: string } | null;
}

export interface FicheExistante {
  id: string; nom: string | null; identification: string | null; espece: string | null; sexe: string | null;
  race: string | null; couleur: string | null; date_naissance: string | null; statut: string | null;
  date_entree: string | null; date_sortie: string | null; destinataire_nom: string | null; destinataire_adresse: string | null;
  uid_acquereur?: string | null; profile_id_acquereur?: string | null;
  /** Nom du compte PetsMatch rattaché comme acquéreur (résolu par la page). */
  _compteAcquereur?: string;
}

export interface Changement { champ: string; libelle: string; actuel: string; icad: string; valeur: unknown }
export interface MiseAJour { fiche: FicheExistante; icad: IcadAnimal; par: 'puce' | 'nom_naissance'; changements: Changement[] }
export interface Analyse {
  nouvelles: IcadAnimal[];
  /** Nouvelles fiches à vérifier (fiche du même nom sans puce) : décochées d'office. */
  aVerifier: Set<string>;
  /** Animaux cédés dont la fiche existe déjà chez leur propriétaire (autre
   *  compte) : rattachés au profil qui importe (pm_icad_rattacher_historique). */
  rattachements: IcadAnimal[];
  majs: MiseAJour[];
  aJour: { fiche: FicheExistante; icad: IcadAnimal }[];
  alertes: string[];
}

const casse = (s: string) => s.toLowerCase().replace(/(^|[\s\-'])(\p{L})/gu, (_, a: string, b: string) => a + b.toUpperCase());
const casseLibelle = (s: string) => (s ? s.charAt(0).toUpperCase() + s.slice(1).toLowerCase() : '');
const chiffres = (s: string | null | undefined) => (s ?? '').replace(/\D/g, '');
const jour = (s: string | null | undefined) => (s ?? '').slice(0, 10);
const norm = (s: string | null | undefined) => (s ?? '').trim().toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '');
/** Entrée au registre : I-CAD donne la date d'identification (pose de la
 *  puce). Un animal identifié dans les 4 mois suivant sa naissance est né à
 *  l'élevage : son entrée est sa date de naissance. */
export function entreeRegistre(a: IcadAnimal): string {
  if (!a.dateNaissance || !a.dateEntree) return a.dateEntree || a.dateNaissance;
  const ecart = (new Date(a.dateEntree).getTime() - new Date(a.dateNaissance).getTime()) / 86400000;
  return ecart >= 0 && ecart <= 120 ? a.dateNaissance : a.dateEntree;
}
export const neALElevage = (a: IcadAnimal) => !!a.dateNaissance && entreeRegistre(a) === a.dateNaissance;

/** Mêmes mots, dans n'importe quel ordre (« NOM Prénom » ≈ « Prénom Nom »). */
const memesMots = (a: string | null | undefined, b: string | null | undefined) =>
  norm(a).split(/\s+/).filter(Boolean).sort().join(' ') === norm(b).split(/\s+/).filter(Boolean).sort().join(' ');
const fr = (iso: string) => (iso ? new Date(`${iso.slice(0, 10)}T12:00:00`).toLocaleDateString('fr-FR') : '—');

/** Découpe une ligne CSV « ; » avec guillemets doublés. */
function cellules(ligne: string): string[] {
  const out: string[] = [];
  let cur = '', q = false;
  for (let i = 0; i < ligne.length; i++) {
    const c = ligne[i];
    if (q) {
      if (c === '"' && ligne[i + 1] === '"') { cur += '"'; i++; }
      else if (c === '"') q = false;
      else cur += c;
    } else if (c === '"') q = true;
    else if (c === ';') { out.push(cur); cur = ''; }
    else cur += c;
  }
  out.push(cur);
  return out.map(x => x.trim());
}

const ESPECES: Record<string, string> = { chien: 'chien', chat: 'chat', furet: 'furet' };

export function lireCsvIcad(texte: string): IcadAnimal[] {
  const lignes = texte.replace(/^﻿/, '').split(/\r?\n/).filter(l => l.trim());
  if (lignes.length < 2) return [];
  const entetes = cellules(lignes[0]).map(norm);
  const col = (...noms: string[]) => entetes.findIndex(e => noms.some(n => e === norm(n)));
  const i = {
    puce: col('Insert', 'Transpondeur', 'Puce'), tatouage: col('Tatouage'), nom: col('Nom'), espece: col('Espèce'),
    sexe: col('Sexe'), race: col('Race'), robe: col('Robe'), naissance: col('Date de naissance'),
    entree: col('Date entrée'), cession: col('Date cession'), detenteur: col('Nom et prénom'),
    adresse: col('Adresse du détenteur'), email: col('Email du détenteur'), tel: col('Téléphone du détenteur'),
  };
  if (i.puce < 0 || i.nom < 0) throw new Error("Fichier non reconnu : ce n'est pas un export I-CAD (colonnes « Insert » et « Nom » absentes).");
  return lignes.slice(1).map(l => {
    const c = cellules(l);
    const v = (k: number) => (k >= 0 ? c[k] ?? '' : '');
    const sexe = norm(v(i.sexe));
    const cession = jour(v(i.cession));
    const det = v(i.detenteur).trim();
    const mots = det.split(/\s+/).filter(Boolean);
    return {
      puce: chiffres(v(i.puce)), tatouage: v(i.tatouage), nom: casse(v(i.nom)),
      espece: ESPECES[norm(v(i.espece))] ?? (norm(v(i.espece)) || 'chien'),
      sexe: sexe.startsWith('m') ? 'male' : sexe.startsWith('f') ? 'femelle' : '',
      race: casse(v(i.race)), couleur: casseLibelle(v(i.robe)),
      dateNaissance: jour(v(i.naissance)), dateEntree: jour(v(i.entree)), dateCession: cession,
      // I-CAD : « NOM PRÉNOM » — le prénom est le dernier mot.
      acquereur: cession && det ? {
        prenom: casse(mots.length > 1 ? mots[mots.length - 1] : ''), nom: casse(mots.length > 1 ? mots.slice(0, -1).join(' ') : det),
        adresse: v(i.adresse).trim(), email: v(i.email).trim(), tel: v(i.tel).trim(),
      } : null,
    } as IcadAnimal;
  }).filter(a => a.puce || a.nom);
}

/** Identification comparable : chiffres et lettres, sans espaces ni casse
 *  (comme pm_puce_norm en base). */
export const normId = (s: string | null | undefined) => (s ?? '').replace(/[^0-9A-Za-z]/g, '').toUpperCase();
/** Clé d'une ligne I-CAD (case à cocher). */
export const cleIcad = (a: IcadAnimal) => a.puce || `${a.nom}|${a.dateNaissance}`;
const ecartJours = (a: string, b: string) => Math.abs(new Date(a).getTime() - new Date(b).getTime()) / 86400000;

/** Compare l'export aux fiches du profil. `ailleurs` : identification
 *  (normId) → message, pour les animaux déjà enregistrés hors de ce profil
 *  (autre compte, ou autre profil du compte) — jamais créés en double. */
export function analyser(icad: IcadAnimal[], fiches: FicheExistante[], ailleurs: Map<string, string>,
  /** Numéros (normId) portés par une fiche d'un AUTRE compte. */
  autresComptes: Set<string> = new Set()): Analyse {
  const res: Analyse = { nouvelles: [], aVerifier: new Set(), rattachements: [], majs: [], aJour: [], alertes: [] };
  // Doublons déjà présents dans le profil : même identification sur deux fiches.
  const parId = new Map<string, FicheExistante[]>();
  for (const f of fiches) {
    const k = normId(f.identification);
    if (k.length >= 6) parId.set(k, [...(parId.get(k) ?? []), f]);
  }
  for (const [k, l] of parId) {
    if (l.length > 1) res.alertes.push(`Doublon dans vos fiches : ${l.map(f => f.nom || 'sans nom').join(', ')} portent le même n° d'identification (${k}). Gardez une seule fiche.`);
  }
  const vus = new Set<string>();
  for (const a of icad) {
    const ids = [normId(a.puce), normId(a.tatouage)].filter(k => k.length >= 3);
    if (ids.some(k => vus.has(k))) continue;
    ids.forEach(k => vus.add(k));
    let fiche = ids.length ? fiches.find(f => ids.includes(normId(f.identification))) : undefined;
    let par: MiseAJour['par'] = 'puce';
    if (fiche) {
      // Même numéro mais ni le nom ni la date de naissance ne collent : erreur
      // de saisie probable, rien n'est modifié.
      const autreNom = norm(fiche.nom) !== norm(a.nom);
      const autreDate = !!a.dateNaissance && !!jour(fiche.date_naissance) && ecartJours(jour(fiche.date_naissance), a.dateNaissance) > 31;
      if (autreNom && autreDate) {
        res.alertes.push(`${a.nom} (né le ${fr(a.dateNaissance)}) : la fiche « ${fiche.nom || 'sans nom'} » (née le ${fr(jour(fiche.date_naissance))}) porte le même n° d'identification. Nom et date ne correspondent pas : vérifiez la puce. Rien n'est modifié.`);
        continue;
      }
    } else {
      fiche = fiches.find(f => norm(f.nom) === norm(a.nom) && jour(f.date_naissance) === a.dateNaissance && a.dateNaissance);
      par = 'nom_naissance';
      if (fiche && normId(fiche.identification).length >= 3 && !ids.includes(normId(fiche.identification))) {
        res.alertes.push(`${a.nom} (né le ${fr(a.dateNaissance)}) : une fiche porte ce prénom et cette date mais une autre identification (${fiche.identification}). Rien n'est modifié : vérifiez la puce.`);
        continue;
      }
    }
    if (!fiche) {
      // Cédé, fiche déjà créée par son nouveau propriétaire : on s'y rattache.
      if (a.dateCession && a.acquereur && ids.some(k => autresComptes.has(k))) {
        res.rattachements.push(a);
        continue;
      }
      const hors = ids.map(k => ailleurs.get(k)).find(Boolean);
      if (hors) {
        res.alertes.push(`${a.nom} (${a.puce ? `puce ${a.puce}` : `tatouage ${a.tatouage}`}) ${hors} : fiche non créée.`);
        continue;
      }
      res.nouvelles.push(a);
      // Fiche du même nom encore sans identification : sans doute le même animal.
      const homonyme = fiches.find(f => norm(f.nom) === norm(a.nom) && normId(f.identification).length < 3);
      if (homonyme) {
        res.aVerifier.add(cleIcad(a));
        res.alertes.push(`${a.nom} : une fiche « ${homonyme.nom} » sans puce existe déjà${homonyme.date_naissance ? ` (née le ${fr(jour(homonyme.date_naissance))})` : ''}. C'est peut-être le même animal : complétez sa puce plutôt que d'en créer une seconde (création décochée).`);
      }
      continue;
    }
    const ch: Changement[] = [];
    const ajoute = (champ: string, libelle: string, actuel: string | null, icadV: string, valeur: unknown = icadV) => {
      if (!icadV) return;
      if (norm(actuel) === norm(icadV)) return;
      ch.push({ champ, libelle, actuel: actuel || '—', icad: icadV, valeur });
    };
    if (normId(fiche.identification).length < 3) ajoute('identification', 'Puce', fiche.identification, a.puce);
    ajoute('nom', 'Nom', fiche.nom, a.nom);
    ajoute('sexe', 'Sexe', fiche.sexe === 'male' ? 'Mâle' : fiche.sexe === 'femelle' ? 'Femelle' : fiche.sexe,
      a.sexe === 'male' ? 'Mâle' : a.sexe === 'femelle' ? 'Femelle' : '', a.sexe);
    ajoute('race', 'Race', fiche.race, a.race);
    ajoute('couleur', 'Robe', fiche.couleur, a.couleur);
    if (a.dateNaissance && jour(fiche.date_naissance) !== a.dateNaissance)
      ch.push({ champ: 'date_naissance', libelle: 'Naissance', actuel: fr(jour(fiche.date_naissance)), icad: fr(a.dateNaissance), valeur: a.dateNaissance });
    const entree = entreeRegistre(a);
    if (entree && jour(fiche.date_entree) !== entree)
      ch.push({ champ: 'date_entree', libelle: 'Entrée (registre)', actuel: fr(jour(fiche.date_entree)),
        icad: `${fr(entree)}${neALElevage(a) ? " (naissance à l'élevage)" : ''}`, valeur: entree });
    if (a.dateCession) {
      const dejaSorti = fiche.statut === 'sorti' && jour(fiche.date_sortie) === a.dateCession;
      if (!dejaSorti) {
        ch.push({ champ: 'sortie', libelle: 'Sortie (registre)',
          actuel: fiche.statut === 'sorti' ? `Sorti le ${fr(jour(fiche.date_sortie))}` : 'Présent',
          icad: `Sorti le ${fr(a.dateCession)}`, valeur: a.dateCession });
      }
      if (a.acquereur) {
        const nomIcad = `${a.acquereur.prenom} ${a.acquereur.nom}`.trim();
        if (fiche.uid_acquereur) {
          // Cession enregistrée vers un compte PetsMatch (cession test…) alors
          // qu'I-CAD indique un particulier sans compte : à corriger.
          ch.push({ champ: 'acquereur', libelle: 'Acquéreur',
            actuel: `${fiche._compteAcquereur || 'un compte'} (compte PetsMatch)`,
            icad: `${nomIcad} (particulier, sans compte) — la cession vers ce compte sera annulée`, valeur: a.acquereur });
        } else if (!memesMots(fiche.destinataire_nom, nomIcad)) {
          ch.push({ champ: 'acquereur', libelle: 'Acquéreur', actuel: fiche.destinataire_nom || '—', icad: nomIcad, valeur: a.acquereur });
        }
      }
    } else if (fiche.statut === 'sorti') {
      res.alertes.push(`${a.nom} : I-CAD vous indique encore détenteur, mais la fiche est « sortie ». Vérifiez sur I-CAD (déclaration de cession non faite ?). Rien n'est modifié.`);
    }
    if (ch.length) res.majs.push({ fiche, icad: a, par, changements: ch });
    else res.aJour.push({ fiche, icad: a });
  }
  return res;
}

/** Colonnes animaux d'une nouvelle fiche issue d'I-CAD. */
export function ligneNouvelle(a: IcadAnimal) {
  return {
    nom: a.nom, identification: a.puce, espece: a.espece, sexe: a.sexe || null, race: a.race, couleur: a.couleur,
    date_naissance: a.dateNaissance || null, date_entree: entreeRegistre(a) || null,
    statut: a.dateCession ? 'sorti' : 'present',
    ...(a.dateCession ? champsSortie(a) : {}),
  };
}

export function champsSortie(a: IcadAnimal) {
  return {
    statut: 'sorti', date_sortie: a.dateCession,
    ...(a.acquereur ? {
      destinataire_nom: `${a.acquereur.prenom} ${a.acquereur.nom}`.trim(), destinataire_qualite: 'particulier',
      destinataire_adresse: a.acquereur.adresse,
      acquereur_contact_manuel: { prenom: a.acquereur.prenom, nom: a.acquereur.nom, tel: a.acquereur.tel, email: a.acquereur.email, adresse: a.acquereur.adresse },
    } : {}),
  };
}

/** La correction de l'acquéreur passe par le serveur quand la fiche est
 *  rattachée à un compte PetsMatch (retrait de ce compte). */
export const correctionCompte = (m: MiseAJour, choisis: Set<string>) => choisis.has('acquereur') && !!m.fiche.uid_acquereur;

/** Champs animaux à écrire (côté client) pour les changements validés. */
export function champsMiseAJour(m: MiseAJour, choisis: Set<string>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const c of m.changements) {
    if (!choisis.has(c.champ)) continue;
    if (c.champ === 'sortie') Object.assign(out, { statut: 'sorti', date_sortie: m.icad.dateCession });
    else if (c.champ === 'acquereur') {
      if (correctionCompte(m, choisis) || !m.icad.acquereur) continue;
      const { statut: _s, date_sortie: _d, ...dest } = champsSortie(m.icad);
      void _s; void _d;
      Object.assign(out, dest);
    } else out[c.champ] = c.valeur;
  }
  return out;
}

export const libelleDate = fr;
