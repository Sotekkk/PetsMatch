// Pet-sitter / promeneur : un animal n'est pas gardé deux fois en même temps
// par le même pro — une demande qui chevauche une garde, une visite ou une
// promenade déjà demandée ou confirmée pour cet animal est bloquée, avec un
// message clair. Miroir appli : lib/utils/garde_chevauchement.dart.
import { supabase } from '@/lib/supabase';

export interface Plage { debut: Date; fin: Date }

/** Texte du premier chevauchement trouvé, ou null. */
export async function chevauchementGarde(proProfileId: string | null | undefined, animalIds: string[], plages: Plage[],
  nomAnimal: (id: string) => string): Promise<string | null> {
  const ids = [...new Set(animalIds.filter(Boolean).map(String))];
  if (!proProfileId || !ids.length || !plages.length) return null;
  const min = new Date(Math.min(...plages.map(p => p.debut.getTime())) - 86400000);
  const max = new Date(Math.max(...plages.map(p => p.fin.getTime())));
  const { data } = await supabase.from('rdv').select('id, animal_id, animaux_ids, date_heure, duree_minutes, motif, statut')
    .eq('pro_profile_id', proProfileId).in('statut', ['demande', 'confirme'])
    .gte('date_heure', min.toISOString()).lte('date_heure', max.toISOString()).limit(1000);
  const rdvs = (data ?? []) as { animal_id: string | null; animaux_ids: string[] | null; date_heure: string; duree_minutes: number | null; motif: string | null }[];
  for (const r of rdvs) {
    const animaux = new Set([r.animal_id, ...(r.animaux_ids ?? [])].filter(Boolean).map(String));
    const commun = ids.filter(id => animaux.has(id));
    if (!commun.length) continue;
    const debut = new Date(r.date_heure);
    const fin = new Date(debut.getTime() + (r.duree_minutes ?? 30) * 60000);
    if (plages.some(p => p.debut < fin && p.fin > debut)) {
      const quand = debut.toLocaleString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', hour: '2-digit', minute: '2-digit' });
      return `${commun.map(nomAnimal).join(' et ')} ${commun.length > 1 ? 'ont' : 'a'} déjà ${r.motif ? `« ${r.motif} »` : 'une réservation'} avec ce pet-sitter le ${quand}. Modifiez ou annulez cette réservation avant d'en faire une autre sur ce créneau.`;
    }
  }
  return null;
}
