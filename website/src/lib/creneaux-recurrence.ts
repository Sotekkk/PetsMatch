// Créneaux des pros « sans fin » : la semaine affichée devient la semaine type,
// générée sur 12 mois puis prolongée chaque nuit par le serveur
// (migration_creneaux_recurrence.sql). Un créneau supprimé (congés) n'est
// jamais recréé. Miroir appli : lib/utils/creneaux_recurrence.dart.
import { supabase } from '@/lib/supabase';

export interface SemaineTypeCreneau {
  jour: number; heure_debut: string; heure_fin: string;
  type_prestation?: string | null; domicile_ok?: boolean; type_garde?: string | null;
  capacite?: number; prestation_id?: string | null;
}
export interface RecurrenceActive { id: string; depuis: string; genere_jusqu: string | null; semaine: SemaineTypeCreneau[] }

/** Jour ISO (lundi = 1 … dimanche = 7) d'une date « AAAA-MM-JJ ». */
export function jourIso(date: string): number {
  const d = new Date(`${date}T12:00:00`);
  return ((d.getDay() + 6) % 7) + 1;
}

export async function recurrenceActive(proUid: string, proProfileId: string | null, praticien: string | null): Promise<RecurrenceActive | null> {
  let q = supabase.from('creneaux_recurrence').select('id, depuis, genere_jusqu, semaine')
    .eq('pro_uid', proUid).eq('actif', true);
  q = proProfileId ? q.eq('pro_profile_id', proProfileId) : q.is('pro_profile_id', null);
  q = praticien ? q.eq('praticien_profile_id', praticien) : q.is('praticien_profile_id', null);
  const { data, error } = await q.maybeSingle();
  if (error) return null; // migration pas encore passée
  return (data as RecurrenceActive | null) ?? null;
}

/** Définit (ou remplace) la semaine type, générée sur 12 mois. */
export async function definirRecurrence(p: {
  proProfileId: string | null; praticien: string | null; salle: string | null; semaine: SemaineTypeCreneau[]; depuis: string;
}): Promise<{ id: string; crees: number }> {
  const { data, error } = await supabase.rpc('pm_creneaux_recurrence_definir', {
    p_pro_profile_id: p.proProfileId, p_praticien: p.praticien, p_salle: p.salle, p_semaine: p.semaine, p_depuis: p.depuis,
  });
  if (error) throw new Error(/does not exist|Could not find/i.test(error.message)
    ? 'Migration migration_creneaux_recurrence.sql à passer.' : error.message);
  return data as { id: string; crees: number };
}

/** Arrête la semaine type ; supprimer : retire aussi ses créneaux libres à venir. */
export async function arreterRecurrence(id: string, supprimer: boolean): Promise<number> {
  const { data, error } = await supabase.rpc('pm_creneaux_recurrence_arreter', { p_id: id, p_supprimer: supprimer });
  if (error) throw new Error(error.message);
  return Number(data ?? 0);
}

/** Résumé lisible d'une semaine type : « lun. 9 h 00–12 h 00, jeu. 14 h 00–17 h 00 ». */
export function resumeSemaine(s: SemaineTypeCreneau[]): string {
  const J = ['', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];
  const parJour = new Map<number, SemaineTypeCreneau[]>();
  for (const c of s) parJour.set(c.jour, [...(parJour.get(c.jour) ?? []), c]);
  const hm = (t: string) => t.slice(0, 5).replace(':', ' h ');
  return [...parJour.entries()].sort((a, b) => a[0] - b[0]).map(([j, l]) => {
    const tri = [...l].sort((a, b) => a.heure_debut.localeCompare(b.heure_debut));
    // Plages continues regroupées.
    const plages: [string, string][] = [];
    for (const c of tri) {
      const der = plages[plages.length - 1];
      if (der && der[1].slice(0, 5) === c.heure_debut.slice(0, 5)) der[1] = c.heure_fin;
      else plages.push([c.heure_debut, c.heure_fin]);
    }
    return `${J[j]} ${plages.map(([a, b]) => `${hm(a)}–${hm(b)}`).join(', ')}`;
  }).join(' · ');
}
