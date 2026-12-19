// Agenda & RDV : plusieurs intervenants sur une même tâche / un même RDV
// (taches_elevage). Une seule tâche, la liste dans assignes_a ; assigne_a /
// assigne_profile_id gardent le premier pour la compatibilité
// (supabase/migration_taches_intervenants.sql). Seules des colonnes
// existantes sont écrites. Miroir appli : lib/utils/intervenants.dart.

import { supabase } from '@/lib/supabase';

export interface Personne { uid: string; nom: string }

/** Intervenants d'une tâche (liste, sinon l'intervenant unique des anciennes tâches). */
export function intervenantsDe(t: { assignes_a?: string[] | null; assigne_a?: string | null }): string[] {
  if (t.assignes_a?.length) return t.assignes_a.filter(Boolean);
  return t.assigne_a ? [t.assigne_a] : [];
}

/** Profils (particulier) des intervenants, par uid. La personne connectée prend son profil actif. */
export async function profilsIntervenants(uids: string[], moi?: { uid: string; profileId?: string | null }): Promise<Record<string, string>> {
  const res: Record<string, string> = {};
  if (moi?.profileId && uids.includes(moi.uid)) res[moi.uid] = moi.profileId;
  const autres = uids.filter(u => u !== moi?.uid);
  if (autres.length === 0) return res;
  const { data } = await supabase.from('user_profiles_complet').select('id, uid')
    .in('uid', autres).eq('profile_type', 'particulier');
  for (const r of (data ?? []) as { id: string; uid: string }[]) if (!res[r.uid]) res[r.uid] = r.id;
  return res;
}

/** Colonnes à écrire sur la tâche pour ces intervenants. */
export function champsIntervenants(uids: string[], profils: Record<string, string>) {
  return {
    assigne_a: uids[0] ?? null,
    assignes_a: uids,
    assigne_profile_id: uids[0] ? (profils[uids[0]] ?? null) : null,
  };
}

/** Filtre PostgREST « tâches de cette personne » : intervenant principal (par
 *  profil, sinon par uid), ou intervenant supplémentaire de la liste. */
export function filtreIntervenant(uid: string, profileId?: string | null): string {
  return profileId
    ? `assigne_profile_id.eq.${profileId},and(assigne_a.neq.${uid},assignes_a.cs.{${uid}})`
    : `assigne_a.eq.${uid},assignes_a.cs.{${uid}}`;
}

/** « Candice Hollard, Le Domaine de Négan ». */
export function nomsIntervenants(uids: string[], personnes: Personne[]): string {
  return uids.map(u => personnes.find(p => p.uid === u)?.nom ?? 'Intervenant').join(', ');
}

/** Une notification par intervenant (jamais à soi-même). */
export async function notifierIntervenants({ uids, profils, moi, titre, corps, data }: {
  uids: string[]; profils: Record<string, string>; moi?: string | null; titre: string; corps: string; data: Record<string, unknown>;
}) {
  const lignes = uids.filter(u => u !== moi).map(u => ({
    uid: u, type: 'tache_assignee', title: titre, body: corps,
    ...(profils[u] ? { profile_id: profils[u] } : {}),
    data, read: false,
  }));
  if (lignes.length) await supabase.from('notifications').insert(lignes);
}
