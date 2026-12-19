'use client';

import { useEffect, useState, useCallback } from 'react';
import { useRouter } from 'next/navigation';
import { supabase } from '@/lib/supabase';
import { SANTE_COULEUR_ACTE } from '@/lib/sante-couleurs';
import { useAuth } from '@/lib/auth-context';
import { usePlan } from '@/lib/use-plan';
import { estHorsPriseEnCharge } from '@/lib/protocoles';
import { sansAutresProfils } from '@/lib/cloisonnement-profils';
import { basculerRoutine, basculerTacheManuelle } from '@/lib/valider-tache';
import { useSoinDepuisTache } from '@/components/animaux/SoinDepuisTache';
import { AddTacheModal, loadMembres, type AnimalOption, type MembreOption } from '@/components/agenda/AddTacheModal';
import { NouveauRdvVetoModal, ValiderRdvVetoModal } from '@/components/agenda/RdvVetoModals';
import ChampIntervenants from '@/components/agenda/ChampIntervenants';
import { champsIntervenants, intervenantsDe, notifierIntervenants, profilsIntervenants } from '@/lib/intervenants';

function displayNameFromProfile(
  data: { firstname?: string | null; lastname?: string | null; nom?: string | null; profile_type?: string | null } | null | undefined,
  fallback: string,
): string {
  if (!data) return fallback;
  const isElevage = data.profile_type === 'eleveur';
  return isElevage
    ? (data.nom || fallback)
    : (`${data.firstname ?? ''} ${data.lastname ?? ''}`.trim() || fallback);
}

async function resolveDisplayName(uid: string, fallback: string): Promise<string> {
  const { data } = await supabase.from('user_profiles_complet')
    .select('firstname,lastname,nom,profile_type').eq('uid', uid).eq('is_main', true).maybeSingle();
  return displayNameFromProfile(data, fallback);
}

// Un uid peut avoir plusieurs profils : on résout toujours le nom via l'id de profil
// exact (fait_par_profile_id / valide_par_profile_id), jamais via uid+is_main seul.
async function resolveProfileNames(ids: string[]): Promise<Map<string, string>> {
  const map = new Map<string, string>();
  if (!ids.length) return map;
  const { data } = await supabase.from('user_profiles_complet')
    .select('id, firstname, lastname, nom, profile_type').in('id', ids);
  (data ?? []).forEach((p: { id: string; firstname?: string | null; lastname?: string | null; nom?: string | null; profile_type?: string | null }) => {
    map.set(p.id, displayNameFromProfile(p, p.id.slice(0, 8)));
  });
  return map;
}

function nameForCompletion(
  uid: string | null | undefined,
  profileId: string | null | undefined,
  profileNames: Map<string, string>,
  employes: { uid: string; nom: string }[],
): string | null {
  if (!uid) return null;
  if (profileId) {
    const n = profileNames.get(profileId);
    if (n) return n;
  }
  return employes.find(e => e.uid === uid)?.nom ?? uid.slice(0, 8);
}

// Une tâche assignée cible le profil particulier du destinataire (pas le profil élevage/employeur)
async function resolveParticulierProfileId(uid: string): Promise<string | null> {
  const { data } = await supabase.from('user_profiles_complet')
    .select('id').eq('uid', uid).eq('profile_type', 'particulier').maybeSingle();
  return data?.id ?? null;
}

// ── Types ──────────────────────────────────────────────────────────────────────

type ViewMode = 'mois' | 'semaine' | 'jour';

interface Routine {
  id: string;
  label: string;
  date_prevue: string;
  statut: string;
  type_acte?: string | null;
  animal_nom?: string | null;
  etape_id?: string | null;
  assigned_to?: string | null;
  valide_par?: string | null;
  valide_par_profile_id?: string | null;
  valide_at?: string | null;
}

interface TacheManuelle {
  id: string;
  titre: string;
  date: string;
  statut: string;
  uid_eleveur: string;
  eleveur_profile_id?: string | null;
  heure?: string | null;
  animal_id?: string | null;
  animal_nom?: string | null;
  assigne_a?: string | null;
  assignes_a?: string[] | null;
  fait_par?: string | null;
  fait_par_profile_id?: string | null;
  notes?: string | null;
  /** RDV vétérinaire à venir (lib/rdv-veto.ts) : validé par récapitulatif. */
  animaux_ids?: string[] | null;
  rdv_veto_cabinet?: string | null;
  rdv_veto_motif?: string | null;
}

interface AgendaEventLite {
  id: number | string;
  titre: string;
  date_debut: string;
  animal_id?: number | string | null;
}

interface RoutineGroupe {
  etapeId: string;
  routines: Routine[];
  label: string;
  typeActe: string;
}

interface Employe { uid: string; nom: string; avatar?: string | null; }

// ── Constantes ────────────────────────────────────────────────────────────────

const ACTE_EMOJIS: Record<string, string> = {
  vermifuge: '💊', vaccination: '💉', antiparasitaire: '🛡️',
  traitement: '🩺', visite: '🏥', alimentaire: '🍽️',
  toilettage: '✂️', nettoyage: '🧴',
  promenade: '🦮', socialisation: '🦮', autre: '📋',
};

// Actes santé : même couleur que la rubrique du carnet de santé (référence
// unique, lib/sante-couleurs).
const ACTE_COLOR: Record<string, string> = {
  ...SANTE_COULEUR_ACTE,
  visite: '#9C27B0', alimentaire: '#FF9800',
  toilettage: '#E91E63', nettoyage: '#00BCD4',
  promenade: '#8BC34A', socialisation: '#8BC34A', autre: '#9E9E9E',
};

const DAY_FR = ['Dim', 'Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam'];
const HOUR_START = 6;
const HOUR_END   = 21;
const PX_PER_HOUR = 64;

// ── Helpers ───────────────────────────────────────────────────────────────────

function toISODate(d: Date) { return d.toISOString().split('T')[0]; }
function addDays(d: Date, n: number) { const r = new Date(d); r.setDate(r.getDate() + n); return r; }
function daysInMonthFn(y: number, m: number) { return new Date(y, m + 1, 0).getDate(); }
function firstWeekdayFn(y: number, m: number) { return (new Date(y, m, 1).getDay() + 6) % 7; }

function getWeekMonday(d: Date): Date {
  const day = (d.getDay() + 6) % 7; // Mon=0
  const r = new Date(d); r.setDate(d.getDate() - day); return r;
}

function timeToMinutes(heure: string): number {
  const [h, m] = heure.split(':').map(Number);
  return h * 60 + (m || 0);
}

function groupRoutines(routines: Routine[]): RoutineGroupe[] {
  const byKey = new Map<string, Routine[]>();
  for (const r of routines) {
    const key = r.etape_id ?? `solo_${r.id}`;
    if (!byKey.has(key)) byKey.set(key, []);
    byKey.get(key)!.push(r);
  }
  return [...byKey.entries()].map(([etapeId, rs]) => ({
    etapeId, routines: rs,
    label: (rs[0]?.label ?? '').split(' — ')[0],
    typeActe: rs[0]?.type_acte ?? '',
  }));
}

// ── Types d'acte (partagé Édition tâche/protocole) ───────────────────────────

const ACTE_OPTIONS = [
  { value: 'vermifuge',      label: '💊 Vermifuge' },
  { value: 'vaccination',    label: '💉 Vaccination' },
  { value: 'antiparasitaire',label: '🛡️ Antiparasitaire' },
  { value: 'traitement',     label: '🩺 Traitement' },
  { value: 'visite',         label: '🏥 Visite' },
  { value: 'alimentaire',    label: '🍽️ Alimentaire' },
  { value: 'toilettage',     label: '✂️ Toilettage' },
  { value: 'nettoyage',      label: '🧴 Nettoyage' },
  { value: 'promenade',      label: '🦮 Promenade' },
  { value: 'socialisation',  label: '🦮 Socialisation' },
  { value: 'autre',          label: '📋 Autre' },
];

// ── Édition tâche manuelle ────────────────────────────────────────────────────

function EditTacheModal({ tache, employes, currentUid, onClose, onSaved }: {
  tache: TacheManuelle;
  employes: Employe[];
  currentUid: string;
  onClose: () => void;
  onSaved: () => void;
}) {
  const [titre, setTitre]     = useState(tache.titre);
  const [heure, setHeure]     = useState(tache.heure ?? '');
  const [notes, setNotes]     = useState(tache.notes ?? '');
  const avant = intervenantsDe(tache);
  const [intervenants, setIntervenants] = useState<string[]>(avant);
  const [saving, setSaving]   = useState(false);

  async function save() {
    if (!titre.trim()) return;
    setSaving(true);
    const profils = await profilsIntervenants(intervenants);
    // Une seule tâche : ajout / retrait d'intervenants, heure et consignes
    // partagées par tous.
    await supabase.from('taches_elevage').update({
      titre: titre.trim(), heure: heure || null, notes: notes.trim() || null,
      ...champsIntervenants(intervenants, profils),
    }).eq('id', tache.id);
    try {
      const nomEleveur = await resolveDisplayName(currentUid, 'Votre éleveur');
      const data = { tacheId: tache.id };
      await notifierIntervenants({ uids: intervenants.filter(u => !avant.includes(u)), profils, moi: currentUid,
        titre: 'Tâche assignée', corps: `${nomEleveur} vous a assigné : ${titre.trim()}`, data });
      // Heure ou consignes changées : les intervenants déjà prévus sont prévenus.
      const modifiee = (tache.heure ?? '').slice(0, 5) !== heure.slice(0, 5) || (tache.notes ?? '') !== notes.trim() || tache.titre !== titre.trim();
      if (modifiee) {
        await notifierIntervenants({ uids: intervenants.filter(u => avant.includes(u)), profils, moi: currentUid,
          titre: 'Tâche modifiée', corps: `${titre.trim()} : heure ou consignes mises à jour${heure ? ` (${heure.slice(0, 5)})` : ''}.`, data });
      }
    } catch (_) {}
    setSaving(false);
    onSaved();
  }

  return (
    <div className="fixed inset-0 bg-black/50 z-50 flex items-end sm:items-center justify-center p-4">
      <div className="bg-white rounded-2xl p-6 w-full max-w-sm shadow-xl max-h-[90vh] overflow-y-auto">
        <h2 className="font-bold text-gray-800 mb-4" style={{ fontFamily: 'Galey, sans-serif' }}>
          Modifier la tâche
        </h2>
        <div className="space-y-3">
          <div>
            <label className="text-xs font-semibold text-gray-500 mb-1 block">Titre *</label>
            <input
              className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-teal-400"
              value={titre} onChange={e => setTitre(e.target.value)} autoFocus
            />
          </div>
          <div>
            <label className="text-xs font-semibold text-gray-500 mb-1 block">Heure (optionnel)</label>
            <input type="time"
              className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-teal-400"
              value={heure} onChange={e => setHeure(e.target.value)} />
          </div>
          <div>
            <label className="text-xs font-semibold text-gray-500 mb-1 block">Notes (optionnel)</label>
            <textarea
              className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-teal-400 resize-none"
              rows={2} value={notes} onChange={e => setNotes(e.target.value)} />
          </div>
          {employes.length > 0 && (
            <div>
              <label className="text-xs font-semibold text-gray-500 mb-1 block">Intervenants</label>
              <ChampIntervenants personnes={employes} selection={intervenants} onChange={setIntervenants} />
            </div>
          )}
        </div>
        <div className="flex gap-3 mt-5">
          <button onClick={onClose}
            className="flex-1 py-2.5 border border-gray-200 rounded-xl text-sm text-gray-600 hover:bg-gray-50 font-medium">
            Annuler
          </button>
          <button onClick={save} disabled={!titre.trim() || saving}
            className="flex-1 py-2.5 bg-teal-600 hover:bg-teal-700 disabled:opacity-40 text-white rounded-xl text-sm font-semibold transition-colors">
            {saving ? 'Sauvegarde…' : 'Enregistrer'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Édition protocole ─────────────────────────────────────────────────────────

function EditProtocoleModal({ groupe, employes, currentUid, onClose, onSaved }: {
  groupe: RoutineGroupe;
  employes: Employe[];
  currentUid: string;
  onClose: () => void;
  onSaved: () => void;
}) {
  const [label, setLabel]         = useState(groupe.label);
  const [typeActe, setTypeActe]   = useState(groupe.typeActe || 'autre');
  const prevAssigned              = groupe.routines[0]?.assigned_to ?? null;
  const [assignedTo, setAssignedTo] = useState(prevAssigned ?? '');
  const [saving, setSaving]       = useState(false);

  async function save() {
    if (!label.trim()) return;
    setSaving(true);
    const newAssigned = assignedTo || null;
    await supabase.from('plan_taches')
      .update({ label: label.trim(), type_acte: typeActe, assigned_to: newAssigned })
      .in('id', groupe.routines.map(r => r.id));
    if (newAssigned && newAssigned !== prevAssigned) {
      try {
        const nomEleveur = await resolveDisplayName(currentUid, 'Votre éleveur');
        const employeProfileId = await resolveParticulierProfileId(newAssigned);
        await supabase.from('notifications').insert({
          uid: newAssigned, type: 'tache_assignee',
          title: 'Protocole assigné 📋',
          body: `${nomEleveur} vous a assigné : ${label.trim()}`,
          data: { protocoleId: groupe.etapeId }, read: false,
          ...(employeProfileId ? { profile_id: employeProfileId } : {}),
        });
      } catch (_) {}
    }
    setSaving(false);
    onSaved();
  }

  return (
    <div className="fixed inset-0 bg-black/50 z-50 flex items-end sm:items-center justify-center p-4">
      <div className="bg-white rounded-2xl p-6 w-full max-w-sm shadow-xl max-h-[90vh] overflow-y-auto">
        <h2 className="font-bold text-gray-800 mb-4" style={{ fontFamily: 'Galey, sans-serif' }}>
          Modifier le protocole
        </h2>
        <div className="space-y-3">
          <div>
            <label className="text-xs font-semibold text-gray-500 mb-1 block">Intitulé *</label>
            <input
              className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-orange-400"
              value={label} onChange={e => setLabel(e.target.value)} autoFocus
            />
          </div>
          <div>
            <label className="text-xs font-semibold text-gray-500 mb-1 block">Type d&apos;acte</label>
            <select
              className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-orange-400 bg-white"
              value={typeActe} onChange={e => setTypeActe(e.target.value)}
            >
              {ACTE_OPTIONS.map(o => <option key={o.value} value={o.value}>{o.label}</option>)}
            </select>
          </div>
          {employes.length > 0 && (
            <div>
              <label className="text-xs font-semibold text-gray-500 mb-1 block">Attribuer à</label>
              <select
                className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-orange-400 bg-white"
                value={assignedTo} onChange={e => setAssignedTo(e.target.value)}
              >
                <option value="">— Personne —</option>
                {employes.map(e => <option key={e.uid} value={e.uid}>{e.nom}</option>)}
              </select>
            </div>
          )}
        </div>
        <div className="flex gap-3 mt-5">
          <button onClick={onClose}
            className="flex-1 py-2.5 border border-gray-200 rounded-xl text-sm text-gray-600 hover:bg-gray-50 font-medium">
            Annuler
          </button>
          <button onClick={save} disabled={!label.trim() || saving}
            className="flex-1 py-2.5 disabled:opacity-40 text-white rounded-xl text-sm font-semibold transition-colors"
            style={{ backgroundColor: '#D97706' }}>
            {saving ? 'Sauvegarde…' : 'Enregistrer'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Attribution Modal (tâches manuelles — multi-employés) ─────────────────────

function AttributionModal({ tache, employes, currentUid, onClose, onSaved }: {
  tache: TacheManuelle;
  employes: Employe[];
  currentUid: string;
  onClose: () => void;
  onSaved: () => void;
}) {
  const existing = tache.assignes_a?.length
    ? tache.assignes_a
    : (tache.assigne_a ? [tache.assigne_a] : []);
  const [selected, setSelected] = useState<Set<string>>(new Set(existing));
  const [saving, setSaving] = useState(false);

  const toggle = (uid: string) =>
    setSelected(s => { const n = new Set(s); n.has(uid) ? n.delete(uid) : n.add(uid); return n; });

  async function save() {
    setSaving(true);
    // Ordre de la liste (le premier reste l'intervenant principal).
    const arr = [...employes.map(e => e.uid).filter(u => selected.has(u)), ...[...selected].filter(u => !employes.some(e => e.uid === u))];
    const prevUids = new Set(existing);
    const newlyAssigned = arr.filter(uid => !prevUids.has(uid));

    const profils = await profilsIntervenants(arr);
    await supabase.from('taches_elevage').update(champsIntervenants(arr, profils)).eq('id', tache.id);

    // Notifier chaque nouvel assigné
    if (newlyAssigned.length > 0) {
      try {
        const nomEleveur = await resolveDisplayName(currentUid, 'Votre éleveur');
        await Promise.all(newlyAssigned.map(async uid => {
          const employeProfileId = await resolveParticulierProfileId(uid);
          return supabase.from('notifications').insert({
            uid,
            type:  'tache_assignee',
            title: 'Nouvelle tâche assignée',
            body:  `${nomEleveur} vous a assigné : ${tache.titre}`,
            data:  { tacheId: tache.id },
            read:  false,
            ...(employeProfileId ? { profile_id: employeProfileId } : {}),
          });
        }));
      } catch (_) {}
    }

    setSaving(false);
    onSaved();
  }

  return (
    <div className="fixed inset-0 bg-black/50 z-50 flex items-end sm:items-center justify-center p-4"
      onClick={e => e.target === e.currentTarget && onClose()}>
      <div className="bg-white rounded-2xl w-full max-w-sm flex flex-col shadow-xl">
        <div className="flex items-center justify-between px-5 pt-5 pb-3 border-b">
          <div>
            <p className="font-bold text-gray-800 text-sm">Intervenants</p>
            <p className="text-xs text-gray-400 mt-0.5 truncate max-w-[220px]">{tache.titre}</p>
          </div>
          <button onClick={onClose} className="text-gray-400 text-2xl leading-none">×</button>
        </div>

        {employes.length === 0 ? (
          <div className="px-5 py-8 text-center text-sm text-gray-400">
            Aucun employé actif.<br />
            <a href="/elevage/employes" className="text-teal-600 underline mt-1 inline-block">Gérer les employés →</a>
          </div>
        ) : (
          <div className="overflow-y-auto max-h-64 py-2">
            {employes.map(e => {
              const sel = selected.has(e.uid);
              return (
                <button key={e.uid} onClick={() => toggle(e.uid)}
                  className="w-full flex items-center gap-3 px-5 py-3 hover:bg-gray-50 transition-colors">
                  <div className={`w-5 h-5 rounded border-2 flex items-center justify-center flex-shrink-0 transition-colors ${
                    sel ? 'bg-teal-600 border-teal-600' : 'border-gray-300'
                  }`}>
                    {sel && <span className="text-white text-xs font-bold">✓</span>}
                  </div>
                  <div className="w-8 h-8 rounded-full bg-teal-50 flex items-center justify-center text-teal-700 font-bold text-sm flex-shrink-0">
                    {e.avatar
                      ? <img src={e.avatar} alt="" className="w-full h-full rounded-full object-cover" />
                      : e.nom[0]?.toUpperCase()}
                  </div>
                  <span className="text-sm text-gray-800 font-medium">{e.nom}</span>
                  {e.uid === currentUid && <span className="text-xs text-gray-400 ml-auto">(moi)</span>}
                </button>
              );
            })}
          </div>
        )}

        <div className="px-5 py-4 border-t flex gap-3">
          <button onClick={onClose}
            className="flex-1 py-2.5 border border-gray-200 rounded-xl text-sm text-gray-600 font-medium hover:bg-gray-50">
            Annuler
          </button>
          <button onClick={save} disabled={saving}
            className="flex-1 py-2.5 bg-teal-600 text-white rounded-xl text-sm font-semibold hover:bg-teal-700 disabled:opacity-60">
            {saving ? 'Enregistrement…' : selected.size === 0 ? 'Valider (aucun)' : `Valider la sélection (${selected.size})`}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Modal routines — checkboxes par animal + attribution employé ───────────────

function RoutineModal({ groupe, selectedDate, employes, currentUid, currentProfileId, profileNames, onClose, onUpdated, onDeleteGroupe }: {
  groupe: RoutineGroupe;
  selectedDate: string;
  employes: Employe[];
  currentUid: string;
  currentProfileId: string | null;
  profileNames: Map<string, string>;
  onClose: () => void;
  onUpdated: () => void;
  onDeleteGroupe: (g: RoutineGroupe) => void;
}) {
  const [items, setItems] = useState<Routine[]>([...groupe.routines]);
  const [assigningIdx, setAssigningIdx] = useState<number | null>(null);
  const [globalAssignOpen, setGlobalAssignOpen] = useState(false);
  const [globalAssigning, setGlobalAssigning] = useState(false);
  const nomFor = (uid: string | null | undefined) => uid
    ? (employes.find(e => e.uid === uid)?.nom ?? uid.slice(0, 8))
    : null;

  const toggle = async (idx: number) => {
    const r = items[idx];
    const newStatut = await basculerRoutine(r, { uid: currentUid, profileId: currentProfileId });
    setItems(prev => prev.map((it, i) => i === idx
      ? { ...it, statut: newStatut, valide_par: newStatut === 'fait' ? currentUid : null,
          valide_par_profile_id: newStatut === 'fait' ? currentProfileId : null }
      : it));
  };

  const assignEmp = async (idx: number, empUid: string | null) => {
    await supabase.from('plan_taches').update({ assigned_to: empUid }).eq('id', items[idx].id);
    setItems(prev => prev.map((it, i) => i === idx ? { ...it, assigned_to: empUid } : it));
    setAssigningIdx(null);
  };

  const assignAll = async (empUid: string | null) => {
    setGlobalAssigning(true);
    const ids = items.map(r => r.id);
    await supabase.from('plan_taches').update({ assigned_to: empUid }).in('id', ids);
    setItems(prev => prev.map(it => ({ ...it, assigned_to: empUid })));
    setGlobalAssigning(false);
    setGlobalAssignOpen(false);
  };

  const deleteItem = async (r: Routine, idx: number) => {
    if (!confirm(`Supprimer "${r.animal_nom || `Animal #${idx + 1}`}" de ce protocole ?`)) return;
    await supabase.from('plan_taches').delete()
      .eq('id', r.id)
      .gte('date_prevue', `${selectedDate}T00:00:00`)
      .lte('date_prevue', `${selectedDate}T23:59:59`);
    setItems(prev => prev.filter((_, i) => i !== idx));
    onUpdated();
  };

  const total = items.length;
  const done  = items.filter(r => r.statut === 'fait').length;
  const pct   = total > 0 ? Math.round((done / total) * 100) : 0;
  const emoji = ACTE_EMOJIS[groupe.typeActe] ?? '📋';

  return (
    <div className="fixed inset-0 bg-black/50 z-50 flex items-end justify-center sm:items-center p-4"
      onClick={e => { if (e.target === e.currentTarget) onClose(); }}>
      <div className="bg-white rounded-2xl w-full max-w-md max-h-[85vh] flex flex-col">

        {/* Header */}
        <div className="p-5 border-b">
          <div className="flex items-start gap-3">
            <span className="text-2xl flex-shrink-0">{emoji}</span>
            <div className="flex-1 min-w-0">
              <h3 className="font-bold text-gray-800 text-base">{groupe.label}</h3>
              <p className="text-xs text-gray-400 mt-0.5">Protocole · {done}/{total} validé{done > 1 ? 's' : ''}</p>
            </div>
            <button onClick={() => onDeleteGroupe(groupe)}
              className="p-1.5 rounded-lg hover:bg-red-50 text-gray-300 hover:text-red-400">
              <svg className="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2}
                  d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16" />
              </svg>
            </button>
            <button onClick={onClose} className="text-gray-400 hover:text-gray-600 text-2xl leading-none">×</button>
          </div>
          <div className="mt-3">
            <div className="w-full bg-gray-100 rounded-full h-2">
              <div className={`h-2 rounded-full transition-all ${done === total ? 'bg-green-500' : 'bg-teal-500'}`}
                style={{ width: `${pct}%` }} />
            </div>
            <p className="text-right text-xs text-gray-400 mt-1">{pct} %</p>
          </div>

          {/* Attribution globale */}
          {employes.length > 0 && (
            <div className="mt-3 pt-3 border-t border-gray-100 relative">
              <div className="flex items-center justify-between">
                <span className="text-xs text-gray-500 font-medium">👥 Attribuer tous les animaux à :</span>
                <button
                  onClick={() => setGlobalAssignOpen(o => !o)}
                  disabled={globalAssigning}
                  className="text-xs text-teal-600 border border-teal-200 rounded-full px-3 py-1 hover:bg-teal-50 font-semibold flex items-center gap-1 disabled:opacity-50">
                  {globalAssigning ? 'En cours…' : (
                    (() => {
                      const uid = items[0]?.assigned_to;
                      const allSame = uid && items.every(it => it.assigned_to === uid);
                      return allSame ? nomFor(uid) ?? 'Choisir' : 'Choisir';
                    })()
                  )}
                  <span className="text-gray-400">▾</span>
                </button>
              </div>
              {globalAssignOpen && (
                <div className="absolute right-0 top-full mt-1 z-20 bg-white border border-gray-200 rounded-xl shadow-lg w-48 py-1">
                  <button onClick={() => assignAll(null)}
                    className="w-full text-left px-4 py-2.5 text-xs text-gray-500 hover:bg-gray-50 border-b border-gray-100">
                    Aucun (retirer l&apos;attribution)
                  </button>
                  {employes.map(e => (
                    <button key={e.uid} onClick={() => assignAll(e.uid)}
                      className="w-full text-left px-4 py-2.5 text-xs text-gray-800 hover:bg-teal-50 flex items-center gap-2">
                      <div className="w-6 h-6 rounded-full bg-teal-50 flex items-center justify-center text-teal-700 font-bold text-xs flex-shrink-0">
                        {e.nom[0]?.toUpperCase()}
                      </div>
                      <span className="flex-1">{e.nom}</span>
                      {e.uid === items[0]?.assigned_to && items.every(it => it.assigned_to === e.uid) && (
                        <span className="text-teal-600 font-bold">✓</span>
                      )}
                    </button>
                  ))}
                </div>
              )}
            </div>
          )}
        </div>

        {/* Liste animaux */}
        <div className="overflow-y-auto flex-1">
          {items.map((r, idx) => {
            const isDone = r.statut === 'fait';
            const nom    = r.animal_nom?.trim() || `Animal #${idx + 1}`;
            const valPar = nameForCompletion(r.valide_par, r.valide_par_profile_id, profileNames, employes);
            const assigneNom = nomFor(r.assigned_to);
            return (
              <div key={r.id} className="border-b border-gray-50 last:border-0">
                <div className="flex items-center gap-3 px-5 py-3 hover:bg-gray-50 transition-colors">
                  <button onClick={() => toggle(idx)}
                    className={`w-5 h-5 rounded border-2 flex items-center justify-center flex-shrink-0 transition-colors ${
                      isDone ? 'bg-teal-600 border-teal-600' : 'border-gray-300 hover:border-teal-400'
                    }`}>
                    {isDone && <span className="text-white text-xs font-bold">✓</span>}
                  </button>
                  <span className="text-sm mr-0.5">🐾</span>
                  <div className="flex-1 min-w-0 cursor-pointer" onClick={() => toggle(idx)}>
                    <p className={`text-sm font-medium ${isDone ? 'line-through text-gray-400' : 'text-gray-800'}`}>
                      {nom}
                    </p>
                    {isDone && valPar && (
                      <p className="text-xs text-green-600 mt-0.5">✓ Fait par {valPar}</p>
                    )}
                    {!isDone && assigneNom && (
                      <p className="text-xs text-teal-600 mt-0.5">👤 {assigneNom}</p>
                    )}
                  </div>
                  {/* Attribution */}
                  {employes.length > 0 && (
                    <div className="relative">
                      <button onClick={() => setAssigningIdx(assigningIdx === idx ? null : idx)}
                        className="text-xs text-teal-600 border border-teal-200 rounded-full px-2 py-0.5 hover:bg-teal-50 font-medium flex-shrink-0">
                        {assigneNom ? '✎' : '+ Attrib.'}
                      </button>
                      {assigningIdx === idx && (
                        <div className="absolute right-0 top-7 z-10 bg-white border border-gray-200 rounded-xl shadow-lg w-44 py-1">
                          <button onClick={() => assignEmp(idx, null)}
                            className="w-full text-left px-3 py-2 text-xs text-gray-500 hover:bg-gray-50">
                            Aucun
                          </button>
                          {employes.map(e => (
                            <button key={e.uid} onClick={() => assignEmp(idx, e.uid)}
                              className={`w-full text-left px-3 py-2 text-xs hover:bg-teal-50 ${
                                r.assigned_to === e.uid ? 'text-teal-700 font-semibold' : 'text-gray-700'
                              }`}>
                              {e.nom}
                              {r.assigned_to === e.uid && ' ✓'}
                            </button>
                          ))}
                        </div>
                      )}
                    </div>
                  )}
                  <button onClick={() => deleteItem(r, idx)}
                    className="p-1 rounded hover:bg-red-50 text-gray-300 hover:text-red-400 flex-shrink-0">
                    <svg className="w-3.5 h-3.5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                      <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2}
                        d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16" />
                    </svg>
                  </button>
                </div>
              </div>
            );
          })}
        </div>

        <div className="p-4 border-t">
          <button onClick={onUpdated}
            className="w-full py-2.5 bg-teal-600 text-white rounded-xl text-sm font-semibold hover:bg-teal-700">
            Fermer
          </button>
        </div>
      </div>
    </div>
  );
}

// ── DayTimeline ───────────────────────────────────────────────────────────────

function DayTimeline({ groupes, tachesM, employes, currentUid, profileNames, selectedDate, onValidateGroupe,
  onToggleManuel, onAttributeManuel, onEditManuel, onDeleteManuel, onDeleteGroupe, load }:
{
  groupes: RoutineGroupe[];
  tachesM: TacheManuelle[];
  employes: Employe[];
  currentUid: string;
  profileNames: Map<string, string>;
  selectedDate: string;
  onValidateGroupe: (g: RoutineGroupe) => void;
  onToggleManuel: (t: TacheManuelle) => void;
  onAttributeManuel: (t: TacheManuelle) => void;
  onEditManuel: (t: TacheManuelle) => void;
  onDeleteManuel: (t: TacheManuelle) => void;
  onDeleteGroupe: (g: RoutineGroupe) => void;
  load: () => void;
}) {
  const nomFor = (uid: string | null | undefined) => uid
    ? (employes.find(e => e.uid === uid)?.nom ?? uid.slice(0, 8))
    : null;

  // Sépare les tâches manuelles : avec heure (timeline) vs sans heure (all-day)
  const tachesTimed   = tachesM.filter(t => t.heure && t.heure.length >= 5);
  const tachesAllDay  = tachesM.filter(t => !t.heure);
  const allDayEmpty   = groupes.length === 0 && tachesAllDay.length === 0;

  const hours = Array.from({ length: HOUR_END - HOUR_START }, (_, i) => HOUR_START + i);

  return (
    <div>
      {/* Zone all-day — protocoles + tâches sans heure */}
      {!allDayEmpty && (
        <div className="mb-3 bg-white rounded-2xl border border-gray-100 shadow-sm overflow-hidden">
          <div className="px-4 pt-3 pb-1 flex items-center gap-2">
            <span className="text-xs font-bold text-gray-400 uppercase tracking-wider">Tâches du jour</span>
            <span className="text-xs text-gray-300">{groupes.length + tachesAllDay.length}</span>
          </div>
          <div className="px-3 pb-3 space-y-2">
            {/* Groupes protocoles */}
            {groupes.map(g => {
              const done    = g.routines.filter(r => r.statut === 'fait').length;
              const total   = g.routines.length;
              const allDone = done === total;
              return (
                <div key={g.etapeId}
                  className={`flex items-center gap-3 rounded-xl px-3 py-2.5 cursor-pointer transition-colors ${
                    allDone ? 'bg-gray-50 opacity-70' : 'bg-teal-50 hover:bg-teal-100'
                  }`}
                  style={{ borderLeft: `3px solid ${ACTE_COLOR[g.typeActe] ?? '#9E9E9E'}` }}
                  onClick={() => onValidateGroupe(g)}>
                  <span className="text-base">{ACTE_EMOJIS[g.typeActe] ?? '📋'}</span>
                  <div className="flex-1 min-w-0">
                    <p className={`text-sm font-semibold ${allDone ? 'line-through text-gray-400' : 'text-gray-800'}`}>
                      {g.label}
                    </p>
                    <p className="text-xs text-gray-400">{done}/{total} {total > 1 ? 'animaux' : 'animal'}</p>
                  </div>
                  {!allDone && (
                    <div className="w-8 h-8 rounded-full bg-white flex items-center justify-center text-xs font-bold text-teal-600 border border-teal-200 flex-shrink-0">
                      {done}/{total}
                    </div>
                  )}
                  {allDone && <span className="text-green-500 text-lg">✓</span>}
                </div>
              );
            })}
            {/* Tâches manuelles sans heure */}
            {tachesAllDay.map(t => {
              const isDone    = t.statut === 'fait';
              const assignees = t.assignes_a?.length ? t.assignes_a : (t.assigne_a ? [t.assigne_a] : []);
              const faitPar   = nameForCompletion(t.fait_par, t.fait_par_profile_id, profileNames, employes);
              return (
                <div key={t.id}
                  className={`flex items-center gap-3 rounded-xl px-3 py-2.5 transition-colors ${
                    isDone ? 'bg-gray-50 opacity-70' : 'bg-white border border-gray-100 hover:border-teal-200'
                  }`}>
                  <button onClick={() => onToggleManuel(t)}
                    className={`w-5 h-5 rounded-full border-2 flex items-center justify-center flex-shrink-0 transition-colors ${
                      isDone ? 'bg-green-500 border-green-500' : 'border-gray-300 hover:border-teal-400'
                    }`}>
                    {isDone && <span className="text-white text-xs font-bold">✓</span>}
                  </button>
                  <div className="flex-1 min-w-0" onClick={() => onToggleManuel(t)}>
                    <p className={`text-sm font-medium cursor-pointer ${isDone ? 'line-through text-gray-400' : 'text-gray-800'}`}>
                      {t.titre}
                    </p>
                    {t.animal_nom && (
                      <p className="text-xs text-gray-500 mt-0.5">🐾 {t.animal_nom}</p>
                    )}
                    {isDone && faitPar && (
                      <p className="text-xs text-green-600 mt-0.5">✓ Fait par {faitPar}</p>
                    )}
                    {!isDone && assignees.length > 0 && (
                      <p className="text-xs text-teal-600 mt-0.5">
                        👤 {assignees.map(uid => nomFor(uid) ?? uid.slice(0,6)).join(', ')}
                      </p>
                    )}
                  </div>
                  {employes.length > 0 && (
                    <button onClick={() => onAttributeManuel(t)}
                      className="text-xs text-teal-600 border border-teal-200 rounded-full px-2 py-0.5 hover:bg-teal-50 flex-shrink-0">
                      {assignees.length > 0 ? '✎' : '+ Attrib.'}
                    </button>
                  )}
                  <button onClick={() => onEditManuel(t)}
                    className="p-1 rounded-lg hover:bg-teal-50 text-gray-300 hover:text-teal-400 flex-shrink-0">
                    <svg className="w-3.5 h-3.5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                      <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2}
                        d="M11 5H6a2 2 0 00-2 2v11a2 2 0 002 2h11a2 2 0 002-2v-5m-1.414-9.414a2 2 0 112.828 2.828L11.828 15H9v-2.828l8.586-8.586z" />
                    </svg>
                  </button>
                  <button onClick={() => onDeleteManuel(t)}
                    className="p-1 rounded hover:bg-red-50 text-gray-300 hover:text-red-400 flex-shrink-0">
                    <svg className="w-3.5 h-3.5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                      <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2}
                        d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16" />
                    </svg>
                  </button>
                </div>
              );
            })}
          </div>
        </div>
      )}

      {/* Timeline horaire */}
      <div className="bg-white rounded-2xl border border-gray-100 shadow-sm overflow-hidden">
        <div className="px-4 pt-3 pb-1">
          <span className="text-xs font-bold text-gray-400 uppercase tracking-wider">Timeline</span>
        </div>
        <div className="relative overflow-y-auto" style={{ maxHeight: '520px' }}>
          {/* Grille heures */}
          <div className="relative" style={{ height: `${(HOUR_END - HOUR_START) * PX_PER_HOUR}px` }}>
            {hours.map(h => (
              <div key={h} className="absolute left-0 right-0 border-t border-gray-100 flex items-start"
                style={{ top: `${(h - HOUR_START) * PX_PER_HOUR}px`, height: `${PX_PER_HOUR}px` }}>
                <span className="text-xs text-gray-300 w-12 text-right pr-3 pt-0.5 flex-shrink-0 select-none">
                  {String(h).padStart(2, '0')}:00
                </span>
                <div className="flex-1 relative h-full" />
              </div>
            ))}

            {/* Tâches manuelles avec heure */}
            {tachesTimed.map(t => {
              const mins    = timeToMinutes(t.heure!);
              const top     = (mins - HOUR_START * 60) * (PX_PER_HOUR / 60);
              const isDone  = t.statut === 'fait';
              const faitPar = nameForCompletion(t.fait_par, t.fait_par_profile_id, profileNames, employes);
              const assignees = t.assignes_a?.length ? t.assignes_a : (t.assigne_a ? [t.assigne_a] : []);
              if (top < 0 || top > (HOUR_END - HOUR_START) * PX_PER_HOUR) return null;
              return (
                <div key={t.id}
                  className="absolute left-14 right-3 rounded-xl px-3 py-2 cursor-pointer group"
                  style={{
                    top: `${top}px`,
                    minHeight: '44px',
                    background: isDone ? '#F0FDF4' : '#E6F4F7',
                    border: `1.5px solid ${isDone ? '#86EFAC' : '#0C5C6C33'}`,
                  }}>
                  <div className="flex items-start gap-2">
                    <button onClick={() => onToggleManuel(t)}
                      className={`w-4 h-4 rounded border-2 flex items-center justify-center flex-shrink-0 mt-0.5 transition-colors ${
                        isDone ? 'bg-green-500 border-green-500' : 'border-[#0C5C6C] hover:bg-teal-100'
                      }`}>
                      {isDone && <span className="text-white text-[9px] font-bold">✓</span>}
                    </button>
                    <div className="flex-1 min-w-0">
                      <p className={`text-xs font-semibold ${isDone ? 'line-through text-gray-400' : 'text-[#0C5C6C]'}`}>
                        {t.titre}
                      </p>
                      <p className="text-[10px] text-gray-400">
                        {t.heure?.slice(0, 5)}
                        {t.animal_nom && <span className="ml-1">· 🐾 {t.animal_nom}</span>}
                        {isDone && faitPar && <span className="text-green-600 ml-1">· Fait par {faitPar}</span>}
                        {!isDone && assignees.length > 0 && (
                          <span className="text-teal-600 ml-1">
                            · {assignees.map(uid => nomFor(uid) ?? '').join(', ')}
                          </span>
                        )}
                      </p>
                    </div>
                    {employes.length > 0 && (
                      <button onClick={() => onAttributeManuel(t)}
                        className="text-[10px] text-teal-600 border border-teal-200 rounded-full px-1.5 flex-shrink-0">
                        {assignees.length > 0 ? '✎' : '+'}
                      </button>
                    )}
                    <button onClick={() => onEditManuel(t)}
                      className="p-0.5 text-gray-300 hover:text-teal-400 flex-shrink-0">
                      <svg className="w-3 h-3" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2}
                          d="M11 5H6a2 2 0 00-2 2v11a2 2 0 002 2h11a2 2 0 002-2v-5m-1.414-9.414a2 2 0 112.828 2.828L11.828 15H9v-2.828l8.586-8.586z" />
                      </svg>
                    </button>
                    <button onClick={() => onDeleteManuel(t)}
                      className="p-0.5 text-gray-300 hover:text-red-400 flex-shrink-0">
                      <svg className="w-3 h-3" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                        <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M6 18L18 6M6 6l12 12" />
                      </svg>
                    </button>
                  </div>
                </div>
              );
            })}

            {/* Ligne heure actuelle */}
            {(() => {
              const now = new Date();
              if (selectedDate !== toISODate(now)) return null;
              const totalMins = now.getHours() * 60 + now.getMinutes();
              const top = (totalMins - HOUR_START * 60) * (PX_PER_HOUR / 60);
              if (top < 0 || top > (HOUR_END - HOUR_START) * PX_PER_HOUR) return null;
              return (
                <div className="absolute left-12 right-0 pointer-events-none"
                  style={{ top: `${top}px` }}>
                  <div className="flex items-center gap-1">
                    <div className="w-2 h-2 rounded-full bg-red-500 flex-shrink-0" />
                    <div className="flex-1 h-px bg-red-400" />
                  </div>
                </div>
              );
            })()}

            {tachesTimed.length === 0 && (
              <div className="absolute inset-0 flex items-center justify-center pointer-events-none">
                <p className="text-xs text-gray-300">Aucune tâche avec horaire</p>
              </div>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}

// ── WeekStrip ─────────────────────────────────────────────────────────────────

function WeekStrip({ selectedDate, onSelectDay, monthDates }:
  { selectedDate: string; onSelectDay: (d: string) => void; monthDates: Map<string, string[]> }) {
  const selDate  = new Date(selectedDate + 'T12:00:00');
  const monday   = getWeekMonday(selDate);
  const weekDays = Array.from({ length: 7 }, (_, i) => addDays(monday, i));
  const today    = toISODate(new Date());

  return (
    <div className="bg-white rounded-2xl border border-gray-100 shadow-sm p-4 mb-4">
      <div className="grid grid-cols-7 gap-1">
        {weekDays.map((d, i) => {
          const ds     = toISODate(d);
          const isSel  = ds === selectedDate;
          const isT    = ds === today;
          const colors = monthDates.get(ds) ?? [];
          return (
            <button key={i} onClick={() => onSelectDay(ds)}
              className="flex flex-col items-center py-2 px-1 rounded-xl transition-all"
              style={{ background: isSel ? '#0d9488' : isT ? '#ccfbf1' : 'transparent',
                       border: isT && !isSel ? '1.5px solid #0d9488' : '1.5px solid transparent' }}>
              <span className="text-[10px] font-semibold" style={{ color: isSel ? 'rgba(255,255,255,0.7)' : '#9CA3AF' }}>
                {DAY_FR[d.getDay()]}
              </span>
              <span className="text-base font-bold mt-0.5" style={{ color: isSel ? 'white' : '#374151' }}>
                {d.getDate()}
              </span>
              {colors.length > 0 && (
                <div className="flex gap-0.5 mt-1">
                  {colors.slice(0, 3).map((c, ci) => (
                    <div key={ci} className="w-1.5 h-1.5 rounded-full"
                      style={{ background: isSel ? 'rgba(255,255,255,0.7)' : c }} />
                  ))}
                </div>
              )}
            </button>
          );
        })}
      </div>
      {/* Navigation semaine */}
      <div className="flex items-center justify-between mt-3 pt-3 border-t border-gray-100">
        <button onClick={() => onSelectDay(toISODate(addDays(monday, -7)))}
          className="text-teal-600 text-sm font-medium hover:text-teal-700 flex items-center gap-1">
          ‹ Semaine préc.
        </button>
        <span className="text-xs text-gray-400">
          {monday.toLocaleDateString('fr-FR', { day: 'numeric', month: 'short' })} –{' '}
          {addDays(monday, 6).toLocaleDateString('fr-FR', { day: 'numeric', month: 'short', year: 'numeric' })}
        </span>
        <button onClick={() => onSelectDay(toISODate(addDays(monday, 7)))}
          className="text-teal-600 text-sm font-medium hover:text-teal-700 flex items-center gap-1">
          Sem. suiv. ›
        </button>
      </div>
    </div>
  );
}

// ════════════════════════════════════════════════════════════════════════════════

export default function AgendaElevagePage() {
  const { user, loading, activeProfileId, userData } = useAuth();
  const router = useRouter();
  // Le type du profil ACTIF (pas la route) détermine le filtre profil_source
  // du fallback — se fier au pathname faisait retomber tout profil pension
  // (aucune route /pension dédiée) sur le fallback éleveur, laissant fuiter
  // les tâches éleveur (profil_source='eleveur') vers la vue pension.
  const profilSource = userData?.profileType === 'association' ? 'association'
    : userData?.profileType === 'pension' ? 'pension'
    : 'eleveur';
  const { config: planConfig, loading: planLoading } = usePlan();

  const [viewMode, setViewMode]         = useState<ViewMode>('mois');
  const [selectedDate, setSelectedDate] = useState(toISODate(new Date()));
  const [focusedYear, setFocusedYear]   = useState(new Date().getFullYear());
  const [focusedMois, setFocusedMois]   = useState(new Date().getMonth());
  // Lien direct vers un jour (?date=AAAA-MM-JJ, depuis l'accueil éleveur).
  useEffect(() => {
    const d = new URLSearchParams(window.location.search).get('date');
    if (!d || !/^\d{4}-\d{2}-\d{2}$/.test(d)) return;
    const j = new Date(`${d}T12:00:00`);
    if (Number.isNaN(j.getTime())) return;
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setSelectedDate(d);
    setFocusedYear(j.getFullYear());
    setFocusedMois(j.getMonth());
    setViewMode('jour');
  }, []);
  const [routines, setRoutines]         = useState<Routine[]>([]);
  const [tachesM, setTachesM]           = useState<TacheManuelle[]>([]);
  const [dayEvents, setDayEvents]       = useState<AgendaEventLite[]>([]);
  const [employes, setEmployes]         = useState<Employe[]>([]);
  const [profileNames, setProfileNames] = useState<Map<string, string>>(new Map());
  const [loadingData, setLoadingData]   = useState(true);
  const [validateGroupe, setValidateGroupe] = useState<RoutineGroupe | null>(null);
  const [attributionTask, setAttributionTask] = useState<TacheManuelle | null>(null);
  const [confirmDelete, setConfirmDelete]     = useState<{ label: string; onConfirm: () => void } | null>(null);
  // Mode sélection (suppression groupée) : clés 'g:<etapeId>' (protocole) et 't:<id>' (tâche manuelle)
  const [selectMode, setSelectMode]           = useState(false);
  const [selection, setSelection]             = useState<Set<string>>(new Set());
  const [editTache, setEditTache]               = useState<TacheManuelle | null>(null);
  const [editGroupe, setEditGroupe]             = useState<RoutineGroupe | null>(null);
  const [monthDates, setMonthDates]     = useState<Map<string, string[]>>(new Map());
  const [showAddTache, setShowAddTache] = useState(false);
  // Élevage : RDV vétérinaire à venir, créé ici et validé par récapitulatif.
  const [showRdvVeto, setShowRdvVeto] = useState(false);
  const [validationRdvVeto, setValidationRdvVeto] = useState<TacheManuelle | null>(null);
  const soinTache = useSoinDepuisTache();
  // « Planifier un rendez-vous » depuis l'accueil (?nouveau=rdv) : formulaire RDV véto / ostéo.
  useEffect(() => {
    if (new URLSearchParams(window.location.search).get('nouveau') !== 'rdv') return;
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setShowRdvVeto(true);
  }, []);
  const [animaux, setAnimaux]           = useState<AnimalOption[]>([]);
  const [membresAssign, setMembresAssign] = useState<MembreOption[]>([]);

  useEffect(() => { if (!loading && !user) router.push('/connexion'); }, [user, loading, router]);

  // uid Firebase RÉEL du propriétaire du profil actif — jamais forcément
  // user.uid (l'utilisateur connecté). Nécessaire pour tout ce qui reste
  // scopé par uid_eleveur (employes, lignes taches_elevage/plan_taches sans
  // profile_id, agenda_events) : un cogérant (elevage_cogerants) a un uid
  // différent du gérant, mais la ligne user_profiles du profil emprunté
  // (activeProfileId) reste celle du gérant — sa colonne `uid` est la bonne
  // clé. Miroir de agenda_page.dart::_effectiveUid.
  const resolveEffectiveUid = useCallback(async (): Promise<string> => {
    if (!activeProfileId) return user!.uid;
    const { data } = await supabase.from('user_profiles_complet').select('uid').eq('id', activeProfileId).maybeSingle();
    return (data?.uid as string | undefined) ?? user!.uid;
  }, [activeProfileId, user]);

  // Version mémorisée, pour le prop `uid` d'AddTacheModal (écriture
  // uid_eleveur à la création d'une tâche/d'un employé).
  const [ownerUid, setOwnerUid] = useState<string | null>(null);
  useEffect(() => {
    if (!user) return;
    let cancelled = false;
    resolveEffectiveUid().then(u => { if (!cancelled) setOwnerUid(u); });
    return () => { cancelled = true; };
  }, [user, resolveEffectiveUid]);

  // Charge les employés de l'éleveur
  const loadEmployes = useCallback(async () => {
    if (!user) return;
    try {
      const ownerUid = await resolveEffectiveUid();
      const { data: emps } = await supabase
        .from('employes')
        .select('uid_employe')
        .eq('uid_eleveur', ownerUid)
        .eq('actif', true);
      if (!emps?.length) return;
      const uids = emps.map((e: { uid_employe: string }) => e.uid_employe);
      const { data: profiles } = await supabase
        .from('user_profiles_complet')
        .select('uid, firstname, lastname, avatar_url')
        .in('uid', uids).eq('is_main', true);
      setEmployes((profiles ?? []).map((u: { uid: string; firstname?: string; lastname?: string; avatar_url?: string }) => ({
        uid: u.uid,
        nom: `${u.firstname ?? ''} ${u.lastname ?? ''}`.trim() || u.uid.slice(0, 8),
        avatar: u.avatar_url ?? null,
      })));
    } catch {}
  }, [user, resolveEffectiveUid]);

  useEffect(() => { if (user) loadEmployes(); }, [user, loadEmployes]);

  // Animaux + membres assignables (Moi + employés/bénévoles) pour le formulaire de tâche.
  const loadAnimauxEtMembres = useCallback(async () => {
    if (!user) return;
    const ownerUid = await resolveEffectiveUid();
    setMembresAssign(await loadMembres(ownerUid, profilSource, user.uid));
    let ownedQuery = supabase.from('animaux').select('id, nom, espece, portee_id, nom_mere, statut').eq('uid_eleveur', ownerUid);
    ownedQuery = profilSource === 'association' ? ownedQuery.eq('is_association', true) : ownedQuery;
    const ownedRes = await ownedQuery.order('nom');
    const owned = (ownedRes.data ?? []) as AnimalOption[];
    const ownedIds = new Set(owned.map(a => a.id));
    let received: AnimalOption[] = [];
    if (activeProfileId) {
      const { data: byProfile } = await supabase.from('animaux_proprietes')
        .select('animal_id, date_fin').eq('uid_proprio', user.uid).eq('profile_id_proprio', activeProfileId);
      const ids = [...new Set((byProfile ?? []).map(r => r.animal_id as string))].filter(id => !ownedIds.has(id));
      // Reçu puis cédé à nouveau (propriété close) : plus pris en charge.
      const ouverts = new Set((byProfile ?? []).filter(r => !r.date_fin).map(r => r.animal_id as string));
      if (ids.length > 0) {
        const { data } = await supabase.from('animaux').select('id, nom, espece, portee_id, nom_mere').in('id', ids).order('nom');
        received = ((data ?? []) as AnimalOption[]).map(a => ouverts.has(a.id) ? a : { ...a, horsCharge: true });
      }
    }
    setAnimaux([...owned, ...received]);
  }, [user, profilSource, activeProfileId, resolveEffectiveUid]);

  useEffect(() => { if (user) loadAnimauxEtMembres(); }, [user, loadAnimauxEtMembres]);

  // Applique le filtre profil : profile_id strict si disponible (jamais
  // combiné à uid_eleveur — un cogérant a un uid Firebase différent du
  // gérant), avec repli sur uid_eleveur=ownerUid + profil_source si aucune
  // ligne ne matche (beaucoup de tâches auto-générées — rappels chaleurs/
  // traitements... — n'ont jamais de profile_id renseigné).
  // Miroir de agenda_page.dart _loadTasks (d1 puis fallback).
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const withProfileFilter = useCallback(async (buildQuery: () => any) => {
    const fallback = async () => {
      const ownerUid = await resolveEffectiveUid();
      return profilSource === 'eleveur'
        ? buildQuery().eq('uid_eleveur', ownerUid).or('profil_source.is.null,profil_source.eq.eleveur')
        : buildQuery().eq('uid_eleveur', ownerUid).eq('profil_source', profilSource);
    };
    if (!activeProfileId) return fallback();
    const strict = await buildQuery().eq('profile_id', activeProfileId);
    if ((strict.data ?? []).length > 0) return strict;
    return fallback();
  }, [activeProfileId, profilSource, resolveEffectiveUid]);

  const load = useCallback(async () => {
    if (!user) return;
    setLoadingData(true);
    const isToday = selectedDate === toISODate(new Date());
    const [r1, r2, tm, evRes] = await Promise.all([
      withProfileFilter(() => supabase.from('plan_taches')
        .select('id,label,date_prevue,statut,type_acte,animal_nom,etape_id,assigned_to,valide_par,valide_par_profile_id,valide_at')
        .eq('date_prevue', selectedDate)),
      // Assignée à moi : scopée par assigned_profile_id quand un profil est
      // actif — sinon assigned_to=uid seul fait fuiter la tâche vers TOUS
      // les profils du compte (ex: tâche assignée sous le profil éleveur
      // visible aussi sous association/pension).
      activeProfileId
        ? supabase.from('plan_taches')
            .select('id,label,date_prevue,statut,type_acte,animal_nom,etape_id,assigned_to,valide_par,valide_par_profile_id,valide_at')
            .eq('assigned_profile_id', activeProfileId).eq('date_prevue', selectedDate)
        : supabase.from('plan_taches')
            .select('id,label,date_prevue,statut,type_acte,animal_nom,etape_id,assigned_to,valide_par,valide_par_profile_id,valide_at')
            .eq('assigned_to', user.uid).eq('date_prevue', selectedDate),
      withProfileFilter(() => supabase.from('taches_elevage')
        .select('id,titre,date,statut,heure,uid_eleveur,eleveur_profile_id,animal_id,animal_nom,animaux_ids,rdv_veto_cabinet,rdv_veto_motif,assigne_a,assignes_a,fait_par,fait_par_profile_id,notes')
        .eq('date', selectedDate)),
      // Rappels agenda_events du jour (chaleurs J-7/J-1, mise-bas, RDV...) —
      // absents jusqu'ici de cette page, qui n'affichait que des tâches.
      activeProfileId
        ? supabase.from('agenda_events').select('id,titre,date_debut,animal_id').eq('pro_profile_id', activeProfileId)
            .gte('date_debut', `${selectedDate}T00:00:00`).lte('date_debut', `${selectedDate}T23:59:59`)
        : supabase.from('agenda_events').select('id,titre,date_debut').eq('uid', user.uid)
            .or('pro_profile_id.is.null,pro_profile_id.eq.')
            .gte('date_debut', `${selectedDate}T00:00:00`).lte('date_debut', `${selectedDate}T23:59:59`),
    ]);

    // Reporte sur "aujourd'hui" les tâches en retard non validées, pour ne
    // pas les perdre de vue tant qu'elles ne sont pas faites ou supprimées —
    // miroir de agenda_page.dart _tasksForDay / src/app/agenda/page.tsx tasksForKey,
    // absent jusqu'ici de cette page (elle ne chargeait que la date exacte).
    let overdueR: Routine[] = [];
    let overdueT: TacheManuelle[] = [];
    if (isToday) {
      const [or1, or2, otm] = await Promise.all([
        withProfileFilter(() => supabase.from('plan_taches')
          .select('id,label,date_prevue,statut,type_acte,animal_nom,etape_id,assigned_to,valide_par,valide_par_profile_id,valide_at')
          .neq('statut', 'fait').lt('date_prevue', selectedDate)),
        activeProfileId
          ? supabase.from('plan_taches')
              .select('id,label,date_prevue,statut,type_acte,animal_nom,etape_id,assigned_to,valide_par,valide_par_profile_id,valide_at')
              .eq('assigned_profile_id', activeProfileId).neq('statut', 'fait').lt('date_prevue', selectedDate)
          : supabase.from('plan_taches')
              .select('id,label,date_prevue,statut,type_acte,animal_nom,etape_id,assigned_to,valide_par,valide_par_profile_id,valide_at')
              .eq('assigned_to', user.uid).neq('statut', 'fait').lt('date_prevue', selectedDate),
        withProfileFilter(() => supabase.from('taches_elevage')
          .select('id,titre,date,statut,heure,uid_eleveur,eleveur_profile_id,animal_id,animal_nom,animaux_ids,rdv_veto_cabinet,rdv_veto_motif,assigne_a,assignes_a,fait_par,fait_par_profile_id,notes')
          .neq('statut', 'fait').lt('date', selectedDate)),
      ]);
      overdueR = [...(or1.data ?? []), ...(or2.data ?? [])] as Routine[];
      overdueT = (otm.data ?? []) as TacheManuelle[];
    }

    const seen = new Set<string>();
    const allR = [...(r1.data ?? []), ...(r2.data ?? []), ...overdueR] as Routine[];
    const routinesList = allR.filter(r => { if (seen.has(r.id)) return false; seen.add(r.id); return true; });
    const seenT = new Set<string>();
    // Cloisonnement : rien d'un autre profil du compte (ex. tâches et rappels
    // de l'élevage enregistrés sous l'association).
    const allT = await sansAutresProfils([...(tm.data ?? []), ...overdueT] as TacheManuelle[], activeProfileId, user.uid);
    const tachesList = allT.filter(t => { if (seenT.has(t.id)) return false; seenT.add(t.id); return true; });
    setRoutines(routinesList);
    setTachesM(tachesList);
    setDayEvents(await sansAutresProfils((evRes.data ?? []) as AgendaEventLite[], activeProfileId, user.uid));
    const profileIds = [...new Set([
      ...routinesList.map(r => r.valide_par_profile_id),
      ...tachesList.map(t => t.fait_par_profile_id),
    ].filter((id): id is string => !!id))];
    setProfileNames(profileIds.length ? await resolveProfileNames(profileIds) : new Map());
    setLoadingData(false);
  }, [user, selectedDate, activeProfileId, withProfileFilter]);

  useEffect(() => { if (user) load(); }, [user, load]);

  const loadMonth = useCallback(async () => {
    if (!user) return;
    const mm   = String(focusedMois + 1).padStart(2, '0');
    const from = `${focusedYear}-${mm}-01`;
    const to   = `${focusedYear}-${mm}-${String(daysInMonthFn(focusedYear, focusedMois)).padStart(2, '0')}`;
    const [r1, r2, tm, evRes] = await Promise.all([
      withProfileFilter(() => supabase.from('plan_taches').select('date_prevue,type_acte')
        .gte('date_prevue', `${from}T00:00:00`).lte('date_prevue', `${to}T23:59:59`)),
      activeProfileId
        ? supabase.from('plan_taches').select('date_prevue,type_acte').eq('assigned_profile_id', activeProfileId)
            .gte('date_prevue', `${from}T00:00:00`).lte('date_prevue', `${to}T23:59:59`)
        : supabase.from('plan_taches').select('date_prevue,type_acte').eq('assigned_to', user.uid)
            .gte('date_prevue', `${from}T00:00:00`).lte('date_prevue', `${to}T23:59:59`),
      withProfileFilter(() => supabase.from('taches_elevage').select('date,animal_id,eleveur_profile_id')
        .gte('date', from).lte('date', to)),
      activeProfileId
        ? supabase.from('agenda_events').select('date_debut,animal_id').eq('pro_profile_id', activeProfileId)
            .gte('date_debut', `${from}T00:00:00`).lte('date_debut', `${to}T23:59:59`)
        : supabase.from('agenda_events').select('date_debut').eq('uid', user.uid)
            .or('pro_profile_id.is.null,pro_profile_id.eq.')
            .gte('date_debut', `${from}T00:00:00`).lte('date_debut', `${to}T23:59:59`),
    ]);
    const map = new Map<string, Set<string>>();
    const addC = (date: string, c: string) => {
      if (!map.has(date)) map.set(date, new Set());
      map.get(date)!.add(c);
    };
    [...(r1.data ?? []), ...(r2.data ?? [])].forEach((r: { date_prevue: string; type_acte?: string }) =>
      addC(r.date_prevue.split('T')[0], ACTE_COLOR[r.type_acte ?? ''] ?? '#9E9E9E'));
    (await sansAutresProfils((tm.data ?? []) as { date: string; animal_id?: unknown; eleveur_profile_id?: string | null }[], activeProfileId, user.uid))
      .forEach(t => addC(t.date, '#6E9E57'));
    (await sansAutresProfils((evRes.data ?? []) as { date_debut: string; animal_id?: unknown }[], activeProfileId, user.uid))
      .forEach(e => addC(e.date_debut.split('T')[0], '#E91E63'));
    setMonthDates(new Map([...map.entries()].map(([d, s]) => [d, [...s]])));
  }, [user, focusedYear, focusedMois, activeProfileId, withProfileFilter]);

  useEffect(() => { if (user) loadMonth(); }, [user, loadMonth]);

  const handleSelectDate = useCallback((ds: string) => {
    setSelectedDate(ds);
    const d = new Date(ds + 'T12:00:00');
    setFocusedYear(d.getFullYear());
    setFocusedMois(d.getMonth());
  }, []);

  // Supprime toutes les tâches de la carte. Elle regroupe aussi les tâches
  // en retard reportées sur aujourd'hui : filtrer sur date_prevue = jour
  // affiché laissait ces dernières, et la carte ne disparaissait jamais.
  const deleteGroupe = useCallback(async (g: RoutineGroupe) => {
    const { error } = await supabase.from('plan_taches').delete().in('id', g.routines.map(r => r.id));
    if (error) alert(`Suppression impossible : ${error.message}`);
    load();
  }, [load]);

  const toggleManuel = useCallback(async (t: TacheManuelle) => {
    // Rappel du carnet (Antiparasitaire — 5 animaux…) : carnet vérifié, puis
    // formulaire de soin pour les animaux restants (ou simple coche).
    if (!t.rdv_veto_cabinet && await soinTache.traiter(t, load)) return;
    // RDV vétérinaire : récapitulatif (date réelle, animaux vus) avant carnet et registre.
    if (t.rdv_veto_cabinet && t.statut !== 'fait') { setValidationRdvVeto(t); return; }
    if (t.rdv_veto_cabinet && !confirm('Annuler la validation ? Les visites ajoutées au carnet et au registre pour ce RDV seront retirées.')) return;
    // Mise à jour + notification au gérant : lib/valider-tache.ts (partagé avec l'accueil éleveur).
    await basculerTacheManuelle(t, { uid: user!.uid, profileId: activeProfileId ?? null });
    load();
  }, [user, activeProfileId, load, soinTache]);

  const toggleSelection = (key: string) => setSelection(prev => {
    const next = new Set(prev);
    if (next.has(key)) next.delete(key); else next.add(key);
    return next;
  });
  const quitterSelection = () => { setSelectMode(false); setSelection(new Set()); };
  useEffect(() => { setSelectMode(false); setSelection(new Set()); }, [selectedDate]);

  const deleteManuel = useCallback(async (t: TacheManuelle) => {
    setConfirmDelete({
      label: `Supprimer la tâche "${t.titre}" ?`,
      onConfirm: async () => {
        await supabase.from('taches_elevage').delete().eq('id', t.id);
        load();
      },
    });
  }, [load]);

  // Early returns après tous les hooks
  if (loading || !user) return (
    <div className="flex justify-center items-center h-64">
      <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-teal-600" />
    </div>
  );

  if (!planLoading && !planConfig.hasPlanning) return (
    <div className="min-h-screen bg-[#F8F8F6] flex items-center justify-center p-6">
      <div className="bg-white rounded-2xl shadow-sm border border-[#E5E7EB] max-w-md w-full p-8 text-center">
        <div className="text-5xl mb-4">👑</div>
        <h2 className="text-xl font-bold text-[#1F2A2E] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>
          Fonctionnalité Premium
        </h2>
        <p className="text-[#6B7280] text-sm mb-6" style={{ fontFamily: 'Galey, sans-serif' }}>
          L&apos;agenda des protocoles est réservé aux abonnements <strong>Premium</strong>.
        </p>
        <button onClick={() => router.push('/abonnement')}
          className="w-full py-3 rounded-xl text-white font-semibold text-sm"
          style={{ backgroundColor: '#D97706' }}>
          Passer en Premium
        </button>
      </div>
    </div>
  );

  const groupes           = groupRoutines(routines);
  const groupesEnCours    = groupes.filter(g => !g.routines.every(r => r.statut === 'fait'));
  const groupesEffectuees = groupes.filter(g => g.routines.every(r => r.statut === 'fait'));
  const tachesMEnCours    = tachesM.filter(t => t.statut !== 'fait');
  const tachesMEffectuees = tachesM.filter(t => t.statut === 'fait');
  const totalItems        = groupes.length + tachesM.length;
  const doneItems         = groupesEffectuees.length + tachesMEffectuees.length;

  const today      = new Date();
  const totalDays  = daysInMonthFn(focusedYear, focusedMois);
  const calOffset  = firstWeekdayFn(focusedYear, focusedMois);
  const calCells: (number | null)[] = [...Array(calOffset).fill(null), ...Array.from({ length: totalDays }, (_, i) => i + 1)];
  while (calCells.length % 7 !== 0) calCells.push(null);

  const dateLabel = selectedDate === toISODate(new Date())
    ? "Aujourd'hui"
    : new Date(selectedDate + 'T12:00:00').toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });

  // ── Render ─────────────────────────────────────────────────────────────────

  const GroupeCard = ({ g, effectuee = false }: { g: RoutineGroupe; effectuee?: boolean }) => {
    const done      = g.routines.filter(r => r.statut === 'fait').length;
    const total     = g.routines.length;
    const pct       = total > 0 ? done / total : 0;
    const allDone   = done === total;
    const emoji     = ACTE_EMOJIS[g.typeActe] ?? '📋';
    const acteColor = ACTE_COLOR[g.typeActe] ?? '#0C5C6C';
    const selKey    = `g:${g.etapeId}`;
    const coche     = selection.has(selKey);
    const onCarte   = () => selectMode ? toggleSelection(selKey) : (!effectuee && setValidateGroupe(g));
    return (
      <div
        className="bg-white rounded-2xl shadow-sm border border-gray-100 p-4"
        style={{
          borderLeftWidth: '4px',
          borderLeftColor: effectuee || allDone ? '#D1D5DB' : acteColor,
          opacity: effectuee ? 0.75 : 1,
        }}
      >
        <div className="flex items-center gap-3">
          {selectMode && (
            <input type="checkbox" checked={coche} onChange={() => toggleSelection(selKey)}
              aria-label={`Sélectionner ${g.label}`} className="w-5 h-5 accent-[#0C5C6C] flex-shrink-0 cursor-pointer" />
          )}
          <div
            className="w-10 h-10 rounded-xl flex items-center justify-center text-xl flex-shrink-0 cursor-pointer hover:shadow-md transition-all"
            style={{ backgroundColor: effectuee || allDone ? '#F3F4F6' : `${acteColor}18` }}
            onClick={onCarte}
          >
            {emoji}
          </div>
          <div className="flex-1 min-w-0 cursor-pointer" onClick={onCarte}>
            <p className={`font-semibold text-sm ${effectuee || allDone ? 'text-gray-400' : 'text-gray-800'}`}>
              {g.label}
            </p>
            {allDone && !effectuee ? (
              <span className="inline-flex items-center gap-1 text-xs font-semibold px-2 py-0.5 rounded-full mt-0.5"
                style={{ backgroundColor: '#E8F5E2', color: '#4A7C3A' }}>
                ✓ Effectué
              </span>
            ) : (
              <p className="text-xs text-gray-400 mt-0.5">Protocole · {total} {total > 1 ? 'animaux' : 'animal'}</p>
            )}
          </div>
          <div className="flex items-center gap-2 flex-shrink-0">
            {!effectuee && (
              <span className={`text-sm font-bold ${allDone ? 'text-gray-400' : 'text-teal-600'}`}>{done}/{total}</span>
            )}
            <button onClick={() => setEditGroupe(g)}
              className="p-1 rounded-lg hover:bg-orange-50 text-gray-300 hover:text-orange-400">
              <svg className="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2}
                  d="M11 5H6a2 2 0 00-2 2v11a2 2 0 002 2h11a2 2 0 002-2v-5m-1.414-9.414a2 2 0 112.828 2.828L11.828 15H9v-2.828l8.586-8.586z" />
              </svg>
            </button>
            <button onClick={() => setConfirmDelete({
              label: `Supprimer le protocole "${g.label}" de ce jour ?`,
              onConfirm: () => deleteGroupe(g),
            })} className="p-1 rounded-lg hover:bg-red-50 text-gray-300 hover:text-red-400">
              <svg className="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2}
                  d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16" />
              </svg>
            </button>
          </div>
        </div>
        {total > 1 && !effectuee && (
          <div className="mt-3">
            <div className="w-full bg-gray-100 rounded-full h-1.5">
              <div className={`h-1.5 rounded-full transition-all ${allDone ? 'bg-gray-300' : 'bg-teal-500'}`}
                style={{ width: `${pct * 100}%` }} />
            </div>
          </div>
        )}
      </div>
    );
  };

  const ManuelRow = ({ t }: { t: TacheManuelle }) => {
    const isDone    = t.statut === 'fait';
    const nomFor    = (uid: string | null | undefined) => uid ? (employes.find(e => e.uid === uid)?.nom ?? uid.slice(0,8)) : null;
    const assignees = t.assignes_a?.length ? t.assignes_a : (t.assigne_a ? [t.assigne_a] : []);
    const faitPar   = nameForCompletion(t.fait_par, t.fait_par_profile_id, profileNames, employes);
    // Rappel « Chaleurs probables » : ouvre le suivi des chaleurs de la
    // chienne. Les anciens rappels n'ont que animal_nom → repli sur le nom.
    const animalId  = t.animal_id || animaux.find(a => a.nom === t.animal_nom)?.id || null;
    const estChaleurs = /chaleur/i.test(t.titre);
    return (
      <div
        className="rounded-2xl shadow-sm border border-gray-100 p-4 flex items-center gap-3"
        style={{
          borderLeftWidth: '4px',
          borderLeftColor: isDone ? '#6E9E57' : '#0C5C6C',
          backgroundColor: isDone ? '#F4FAF1' : 'white',
        }}
      >
        {selectMode ? (
          <input type="checkbox" checked={selection.has(`t:${t.id}`)} onChange={() => toggleSelection(`t:${t.id}`)}
            aria-label={`Sélectionner ${t.titre}`} className="w-5 h-5 accent-[#0C5C6C] flex-shrink-0 cursor-pointer" />
        ) : (
          <button onClick={() => toggleManuel(t)} title={isDone ? 'Marquer à faire' : 'Marquer comme fait'}
            className={`w-6 h-6 rounded-full border-2 flex items-center justify-center flex-shrink-0 transition-colors ${
              isDone ? 'border-[#6E9E57] bg-[#6E9E57]' : 'border-gray-300 hover:border-teal-400'
            }`}>
            {isDone && <span className="text-white text-xs font-bold leading-none">✓</span>}
          </button>
        )}
        <div className={`flex-1 min-w-0 ${animalId || selectMode ? 'cursor-pointer' : ''}`}
          onClick={selectMode ? () => toggleSelection(`t:${t.id}`) : animalId ? () => router.push(`/mes-animaux/${animalId}${estChaleurs ? '?tab=repro' : ''}`) : undefined}
          title={animalId ? (estChaleurs ? 'Ouvrir le suivi des chaleurs' : 'Ouvrir la fiche') : undefined}>
          <span className={`text-sm font-medium text-gray-800 ${animalId ? 'hover:underline' : ''}`}>{t.titre}</span>
          {t.animal_nom && (
            <p className="text-xs text-gray-500 mt-0.5">🐾 {t.animal_nom}</p>
          )}
          {t.heure && !isDone && (
            <p className="text-xs text-gray-400 mt-0.5">🕐 {t.heure}</p>
          )}
          {isDone && (
            <span className="inline-flex items-center gap-1 text-xs font-semibold px-2 py-0.5 rounded-full mt-1"
              style={{ backgroundColor: '#E8F5E2', color: '#4A7C3A' }}>
              ✓ Effectué{faitPar ? ` par ${faitPar}` : ''}
            </span>
          )}
          {!isDone && assignees.length > 0 && (
            <p className="text-xs text-teal-600 mt-0.5">
              👤 {assignees.map(uid => nomFor(uid) ?? '').join(', ')}
            </p>
          )}
        </div>
        {!isDone && employes.length > 0 && (
          <button onClick={() => setAttributionTask(t)}
            className="text-xs text-teal-600 border border-teal-200 rounded-full px-2 py-0.5 hover:bg-teal-50 flex-shrink-0">
            {assignees.length > 0 ? '✎' : '+ Attrib.'}
          </button>
        )}
        <button onClick={() => setEditTache(t)}
          className="p-1 rounded-lg hover:bg-teal-50 text-gray-300 hover:text-teal-400 flex-shrink-0">
          <svg className="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2}
              d="M11 5H6a2 2 0 00-2 2v11a2 2 0 002 2h11a2 2 0 002-2v-5m-1.414-9.414a2 2 0 112.828 2.828L11.828 15H9v-2.828l8.586-8.586z" />
          </svg>
        </button>
        <button onClick={() => deleteManuel(t)}
          className="p-1 rounded-lg hover:bg-red-50 text-gray-300 hover:text-red-400 flex-shrink-0">
          <svg className="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2}
              d="M19 7l-.867 12.142A2 2 0 0116.138 21H7.862a2 2 0 01-1.995-1.858L5 7m5 4v6m4-6v6m1-10V4a1 1 0 00-1-1h-4a1 1 0 00-1 1v3M4 7h16" />
          </svg>
        </button>
      </div>
    );
  };

  const EventsSection = () => {
    if (dayEvents.length === 0) return null;
    return (
      <div className="space-y-2 mb-3">
        {dayEvents.map(e => (
          <div key={e.id} className="rounded-2xl shadow-sm border border-pink-100 bg-pink-50 p-3 flex items-center gap-3">
            <span className="text-xl">🌸</span>
            <span className="text-sm font-medium text-gray-800">{e.titre}</span>
          </div>
        ))}
      </div>
    );
  };

  return (
    <div className="max-w-2xl mx-auto px-4 py-6">

      {/* Header + toggle vue */}
      <div className="flex items-center justify-between mb-5">
        <div className="flex items-center gap-3">
          <button onClick={() => router.back()} className="p-2 rounded-xl hover:bg-gray-100 transition-colors">
            <svg className="w-5 h-5 text-gray-600" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M15 19l-7-7 7-7" />
            </svg>
          </button>
          <h1 className="text-2xl font-bold text-gray-800" style={{ fontFamily: 'Galey, sans-serif' }}>Agenda</h1>
        </div>
        <div className="flex bg-gray-100 rounded-xl p-1 gap-0.5">
          {(['mois', 'semaine', 'jour'] as ViewMode[]).map(v => (
            <button key={v} onClick={() => setViewMode(v)}
              className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-all capitalize ${
                viewMode === v
                  ? 'bg-white text-teal-700 shadow-sm'
                  : 'text-gray-500 hover:text-gray-700'
              }`}>
              {v}
            </button>
          ))}
        </div>
      </div>

      {/* ── VUE MOIS ─────────────────────────────────────────────────────────── */}
      {viewMode === 'mois' && (
        <>
          {/* Calendrier */}
          <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-4 mb-4">
            <div className="flex items-center justify-between mb-3">
              <button onClick={() => { if (focusedMois === 0) { setFocusedYear(y => y-1); setFocusedMois(11); } else setFocusedMois(m => m-1); }}
                className="p-2 rounded-lg hover:bg-gray-100 text-teal-600 text-xl font-light">‹</button>
              <span className="font-bold text-sm capitalize text-gray-800" style={{ fontFamily: 'Galey, sans-serif' }}>
                {new Date(focusedYear, focusedMois, 1).toLocaleDateString('fr-FR', { month: 'long', year: 'numeric' })}
              </span>
              <button onClick={() => { if (focusedMois === 11) { setFocusedYear(y => y+1); setFocusedMois(0); } else setFocusedMois(m => m+1); }}
                className="p-2 rounded-lg hover:bg-gray-100 text-teal-600 text-xl font-light">›</button>
            </div>
            <div className="grid grid-cols-7 mb-1">
              {['L','M','M','J','V','S','D'].map((d, i) => (
                <div key={i} className="text-center text-xs font-semibold text-gray-400 py-1">{d}</div>
              ))}
            </div>
            <div className="grid grid-cols-7 gap-1">
              {calCells.map((day, i) => {
                if (!day) return <div key={i} />;
                const ds    = `${focusedYear}-${String(focusedMois+1).padStart(2,'0')}-${String(day).padStart(2,'0')}`;
                const isT   = day === today.getDate() && focusedMois === today.getMonth() && focusedYear === today.getFullYear();
                const isSel = ds === selectedDate;
                const colors = monthDates.get(ds) ?? [];
                return (
                  <button key={i} onClick={() => handleSelectDate(ds)}
                    className="aspect-square rounded-xl flex flex-col items-center justify-center gap-0.5 transition-colors"
                    style={{ background: isSel ? '#0d9488' : isT ? '#ccfbf1' : 'white',
                             border: isT && !isSel ? '1.5px solid #0d9488' : '1.5px solid transparent' }}>
                    <span className="text-sm font-bold" style={{ color: isSel ? 'white' : '#374151' }}>{day}</span>
                    {colors.length > 0 && (
                      <div className="flex gap-0.5">
                        {colors.slice(0,3).map((c, ci) => (
                          <div key={ci} className="w-1.5 h-1.5 rounded-full"
                            style={{ background: isSel ? 'rgba(255,255,255,0.75)' : c }} />
                        ))}
                      </div>
                    )}
                  </button>
                );
              })}
            </div>
          </div>

          {/* Navigateur jour */}
          <div className="bg-white rounded-2xl shadow-sm border border-gray-100 px-4 py-3 mb-4">
            <div className="flex items-center justify-between">
              <button onClick={() => {
                const d = new Date(selectedDate+'T12:00:00'); d.setDate(d.getDate()-1);
                handleSelectDate(toISODate(d));
              }} className="p-2 rounded-lg hover:bg-gray-100 text-teal-600 text-xl font-light">‹</button>
              <div className="text-center">
                <span className="font-bold text-sm capitalize text-gray-800" style={{ fontFamily: 'Galey, sans-serif' }}>
                  {dateLabel}
                </span>
                {totalItems > 0 && (
                  <span className="ml-2 text-xs font-semibold text-teal-700 bg-teal-50 border border-teal-200 px-2 py-0.5 rounded-full">
                    {doneItems}/{totalItems}
                  </span>
                )}
              </div>
              <button onClick={() => {
                const d = new Date(selectedDate+'T12:00:00'); d.setDate(d.getDate()+1);
                handleSelectDate(toISODate(d));
              }} className="p-2 rounded-lg hover:bg-gray-100 text-teal-600 text-xl font-light">›</button>
            </div>
          </div>

          {/* Sélection groupée + ajout tâche pour le jour sélectionné */}
          <div className="flex justify-end items-center gap-2 mb-3 flex-wrap">
            {totalItems > 0 && (selectMode ? (() => {
              const toutes = [...groupes.map(g => `g:${g.etapeId}`), ...tachesM.map(t => `t:${t.id}`)];
              const toutCoche = toutes.length > 0 && toutes.every(k => selection.has(k));
              return (
                <>
                  <button onClick={() => setSelection(toutCoche ? new Set() : new Set(toutes))}
                    className="text-sm font-semibold text-teal-700 rounded-xl px-3 py-2 hover:bg-teal-50">
                    {toutCoche ? 'Tout désélectionner' : 'Tout sélectionner'}
                  </button>
                  <button disabled={selection.size === 0} onClick={() => setConfirmDelete({
                    label: `Supprimer ${selection.size} élément${selection.size > 1 ? 's' : ''} sélectionné${selection.size > 1 ? 's' : ''} ?`,
                    onConfirm: async () => {
                      const etapes = new Set([...selection].filter(k => k.startsWith('g:')).map(k => k.slice(2)));
                      const routineIds = groupes.filter(g => etapes.has(g.etapeId)).flatMap(g => g.routines.map(r => r.id));
                      const tacheIds = [...selection].filter(k => k.startsWith('t:')).map(k => k.slice(2));
                      const [r1, r2] = await Promise.all([
                        routineIds.length ? supabase.from('plan_taches').delete().in('id', routineIds) : Promise.resolve({ error: null }),
                        tacheIds.length ? supabase.from('taches_elevage').delete().in('id', tacheIds) : Promise.resolve({ error: null }),
                      ]);
                      const err = r1.error ?? r2.error;
                      if (err) alert(`Suppression incomplète : ${err.message}`);
                      quitterSelection();
                      load();
                    },
                  })}
                    className="text-sm font-semibold text-white bg-red-500 hover:bg-red-600 disabled:opacity-40 rounded-xl px-3 py-2">
                    🗑 Supprimer ({selection.size})
                  </button>
                  <button onClick={quitterSelection}
                    className="text-sm font-semibold text-gray-500 border border-gray-200 rounded-xl px-3 py-2 hover:bg-gray-50">
                    Annuler
                  </button>
                </>
              );
            })() : (
              <button onClick={() => setSelectMode(true)}
                className="text-sm font-semibold text-gray-600 border border-gray-200 rounded-xl px-3 py-2 hover:bg-gray-50">
                ☑ Sélectionner
              </button>
            ))}
            {(profilSource === 'eleveur' || profilSource === 'association') && (
              <button onClick={() => setShowRdvVeto(true)}
                className="flex items-center gap-1.5 text-sm font-semibold text-teal-700 bg-teal-50 border border-teal-200 rounded-lg px-3 py-1.5 mr-2">
                <span className="text-base leading-none">+</span> RDV véto / ostéo
              </button>
            )}
            <button onClick={() => setShowAddTache(true)}
              className="flex items-center gap-1.5 text-sm font-semibold text-teal-700 bg-teal-50 border border-teal-200 rounded-xl px-3 py-2 hover:bg-teal-100 transition-colors">
              <span className="text-base leading-none">+</span> Tâche
            </button>
          </div>

          {/* Liste du jour */}
          <EventsSection />
          {loadingData ? (
            <div className="flex justify-center py-12">
              <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-teal-600" />
            </div>
          ) : totalItems === 0 ? (
            dayEvents.length === 0 && (
              <div className="text-center py-16">
                <div className="text-5xl mb-4">✅</div>
                <p className="text-gray-500 mb-2">Rien de prévu ce jour</p>
                <p className="text-gray-400 text-sm">
                  Créez des protocoles depuis{' '}
                  <a href="/elevage/planning" className="text-teal-600 underline font-medium">Planning</a>
                </p>
              </div>
            )
          ) : (
            <div className="space-y-3">
              {groupesEnCours.map(g => <GroupeCard key={g.etapeId} g={g} />)}
              {tachesMEnCours.length > 0 && groupesEnCours.length > 0 && (
                <div className="flex items-center gap-2 py-1">
                  <div className="flex-1 h-px bg-gray-200" />
                  <span className="text-xs text-gray-400 font-semibold px-1">Tâches manuelles</span>
                  <div className="flex-1 h-px bg-gray-200" />
                </div>
              )}
              {tachesMEnCours.map(t => <ManuelRow key={t.id} t={t} />)}
              {doneItems > 0 && (
                <>
                  <div className="flex items-center gap-2 py-1">
                    <div className="flex-1 h-px bg-gray-200" />
                    <span className="text-xs text-gray-400 font-semibold px-2">Effectuées ({doneItems})</span>
                    <div className="flex-1 h-px bg-gray-200" />
                  </div>
                  {groupesEffectuees.map(g => <GroupeCard key={g.etapeId} g={g} effectuee />)}
                  {tachesMEffectuees.map(t => <ManuelRow key={t.id} t={t} />)}
                </>
              )}
            </div>
          )}
        </>
      )}

      {/* ── VUE SEMAINE ──────────────────────────────────────────────────────── */}
      {viewMode === 'semaine' && (
        <>
          <WeekStrip selectedDate={selectedDate} onSelectDay={handleSelectDate} monthDates={monthDates} />

          {/* Navigateur jour */}
          <div className="bg-white rounded-2xl shadow-sm border border-gray-100 px-4 py-3 mb-4">
            <div className="flex items-center justify-between">
              <button onClick={() => {
                const d = new Date(selectedDate+'T12:00:00'); d.setDate(d.getDate()-1);
                handleSelectDate(toISODate(d));
              }} className="p-2 rounded-lg hover:bg-gray-100 text-teal-600 text-xl font-light">‹</button>
              <div className="text-center">
                <span className="font-bold text-sm capitalize text-gray-800" style={{ fontFamily: 'Galey, sans-serif' }}>
                  {dateLabel}
                </span>
                {totalItems > 0 && (
                  <span className="ml-2 text-xs font-semibold text-teal-700 bg-teal-50 border border-teal-200 px-2 py-0.5 rounded-full">
                    {doneItems}/{totalItems}
                  </span>
                )}
              </div>
              <button onClick={() => {
                const d = new Date(selectedDate+'T12:00:00'); d.setDate(d.getDate()+1);
                handleSelectDate(toISODate(d));
              }} className="p-2 rounded-lg hover:bg-gray-100 text-teal-600 text-xl font-light">›</button>
            </div>
          </div>

          {/* Bouton ajout tâche pour le jour sélectionné */}
          <div className="flex justify-end mb-3">
            {(profilSource === 'eleveur' || profilSource === 'association') && (
              <button onClick={() => setShowRdvVeto(true)}
                className="flex items-center gap-1.5 text-sm font-semibold text-teal-700 bg-teal-50 border border-teal-200 rounded-lg px-3 py-1.5 mr-2">
                <span className="text-base leading-none">+</span> RDV véto / ostéo
              </button>
            )}
            <button onClick={() => setShowAddTache(true)}
              className="flex items-center gap-1.5 text-sm font-semibold text-teal-700 bg-teal-50 border border-teal-200 rounded-xl px-3 py-2 hover:bg-teal-100 transition-colors">
              <span className="text-base leading-none">+</span> Tâche
            </button>
          </div>

          <EventsSection />
          {loadingData ? (
            <div className="flex justify-center py-12">
              <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-teal-600" />
            </div>
          ) : totalItems === 0 ? (
            dayEvents.length === 0 && (
              <div className="text-center py-16">
                <div className="text-5xl mb-4">✅</div>
                <p className="text-gray-500 mb-2">Rien de prévu ce jour</p>
              </div>
            )
          ) : (
            <DayTimeline
              groupes={groupes}
              tachesM={tachesM}
              employes={employes}
              currentUid={user.uid}
              profileNames={profileNames}
              selectedDate={selectedDate}
              onValidateGroupe={setValidateGroupe}
              onToggleManuel={toggleManuel}
              onAttributeManuel={setAttributionTask}
              onEditManuel={setEditTache}
              onDeleteManuel={deleteManuel}
              onDeleteGroupe={g => setConfirmDelete({
                label: `Supprimer le protocole "${g.label}" de ce jour ?`,
                onConfirm: () => deleteGroupe(g),
              })}
              load={load}
            />
          )}
        </>
      )}

      {/* ── VUE JOUR ─────────────────────────────────────────────────────────── */}
      {viewMode === 'jour' && (
        <>
          {/* Navigateur jour */}
          <div className="bg-white rounded-2xl shadow-sm border border-gray-100 px-4 py-3 mb-4">
            <div className="flex items-center justify-between">
              <button onClick={() => {
                const d = new Date(selectedDate+'T12:00:00'); d.setDate(d.getDate()-1);
                handleSelectDate(toISODate(d));
              }} className="p-2 rounded-lg hover:bg-gray-100 text-teal-600 text-xl font-light">‹</button>
              <div className="text-center">
                <span className="font-bold text-sm capitalize text-gray-800" style={{ fontFamily: 'Galey, sans-serif' }}>
                  {dateLabel}
                </span>
                {totalItems > 0 && (
                  <span className="ml-2 text-xs font-semibold text-teal-700 bg-teal-50 border border-teal-200 px-2 py-0.5 rounded-full">
                    {doneItems}/{totalItems}
                  </span>
                )}
              </div>
              <button onClick={() => {
                const d = new Date(selectedDate+'T12:00:00'); d.setDate(d.getDate()+1);
                handleSelectDate(toISODate(d));
              }} className="p-2 rounded-lg hover:bg-gray-100 text-teal-600 text-xl font-light">›</button>
            </div>
          </div>

          {/* Bouton ajout tâche pour le jour sélectionné */}
          <div className="flex justify-end mb-3">
            {(profilSource === 'eleveur' || profilSource === 'association') && (
              <button onClick={() => setShowRdvVeto(true)}
                className="flex items-center gap-1.5 text-sm font-semibold text-teal-700 bg-teal-50 border border-teal-200 rounded-lg px-3 py-1.5 mr-2">
                <span className="text-base leading-none">+</span> RDV véto / ostéo
              </button>
            )}
            <button onClick={() => setShowAddTache(true)}
              className="flex items-center gap-1.5 text-sm font-semibold text-teal-700 bg-teal-50 border border-teal-200 rounded-xl px-3 py-2 hover:bg-teal-100 transition-colors">
              <span className="text-base leading-none">+</span> Tâche
            </button>
          </div>

          <EventsSection />
          {loadingData ? (
            <div className="flex justify-center py-12">
              <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-teal-600" />
            </div>
          ) : totalItems === 0 ? (
            dayEvents.length === 0 && (
              <div className="text-center py-16">
                <div className="text-5xl mb-4">✅</div>
                <p className="text-gray-500 mb-2">Rien de prévu ce jour</p>
                <p className="text-gray-400 text-sm">
                  Créez des protocoles depuis{' '}
                  <a href="/elevage/planning" className="text-teal-600 underline font-medium">Planning</a>
                </p>
              </div>
            )
          ) : (
            <DayTimeline
              groupes={groupes}
              tachesM={tachesM}
              employes={employes}
              currentUid={user.uid}
              profileNames={profileNames}
              selectedDate={selectedDate}
              onValidateGroupe={setValidateGroupe}
              onToggleManuel={toggleManuel}
              onAttributeManuel={setAttributionTask}
              onEditManuel={setEditTache}
              onDeleteManuel={deleteManuel}
              onDeleteGroupe={g => setConfirmDelete({
                label: `Supprimer le protocole "${g.label}" de ce jour ?`,
                onConfirm: () => deleteGroupe(g),
              })}
              load={load}
            />
          )}
        </>
      )}

      {/* ── Modals ──────────────────────────────────────────────────────────── */}

      {showRdvVeto && (
        <NouveauRdvVetoModal
          uid={ownerUid ?? user.uid}
          myUid={user.uid}
          profileId={activeProfileId}
          jour={selectedDate}
          profilSource={profilSource === 'association' ? 'association' : 'eleveur'}
          personnes={employes}
          onClose={() => setShowRdvVeto(false)}
          onSaved={() => { setShowRdvVeto(false); load(); loadMonth(); }}
        />
      )}
      {soinTache.modal}
      {validationRdvVeto && (
        <ValiderRdvVetoModal
          tache={validationRdvVeto}
          faitPar={user.uid}
          faitParProfil={activeProfileId}
          onClose={() => setValidationRdvVeto(null)}
          onDone={() => { setValidationRdvVeto(null); load(); loadMonth(); }}
        />
      )}
      {showAddTache && (
        <AddTacheModal
          uid={ownerUid ?? user.uid}
          myUid={user.uid}
          profileId={activeProfileId}
          profilSource={profilSource}
          selectedDate={selectedDate}
          // Nouvelle tâche : seuls les animaux encore pris en charge (les
          // anciennes tâches des animaux adoptés restent liées à leur fiche).
          animaux={animaux.filter(a => {
            const x = a as { statut?: string | null; horsCharge?: boolean };
            return !x.horsCharge && !estHorsPriseEnCharge(x);
          })}
          membres={membresAssign}
          onClose={() => setShowAddTache(false)}
          onSaved={() => { setShowAddTache(false); load(); loadMonth(); }}
          onEmployeCreated={loadAnimauxEtMembres}
        />
      )}

      {editTache && (
        <EditTacheModal
          tache={editTache}
          employes={employes}
          currentUid={user.uid}
          onClose={() => setEditTache(null)}
          onSaved={() => { setEditTache(null); load(); loadMonth(); }}
        />
      )}

      {editGroupe && (
        <EditProtocoleModal
          groupe={editGroupe}
          employes={employes}
          currentUid={user.uid}
          onClose={() => setEditGroupe(null)}
          onSaved={() => { setEditGroupe(null); load(); loadMonth(); }}
        />
      )}

      {validateGroupe && (
        <RoutineModal
          groupe={validateGroupe}
          selectedDate={selectedDate}
          employes={employes}
          currentUid={user.uid}
          currentProfileId={activeProfileId}
          profileNames={profileNames}
          onClose={() => setValidateGroupe(null)}
          onUpdated={() => { setValidateGroupe(null); load(); }}
          onDeleteGroupe={g => {
            setValidateGroupe(null);
            setConfirmDelete({
              label: `Supprimer le protocole "${g.label}" de ce jour ?`,
              onConfirm: () => deleteGroupe(g),
            });
          }}
        />
      )}

      {attributionTask && (
        <AttributionModal
          tache={attributionTask}
          employes={employes}
          currentUid={user.uid}
          onClose={() => setAttributionTask(null)}
          onSaved={() => { setAttributionTask(null); load(); }}
        />
      )}

      {confirmDelete && (
        <div className="fixed inset-0 bg-black/50 z-50 flex items-center justify-center p-4">
          <div className="bg-white rounded-2xl p-6 max-w-sm w-full shadow-xl">
            <p className="text-sm font-semibold text-gray-800 mb-5 text-center">{confirmDelete.label}</p>
            <div className="flex gap-3">
              <button onClick={() => setConfirmDelete(null)}
                className="flex-1 py-2.5 border border-gray-200 rounded-xl text-sm text-gray-600 hover:bg-gray-50 font-medium">
                Annuler
              </button>
              <button onClick={() => { confirmDelete.onConfirm(); setConfirmDelete(null); }}
                className="flex-1 py-2.5 bg-red-500 text-white rounded-xl text-sm font-semibold hover:bg-red-600">
                Supprimer
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
