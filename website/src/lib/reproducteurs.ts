// Reproducteurs éligibles à une NOUVELLE saillie / portée.
// Miroir appli : lib/utils/reproducteurs.dart — garder les deux synchronisés.
// Contrôle serveur : supabase/migration_saillies_reproducteurs_eligibles.sql.
//
// Règle : sexe demandé + reproducteur ACTIF (destination « reproducteur » :
// ni futur reproducteur, ni retraité — lib/statut-animal) + présent dans le
// cheptel (non cédé, non décédé, pas en cours de cession) + non stérilisé
// + femelle de 12 mois au moins (condition d'éligibilité, jamais automatique).
// Le statut commercial (réservé…) n'entre pas en jeu.
// Les historiques (saillies passées) gardent leurs reproducteurs tels quels.

import { supabase } from './supabase';
import { AGE_MIN_REPRODUCTRICE_MOIS, destinationDe, reproductriceTropJeune } from './statut-animal';

export const STATUTS_HORS_CHEPTEL = ['sorti', 'decede', 'en_attente_cession', 'cession_en_cours', 'adopte', 'transfere'];

type AnimalRepro = { reproducteur?: boolean | null; is_retraite?: boolean | null; destination?: string | null; sterilise?: boolean | null; statut?: string | null; date_retraite?: string | null; sexe?: string | null; date_naissance?: string | null };

/** Parent possible d'un animal né le `naissance` (AAAA-MM-JJ) : reproducteur
 *  actif, ou retraité APRÈS cette naissance (date_retraite,
 *  migration_date_retraite.sql) — données anciennes saisies après coup.
 *  Jamais cédé ni décédé. Miroir appli : parentPossible. */
export function parentPossible(a: AnimalRepro, naissance?: string | null): boolean {
  if (estReproducteurEligible(a)) return true;
  // Ancien reproducteur (retraité, ou retraité devenu animal de compagnie) :
  // parent des animaux nés avant sa retraite.
  if (!['retraite', 'conserve'].includes(destinationDe(a)) || STATUTS_HORS_CHEPTEL.includes(a.statut ?? '')) return false;
  const n = (naissance ?? '').slice(0, 10), r = (a.date_retraite ?? '').slice(0, 10);
  return !!n && !!r && r >= n;
}

export function estReproducteurEligible(a: AnimalRepro): boolean {
  return destinationDe(a) === 'reproducteur' && a.sterilise !== true && !reproductriceTropJeune(a)
    && !STATUTS_HORS_CHEPTEL.includes(a.statut ?? '');
}

/** Raison lisible de l'inéligibilité (null si éligible). */
export function raisonNonEligible(a: AnimalRepro): string | null {
  const statut = a.statut ?? '';
  if (statut === 'decede') return 'animal décédé';
  if (STATUTS_HORS_CHEPTEL.includes(statut)) return 'animal cédé ou en cours de cession';
  const d = destinationDe(a);
  if (d === 'retraite') return 'reproducteur retraité';
  if (a.sterilise === true) return 'animal stérilisé';
  if (reproductriceTropJeune(a)) return `femelle de moins de ${AGE_MIN_REPRODUCTRICE_MOIS} mois`;
  if (d === 'futur_reproducteur') return 'futur reproducteur, pas encore validé comme reproducteur actif';
  if (d !== 'reproducteur') return 'animal non destiné à la reproduction';
  return null;
}

export interface Reproducteur {
  id: string | null;           // null pour un reproducteur extérieur saisi
  nom: string;
  race?: string | null;
  identification?: string | null;
  source: 'elevage' | 'historique' | 'reseau';
}

export const SELECT_REPRO = 'id, nom, nom_pedigree, race, identification, statut, reproducteur, is_retraite, destination, sterilise, uid_eleveur, sexe, date_naissance';

/** Reproducteurs actifs de l'élevage (filtrés à la source, puis règle complète). */
export async function chargerReproducteurs({ uidEleveur, sexe, espece, exclureId }: {
  uidEleveur: string; sexe: 'male' | 'femelle'; espece?: string | null; exclureId?: string | null;
}): Promise<Reproducteur[]> {
  let q = supabase.from('animaux').select(SELECT_REPRO)
    .eq('uid_eleveur', uidEleveur).eq('sexe', sexe).eq('reproducteur', true);
  if (espece) q = q.eq('espece', espece);
  const { data } = await q.order('nom');
  return ((data ?? []) as (AnimalRepro & Record<string, string | null>)[])
    .filter(a => a.id !== exclureId && estReproducteurEligible(a))
    .map(a => ({ id: a.id, nom: a.nom || a.nom_pedigree || 'Sans nom', race: a.race, identification: a.identification, source: 'elevage' as const }));
}

/** Reproducteurs extérieurs déjà enregistrés : partenaires extérieurs de vos
 *  saillies passées + reproducteurs publiés par d'autres élevages PetsMatch.
 *  Ils ne sont jamais ajoutés au cheptel. */
export async function chargerReproducteursExterieurs({ uidEleveur, sexe, espece }: {
  uidEleveur: string; sexe: 'male' | 'femelle'; espece?: string | null;
}): Promise<Reproducteur[]> {
  const out: Reproducteur[] = [];
  const vus = new Set<string>();
  try {
    let qa = supabase.from('animaux').select('id').eq('uid_eleveur', uidEleveur).neq('sexe', sexe);
    if (espece) qa = qa.eq('espece', espece);
    const { data: mine } = await qa;
    const ids = (mine ?? []).map(r => (r as { id: string }).id);
    if (ids.length) {
      const { data: sa } = await supabase.from('saillies').select('nom_partenaire, ident_partenaire')
        .in('animal_id', ids).is('partenaire_animal_id', null).order('date', { ascending: false });
      for (const s of (sa ?? []) as { nom_partenaire?: string; ident_partenaire?: string }[]) {
        const nom = (s.nom_partenaire ?? '').trim();
        if (!nom) continue;
        const ident = (s.ident_partenaire ?? '').trim();
        const k = `${nom.toLowerCase()}|${ident}`;
        if (vus.has(k)) continue;
        vus.add(k);
        out.push({ id: null, nom, identification: ident || null, source: 'historique' });
      }
    }
  } catch { /* historique indisponible */ }
  try {
    let qr = supabase.from('animaux').select(SELECT_REPRO)
      .eq('reproducteur_public', true).eq('sexe', sexe).neq('uid_eleveur', uidEleveur);
    if (espece) qr = qr.eq('espece', espece);
    const { data } = await qr.limit(80);
    for (const a of (data ?? []) as (AnimalRepro & Record<string, string | null>)[]) {
      if (!estReproducteurEligible(a)) continue;
      const nom = a.nom_pedigree || a.nom || '';
      const ident = a.identification ?? '';
      const k = `${nom.toLowerCase()}|${ident}`;
      if (!nom || vus.has(k)) continue;
      vus.add(k);
      out.push({ id: null, nom, race: a.race, identification: ident || null, source: 'reseau' });
    }
  } catch { /* réseau indisponible */ }
  return out;
}

// ── Parents d'une annonce (« Chercher parmi mes animaux ») ─────────────────
// Mère : femelles reproductrices ; père : mâles reproducteurs (actifs ou
// retraités — jamais un futur reproducteur, lib/statut-animal). Jamais un animal
// cédé (statut hors cheptel ou acquéreur renseigné), même si l'ancien tag est
// resté. Jamais déduit du sexe ou de l'âge. Profil élevage actif uniquement.
// Miroir appli : lib/utils/reproducteurs.dart (estParentProposable).

type AnimalParent = { reproducteur?: boolean | null; is_retraite?: boolean | null; destination?: string | null; statut?: string | null; sexe?: string | null; uid_acquereur?: string | null };

export const SELECT_PARENT_CHAMPS = 'reproducteur, is_retraite, destination, statut, uid_acquereur';

export function estParentProposable(a: AnimalParent, sexe: 'male' | 'femelle'): boolean {
  return ['reproducteur', 'retraite'].includes(destinationDe(a)) && a.sexe === sexe && !a.uid_acquereur
    && !STATUTS_HORS_CHEPTEL.includes(a.statut ?? '');
}

/** Message quand aucun parent ne correspond. */
export const aucunParent = (sexe: 'male' | 'femelle') =>
  sexe === 'femelle' ? 'Aucune femelle reproductrice disponible' : 'Aucun mâle reproducteur disponible';

/** Requête des parents proposables, filtrée dès la récupération. */
export function requeteParents(select: string, sexe: 'male' | 'femelle', espece: string, cible: { profileId?: string | null; uid: string }) {
  let q = supabase.from('animaux').select(`${select}, ${SELECT_PARENT_CHAMPS}`)
    .eq('espece', espece).eq('sexe', sexe).eq('reproducteur', true)
    .neq('destination', 'futur_reproducteur')
    .is('uid_acquereur', null)
    .not('statut', 'in', `(${STATUTS_HORS_CHEPTEL.join(',')})`);
  q = cible.profileId ? q.eq('profile_id', cible.profileId) : q.eq('uid_eleveur', cible.uid);
  return q.order('nom');
}

/** Vérification à l'enregistrement : le parent choisi est-il toujours proposable ? */
export async function parentToujoursProposable(id: string, sexe: 'male' | 'femelle', cible: { profileId?: string | null; uid: string }): Promise<boolean> {
  let q = supabase.from('animaux').select(`sexe, ${SELECT_PARENT_CHAMPS}`).eq('id', id);
  q = cible.profileId ? q.eq('profile_id', cible.profileId) : q.eq('uid_eleveur', cible.uid);
  const { data } = await q.maybeSingle();
  return !!data && estParentProposable(data as AnimalParent, sexe);
}
