// Animaux dont un profil est PROPRIÉTAIRE (animaux_proprietes, propriétés
// actives — achetés et copropriété compris) ou créés sur ce profil. Sert aux
// listes de choix (mère / père d'une portée, parents d'un animal) : jamais les
// animaux d'un autre profil du même compte (association, particulier…).
// Miroir appli : lib/utils/animaux_profil.dart.
import { supabase } from '@/lib/supabase';
import { animauxDuProfil } from '@/lib/tableau-bord-eleveur';

/** Identifiants des animaux du profil ; null si aucun profil (tout le compte). */
export async function idsAnimauxProfil(ownerUid: string, profileId: string | null | undefined): Promise<string[] | null> {
  if (!profileId) return null;
  const [proprietes, { data: crees }] = await Promise.all([
    animauxDuProfil(ownerUid, profileId),
    supabase.from('animaux').select('id').eq('uid_eleveur', ownerUid).eq('profile_id', profileId).limit(2000),
  ]);
  return [...new Set([...proprietes, ...((crees ?? []) as { id: unknown }[]).map(r => String(r.id))])];
}

/**
 * Lignes `animaux` du profil (colonnes `cols`), filtrées par `filtre`
 * (sexe, espèce…). Sans profil : tous les animaux du compte, comme avant.
 */
export async function animauxProfil<T = Record<string, unknown>>(ownerUid: string, profileId: string | null | undefined, cols: string,
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  filtre: (q: any) => any = q => q): Promise<T[]> {
  const ids = await idsAnimauxProfil(ownerUid, profileId);
  if (ids === null) {
    const { data } = await filtre(supabase.from('animaux').select(cols).eq('uid_eleveur', ownerUid)).order('nom');
    return (data ?? []) as T[];
  }
  const res: T[] = [];
  for (let i = 0; i < ids.length; i += 150) {
    const { data } = await filtre(supabase.from('animaux').select(cols).in('id', ids.slice(i, i + 150)));
    res.push(...((data ?? []) as T[]));
  }
  return res.sort((a, b) => String((a as { nom?: string }).nom ?? '').localeCompare(String((b as { nom?: string }).nom ?? ''), 'fr'));
}
