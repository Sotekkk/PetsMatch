// Pension : tâches de protocole du jour et en retard (plan_taches,
// profil_source 'pension') des séjours EN COURS — un séjour sorti ou annulé
// n'a plus rien à faire (même règle que la notification du matin,
// functions/protocoles.js). Regroupées par tâche (Repas : Box 1, Box 3…),
// validées ou attribuées à un employé de la pension.
// Miroir appli : lib/utils/pension_taches_jour.dart.
import { supabase } from '@/lib/supabase';

export interface TachePension {
  id: string; label: string | null; type_acte: string | null; date_prevue: string;
  animal_id: string | null; animal_nom: string | null; lieu: string | null;
  assigned_to: string | null; assigned_profile_id: string | null; pension_entree_id: string | null;
}
export interface GroupeTaches { titre: string; retard: boolean; taches: TachePension[] }
export interface EmployePension { uid: string; profileId: string | null; nom: string }

const t = (v: unknown) => (v == null ? '' : String(v).trim());
const isoJour = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

/** Titre commun d'une tâche (sans le logement ni le n° de jour), comme la notification. */
export function titreTache(x: { label?: string | null; type_acte?: string | null }): string {
  return (t(x.label) || t(x.type_acte) || 'Tâche').split(' — ')[0]
    .replace(/\s*\(\d+e\/\d+e\)\s*$/u, '').replace(/\s*\(mois \d+\/\d+\)\s*$/u, '').trim() || 'Tâche';
}

/** Tâches à faire (aujourd'hui et en retard sur 14 jours) des séjours en cours. */
export async function chargerTachesPension(proUid: string, proProfileId: string | null): Promise<GroupeTaches[]> {
  const today = new Date();
  const debut = new Date(today); debut.setDate(debut.getDate() - 14);
  let q = supabase.from('plan_taches')
    .select('id, label, type_acte, date_prevue, animal_id, animal_nom, lieu, assigned_to, assigned_profile_id, pension_entree_id')
    .eq('profil_source', 'pension').in('statut', ['en_attente', 'reporte'])
    .lte('date_prevue', isoJour(today)).gte('date_prevue', isoJour(debut));
  q = proProfileId ? q.eq('eleveur_profile_id', proProfileId) : q.eq('uid_eleveur', proUid);
  const { data } = await q.order('date_prevue').limit(2000);
  const taches = (data ?? []) as TachePension[];
  const idsSejours = [...new Set(taches.map(x => t(x.pension_entree_id)).filter(Boolean))];
  const enCours = new Set<string>();
  for (let i = 0; i < idsSejours.length; i += 150) {
    const { data: s } = await supabase.from('pension_entrees').select('id').in('id', idsSejours.slice(i, i + 150)).eq('statut', 'en_pension');
    for (const r of (s ?? []) as { id: string }[]) enCours.add(String(r.id));
  }
  const jour = isoJour(today);
  const groupes = new Map<string, GroupeTaches>();
  for (const x of taches) {
    if (x.pension_entree_id && !enCours.has(String(x.pension_entree_id))) continue;
    const retard = x.date_prevue.slice(0, 10) < jour;
    const titre = titreTache(x);
    const k = `${titre}|${retard ? 'r' : 'j'}`;
    if (!groupes.has(k)) groupes.set(k, { titre, retard, taches: [] });
    groupes.get(k)!.taches.push(x);
  }
  // Du jour d'abord, puis en retard.
  return [...groupes.values()].sort((a, b) => Number(a.retard) - Number(b.retard) || a.titre.localeCompare(b.titre, 'fr'));
}

/** Employés actifs de la pension (profil), pour l'attribution. */
export async function employesPension(proUid: string, proProfileId: string | null): Promise<EmployePension[]> {
  let q = supabase.from('employes').select('uid_employe, employe_profile_id, prenom, nom').eq('actif', true);
  q = proProfileId ? q.eq('eleveur_profile_id', proProfileId) : q.eq('uid_eleveur', proUid);
  const { data } = await q;
  const rows = ((data ?? []) as { uid_employe: string | null; employe_profile_id: string | null; prenom: string | null; nom: string | null }[])
    .filter(r => t(r.uid_employe));
  const pids = rows.map(r => t(r.employe_profile_id)).filter(Boolean);
  const noms = new Map<string, string>();
  if (pids.length) {
    const { data: p } = await supabase.from('user_profiles_complet').select('id, firstname, lastname').in('id', pids);
    for (const r of (p ?? []) as { id: string; firstname?: string | null; lastname?: string | null }[]) {
      noms.set(String(r.id), `${t(r.firstname)} ${t(r.lastname)}`.trim());
    }
  }
  return rows.map(r => ({
    uid: t(r.uid_employe), profileId: t(r.employe_profile_id) || null,
    nom: noms.get(t(r.employe_profile_id)) || `${t(r.prenom)} ${t(r.nom)}`.trim() || 'Employé',
  })).sort((a, b) => a.nom.localeCompare(b.nom, 'fr'));
}

/** Tâches faites (auteur, profil). */
export async function validerTachesPension(ids: string[], uid: string, profileId: string | null) {
  if (!ids.length) return;
  const { error } = await supabase.from('plan_taches').update({
    statut: 'fait', valide_par: uid, valide_par_profile_id: profileId, valide_at: new Date().toISOString(),
  }).in('id', ids);
  if (error) throw error;
}

/** Tâches attribuées à un employé (null : retirées à l'employé). */
export async function attribuerTachesPension(ids: string[], emp: EmployePension | null) {
  if (!ids.length) return;
  const { error } = await supabase.from('plan_taches')
    .update({ assigned_to: emp?.uid ?? null, assigned_profile_id: emp?.profileId ?? null }).in('id', ids);
  if (error) throw error;
}
