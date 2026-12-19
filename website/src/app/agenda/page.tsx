'use client';
import { MoyensPaiementDuPro } from '@/components/pro/MoyensPaiement';
import { validerExerciceDepuisTache } from '@/lib/exercice-tache';

import { useEffect, useState, useCallback } from 'react';
import MotifAnnulationChamp, { MOTIFS_CLIENT } from '@/components/rdv/MotifAnnulationChamp';
import { useRouter } from 'next/navigation';
import { useAuth } from '@/lib/auth-context';
import { useActiveProfileState, useProfileSource } from '@/hooks/useActiveProfile';
import { supabase } from '@/lib/supabase';
import { animauxPourAgenda, type AnimalElevage } from '@/lib/rdv-veto';
import { animauxPresents } from '@/lib/protocoles';
import { typeFromMotif } from '@/lib/agenda-type';
import { sansAutresProfils } from '@/lib/cloisonnement-profils';
import { AddTacheModal, type MembreOption } from '@/components/agenda/AddTacheModal';
import { champsIntervenants, filtreIntervenant, intervenantsDe, notifierIntervenants, profilsIntervenants } from '@/lib/intervenants';

// ── Types ──────────────────────────────────────────────────────────────────────

interface RdvInfo {
  id: string;
  pro_uid: string;
  pro_profile_id?: string | null;
  client_profile_id?: string | null;
  statut: string;
  animal_id?: string | number | null;
  animal_nom_manuel?: string | null;
  client_nom_manuel?: string | null;
  client_telephone_manuel?: string | null;
  notes_client?: string | null;
  adresse_depart?: string | null;
  duree_minutes?: number | null;
  motif?: string | null;
  client_uid?: string | null;
  lieu?: string | null;
  lieu_lat?: number | null;
  lieu_lng?: number | null;
  annulation_limite_h?: number | null; // limite d'annulation choisie par le pro
}

interface AgendaEvent {
  id: number;
  uid: string;
  titre: string;
  date_debut: string;
  date_fin?: string;
  type: string;
  notes?: string;
  couleur?: string;
  animal_id?: string | number | null;
  rdv_id?: string | null;
  rdv?: RdvInfo | null;
  duree_minutes?: number | null;
  lieu?: string | null;
  lieu_lat?: number | null;
  lieu_lng?: number | null;
}

interface Task {
  id: string;
  titre: string;
  date: string;
  statut: string;
  uid_eleveur: string;
  assigne_a: string | null;
  /** Intervenants (plusieurs possibles) ; assigne_a = le premier. */
  assignes_a?: string[] | null;
  responsable_nom?: string;
  employeur_nom?: string;
  eleveur_profile_id?: string | null;
  _source: 'manuel' | 'protocole';
  type_acte?: string;
  animal_nom?: string;
  etape_id?: string | null;
  animal_id?: string | null;
  /** Tâche de protocole d'un petit : sa portée (groupe distinct dans l'agenda). */
  portee_id?: string | null;
  portee_label?: string;
  profil_source?: string | null;
  /** 'exercice:<id>' : tâche du jour d'un exercice d'éducation. */
  notes?: string | null;
}

interface TaskGroupe {
  key: string;
  label: string;
  typeActe?: string;
  tasks: Task[];
}

// Types de profil qui ne "possèdent" jamais de taches_elevage/plan_taches
// (concept réservé à éleveur/association/pension) — particulier ET tous les
// profils pro (véto, ostéo/santé, éducateur, pet-sitter/garde, toilettage,
// photographe, maréchal-ferrant, restauration, taxi animalier). Même liste
// que agenda_page.dart _kNonElevageProfileTypes côté app.
const NON_ELEVAGE_PROFILE_TYPES = new Set([
  'particulier', 'veterinaire', 'sante', 'education', 'garde',
  'toilettage', 'photographe', 'marechal_ferrant', 'restauration', 'taxi_animalier',
]);

const TYPE_LABEL: Record<string, string> = {
  rdv:              'RDV',
  mise_bas:         'Mise-bas',
  medication:       'Médicament',
  visite:           'Visite',
  formation:        'Formation',
  reunion:          'Réunion',
  absence:          'Absence',
  promenade:        'Promenade',
  visite_domicile:  'Visite à domicile',
  cours_individuel: 'Cours individuel',
  cours_collectif:  'Cours collectif',
  autre:            'Autre',
};

const TYPE_ICON: Record<string, string> = {
  rdv:              '🐾',
  mise_bas:         '🐣',
  medication:       '💊',
  visite:           '👀',
  formation:        '📚',
  reunion:          '🤝',
  absence:          '🏖️',
  promenade:        '🚶',
  visite_domicile:  '🏠',
  cours_individuel: '🎓',
  cours_collectif:  '👥',
  autre:            '📅',
};

const TYPE_COLOR: Record<string, string> = {
  rdv:              '#2196F3',
  mise_bas:         '#E91E63',
  medication:       '#FF9800',
  visite:           '#4CAF50',
  formation:        '#7B1FA2',
  reunion:          '#0288D1',
  absence:          '#78909C',
  promenade:        '#2E7D5E',
  visite_domicile:  '#00ACC1',
  cours_individuel: '#7B5EA7',
  cours_collectif:  '#AB47BC',
  autre:            '#9E9E9E',
};

// Types disponibles selon le profil connecté — pour les profils pro, la
// liste dépend du métier (catPro) pour proposer des catégories utiles à la
// création d'un événement manuel (ex. pet sitter : promenade/visite à
// domicile ; éducateur : cours individuel/collectif). Miroir de
// agenda_page.dart _typesForProfile().
function typesForProfile(u: { isPro?: boolean; isElevage?: boolean; catPro?: string } | null | undefined, isAssociation: boolean): string[] {
  if (u?.isPro) {
    switch (u.catPro) {
      case 'garde':
        return ['rdv', 'promenade', 'visite_domicile', 'absence', 'autre'];
      case 'education':
        return ['rdv', 'cours_individuel', 'cours_collectif', 'formation', 'absence', 'autre'];
      case 'veterinaire':
      case 'sante':
        return ['rdv', 'visite', 'formation', 'absence', 'autre'];
      default:
        return ['rdv', 'formation', 'reunion', 'absence', 'autre'];
    }
  }
  if (isAssociation) return ['rdv', 'visite', 'reunion', 'formation', 'absence', 'autre'];
  if (u?.isElevage) return ['rdv', 'mise_bas', 'medication', 'visite', 'autre'];
  // Particulier : pas de « Mise bas », réservée aux profils élevage/pro/association.
  return ['rdv', 'medication', 'visite', 'autre'];
}

function colorFor(e: AgendaEvent) {
  if (e.couleur && !e.couleur.startsWith('rdv:')) return e.couleur;
  return TYPE_COLOR[e.type] ?? '#9E9E9E';
}

function fmtDate(iso: string) {
  return new Date(iso).toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' });
}

function fmtTime(iso: string) {
  return new Date(iso).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
}

/** « 09:00 – 10:00 » (ou juste « 09:00 » sans durée) — même info que l'appli
 * (heure + durée), présentée en plage pour se lire d'un coup d'œil. */
function fmtTimeRange(iso: string, dureeMinutes?: number | null) {
  const start = fmtTime(iso);
  if (!dureeMinutes) return start;
  const end = new Date(new Date(iso).getTime() + dureeMinutes * 60000);
  return `${start} – ${fmtTime(end.toISOString())}`;
}

function isToday(iso: string) {
  const d = new Date(iso);
  const t = new Date();
  return d.getDate() === t.getDate() && d.getMonth() === t.getMonth() && d.getFullYear() === t.getFullYear();
}

// ── Calendar helpers ───────────────────────────────────────────────────────────

function daysInMonth(year: number, month: number) {
  return new Date(year, month + 1, 0).getDate();
}

function firstWeekday(year: number, month: number) {
  return (new Date(year, month, 1).getDay() + 6) % 7;
}

// ── Modal annulation client ────────────────────────────────────────────────────

function AnnulerModal({ event, onClose, onDone }: { event: AgendaEvent; onClose: () => void; onDone: () => void }) {
  const [motif, setMotif] = useState('');
  const [saving, setSaving] = useState(false);

  async function handleAnnuler() {
    setSaving(true);
    try {
      if (event.rdv_id && event.rdv?.pro_uid) {
        await supabase.from('rdv').update({ statut: 'annule', notes_annulation: motif || null }).eq('id', event.rdv_id);
        await supabase.from('notifications').insert({
          uid: event.rdv.pro_uid,
          type: 'rdv_annule_client',
          title: 'RDV annulé par le client',
          body: `Le client a annulé le rendez-vous du ${fmtDate(event.date_debut)}.${motif ? ` Motif : ${motif}` : ''}`,
          ...(event.rdv.pro_profile_id ? { profile_id: event.rdv.pro_profile_id } : {}),
          data: { rdv_id: event.rdv_id },
          read: false,
        });
        // Supprimer l'entrée couleur côté pension
        await supabase.from('agenda_events').delete()
          .eq('uid', event.rdv.pro_uid).eq('couleur', `rdv:${event.rdv_id}`);
      }
      await supabase.from('agenda_events').delete().eq('id', event.id);
      onDone();
    } catch { /* ignore */ } finally { setSaving(false); }
  }

  return (
    <div className="fixed inset-0 bg-black/40 z-50 flex items-center justify-center p-4" onClick={onClose}>
      <div className="bg-white rounded-2xl w-full max-w-sm p-6 space-y-4" onClick={e => e.stopPropagation()}>
        <h2 className="font-bold text-base text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>
          Annuler ce rendez-vous
        </h2>
        <p className="text-sm text-gray-500">
          {event.titre}<br />
          <span className="text-[#0C5C6C] font-medium">{fmtDate(event.date_debut)} à {fmtTime(event.date_debut)}</span>
        </p>
        {/* Motif obligatoire, transmis au professionnel. */}
        <MotifAnnulationChamp motifs={MOTIFS_CLIENT} onChange={setMotif} />
        <div className="flex gap-3 justify-end">
          <button onClick={onClose} className="px-4 py-2 rounded-xl text-sm text-gray-600 border border-gray-200 hover:bg-gray-50">
            Retour
          </button>
          <button onClick={handleAnnuler} disabled={saving || !motif.trim()}
            className="px-5 py-2 rounded-xl text-sm text-white bg-red-500 hover:bg-red-600 font-semibold disabled:opacity-50 transition-colors">
            {saving ? '…' : 'Annuler le RDV'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Modal modification client ──────────────────────────────────────────────────

function ModifierModal({ event, onClose, onDone }: { event: AgendaEvent; onClose: () => void; onDone: () => void }) {
  const [motifModif, setMotifModif] = useState('');
  const [slotsLoading, setSlotsLoading] = useState(true);
  const [slotsByDate, setSlotsByDate] = useState<Record<string, number[]>>({});
  const [proUid, setProUid] = useState<string | null>(null);
  const [proProfileId, setProProfileId] = useState<string | null>(null);
  const [selDate, setSelDate] = useState('');
  const [selHour, setSelHour] = useState<number | null>(null);
  const [fallbackDate, setFallbackDate] = useState('');
  const [fallbackHour, setFallbackHour] = useState('10');
  const [fallbackMinute, setFallbackMinute] = useState('00');
  const [saving, setSaving] = useState(false);

  useEffect(() => {
    if (!event.rdv_id) return;
    async function loadSlots() {
      const { data: rdvData } = await supabase
        .from('rdv').select('pro_uid, pro_profile_id').eq('id', event.rdv_id!).single();
      if (!rdvData) { setSlotsLoading(false); return; }
      const rd = rdvData as { pro_uid: string; pro_profile_id: string | null };
      const pUid = rd.pro_uid;
      const pProfileId = rd.pro_profile_id ?? '';
      setProUid(pUid);
      setProProfileId(rd.pro_profile_id);

      const today  = new Date().toISOString().slice(0, 10);
      const future = new Date(Date.now() + 90 * 24 * 3600 * 1000).toISOString().slice(0, 10);
      const { data: slotsData } = await supabase
        .from('creneaux_pro')
        .select('date, heure_debut')
        .eq('pro_uid', pUid)
        .eq('pro_profile_id', pProfileId)
        .eq('statut', 'disponible')
        .gte('date', today)
        .lte('date', future)
        .order('date', { ascending: true })
        .order('heure_debut', { ascending: true });

      const byDate: Record<string, number[]> = {};
      for (const s of (slotsData ?? [])) {
        const rec = s as { date: string; heure_debut: string };
        const h = parseInt(rec.heure_debut.split(':')[0], 10);
        if (!byDate[rec.date]) byDate[rec.date] = [];
        byDate[rec.date].push(h);
      }
      setSlotsByDate(byDate);
      const dates = Object.keys(byDate).sort();
      if (dates.length > 0) setSelDate(dates[0]);
      setSlotsLoading(false);
    }
    loadSlots();
  }, [event.rdv_id]);

  const hasSlots = Object.keys(slotsByDate).length > 0;
  const dates = Object.keys(slotsByDate).sort();

  async function handleModifier() {
    if (!event.rdv_id || !proUid) return;
    let chosen: Date;
    if (hasSlots) {
      if (selHour === null) return;
      chosen = new Date(`${selDate}T${String(selHour).padStart(2, '0')}:00:00`);
    } else {
      if (!fallbackDate) return;
      chosen = new Date(`${fallbackDate}T${fallbackHour.padStart(2, '0')}:${fallbackMinute}:00`);
    }
    setSaving(true);
    try {
      await supabase.from('rdv').update({
        statut: 'contre_proposition',
        date_heure: chosen.toISOString(),
      }).eq('id', event.rdv_id);

      const dateStr = chosen.toLocaleDateString('fr-FR', { day: '2-digit', month: 'long' })
        + ' à ' + chosen.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
      await supabase.from('notifications').insert({
        uid: proUid,
        type: 'rdv_contre_proposition',
        title: 'Modification demandée par le client',
        body: `Le client souhaite déplacer le RDV au ${dateStr} — Motif : ${motifModif}`,
        ...(proProfileId ? { profile_id: proProfileId } : {}),
        data: { rdv_id: event.rdv_id },
        read: false,
      });
      onDone();
    } catch { /* ignore */ } finally { setSaving(false); }
  }

  const canConfirm = (hasSlots ? selHour !== null : fallbackDate !== '') && !!motifModif.trim();

  return (
    <div className="fixed inset-0 bg-black/40 z-50 flex items-center justify-center p-4" onClick={onClose}>
      <div className="bg-white rounded-2xl w-full max-w-sm p-6 space-y-4" onClick={e => e.stopPropagation()}>
        <h2 className="font-bold text-base text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>
          Modifier le rendez-vous
        </h2>
        <p className="text-sm text-gray-500">
          {event.titre}<br />
          <span className="text-[#0C5C6C] font-medium">{fmtDate(event.date_debut)} à {fmtTime(event.date_debut)}</span>
        </p>
        {/* Motif obligatoire, transmis au professionnel. */}
        <MotifAnnulationChamp motifs={MOTIFS_CLIENT} onChange={setMotifModif} />

        {slotsLoading ? (
          <div className="flex justify-center py-4">
            <div className="w-6 h-6 border-2 border-[#0C5C6C] border-t-transparent rounded-full animate-spin" />
          </div>
        ) : hasSlots ? (
          <>
            <div>
              <p className="text-xs font-semibold text-gray-500 uppercase tracking-wide mb-2">Date</p>
              <div className="flex gap-2 overflow-x-auto pb-1">
                {dates.map(d => {
                  const dt = new Date(d + 'T12:00:00');
                  const label = dt.toLocaleDateString('fr-FR', { weekday: 'short', day: '2-digit', month: 'short' });
                  return (
                    <button key={d} onClick={() => { setSelDate(d); setSelHour(null); }}
                      className="flex-shrink-0 px-3 py-2 rounded-xl text-xs font-semibold border transition-colors"
                      style={{
                        background: selDate === d ? '#0C5C6C' : 'white',
                        color: selDate === d ? 'white' : '#1E2025',
                        borderColor: selDate === d ? '#0C5C6C' : '#e5e7eb',
                        fontFamily: 'Galey, sans-serif',
                      }}>
                      {label}
                    </button>
                  );
                })}
              </div>
            </div>
            <div>
              <p className="text-xs font-semibold text-gray-500 uppercase tracking-wide mb-2">Heure</p>
              <div className="flex flex-wrap gap-2">
                {(slotsByDate[selDate] ?? []).map(h => (
                  <button key={h} onClick={() => setSelHour(h)}
                    className="px-4 py-2 rounded-xl text-sm font-semibold border transition-colors"
                    style={{
                      background: selHour === h ? '#0C5C6C' : 'white',
                      color: selHour === h ? 'white' : '#1E2025',
                      borderColor: selHour === h ? '#0C5C6C' : '#e5e7eb',
                      fontFamily: 'Galey, sans-serif',
                    }}>
                    {String(h).padStart(2, '0')}h00
                  </button>
                ))}
              </div>
            </div>
          </>
        ) : (
          <>
            <p className="text-xs text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>
              La pension n&apos;a pas configuré de créneaux. Choisissez une date et heure souhaitées.
            </p>
            <div>
              <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Date</label>
              <input type="date" value={fallbackDate} onChange={e => setFallbackDate(e.target.value)}
                min={new Date().toISOString().slice(0, 10)}
                className="mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]"
              />
            </div>
            <div>
              <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Heure</label>
              <div className="flex gap-2 mt-1">
                <select value={fallbackHour} onChange={e => setFallbackHour(e.target.value)}
                  className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]">
                  {Array.from({ length: 14 }, (_, i) => String(i + 7).padStart(2, '0')).map(h => (
                    <option key={h} value={h}>{h}h</option>
                  ))}
                </select>
                <select value={fallbackMinute} onChange={e => setFallbackMinute(e.target.value)}
                  className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]">
                  {['00', '15', '30', '45'].map(m => (
                    <option key={m} value={m}>{m}</option>
                  ))}
                </select>
              </div>
            </div>
          </>
        )}

        <div className="flex gap-3 justify-end pt-1">
          <button onClick={onClose} className="px-4 py-2 rounded-xl text-sm text-gray-600 border border-gray-200 hover:bg-gray-50">
            Retour
          </button>
          <button onClick={handleModifier} disabled={saving || slotsLoading || !canConfirm}
            className="px-5 py-2 rounded-xl text-sm text-white font-semibold disabled:opacity-50 transition-colors"
            style={{ background: '#0C5C6C', fontFamily: 'Galey, sans-serif' }}>
            {saving ? '…' : 'Proposer ce créneau'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Page ───────────────────────────────────────────────────────────────────────

export default function AgendaPage() {
  const { user, userData } = useAuth();
  const router = useRouter();
  // Profil actif lu (localStorage) avant de charger : sinon un premier
  // chargement sans profil mélangeait les agendas des profils du compte.
  const { loaded: profilCharge, id: activeProfileId } = useActiveProfileState();
  const taskProfilSource = useProfileSource();
  // Un profil particulier OU pro (véto, ostéo, pet-sitter, taxi...) ne
  // "possède" jamais de tâches (concept éleveur/association/pension) —
  // seulement des tâches qui lui sont ASSIGNÉES. useProfileSource() ne
  // connaît que eleveur/association/pension et retombe sur 'eleveur' par
  // défaut pour tout le reste : sans ce garde-fou, les tâches éleveur (ex.
  // "Commander Purina") fuitent dans n'importe quelle vue non-élevage via
  // le fallback profil_source. Miroir de agenda_page.dart isParticulierView.
  const isParticulierView = !!userData?.profileType && NON_ELEVAGE_PROFILE_TYPES.has(userData.profileType);
  const [events, setEvents]   = useState<AgendaEvent[]>([]);
  const [tasks, setTasks]     = useState<Task[]>([]);
  const [loading, setLoading] = useState(true);
  const [pendingRdvs, setPendingRdvs] = useState<{id:string;date_debut:string;motif:string|null;client_uid:string;client_profile_id:string|null;animal_id:number|null}[]>([]);
  const [view, setView]       = useState<'calendar' | 'week' | 'day' | 'list'>('calendar');
  const [focusedMonth, setFocusedMonth] = useState(() => {
    const n = new Date(); return { year: n.getFullYear(), month: n.getMonth() };
  });
  const [selectedDay, setSelectedDay] = useState<number | null>(new Date().getDate());
  const [selectedDate, setSelectedDate] = useState<Date>(() => new Date());
  const [showAdd, setShowAdd]         = useState(false);
  const [showAddTache, setShowAddTache] = useState(false);
  // Particulier : tâche attribuable à un co-propriétaire de ses animaux (aucun choix s'il n'y en a pas).
  const [coMembres, setCoMembres] = useState<MembreOption[]>([]);
  const [modalAnnuler, setModalAnnuler] = useState<AgendaEvent | null>(null);
  const [modalModifier, setModalModifier] = useState<AgendaEvent | null>(null);

  const uid = user?.uid ?? null;

  // uid Firebase RÉEL du propriétaire du profil actif — pour AssignerModal
  // (liste des employés) : un cogérant (elevage_cogerants) a un uid
  // différent du gérant, `employes.uid_eleveur` reste celui du gérant.
  const [effectiveUid, setEffectiveUid] = useState<string | null>(null);
  useEffect(() => {
    if (!activeProfileId) { setEffectiveUid(null); return; }
    let cancelled = false;
    supabase.from('user_profiles_complet').select('uid').eq('id', activeProfileId).maybeSingle()
      .then(({ data }) => { if (!cancelled) setEffectiveUid((data?.uid as string | undefined) ?? null); });
    return () => { cancelled = true; };
  }, [activeProfileId]);

  const load = useCallback(async () => {
    if (!uid || !profilCharge) return;
    setLoading(true);
    const from = new Date(focusedMonth.year, focusedMonth.month - 1, 1).toISOString();
    const to   = new Date(focusedMonth.year, focusedMonth.month + 2, 0, 23, 59, 59).toISOString();

    // uid Firebase RÉEL du propriétaire du profil actif — jamais forcément
    // `uid` (l'utilisateur connecté). Nécessaire pour les lignes legacy
    // (avant l'ajout de profile_id) encore scopées par uid_eleveur/pro_uid :
    // un cogérant (elevage_cogerants) a un uid différent du gérant, mais la
    // ligne user_profiles du profil emprunté (activeProfileId) reste celle
    // du gérant — sa colonne `uid` est la bonne clé. Miroir de
    // agenda_page.dart::_effectiveUid.
    async function resolveEffectiveUid(): Promise<string> {
      if (!activeProfileId) return uid!;
      const { data } = await supabase.from('user_profiles_complet').select('uid').eq('id', activeProfileId).maybeSingle();
      return (data?.uid as string | undefined) ?? uid!;
    }

    // Filtre pro_profile_id : profil secondaire → filtre exact SEUL (jamais
    // combiné à 'uid' en plus — un cogérant a un uid Firebase différent du
    // gérant, cf. commentaire resolveEffectiveUid plus bas) ; profil
    // principal → uid + null/vide.
    let q = supabase.from('agenda_events').select('*')
      .gte('date_debut', from).lte('date_debut', to).order('date_debut');
    q = activeProfileId
      ? q.eq('pro_profile_id', activeProfileId)
      : q.eq('uid', uid).or('pro_profile_id.is.null,pro_profile_id.eq.');
    const { data } = await q;

    // Charger aussi les RDV en attente de confirmation — statut réel
    // 'demande' (pas 'en_attente', qui ne correspond à rien côté rdv), et
    // pas seulement pour un profil pro secondaire : le profil principal
    // (ex. éleveur) reçoit aussi des demandes, avec pro_profile_id vide.
    if (uid) {
      if (activeProfileId) {
        const ownerUid = await resolveEffectiveUid();
        const { data: rdvData } = await supabase.from('rdv')
          .select('id, date_debut, motif, client_uid, client_profile_id, animal_id')
          .eq('pro_uid', ownerUid).eq('statut', 'demande')
          .eq('pro_profile_id', activeProfileId).order('date_debut');
        setPendingRdvs((rdvData ?? []) as typeof pendingRdvs);
      } else {
        const { data: rdvData } = await supabase.from('rdv')
          .select('id, date_debut, motif, client_uid, client_profile_id, animal_id')
          .eq('pro_uid', uid).eq('statut', 'demande')
          .or('pro_profile_id.is.null,pro_profile_id.eq.').order('date_debut');
        setPendingRdvs((rdvData ?? []) as typeof pendingRdvs);
      }
    } else {
      setPendingRdvs([]);
    }

    // Cloisonnement : les rappels d'un animal d'un autre profil du compte
    // (ex. vaccins de l'élevage enregistrés sous l'association) restent dans
    // l'agenda de ce profil-là. Miroir de agenda_page.dart::_load.
    const list = await sansAutresProfils((data ?? []) as AgendaEvent[], activeProfileId, uid);

    // Co-propriété : les événements liés à un animal dont je suis
    // co-propriétaire actif (RDV véto/comportementaliste/ostéo, rappels
    // vaccins/traitements, mise-bas…) créés par un autre co-propriétaire
    // apparaissent aussi dans mon agenda.
    try {
      // Seulement les animaux du PROFIL ACTIF (particulier) : sur le profil
      // vétérinaire, les RDV pris chez l'ostéo pour mon propre chien par un
      // co-propriétaire n'ont rien à faire dans l'agenda de la clinique.
      let pidProprio = activeProfileId;
      if (!pidProprio) {
        const { data: principal } = await supabase.from('user_profiles_complet').select('id').eq('uid', uid).eq('is_main', true).maybeSingle();
        pidProprio = (principal?.id as string | undefined) ?? '';
      }
      let qMine = supabase.from('animaux_proprietes')
        .select('animal_id').eq('uid_proprio', uid).eq('statut', 'actif').is('date_fin', null);
      if (pidProprio) qMine = qMine.eq('profile_id_proprio', pidProprio);
      const { data: mine } = await qMine;
      const animalIds = [...new Set((mine ?? []).map(r => String(r.animal_id)).filter(Boolean))];
      if (animalIds.length > 0) {
        const { data: owners } = await supabase.from('animaux_proprietes')
          .select('uid_proprio').in('animal_id', animalIds).eq('statut', 'actif').is('date_fin', null);
        // Exclut mon propre uid : mes événements sont déjà chargés ci-dessus,
        // correctement filtrés par profil (pro_profile_id). Sans cette
        // exclusion, un compte multi-profils (ex. particulier + éleveur) se
        // voit fuiter TOUS ses propres événements de l'autre profil dès que
        // le même uid possède un animal aussi suivi côté élevage.
        const ownerUids = [...new Set((owners ?? []).map(r => r.uid_proprio as string))]
          .filter(u => u !== uid);
        const { data: shared } = ownerUids.length > 0 ? await supabase.from('agenda_events').select('*')
          .in('animal_id', animalIds).in('uid', ownerUids)
          .gte('date_debut', from).lte('date_debut', to) : { data: [] };
        const seen = new Set(list.map(e => e.id));
        const rdvsVus = new Set(list.map(e => e.rdv_id).filter(Boolean) as string[]);
        const noms = (shared ?? []).length ? await coProprietaires(animalIds, uid) : new Map();
        for (const e of (shared ?? []) as AgendaEvent[]) {
          if (seen.has(e.id)) continue;
          seen.add(e.id);
          // Copie d'un RDV dans l'agenda du PRO (couleur rdv:<id>) d'un
          // co-propriétaire qui est aussi ce pro : pas mon RDV de client
          // (double point, ni modification ni annulation).
          if (e.couleur?.startsWith('rdv:')) continue;
          if (e.rdv_id) { if (rdvsVus.has(e.rdv_id)) continue; rdvsVus.add(e.rdv_id); }
          // Qui l'a pris / ajouté : le co-propriétaire le sait d'un coup d'œil.
          const nom = noms.get((e as { uid?: string }).uid ?? '')?.nom;
          list.push(nom ? { ...e, titre: `${e.titre} — ${e.type === 'rdv' ? 'pris par' : 'ajouté par'} ${nom}` } : e);
        }
      }
    } catch { /* noop */ }

    // Enrichir avec infos rdv — côté client (rdv_id) ET côté pro (couleur 'rdv:<id>')
    const rdvIds = [...new Set(list
      .map(e => e.rdv_id || (e.couleur?.startsWith('rdv:') ? e.couleur.slice(4) : null))
      .filter(Boolean) as string[])];
    if (rdvIds.length > 0) {
      const { data: rdvsData } = await supabase
        .from('rdv').select('id, pro_uid, pro_profile_id, client_profile_id, statut, animal_id, animal_nom_manuel, client_nom_manuel, client_telephone_manuel, notes_client, adresse_depart, duree_minutes, motif, client_uid, lieu, lieu_lat, lieu_lng').in('id', rdvIds);
      const rdvMap: Record<string, RdvInfo> = {};
      for (const r of (rdvsData ?? [])) {
        const rec = r as RdvInfo;
        rdvMap[rec.id] = rec;
      }
      // Limite d'annulation du pro (par pro_profile_id, sinon uid + is_main).
      try {
        const ppids = [...new Set(Object.values(rdvMap).map(r => r.pro_profile_id).filter(Boolean) as string[])];
        const uids = [...new Set(Object.values(rdvMap).filter(r => !r.pro_profile_id).map(r => r.pro_uid))];
        const byPpid: Record<string, number> = {};
        const byUid: Record<string, number> = {};
        if (ppids.length) {
          const { data } = await supabase.from('user_profiles_complet').select('id, annulation_limite_h').in('id', ppids);
          for (const p of data ?? []) byPpid[p.id] = Number(p.annulation_limite_h) || 0;
        }
        if (uids.length) {
          const { data } = await supabase.from('user_profiles_complet').select('uid, annulation_limite_h').in('uid', uids).eq('is_main', true);
          for (const p of data ?? []) byUid[p.uid] = Number(p.annulation_limite_h) || 0;
        }
        for (const r of Object.values(rdvMap)) {
          r.annulation_limite_h = r.pro_profile_id ? (byPpid[r.pro_profile_id] ?? 0) : (byUid[r.pro_uid] ?? 0);
        }
      } catch { /* noop */ }
      setEvents(list.map(e => {
        const rid = e.rdv_id || (e.couleur?.startsWith('rdv:') ? e.couleur.slice(4) : null);
        return { ...e, rdv: rid ? rdvMap[rid] ?? null : null };
      }));
    } else {
      setEvents(list);
    }

    // Charger les tâches du mois — deux sources à fusionner : les tâches que
    // je POSSÈDE en tant qu'éleveur/association/pension (créées pour mon
    // profil, ex. rappels automatiques sans assigne_a) et celles qui me sont
    // ASSIGNÉES (vue particulier / employé). Miroir de agenda_page.dart
    // _loadTasks (d1/d2, p1/p2) pour garder les deux plateformes alignées.
    const taskFrom = new Date(focusedMonth.year, focusedMonth.month - 1, 1).toISOString().slice(0, 10);
    const taskTo   = new Date(focusedMonth.year, focusedMonth.month + 2, 0).toISOString().slice(0, 10);
    const manuelCols = 'id,titre,date,statut,uid_eleveur,assigne_a,assignes_a,profile_id,profil_source,eleveur_profile_id,animal_id,notes';
    const protoCols  = 'id,label,date_prevue,statut,assigned_to,uid_eleveur,type_acte,animal_nom,animal_id,etape_id,profile_id,profil_source,eleveur_profile_id';

    let d1Res: { data: unknown[] | null } = { data: [] };
    if (isParticulierView && userData?.profileType === 'particulier') {
      // Particulier : ses tâches de soin (chaque prise d'un traitement, d'un
      // vermifuge sur plusieurs jours), créées par les rappels — à cocher,
      // elles restent affichées tant qu'elles ne sont pas faites.
      let q = supabase.from('taches_elevage').select(manuelCols)
        .eq('uid_eleveur', uid).eq('profil_source', 'particulier')
        .gte('date', taskFrom).lte('date', taskTo);
      if (activeProfileId) q = q.or(`profile_id.eq.${activeProfileId},profile_id.is.null`);
      d1Res = await q;
      // Co-propriété : les tâches de soin des animaux partagés, créées chez
      // l'autre co-propriétaire (une seule tâche, cochée pour tous).
      let qMes = supabase.from('animaux_proprietes').select('animal_id')
        .eq('uid_proprio', uid).eq('statut', 'actif').is('date_fin', null);
      if (activeProfileId) qMes = qMes.eq('profile_id_proprio', activeProfileId);
      const { data: mesAnimaux } = await qMes;
      const ids = [...new Set((mesAnimaux ?? []).map(r => String(r.animal_id)).filter(Boolean))];
      if (ids.length) {
        const { data: partagees } = await supabase.from('taches_elevage').select(manuelCols)
          .eq('profil_source', 'particulier').in('animal_id', ids).neq('uid_eleveur', uid)
          .gte('date', taskFrom).lte('date', taskTo);
        d1Res = { data: [...(d1Res.data ?? []), ...(partagees ?? [])] };
      }
    } else if (isParticulierView) {
      // Profil pro : ses tâches, de ce profil uniquement.
      if (activeProfileId) d1Res = await supabase.from('taches_elevage').select(manuelCols)
        .eq('profile_id', activeProfileId).gte('date', taskFrom).lte('date', taskTo);
    } else {
      d1Res = activeProfileId
        ? await supabase.from('taches_elevage').select(manuelCols)
            .gte('date', taskFrom).lte('date', taskTo).eq('profile_id', activeProfileId)
        : { data: [] as unknown[] };
      // Cloisonnement : pas de tâche rattachée à un autre profil du compte.
      if (activeProfileId) {
        d1Res = { data: await sansAutresProfils((d1Res.data ?? []) as { animal_id?: unknown; eleveur_profile_id?: string | null }[], activeProfileId, uid) };
      }
      if (!activeProfileId || (d1Res.data ?? []).length === 0) {
        const ownerUid = await resolveEffectiveUid();
        d1Res = taskProfilSource === 'eleveur'
          ? await supabase.from('taches_elevage').select(manuelCols).eq('uid_eleveur', ownerUid)
              .gte('date', taskFrom).lte('date', taskTo).or('profil_source.is.null,profil_source.eq.eleveur')
          : await supabase.from('taches_elevage').select(manuelCols).eq('uid_eleveur', ownerUid)
              .gte('date', taskFrom).lte('date', taskTo).eq('profil_source', taskProfilSource);
      }
    }
    // Tâches assignées à moi : scopées par profil actif quand il y en a un
    // (assigne_profile_id) — sinon assigne_a=uid seul fait fuiter la tâche
    // vers TOUS les profils du compte (ex: tâche assignée sous le profil
    // éleveur visible aussi sous association/pension).
    // Plusieurs intervenants : la tâche apparaît aussi chez chacun (assignes_a).
    const { data: manuelAssigneData } = await supabase.from('taches_elevage')
      .select('id,titre,date,statut,uid_eleveur,assigne_a,assignes_a,eleveur_profile_id')
      .or(filtreIntervenant(uid, activeProfileId || null))
      .gte('date', taskFrom).lte('date', taskTo);
    const seenManuel = new Set<string>();
    const manuelTasks: Task[] = [];
    for (const t of [...(d1Res.data ?? []), ...(manuelAssigneData ?? [])]) {
      const mt = t as { id: string; titre: string; date: string; statut: string; uid_eleveur: string; assigne_a: string | null; assignes_a?: string[] | null; eleveur_profile_id?: string | null };
      if (seenManuel.has(mt.id)) continue;
      seenManuel.add(mt.id);
      manuelTasks.push({ ...mt, _source: 'manuel' as const, etape_id: null });
    }

    let p1Res: { data: unknown[] | null } = { data: [] };
    if (!isParticulierView) {
      p1Res = activeProfileId
        ? await supabase.from('plan_taches').select(protoCols)
            .gte('date_prevue', taskFrom).lte('date_prevue', taskTo).eq('profile_id', activeProfileId)
        : { data: [] as unknown[] };
      if (!activeProfileId || (p1Res.data ?? []).length === 0) {
        const ownerUid = await resolveEffectiveUid();
        p1Res = taskProfilSource === 'eleveur'
          ? await supabase.from('plan_taches').select(protoCols).eq('uid_eleveur', ownerUid)
              .gte('date_prevue', taskFrom).lte('date_prevue', taskTo).or('profil_source.is.null,profil_source.eq.eleveur')
          : await supabase.from('plan_taches').select(protoCols).eq('uid_eleveur', ownerUid)
              .gte('date_prevue', taskFrom).lte('date_prevue', taskTo).eq('profil_source', taskProfilSource);
      }
    }
    const p2Res = activeProfileId
      ? await supabase.from('plan_taches').select('id,label,date_prevue,statut,assigned_to,uid_eleveur,type_acte,animal_nom,etape_id,eleveur_profile_id')
          .eq('assigned_profile_id', activeProfileId).gte('date_prevue', taskFrom).lte('date_prevue', taskTo)
      : await supabase.from('plan_taches').select('id,label,date_prevue,statut,assigned_to,uid_eleveur,type_acte,animal_nom,etape_id,eleveur_profile_id')
          .eq('assigned_to', uid).gte('date_prevue', taskFrom).lte('date_prevue', taskTo);
    const seenProto = new Set<string>();
    const protoTasks: Task[] = [];
    for (const t of [...(p1Res.data ?? []), ...(p2Res.data ?? [])]) {
      const pt = t as { id: string; label: string; date_prevue: string; statut: string; assigned_to: string | null; uid_eleveur: string; type_acte?: string; animal_nom?: string; animal_id?: string | null; etape_id?: string | null; eleveur_profile_id?: string | null };
      if (seenProto.has(pt.id)) continue;
      seenProto.add(pt.id);
      protoTasks.push({ id: pt.id, titre: pt.label, date: (pt.date_prevue ?? '').split('T')[0], statut: pt.statut, uid_eleveur: pt.uid_eleveur, assigne_a: pt.assigned_to, eleveur_profile_id: pt.eleveur_profile_id, _source: 'protocole', type_acte: pt.type_acte, animal_nom: pt.animal_nom, animal_id: pt.animal_id ?? null, etape_id: pt.etape_id ?? null });
    }
    // Portée de chaque animal : un groupe par portée dans l'agenda
    // (« Visite vétérinaire — Portée de Luna »), pas tous les petits mêlés.
    const idsAnimaux = [...new Set(protoTasks.map(t => t.animal_id).filter((v): v is string => !!v))];
    if (idsAnimaux.length) {
      const { data: anims } = await supabase.from('animaux').select('id, portee_id, nom_mere').in('id', idsAnimaux);
      const parId = new Map(((anims ?? []) as { id: string; portee_id: string | null; nom_mere: string | null }[]).map(a => [a.id, a]));
      // Animal cédé, adopté, sorti : ses tâches de protocole ne s'affichent plus.
      const presents = await animauxPresents(supabase, idsAnimaux, await resolveEffectiveUid());
      for (let i = protoTasks.length - 1; i >= 0; i--) {
        const id = protoTasks[i].animal_id;
        if (id && !presents.has(id) && protoTasks[i].statut !== 'fait') protoTasks.splice(i, 1);
      }
      for (const t of protoTasks) {
        const a = t.animal_id ? parId.get(t.animal_id) : undefined;
        if (a?.portee_id) { t.portee_id = a.portee_id; t.portee_label = a.nom_mere ? `Portée de ${a.nom_mere}` : 'Portée'; }
      }
    }

    const allTasks = [...manuelTasks, ...protoTasks];

    // Résoudre les noms des responsables
    const taskUids = new Set<string>();
    for (const t of allTasks) {
      if (t.assigne_a) taskUids.add(t.assigne_a);
      for (const u of intervenantsDe(t)) taskUids.add(u);
      if (t.uid_eleveur) taskUids.add(t.uid_eleveur);
    }
    if (taskUids.size > 0) {
      const { data: usersData } = await supabase
        .from('user_profiles_complet')
        .select('uid,firstname,lastname,nom,profile_type,is_main')
        .in('uid', [...taskUids]);
      // Un compte peut avoir plusieurs profils pour le même uid (ex: éleveur +
      // particulier). On préfère toujours le profil particulier (identité
      // personnelle) pour l'affichage — sinon l'assigné d'une tâche se
      // retrouvait affiché avec la raison sociale de son propre élevage.
      const byUid = new Map<string, { firstname?: string; lastname?: string; nom?: string; profile_type?: string; is_main?: boolean }[]>();
      for (const u of (usersData ?? []) as { uid: string; firstname?: string; lastname?: string; nom?: string; profile_type?: string; is_main?: boolean }[]) {
        if (!byUid.has(u.uid)) byUid.set(u.uid, []);
        byUid.get(u.uid)!.push(u);
      }
      const nomMap: Record<string, string> = {};
      for (const [taskUid, profiles] of byUid) {
        const chosen = profiles.find(p => p.profile_type === 'particulier')
          ?? profiles.find(p => p.is_main)
          ?? profiles[0];
        const nom = (chosen.profile_type === 'eleveur' && chosen.nom)
          ? chosen.nom
          : `${chosen.firstname ?? ''} ${chosen.lastname ?? ''}`.trim();
        if (nom) nomMap[taskUid] = nom;
      }
      // "Attribué par" pour les tâches reçues d'un employeur (uid_eleveur !==
      // moi) : préfère le nom du profil précis (ex. "Refuge des Hirondelles")
      // à celui de la personne, plus utile quand l'employeur a plusieurs
      // profils (éleveur/association/pension...).
      const assignedByOthers = allTasks.filter(t => t.uid_eleveur && t.uid_eleveur !== uid);
      const profileIds = [...new Set(assignedByOthers.map(t => t.eleveur_profile_id).filter((v): v is string => !!v))];
      const profileNomMap: Record<string, string> = {};
      if (profileIds.length > 0) {
        const { data: profs } = await supabase.from('user_profiles_complet').select('id,nom').in('id', profileIds);
        for (const p of (profs ?? []) as { id: string; nom?: string }[]) {
          if (p.nom) profileNomMap[p.id] = p.nom;
        }
      }
      setTasks(allTasks.map(t => {
        // Plusieurs intervenants : tous les noms.
        const tous = intervenantsDe(t).map(u => nomMap[u]).filter(Boolean);
        const responsable_nom = tous.length > 1 ? tous.join(', ') : (nomMap[t.assigne_a ?? t.uid_eleveur ?? ''] ?? undefined);
        const employeur_nom = (t.uid_eleveur && t.uid_eleveur !== uid)
          ? (t.eleveur_profile_id ? profileNomMap[t.eleveur_profile_id] : undefined) ?? nomMap[t.uid_eleveur]
          : undefined;
        return { ...t, responsable_nom, employeur_nom };
      }));
    } else {
      setTasks(allTasks);
    }

    setLoading(false);
  }, [uid, profilCharge, focusedMonth, activeProfileId, taskProfilSource]);

  useEffect(() => { if (uid) load(); }, [uid, load]);

  useEffect(() => {
    if (!showAddTache || !uid || !activeProfileId || userData?.profileType !== 'particulier') return;
    (async () => {
      const { data } = await supabase.from('animaux_proprietes').select('animal_id')
        .eq('uid_proprio', uid).eq('profile_id_proprio', activeProfileId).eq('statut', 'actif').is('date_fin', null);
      const co = await coProprietaires([...new Set((data ?? []).map(r => String(r.animal_id)))], uid);
      setCoMembres(co.size === 0 ? [] : [{ uid, nom: 'Moi', type: 'moi' },
        ...[...co.entries()].map(([id, c]) => ({ uid: id, nom: c.nom, type: 'employe' as const }))]);
    })().catch(() => setCoMembres([]));
  }, [showAddTache, uid, activeProfileId, userData?.profileType]);

  function eventsForDay(day: number) {
    return events.filter(e => {
      const d = new Date(e.date_debut);
      return d.getFullYear() === focusedMonth.year && d.getMonth() === focusedMonth.month && d.getDate() === day;
    });
  }

  function eventsForDate(date: Date) {
    return events.filter(e => {
      const d = new Date(e.date_debut);
      return d.getFullYear() === date.getFullYear() && d.getMonth() === date.getMonth() && d.getDate() === date.getDate();
    }).sort((a, b) => new Date(a.date_debut).getTime() - new Date(b.date_debut).getTime());
  }

  function tasksForKey(key: string) {
    const onDay = tasks.filter(t => (t.date ?? '').startsWith(key));
    const todayKey = new Date().toISOString().slice(0, 10);
    if (key !== todayKey) return onDay;
    // Reporte sur "aujourd'hui" les tâches en retard non validées, pour ne
    // pas les perdre de vue tant qu'elles ne sont pas faites ou supprimées
    // (ex : "Commander Purina" créée le 5 août reste visible le 14 août).
    const overdue = tasks.filter(t => {
      const d = t.date ?? '';
      if (!d || d.startsWith(key)) return false;
      if (t.statut === 'fait') return false;
      return d < key;
    });
    return [...onDay, ...overdue];
  }

  function tasksForDate(date: Date) {
    const key = `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
    return tasksForKey(key);
  }

  function tasksForDay(day: number) {
    const key = `${focusedMonth.year}-${String(focusedMonth.month + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
    return tasksForKey(key);
  }

  async function toggleTask(t: Task) {
    if (t._source === 'protocole') {
      const newStatut = t.statut === 'fait' ? 'en_attente' : 'fait';
      setTasks(prev => prev.map(x => x.id === t.id ? { ...x, statut: newStatut } : x));
      await supabase.from('plan_taches').update({ statut: newStatut }).eq('id', t.id);
    } else {
      const newStatut = t.statut === 'fait' ? 'a_faire' : 'fait';
      setTasks(prev => prev.map(x => x.id === t.id ? { ...x, statut: newStatut } : x));
      await supabase.from('taches_elevage').update({ statut: newStatut }).eq('id', t.id);
      // Exercice d'éducation : la tâche du jour valide (ou annule) la réussite.
      const err = await validerExerciceDepuisTache(t.notes, newStatut === 'fait').catch(() => null);
      if (err) alert(err);
    }
  }

  function navigateToAnimal(animalId: string | number | null | undefined) {
    if (!animalId) return;
    router.push(userData?.profileType === 'particulier'
      ? `/mes-animaux/${animalId}?tab=sante`
      : `/mes-patients/${animalId}`);
  }

  function navigateDay(dir: 'prev' | 'next') {
    setSelectedDate(d => {
      const next = new Date(d);
      next.setDate(next.getDate() + (dir === 'next' ? 1 : -1));
      setFocusedMonth({ year: next.getFullYear(), month: next.getMonth() });
      return next;
    });
  }

  function navigateWeek(dir: 'prev' | 'next') {
    setSelectedDate(d => {
      const next = new Date(d);
      next.setDate(next.getDate() + (dir === 'next' ? 7 : -7));
      setFocusedMonth({ year: next.getFullYear(), month: next.getMonth() });
      return next;
    });
  }

  const upcoming = events.filter(e => new Date(e.date_debut) >= new Date(Date.now() - 86400000));
  const grouped: Record<string, AgendaEvent[]> = {};
  for (const e of upcoming) {
    const key = e.date_debut.slice(0, 10);
    if (!grouped[key]) grouped[key] = [];
    grouped[key].push(e);
  }
  const groupedKeys = Object.keys(grouped).sort();

  function prevMonth() {
    setFocusedMonth(m => m.month === 0 ? { year: m.year - 1, month: 11 } : { year: m.year, month: m.month - 1 });
  }
  function nextMonth() {
    setFocusedMonth(m => m.month === 11 ? { year: m.year + 1, month: 0 } : { year: m.year, month: m.month + 1 });
  }

  async function deleteEvent(id: number) {
    await supabase.from('agenda_events').delete().eq('id', id);
    setEvents(prev => prev.filter(e => e.id !== id));
  }

  // Agenda dynamique — alerte retard : pour des séances à domicile
  // consécutives et géocodées le même jour, estime si le temps entre les
  // deux (fin de la 1re → début de la 2e) suffit à parcourir la distance à
  // vol d'oiseau (heuristique 30 km/h, pas d'API Directions payante).
  const todayStr = new Date().toISOString().slice(0, 10);
  const todayRdvs = events
    .filter(e => e.type === 'rdv' && e.rdv?.statut === 'confirme' && e.date_debut.slice(0, 10) === todayStr)
    .sort((a, b) => a.date_debut.localeCompare(b.date_debut));
  const travelWarnings: string[] = [];
  for (let i = 0; i < todayRdvs.length - 1; i++) {
    const a = todayRdvs[i], b = todayRdvs[i + 1];
    const aLat = a.rdv?.lieu_lat, aLng = a.rdv?.lieu_lng;
    const bLat = b.rdv?.lieu_lat, bLng = b.rdv?.lieu_lng;
    if (aLat == null || aLng == null || bLat == null || bLng == null) continue;
    const aDuree = a.duree_minutes ?? a.rdv?.duree_minutes ?? 30;
    const aEnd = new Date(new Date(a.date_debut).getTime() + aDuree * 60000);
    const bStart = new Date(b.date_debut);
    const gapMin = Math.round((bStart.getTime() - aEnd.getTime()) / 60000);
    const dLat = (bLat - aLat) * Math.PI / 180;
    const dLng = (bLng - aLng) * Math.PI / 180;
    const hs = Math.sin(dLat / 2) ** 2 + Math.cos(aLat * Math.PI / 180) * Math.cos(bLat * Math.PI / 180) * Math.sin(dLng / 2) ** 2;
    const distKm = 6371 * 2 * Math.atan2(Math.sqrt(hs), Math.sqrt(1 - hs));
    const travelMin = Math.ceil(distKm / 30 * 60);
    if (gapMin < travelMin) {
      travelWarnings.push(`Risque de retard pour le RDV de ${fmtTime(b.date_debut)} : ~${distKm.toFixed(1)} km à parcourir en ${gapMin} min seulement.`);
    }
  }

  if (!uid) return (
    <div className="min-h-screen bg-[#F8F8F8] flex items-center justify-center">
      <p className="text-gray-400 text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>
        Connectez-vous pour accéder à votre agenda.
      </p>
    </div>
  );

  return (
    <div className="min-h-screen bg-[#F8F8F8]">
      <div className="bg-[#0C5C6C] text-white px-4 py-6">
        <div className="max-w-3xl mx-auto flex items-center justify-between">
          <div className="flex items-center gap-3">
            <button onClick={() => router.back()} className="p-2 -ml-2 rounded-xl hover:bg-white/10 transition-colors">
              <svg className="w-5 h-5 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M15 19l-7-7 7-7" />
              </svg>
            </button>
            <h1 className="text-xl font-bold" style={{ fontFamily: 'Galey, sans-serif' }}>Mon Agenda</h1>
          </div>
          <div className="flex items-center gap-2">
            <div className="flex rounded-lg bg-white/10 overflow-hidden text-xs font-semibold">
              {([['calendar', 'Mois'], ['week', 'Semaine'], ['day', 'Jour'], ['list', 'Liste']] as const).map(([v, label]) => (
                <button key={v} onClick={() => {
                  setView(v);
                  // Préserver le jour actuellement sélectionné (vue Mois) plutôt
                  // que de toujours revenir à aujourd'hui — sinon un RDV vu sur
                  // un autre jour "disparaît" en passant en vue Jour/Semaine.
                  if (v === 'day' || v === 'week') {
                    setSelectedDate(selectedDay
                      ? new Date(focusedMonth.year, focusedMonth.month, selectedDay)
                      : new Date());
                  }
                }}
                  className="px-3 py-1.5 transition-colors"
                  style={{ background: view === v ? 'rgba(255,255,255,0.25)' : 'transparent' }}>
                  {label}
                </button>
              ))}
            </div>
            {isParticulierView && activeProfileId && (
              <button onClick={() => setShowAddTache(true)}
                className="flex items-center gap-1 px-3 py-2 rounded-lg bg-white text-[#0C5C6C] text-sm font-bold"
                style={{ fontFamily: 'Galey, sans-serif' }}>
                + Tâche
              </button>
            )}
            <button onClick={() => setShowAdd(true)}
              className="flex items-center gap-1 px-3 py-2 rounded-lg bg-white text-[#0C5C6C] text-sm font-bold hover:bg-gray-100 transition-colors"
              style={{ fontFamily: 'Galey, sans-serif' }}>
              + Ajouter
            </button>
          </div>
        </div>
      </div>

      <div className="max-w-3xl mx-auto px-4 py-6">
        {travelWarnings.length > 0 && (
          <div className="mb-6 space-y-2">
            {travelWarnings.map((w, i) => (
              <div key={i} className="flex items-start gap-2 bg-orange-50 border border-orange-200 rounded-xl px-3 py-2">
                <span className="text-orange-600">⚠️</span>
                <p className="text-xs text-orange-800" style={{ fontFamily: 'Galey, sans-serif' }}>{w}</p>
              </div>
            ))}
          </div>
        )}

        {/* RDV en attente de confirmation (profil principal ou secondaire) */}
        {pendingRdvs.length > 0 && (
          <div className="mb-6">
            <p className="text-xs font-bold text-gray-500 uppercase tracking-wide mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>
              RDV en attente de confirmation ({pendingRdvs.length})
            </p>
            <div className="space-y-2">
              {pendingRdvs.map(rdv => (
                <PendingRdvCard key={rdv.id} rdv={rdv} proUid={uid!} proProfileId={activeProfileId} onDone={load} />
              ))}
            </div>
          </div>
        )}

        {loading ? (
          <div className="flex justify-center py-20">
            <div className="w-8 h-8 border-4 border-[#0C5C6C] border-t-transparent rounded-full animate-spin" />
          </div>
        ) : view === 'calendar' ? (
          <CalendarView
            year={focusedMonth.year}
            month={focusedMonth.month}
            events={events}
            tasks={tasks}
            selectedDay={selectedDay}
            onPrev={prevMonth}
            onNext={nextMonth}
            onSelectDay={setSelectedDay}
            eventsForDay={eventsForDay}
            tasksForDay={tasksForDay}
            onDelete={deleteEvent}
            onAnnuler={setModalAnnuler}
            onModifier={setModalModifier}
            onNavigateToAnimal={navigateToAnimal}
            onToggleTask={toggleTask}
            uid={effectiveUid ?? uid ?? ''}
            onUpdated={load}
          />
        ) : view === 'week' ? (
          <WeekView
            date={selectedDate}
            eventsForDate={eventsForDate}
            onNavigate={navigateWeek}
            onSelectDay={(d) => { setSelectedDate(d); setView('day'); }}
            onNavigateToAnimal={navigateToAnimal}
          />
        ) : view === 'day' ? (
          <DayView
            date={selectedDate}
            events={eventsForDate(selectedDate)}
            tasks={tasksForDate(selectedDate)}
            onNavigate={navigateDay}
            onDelete={deleteEvent}
            onAnnuler={setModalAnnuler}
            onModifier={setModalModifier}
            onNavigateToAnimal={navigateToAnimal}
            onToggleTask={toggleTask}
            uid={effectiveUid ?? uid ?? ''}
            onUpdated={load}
            isGarde={userData?.profileType === 'garde'}
            proProfileId={activeProfileId}
          />
        ) : (
          <ListView groups={grouped} keys={groupedKeys} onDelete={deleteEvent}
            onAnnuler={setModalAnnuler} onModifier={setModalModifier} onNavigateToAnimal={navigateToAnimal} viewerUid={effectiveUid ?? uid ?? ''} />
        )}
      </div>

      {showAddTache && uid && activeProfileId && userData?.profileType && (
        <AddTacheModal uid={uid} myUid={uid} profileId={activeProfileId} profilSource={userData.profileType}
          selectedDate={`${selectedDate.getFullYear()}-${String(selectedDate.getMonth() + 1).padStart(2, '0')}-${String(selectedDate.getDate()).padStart(2, '0')}`}
          membres={userData.profileType === 'particulier' ? coMembres : []} onClose={() => setShowAddTache(false)} onSaved={() => { setShowAddTache(false); load(); }} onEmployeCreated={() => {}} />
      )}
      {showAdd && uid && (
        <AddModal uid={uid} profileId={activeProfileId} source={taskProfilSource} types={typesForProfile(userData, userData?.isAssociation ?? false)} onClose={() => setShowAdd(false)} onSaved={() => { setShowAdd(false); load(); }} />
      )}

      {modalAnnuler && (
        <AnnulerModal event={modalAnnuler} onClose={() => setModalAnnuler(null)}
          onDone={() => { setModalAnnuler(null); load(); }} />
      )}
      {modalModifier && (
        <ModifierModal event={modalModifier} onClose={() => setModalModifier(null)}
          onDone={() => { setModalModifier(null); load(); }} />
      )}
    </div>
  );
}

// ── PendingRdvCard ─────────────────────────────────────────────────────────────

function PendingRdvCard({ rdv, proUid, proProfileId, onDone }: {
  rdv: { id: string; date_debut: string; motif: string | null; client_uid: string; client_profile_id: string | null; animal_id: number | null };
  proUid: string; proProfileId: string;
  onDone: () => void;
}) {
  const [saving, setSaving] = useState(false);
  // Refus : motif obligatoire (liste + « Autre »).
  const [refus, setRefus] = useState(false);
  const [motifRefus, setMotifRefus] = useState('');
  const [clientName, setClientName] = useState('');
  const [proName, setProName] = useState('');
  const [animalName, setAnimalName] = useState('');

  useEffect(() => {
    let alive = true;
    const cq = rdv.client_profile_id
      ? supabase.from('user_profiles_complet').select('firstname, lastname, nom').eq('id', rdv.client_profile_id).maybeSingle()
      : supabase.from('user_profiles_complet').select('firstname, lastname, nom').eq('uid', rdv.client_uid).eq('is_main', true).maybeSingle();
    cq.then(({ data }) => {
      if (!alive || !data) return;
      const d = data as { firstname?: string; lastname?: string; nom?: string };
      setClientName((d.nom || [d.firstname, d.lastname].filter(Boolean).join(' ') || '').trim());
    });
    (proProfileId
      ? supabase.from('user_profiles_complet').select('firstname, lastname, nom').eq('id', proProfileId).maybeSingle()
      : supabase.from('user_profiles_complet').select('firstname, lastname, nom').eq('uid', proUid).eq('is_main', true).maybeSingle()
    ).then(({ data }) => {
      if (!alive || !data) return;
      const d = data as { firstname?: string; lastname?: string; nom?: string };
      setProName((d.nom || [d.firstname, d.lastname].filter(Boolean).join(' ') || '').trim());
    });
    if (rdv.animal_id != null) {
      supabase.from('animaux').select('nom').eq('id', String(rdv.animal_id)).maybeSingle()
        .then(({ data }) => { if (alive && data) setAnimalName(((data as { nom?: string }).nom || '').trim()); });
    }
    return () => { alive = false; };
  }, [rdv.client_uid, rdv.client_profile_id, rdv.animal_id, proUid, proProfileId]);

  async function accept() {
    setSaving(true);
    const m = (rdv.motif || '').trim();
    const cn = clientName || 'le client';
    const pn = proName || 'le professionnel';
    const titrePro = m && animalName ? `${m} pour ${animalName}` : m ? `${m} — ${cn}` : `RDV avec ${cn}`;
    const titreClient = m ? `${m} — ${pn}` : `RDV avec ${pn}`;
    await supabase.from('rdv').update({ statut: 'confirme' }).eq('id', rdv.id);
    await supabase.from('agenda_events').insert({
      uid: proUid,
      titre: titrePro,
      type: typeFromMotif(m),
      date_debut: rdv.date_debut,
      rdv_id: rdv.id,
      pro_profile_id: proProfileId,
    });
    await supabase.from('agenda_events').upsert({
      uid: rdv.client_uid,
      titre: titreClient,
      type: typeFromMotif(m),
      date_debut: rdv.date_debut,
      rdv_id: rdv.id,
      animal_id: rdv.animal_id,
      pro_profile_id: rdv.client_profile_id ?? null,
    }, { onConflict: 'rdv_id' });
    await supabase.from('notifications').insert({
      uid: rdv.client_uid,
      type: 'rdv_confirme',
      title: 'RDV confirmé',
      body: `Votre rendez-vous du ${fmtDate(rdv.date_debut)} à ${fmtTime(rdv.date_debut)} a été confirmé.`,
      ...(rdv.client_profile_id ? { profile_id: rdv.client_profile_id } : {}),
      data: { rdv_id: rdv.id, ...((rdv as { animal_id?: unknown }).animal_id ? { animal_id: String((rdv as { animal_id?: unknown }).animal_id) } : {}) },
      read: false,
    });
    setSaving(false);
    onDone();
  }

  async function reject() {
    setSaving(true);
    await supabase.from('rdv').update({ statut: 'refuse', notes_annulation: motifRefus || null }).eq('id', rdv.id);
    await supabase.from('notifications').insert({
      uid: rdv.client_uid,
      type: 'rdv_refuse',
      title: 'RDV refusé',
      body: `Votre demande de rendez-vous du ${fmtDate(rdv.date_debut)} a été refusée.${motifRefus ? ` Motif : ${motifRefus}` : ''}`,
      ...(rdv.client_profile_id ? { profile_id: rdv.client_profile_id } : {}),
      data: { rdv_id: rdv.id, ...((rdv as { animal_id?: unknown }).animal_id ? { animal_id: String((rdv as { animal_id?: unknown }).animal_id) } : {}) },
      read: false,
    });
    setSaving(false);
    onDone();
  }

  return (
    <div className="bg-amber-50 border border-amber-200 rounded-xl px-4 py-3 space-y-2">
      <div className="flex items-center gap-3">
        <span className="text-xl">🕐</span>
        <div className="flex-1 min-w-0">
          <p className="font-bold text-sm text-[#1E2025] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>
            {clientName || 'Chargement…'}
          </p>
          <p className="text-xs text-gray-500">
            {fmtDate(rdv.date_debut)} à {fmtTime(rdv.date_debut)}
            {rdv.motif && <span> · {rdv.motif}</span>}
          </p>
        </div>
        <span className="text-[10px] font-bold bg-amber-200 text-amber-700 px-2 py-0.5 rounded-full flex-shrink-0">
          En attente
        </span>
      </div>
      <div className="flex gap-2">
        <button onClick={accept} disabled={saving}
          className="flex-1 text-xs font-semibold py-1.5 rounded-lg bg-[#0C5C6C] text-white hover:bg-[#0a4a5a] disabled:opacity-50 transition-colors"
          style={{ fontFamily: 'Galey, sans-serif' }}>
          ✓ Confirmer
        </button>
        <button onClick={() => setRefus(v => !v)} disabled={saving}
          className="flex-1 text-xs font-semibold py-1.5 rounded-lg border border-red-200 text-red-500 hover:bg-red-50 disabled:opacity-50 transition-colors"
          style={{ fontFamily: 'Galey, sans-serif' }}>
          ✗ Refuser
        </button>
      </div>
      {refus && (
        <div className="space-y-2">
          <MotifAnnulationChamp onChange={setMotifRefus} />
          <button onClick={reject} disabled={saving || !motifRefus}
            className="w-full text-xs font-semibold py-2 rounded-lg bg-red-500 text-white disabled:opacity-40"
            style={{ fontFamily: 'Galey, sans-serif' }}>
            Refuser la demande
          </button>
        </div>
      )}
    </div>
  );
}

// ── Helpers tâches ─────────────────────────────────────────────────────────────

function protoEmoji(typeActe?: string) {
  const m: Record<string, string> = { vermifuge: '💊', vaccination: '💉', antiparasitaire: '🛡️', traitement: '🩺', visite: '🏥', alimentaire: '🍽️', toilettage: '✂️', nettoyage: '🧴', promenade: '🦮', socialisation: '🦮' };
  return m[typeActe ?? ''] ?? '📋';
}

function groupProtocole(tasks: Task[]): TaskGroupe[] {
  const map = new Map<string, Task[]>();
  for (const t of tasks) {
    const key = t.etape_id ? `${t.etape_id}|${t.portee_id ?? ''}` : `solo_${t.id}`;
    if (!map.has(key)) map.set(key, []);
    map.get(key)!.push(t);
  }
  return [...map.entries()].map(([key, ts]) => {
    // Plusieurs animaux : « Visite vétérinaire — Portée de Luna » (sans « Jour 1/3 »).
    const base = ts.length > 1 ? ts[0].titre.split(' — ')[0] : ts[0].titre;
    const label = ts[0].portee_label && ts.length > 1 ? `${base} — ${ts[0].portee_label}` : base;
    return { key, label, typeActe: ts[0].type_acte, tasks: ts };
  });
}

// ── ProtoDetailModal ────────────────────────────────────────────────────────────

function ProtoDetailModal({ groupe, onClose, onUpdated }: { groupe: TaskGroupe; onClose: () => void; onUpdated: () => void }) {
  const [items, setItems] = useState(groupe.tasks);
  const total = items.length;
  const done  = items.filter(t => t.statut === 'fait').length;
  const pct   = total > 0 ? done / total : 0;

  async function toggle(idx: number) {
    const t = items[idx];
    const newStatut = t.statut === 'fait' ? 'en_attente' : 'fait';
    await supabase.from('plan_taches').update({ statut: newStatut }).eq('id', t.id);
    setItems(prev => prev.map((x, i) => i === idx ? { ...x, statut: newStatut } : x));
    onUpdated();
  }

  return (
    <div className="fixed inset-0 bg-black/40 z-50 flex items-end justify-center" onClick={onClose}>
      <div className="bg-white rounded-t-3xl w-full max-w-md pb-8" onClick={e => e.stopPropagation()}>
        <div className="flex justify-center pt-3 pb-1"><div className="w-10 h-1 rounded-full bg-gray-300" /></div>
        <div className="px-5 pt-2 pb-3">
          <div className="flex items-center gap-2 mb-1">
            <span className="text-xl">{protoEmoji(groupe.typeActe)}</span>
            <p className="flex-1 font-bold text-[#0C5C6C] text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>{groupe.label}</p>
            <span className="text-sm font-bold text-[#0C5C6C]">{done}/{total}</span>
            <button onClick={onClose} className="text-gray-400 hover:text-gray-600 text-xl ml-1">×</button>
          </div>
          <div className="h-1.5 rounded-full bg-[#0C5C6C]/12 overflow-hidden">
            <div className="h-full rounded-full transition-all" style={{ width: `${pct * 100}%`, background: done === total ? '#d1d5db' : '#0C5C6C' }} />
          </div>
          <p className="text-[10px] text-right text-gray-400 mt-0.5">{Math.round(pct * 100)} %</p>
        </div>
        <div className="border-t border-gray-100" />
        <div className="px-2 pt-2 space-y-0.5 max-h-72 overflow-y-auto">
          {items.map((t, idx) => {
            const isDone = t.statut === 'fait';
            const nom = t.animal_nom || `Animal #${idx + 1}`;
            return (
              <button key={t.id} onClick={() => toggle(idx)}
                className="w-full flex items-center gap-3 py-2.5 px-3 rounded-xl hover:bg-gray-50 transition-colors text-left">
                <span className={`w-5 h-5 rounded-full border-2 flex-shrink-0 flex items-center justify-center transition-colors ${isDone ? 'bg-[#0C5C6C] border-[#0C5C6C]' : 'border-gray-300'}`}>
                  {isDone && <svg className="w-3 h-3 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path strokeLinecap="round" strokeLinejoin="round" strokeWidth={3} d="M5 13l4 4L19 7" /></svg>}
                </span>
                <span className="text-sm">🐾</span>
                <span className={`flex-1 text-sm ${isDone ? 'line-through text-gray-400' : 'text-[#1E2025] font-semibold'}`} style={{ fontFamily: 'Galey, sans-serif' }}>{nom}</span>
              </button>
            );
          })}
        </div>
      </div>
    </div>
  );
}

// ── ReporterModal ───────────────────────────────────────────────────────────────

function ReporterModal({ task, onClose, onReport }: { task: Task; onClose: () => void; onReport: (date: string) => Promise<void> }) {
  const [date, setDate] = useState(() => { const d = new Date(); d.setDate(d.getDate() + 1); return d.toISOString().slice(0, 10); });
  const [saving, setSaving] = useState(false);
  const minDate = new Date().toISOString().slice(0, 10);

  return (
    <div className="fixed inset-0 bg-black/40 z-50 flex items-center justify-center p-4" onClick={onClose}>
      <div className="bg-white rounded-2xl w-full max-w-xs p-5 space-y-4" onClick={e => e.stopPropagation()}>
        <div className="flex items-center justify-between">
          <p className="font-bold text-sm text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>Reporter la tâche</p>
          <button onClick={onClose} className="text-gray-400 hover:text-gray-600 text-xl">×</button>
        </div>
        <p className="text-xs text-gray-500 truncate">{task.titre}</p>
        <input type="date" value={date} min={minDate} onChange={e => setDate(e.target.value)}
          className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30" />
        <div className="flex gap-2">
          <button onClick={onClose} className="flex-1 border border-gray-200 text-gray-600 text-sm font-semibold py-2.5 rounded-xl hover:bg-gray-50">Annuler</button>
          <button disabled={saving || !date} onClick={async () => { setSaving(true); await onReport(date); }}
            className="flex-1 bg-[#0C5C6C] text-white text-sm font-semibold py-2.5 rounded-xl hover:bg-[#094F5D] disabled:opacity-50">
            {saving ? '…' : 'Reporter'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Co-propriété (animaux_proprietes, particuliers) ───────────────────────────

/** Co-propriétaires particuliers de ces animaux (hors moi) : uid → nom affiché. */
async function coProprietaires(animalIds: string[], moi: string): Promise<Map<string, { nom: string; profileId: string }>> {
  const res = new Map<string, { nom: string; profileId: string }>();
  if (!animalIds.length) return res;
  const { data: co } = await supabase.from('animaux_proprietes').select('uid_proprio, profile_id_proprio')
    .in('animal_id', animalIds).eq('statut', 'actif').is('date_fin', null).neq('uid_proprio', moi);
  const profils = [...new Set((co ?? []).map(r => r.profile_id_proprio as string).filter(Boolean))];
  if (!profils.length) return res;
  const { data: ups } = await supabase.from('user_profiles_complet')
    .select('id, uid, nom, firstname, lastname').in('id', profils).eq('profile_type', 'particulier');
  for (const u of (ups ?? []) as { id: string; uid: string; nom?: string; firstname?: string; lastname?: string }[]) {
    const nom = `${u.firstname ?? ''} ${u.lastname ?? ''}`.trim() || u.nom || 'Co-propriétaire';
    res.set(u.uid, { nom, profileId: u.id });
  }
  return res;
}

// ── AssignerModal ───────────────────────────────────────────────────────────────

function AssignerModal({ task, uid, onClose, onAssign, onAssignIntervenants }: {
  task: Task; uid: string; onClose: () => void;
  onAssign: (uid: string | null, profileId?: string | null) => Promise<void>;
  /** Tâche d'équipe : sélection multiple des intervenants. */
  onAssignIntervenants: (uids: string[]) => Promise<void>;
}) {
  const [members, setMembers] = useState<{ uid: string; nom: string; profileId?: string }[]>([]);
  const [saving, setSaving] = useState(false);
  // Tâche d'un particulier : on l'attribue à un co-propriétaire de l'animal
  // (jamais à un employé — c'est de la co-propriété, pas un élevage).
  const copro = task.profil_source === 'particulier';
  // Tâche d'équipe (hors protocole, hors co-propriété) : plusieurs intervenants.
  const multiple = !copro && task._source !== 'protocole';
  const [coches, setCoches] = useState<string[]>(() => intervenantsDe(task));

  useEffect(() => {
    async function load() {
      if (copro) {
        const moi = uid;
        const co = await coProprietaires(task.animal_id ? [String(task.animal_id)] : [], moi);
        setMembers([{ uid: moi, nom: 'Moi' }, ...[...co].map(([u, v]) => ({ uid: u, nom: v.nom, profileId: v.profileId }))]);
        return;
      }
      const { data: emps } = await supabase.from('employes').select('uid_employe').eq('uid_eleveur', uid).eq('actif', true);
      if (!emps?.length) return;
      const uids = (emps as { uid_employe: string }[]).map(e => e.uid_employe);
      const { data: users } = await supabase.from('user_profiles_complet').select('uid,firstname,lastname,nom,profile_type').in('uid', uids).eq('is_main', true);
      // « Moi » en tête : on peut intervenir avec son équipe.
      setMembers([{ uid, nom: 'Moi' }, ...((users ?? []) as { uid: string; firstname?: string; lastname?: string; nom?: string; profile_type?: string }[]).map(u => ({
        uid: u.uid,
        nom: (u.profile_type === 'eleveur' && u.nom) ? u.nom : `${u.firstname ?? ''} ${u.lastname ?? ''}`.trim(),
      }))]);
    }
    load();
  }, [uid, copro, task.animal_id]);

  return (
    <div className="fixed inset-0 bg-black/40 z-50 flex items-center justify-center p-4" onClick={onClose}>
      <div className="bg-white rounded-2xl w-full max-w-xs p-5 space-y-3" onClick={e => e.stopPropagation()}>
        <div className="flex items-center justify-between">
          <p className="font-bold text-sm text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>{multiple ? 'Intervenants' : 'Assigner à'}</p>
          <button onClick={onClose} className="text-gray-400 hover:text-gray-600 text-xl">×</button>
        </div>
        <p className="text-xs text-gray-500 truncate">{task.titre}</p>
        {members.length < 2 ? (
          <p className="text-xs text-gray-400 text-center py-4">{copro ? 'Aucun co-propriétaire pour cet animal' : 'Aucun employé dans votre équipe'}</p>
        ) : multiple ? (
          <>
            <div className="max-h-56 overflow-y-auto">
              {members.map(m => (
                <label key={m.uid} className="flex items-center gap-3 min-h-10 px-1 rounded-lg cursor-pointer hover:bg-gray-50 text-sm text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>
                  <input type="checkbox" className="w-4 h-4 accent-[#0C5C6C]" checked={coches.includes(m.uid)}
                    onChange={e => setCoches(c => e.target.checked ? [...c, m.uid] : c.filter(x => x !== m.uid))} />
                  {m.nom}
                </label>
              ))}
            </div>
            <button disabled={saving} onClick={async () => { setSaving(true); await onAssignIntervenants(members.filter(m => coches.includes(m.uid)).map(m => m.uid)); }}
              className="w-full min-h-10 rounded-xl text-sm font-semibold text-white bg-[#0C5C6C] hover:bg-[#094F5D] disabled:opacity-50">
              {coches.length === 0 ? 'Valider (aucun intervenant)' : `Valider la sélection (${coches.length})`}
            </button>
          </>
        ) : (
          <div className="space-y-1 max-h-48 overflow-y-auto">
            <button disabled={saving} onClick={async () => { setSaving(true); await onAssign(null); }}
              className="w-full text-left px-3 py-2.5 rounded-xl text-sm text-gray-500 hover:bg-gray-50 border border-gray-100 disabled:opacity-50">
              — Retirer l&apos;assignation
            </button>
            {members.map(m => (
              <button key={m.uid} disabled={saving} onClick={async () => { setSaving(true); await onAssign(m.uid, m.profileId ?? null); }}
                className="w-full text-left px-3 py-2.5 rounded-xl text-sm font-semibold text-[#1E2025] hover:bg-[#EDF6F7] border border-gray-100 disabled:opacity-50"
                style={{ fontFamily: 'Galey, sans-serif' }}>
                👤 {m.nom}
              </button>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

// ── ProtoCard ───────────────────────────────────────────────────────────────────

function ProtoCard({ groupe, effectuee = false, onOpenDetail, onReport }: {
  groupe: TaskGroupe;
  effectuee?: boolean;
  onOpenDetail: (g: TaskGroupe) => void;
  onReport: (t: Task) => void;
}) {
  const total = groupe.tasks.length;
  const done  = groupe.tasks.filter(t => t.statut === 'fait').length;
  const pct   = total > 0 ? done / total : 0;
  const allDone = done === total;
  return (
    <div onClick={() => !effectuee && onOpenDetail(groupe)}
      className={`mb-2 px-3 py-2.5 rounded-xl border transition-colors ${allDone ? 'bg-gray-50 border-gray-100' : 'bg-white border-[#0C5C6C]/25 cursor-pointer hover:border-[#0C5C6C]'}`}>
      <div className="flex items-center gap-2">
        <span className="text-sm">{protoEmoji(groupe.typeActe)}</span>
        <span className={`flex-1 text-sm font-semibold truncate ${allDone ? 'line-through text-gray-400' : 'text-[#1E2025]'}`} style={{ fontFamily: 'Galey, sans-serif' }}>
          {groupe.label}
        </span>
        {!effectuee && <>
          <span className={`text-xs font-bold ${allDone ? 'text-gray-400' : 'text-[#0C5C6C]'}`}>{done}/{total}</span>
          <button onClick={e => { e.stopPropagation(); onReport(groupe.tasks[0]); }}
            title="Reporter" className="text-gray-300 hover:text-[#0C5C6C] px-1 py-0.5 rounded hover:bg-[#0C5C6C]/10 text-sm transition-colors ml-1">↷</button>
          <svg className="w-4 h-4 text-gray-300 flex-shrink-0" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M9 5l7 7-7 7" /></svg>
        </>}
      </div>
      {total > 1 && !effectuee && (
        <div className="mt-2 h-1.5 rounded-full bg-[#0C5C6C]/12 overflow-hidden">
          <div className="h-full rounded-full transition-all" style={{ width: `${pct * 100}%`, background: allDone ? '#d1d5db' : '#0C5C6C' }} />
        </div>
      )}
    </div>
  );
}

// ── ManuelRow ───────────────────────────────────────────────────────────────────

function ManuelRow({ t, onToggle, onReport, onAssign }: {
  t: Task;
  onToggle: (t: Task) => void;
  onReport: (t: Task) => void;
  onAssign: (t: Task) => void;
}) {
  const done = t.statut === 'fait';
  return (
    <div className="mb-1.5 flex items-center gap-2">
      <button onClick={() => onToggle(t)}
        className={`w-5 h-5 rounded-full border-2 flex-shrink-0 flex items-center justify-center transition-colors ${done ? 'bg-[#6E9E57] border-[#6E9E57]' : 'border-gray-300 hover:border-[#6E9E57]'}`}>
        {done && <svg className="w-3 h-3 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path strokeLinecap="round" strokeLinejoin="round" strokeWidth={3} d="M5 13l4 4L19 7" /></svg>}
      </button>
      <div className="flex-1 min-w-0">
        <span className={`block text-sm truncate ${done ? 'line-through text-gray-400' : 'text-[#1E2025]'}`} style={{ fontFamily: 'Galey, sans-serif' }}>{t.titre}</span>
        {!done && t.employeur_nom ? (
          <>
            <span className="block text-[11px] text-gray-400">🏢 Attribué par {t.employeur_nom}</span>
            {t.date && <span className="block text-[11px] text-gray-400">📅 Le {new Date(t.date).toLocaleDateString('fr-FR', { day: '2-digit', month: 'short', year: 'numeric' })}</span>}
          </>
        ) : (
          t.responsable_nom && <span className="block text-[11px] text-gray-400">{done ? `Fait par : ${t.responsable_nom}` : `👤 ${t.responsable_nom}`}</span>
        )}
      </div>
      {!done && (
        <div className="flex gap-0.5 flex-shrink-0">
          <button onClick={() => onReport(t)} title="Reporter" className="text-[11px] text-gray-400 hover:text-[#0C5C6C] px-1.5 py-1 rounded hover:bg-[#0C5C6C]/10 transition-colors">↷</button>
          {(t.profil_source !== 'particulier' || t.animal_id) && (
            <button onClick={() => onAssign(t)} title="Assigner" className="text-[11px] text-gray-400 hover:text-[#0C5C6C] px-1.5 py-1 rounded hover:bg-[#0C5C6C]/10 transition-colors">👤</button>
          )}
        </div>
      )}
    </div>
  );
}

// ── DayTasksSection ─────────────────────────────────────────────────────────────

function DayTasksSection({ tasks, uid, onToggle, onUpdated }: { tasks: Task[]; uid: string; onToggle: (t: Task) => void; onUpdated: () => void }) {
  const [protoDetail, setProtoDetail] = useState<TaskGroupe | null>(null);
  const [reportingTask, setReportingTask] = useState<Task | null>(null);
  const [assigningTask, setAssigningTask] = useState<Task | null>(null);

  const manuel = tasks.filter(t => t._source !== 'protocole');
  const proto  = tasks.filter(t => t._source === 'protocole');
  const protoGroups = groupProtocole(proto);

  const manuelEnCours   = manuel.filter(t => t.statut !== 'fait');
  const manuelEffectues = manuel.filter(t => t.statut === 'fait');
  const protoEnCours    = protoGroups.filter(g => !g.tasks.every(t => t.statut === 'fait'));
  const protoEffectues  = protoGroups.filter(g => g.tasks.every(t => t.statut === 'fait'));
  const totalItems = manuel.length + protoGroups.length;
  const doneItems  = manuelEffectues.length + protoEffectues.length;

  async function doReport(task: Task, newDate: string) {
    if (task._source === 'protocole') {
      await supabase.from('plan_taches').update({ date_prevue: `${newDate}T00:00:00` }).eq('id', task.id);
    } else {
      await supabase.from('taches_elevage').update({ date: newDate }).eq('id', task.id);
    }
    onUpdated();
  }

  /** Tâche d'équipe : plusieurs intervenants (ajout / retrait), une seule tâche. */
  async function doAssignIntervenants(task: Task, uids: string[]) {
    const avant = intervenantsDe(task);
    const profils = await profilsIntervenants(uids);
    await supabase.from('taches_elevage').update(champsIntervenants(uids, profils)).eq('id', task.id);
    await notifierIntervenants({ uids: uids.filter(u => !avant.includes(u)), profils, moi: uid,
      titre: 'Tâche assignée', corps: `Vous intervenez sur : ${task.titre}`, data: { tacheId: task.id } });
    onUpdated();
  }

  async function doAssign(task: Task, assigneeUid: string | null, assigneeProfileId?: string | null) {
    if (task._source === 'protocole') {
      await supabase.from('plan_taches').update({ assigned_to: assigneeUid }).eq('id', task.id);
    } else if (task.profil_source === 'particulier') {
      // Co-propriétaire : son profil particulier, pour qu'il la retrouve dans son agenda.
      await supabase.from('taches_elevage').update({
        assigne_a: assigneeUid, assignes_a: assigneeUid ? [assigneeUid] : null, assigne_profile_id: assigneeProfileId ?? null,
      }).eq('id', task.id);
    } else {
      await supabase.from('taches_elevage').update({ assigne_a: assigneeUid }).eq('id', task.id);
    }
    onUpdated();
  }

  return (
    <>
      <div className="bg-[#EDF6F7] rounded-xl border border-[#C8E4E8] px-3 py-3">
        <div className="flex items-center gap-1.5 mb-2">
          <span className="text-xs">✅</span>
          <span className="text-xs font-bold text-[#0C5C6C]" style={{ fontFamily: 'Galey, sans-serif' }}>Tâches du jour</span>
          <span className="ml-auto text-[11px] text-gray-400">{doneItems}/{totalItems}</span>
        </div>
        {protoEnCours.map(g => <ProtoCard key={g.key} groupe={g} onOpenDetail={setProtoDetail} onReport={setReportingTask} />)}
        {manuelEnCours.map(t => <ManuelRow key={t.id} t={t} onToggle={onToggle} onReport={setReportingTask} onAssign={setAssigningTask} />)}
        {doneItems > 0 && (
          <>
            <div className="flex items-center gap-2 my-2">
              <div className="flex-1 border-t border-gray-300/60" />
              <span className="text-[10px] text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>Effectuées ({doneItems})</span>
              <div className="flex-1 border-t border-gray-300/60" />
            </div>
            {protoEffectues.map(g => <ProtoCard key={g.key} groupe={g} effectuee onOpenDetail={setProtoDetail} onReport={setReportingTask} />)}
            {manuelEffectues.map(t => <ManuelRow key={t.id} t={t} onToggle={onToggle} onReport={setReportingTask} onAssign={setAssigningTask} />)}
          </>
        )}
      </div>

      {protoDetail && <ProtoDetailModal groupe={protoDetail} onClose={() => setProtoDetail(null)} onUpdated={() => { onUpdated(); setProtoDetail(null); }} />}
      {reportingTask && <ReporterModal task={reportingTask} onClose={() => setReportingTask(null)} onReport={async (d) => { await doReport(reportingTask, d); setReportingTask(null); }} />}
      {assigningTask && <AssignerModal task={assigningTask} uid={uid} onClose={() => setAssigningTask(null)}
        onAssign={async (u, p) => { await doAssign(assigningTask, u, p); setAssigningTask(null); }}
        onAssignIntervenants={async l => { await doAssignIntervenants(assigningTask, l); setAssigningTask(null); }} />}
    </>
  );
}

// ── CalendarView ───────────────────────────────────────────────────────────────

function CalendarView({ year, month, events, tasks, selectedDay, onPrev, onNext, onSelectDay, eventsForDay, tasksForDay, onDelete, onAnnuler, onModifier, onNavigateToAnimal, onToggleTask, uid, onUpdated }: {
  year: number; month: number; events: AgendaEvent[]; tasks: Task[];
  selectedDay: number | null;
  onPrev: () => void; onNext: () => void;
  onSelectDay: (d: number) => void;
  eventsForDay: (d: number) => AgendaEvent[];
  tasksForDay: (d: number) => Task[];
  onDelete: (id: number) => void;
  onAnnuler: (e: AgendaEvent) => void;
  onModifier: (e: AgendaEvent) => void;
  onNavigateToAnimal: (id: string | number | null | undefined) => void;
  onToggleTask: (t: Task) => void;
  uid: string;
  onUpdated: () => void;
}) {
  const WEEKDAYS = ['L', 'M', 'M', 'J', 'V', 'S', 'D'];
  const monthName = new Date(year, month, 1).toLocaleDateString('fr-FR', { month: 'long', year: 'numeric' });
  const totalDays = daysInMonth(year, month);
  const offset    = firstWeekday(year, month);
  const today     = new Date();
  const cells: (number | null)[] = [...Array(offset).fill(null), ...Array.from({ length: totalDays }, (_, i) => i + 1)];
  while (cells.length % 7 !== 0) cells.push(null);

  const dayEvts   = selectedDay ? eventsForDay(selectedDay) : [];
  const dayTasks  = selectedDay ? tasksForDay(selectedDay) : [];

  return (
    <div className="space-y-4">
      <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-4">
        <div className="flex items-center justify-between mb-4">
          <button onClick={onPrev} className="p-2 rounded-lg hover:bg-gray-100 transition-colors text-[#0C5C6C]">‹</button>
          <span className="font-bold text-base capitalize" style={{ fontFamily: 'Galey, sans-serif', color: '#1E2025' }}>
            {monthName}
          </span>
          <button onClick={onNext} className="p-2 rounded-lg hover:bg-gray-100 transition-colors text-[#0C5C6C]">›</button>
        </div>
        <div className="grid grid-cols-7 mb-1">
          {WEEKDAYS.map((d, i) => (
            <div key={i} className="text-center text-xs font-semibold text-gray-400 py-1">{d}</div>
          ))}
        </div>
        <div className="grid grid-cols-7 gap-1">
          {cells.map((day, i) => {
            if (!day) return <div key={i} />;
            const evts  = eventsForDay(day);
            const dtasks = tasksForDay(day);
            const isT   = day === today.getDate() && month === today.getMonth() && year === today.getFullYear();
            const isSel = day === selectedDay;
            return (
              <button key={i} onClick={() => onSelectDay(day)}
                className="aspect-square rounded-xl flex flex-col items-center justify-center gap-0.5 transition-colors"
                style={{
                  background: isSel ? '#0C5C6C' : isT ? '#E0F2FE' : 'white',
                  border: isT && !isSel ? '1.5px solid #0C5C6C' : '1.5px solid transparent',
                }}>
                <span className="text-sm font-bold" style={{ color: isSel ? 'white' : '#1E2025' }}>{day}</span>
                {(evts.length > 0 || dtasks.length > 0) && (
                  <div className="flex gap-0.5">
                    {evts.slice(0, 2).map((e, j) => (
                      <div key={j} className="w-1.5 h-1.5 rounded-full"
                        style={{ background: isSel ? 'rgba(255,255,255,0.7)' : colorFor(e) }} />
                    ))}
                    {dtasks.length > 0 && (
                      <div className="w-1.5 h-1.5 rounded-full"
                        style={{ background: isSel ? 'rgba(255,255,255,0.7)' : '#6E9E57' }} />
                    )}
                  </div>
                )}
              </button>
            );
          })}
        </div>
      </div>

      {selectedDay && (
        <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-4 space-y-3">
          <p className="font-bold text-sm text-[#0C5C6C] mb-1 capitalize" style={{ fontFamily: 'Galey, sans-serif' }}>
            {new Date(year, month, selectedDay).toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' })}
          </p>

          {/* Tâches du jour */}
          {dayTasks.length > 0 && (
            <DayTasksSection tasks={dayTasks} uid={uid} onToggle={onToggleTask} onUpdated={onUpdated} />
          )}

          {/* Événements du jour */}
          {dayEvts.length === 0 && dayTasks.length === 0 ? (
            <p className="text-gray-400 text-sm text-center py-4" style={{ fontFamily: 'Galey, sans-serif' }}>Aucun événement ni tâche</p>
          ) : dayEvts.length === 0 ? null : (
            <div className="space-y-2">
              {dayEvts.map(e => <EventCard key={e.id} event={e} onDelete={onDelete} onAnnuler={onAnnuler} onModifier={onModifier} onNavigateToAnimal={onNavigateToAnimal} viewerUid={uid} />)}
            </div>
          )}
        </div>
      )}
    </div>
  );
}

// ── ListView ───────────────────────────────────────────────────────────────────

function ListView({ groups, keys, onDelete, onAnnuler, onModifier, onNavigateToAnimal, viewerUid = '' }: {
  groups: Record<string, AgendaEvent[]>; keys: string[];
  onDelete: (id: number) => void;
  onAnnuler: (e: AgendaEvent) => void;
  onModifier: (e: AgendaEvent) => void;
  onNavigateToAnimal: (id: string | number | null | undefined) => void;
  viewerUid?: string;
}) {
  if (keys.length === 0) return (
    <div className="text-center py-20">
      <p className="text-4xl mb-3">📅</p>
      <p className="text-gray-400 text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>Aucun événement à venir</p>
    </div>
  );

  return (
    <div className="space-y-4">
      {keys.map(key => {
        const evts = groups[key];
        const d    = new Date(key + 'T12:00:00');
        const label = isToday(key + 'T12:00:00')
          ? "Aujourd'hui"
          : d.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });
        return (
          <div key={key}>
            <p className="text-xs font-bold text-gray-500 mb-2 uppercase tracking-wide" style={{ fontFamily: 'Galey, sans-serif' }}>
              {label}
            </p>
            <div className="space-y-2">
              {evts.map(e => <EventCard key={e.id} event={e} onDelete={onDelete} onAnnuler={onAnnuler} onModifier={onModifier} onNavigateToAnimal={onNavigateToAnimal} viewerUid={viewerUid} />)}
            </div>
          </div>
        );
      })}
    </div>
  );
}

// ── RdvDetails : fiche animal + maître (ou pro) + lieu de récupération ─────────

function RdvDetails({ rdv, viewerUid, onNavigateToAnimal }: {
  rdv: RdvInfo;
  viewerUid: string;
  onNavigateToAnimal: (id: string | number | null | undefined) => void;
}) {
  const iAmPro = viewerUid !== '' && viewerUid === rdv.pro_uid;
  const [animal, setAnimal] = useState<{ nom: string; photo_url: string | null } | null>(
    rdv.animal_id == null && rdv.animal_nom_manuel ? { nom: rdv.animal_nom_manuel, photo_url: null } : null,
  );
  const [otherName, setOtherName] = useState('');
  const [otherTel, setOtherTel] = useState('');

  useEffect(() => {
    let alive = true;
    // Animal (fiche liée uniquement ; le nom manuel est déjà en état initial)
    if (rdv.animal_id != null) {
      supabase.from('animaux').select('nom, photo_url').eq('id', String(rdv.animal_id)).maybeSingle()
        .then(({ data }) => { if (alive && data) setAnimal(data as { nom: string; photo_url: string | null }); });
    }
    // Autre partie : le maître (si je suis le pro) ou le pro (si je suis le client)
    async function loadOther() {
      if (iAmPro) {
        if (rdv.client_profile_id) {
          const { data } = await supabase.from('user_profiles_complet')
            .select('nom, firstname, lastname, telephone').eq('id', rdv.client_profile_id).maybeSingle();
          if (data) return { name: (data.nom || [data.firstname, data.lastname].filter(Boolean).join(' ')).trim(), tel: data.telephone || '' };
        }
        if (rdv.client_uid) {
          const { data } = await supabase.from('user_profiles_complet')
            .select('nom, firstname, lastname, telephone').eq('uid', rdv.client_uid).eq('is_main', true).maybeSingle();
          if (data) return { name: (data.nom || [data.firstname, data.lastname].filter(Boolean).join(' ')).trim(), tel: data.telephone || '' };
        }
        return { name: (rdv.client_nom_manuel || '').trim(), tel: (rdv.client_telephone_manuel || '').trim() };
      }
      if (rdv.pro_profile_id) {
        const { data } = await supabase.from('user_profiles_complet')
          .select('nom, firstname, lastname, telephone').eq('id', rdv.pro_profile_id).maybeSingle();
        if (data) return { name: (data.nom || [data.firstname, data.lastname].filter(Boolean).join(' ')).trim(), tel: data.telephone || '' };
      }
      const { data } = await supabase.from('user_profiles_complet')
        .select('nom, firstname, lastname, telephone').eq('uid', rdv.pro_uid).eq('is_main', true).maybeSingle();
      if (data) return { name: (data.nom || [data.firstname, data.lastname].filter(Boolean).join(' ')).trim(), tel: data.telephone || '' };
      return { name: '', tel: '' };
    }
    loadOther().then(r => { if (alive) { setOtherName(r.name); setOtherTel(r.tel); } });
    return () => { alive = false; };
  }, [rdv, iAmPro]);

  const lieuRecup = rdv.lieu || rdv.adresse_depart || '';

  return (
    <div className="space-y-2 pt-1">
      {/* Fiche de l'animal : vue pro seulement (le client a la sienne). */}
      {animal && iAmPro && (
        <button onClick={() => onNavigateToAnimal(rdv.animal_id)}
          className="w-full flex items-center gap-3 rounded-lg border border-gray-100 hover:border-[#0C5C6C]/40 px-3 py-2 transition-colors text-left">
          {animal.photo_url
            ? (
              /* eslint-disable-next-line @next/next/no-img-element */
              <img src={animal.photo_url} alt={animal.nom} className="w-9 h-9 rounded-full object-cover flex-shrink-0" />
            )
            : <span className="w-9 h-9 rounded-full bg-[#0C5C6C]/10 flex items-center justify-center flex-shrink-0">🐾</span>}
          <div className="flex-1 min-w-0">
            <p className="text-xs font-bold text-[#1E2025] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>{animal.nom}</p>
            <p className="text-[10px] text-gray-400">Voir la fiche de l&apos;animal →</p>
          </div>
        </button>
      )}

      {otherName && (
        <div className="flex items-center gap-2 text-xs text-gray-600">
          <span className="text-gray-400">{iAmPro ? '👤 Maître :' : '💼 Professionnel :'}</span>
          <span className="font-medium">{otherName}</span>
          {otherTel && (
            <a href={`tel:${otherTel}`} className="ml-auto text-[#0C5C6C] font-semibold">📞 {otherTel}</a>
          )}
        </div>
      )}

      {rdv.notes_client && (
        <p className="text-xs text-gray-500"><span className="text-gray-400">Note du client : </span>{rdv.notes_client}</p>
      )}

      {lieuRecup && (
        <p className="text-xs text-gray-600">
          <span className="text-gray-400">{iAmPro ? '📍 Lieu de récupération : ' : '📍 Lieu du RDV : '}</span>
          {lieuRecup}
        </p>
      )}
    </div>
  );
}

// ── EventCard ─────────────────────────────────────────────────────────────────

function EventCard({ event: e, onDelete, onAnnuler, onModifier, onNavigateToAnimal, viewerUid = '' }: {
  event: AgendaEvent;
  onDelete: (id: number) => void;
  onAnnuler: (e: AgendaEvent) => void;
  onModifier: (e: AgendaEvent) => void;
  onNavigateToAnimal: (id: string | number | null | undefined) => void;
  viewerUid?: string;
}) {
  const color  = colorFor(e);
  const isRdv  = !!e.rdv_id;
  const hasRdvInfo = !!e.rdv;
  const [openDetails, setOpenDetails] = useState(false);
  // Le client peut annuler/modifier tant qu'on est à plus de `limite` heures
  // du RDV (limite 0 = toujours possible, choisi par le pro).
  const annulLimiteH = Number(e.rdv?.annulation_limite_h) || 0;
  const plus24h = isRdv && (annulLimiteH <= 0
    || new Date(e.date_debut).getTime() - Date.now() > annulLimiteH * 3600 * 1000);
  const animalId = e.animal_id ?? e.rdv?.animal_id;
  // Repli sur les colonnes brutes de agenda_events (e.lieu/lieu_lat/lieu_lng)
  // pour un événement sans `rdv` associé — cours collectif notamment, cf.
  // _syncAgendaForParticipant (app) qui y écrit désormais le lieu du cours.
  const lieu = e.rdv?.lieu ?? e.lieu;
  const lieuLat = e.rdv?.lieu_lat ?? e.lieu_lat;
  const lieuLng = e.rdv?.lieu_lng ?? e.lieu_lng;
  const itineraireHref = lieuLat != null && lieuLng != null
    ? `https://www.google.com/maps/dir/?api=1&destination=${lieuLat},${lieuLng}`
    : lieu
      ? `https://www.google.com/maps/dir/?api=1&destination=${encodeURIComponent(lieu)}`
      : null;

  return (
    <div className="bg-white rounded-xl border border-gray-100 px-4 py-3 space-y-2"
      style={{ borderLeft: `4px solid ${color}` }}>
      <div className="flex items-center gap-3">
        <span className="text-xl flex-shrink-0">{TYPE_ICON[e.type] ?? '📅'}</span>
        <div className="flex-1 min-w-0">
          <p className="font-bold text-sm text-[#1E2025] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>{e.titre}</p>
          <p className="text-xs text-gray-400">{fmtTimeRange(e.date_debut, e.duree_minutes ?? e.rdv?.duree_minutes)} · {TYPE_LABEL[e.type] ?? e.type}</p>
          {e.notes && <p className={`text-xs text-gray-400 ${/^(Intervention|Récupérer)/.test(e.titre ?? '') ? 'whitespace-pre-line' : 'truncate'}`}>{e.notes}</p>}
          {lieu && <p className="text-xs text-gray-400 truncate">📍 {lieu}</p>}
        </div>
        {!isRdv && !hasRdvInfo && (
          <button onClick={() => onDelete(e.id)} className="text-gray-300 hover:text-red-400 transition-colors text-lg flex-shrink-0">×</button>
        )}
      </div>

      {itineraireHref && (
        <a href={itineraireHref} target="_blank" rel="noopener noreferrer"
          className="block w-full text-center text-xs font-semibold py-1.5 rounded-lg border border-[#0C5C6C]/20 hover:border-[#0C5C6C] text-[#0C5C6C] transition-colors"
          style={{ fontFamily: 'Galey, sans-serif' }}>
          🧭 Itinéraire
        </a>
      )}

      {animalId && !hasRdvInfo && (
        <button onClick={() => onNavigateToAnimal(animalId)}
          className="w-full text-xs font-semibold py-1.5 rounded-lg border border-[#0C5C6C]/20 hover:border-[#0C5C6C] text-[#0C5C6C] transition-colors"
          style={{ fontFamily: 'Galey, sans-serif' }}>
          🐾 Ouvrir la fiche animal
        </button>
      )}

      {hasRdvInfo && (
        <>
          <button onClick={() => setOpenDetails(v => !v)}
            className="w-full text-xs font-semibold py-1.5 rounded-lg border border-gray-100 hover:border-gray-300 text-gray-500 transition-colors"
            style={{ fontFamily: 'Galey, sans-serif' }}>
            {openDetails ? 'Masquer les détails ▴' : 'Détails du rendez-vous ▾'}
          </button>
          {openDetails && e.rdv && (
            <RdvDetails rdv={e.rdv} viewerUid={viewerUid} onNavigateToAnimal={onNavigateToAnimal} />
          )}
          {/* Client : moyens de paiement du pro (+ RIB s'il accepte le virement). */}
          {openDetails && e.rdv && viewerUid !== e.rdv.pro_uid && e.rdv.statut !== 'annule' && (
            <MoyensPaiementDuPro proProfileId={e.rdv.pro_profile_id} />
          )}
        </>
      )}

      {isRdv && plus24h && (
        <div className="flex gap-2">
          <button onClick={() => onModifier(e)}
            className="flex-1 text-xs font-semibold py-1.5 rounded-lg border border-[#0C5C6C]/20 hover:border-[#0C5C6C] text-[#0C5C6C] transition-colors"
            style={{ fontFamily: 'Galey, sans-serif' }}>
            ✏️ Modifier
          </button>
          <button onClick={() => onAnnuler(e)}
            className="flex-1 text-xs font-semibold py-1.5 rounded-lg border border-red-100 hover:border-red-300 text-red-500 transition-colors"
            style={{ fontFamily: 'Galey, sans-serif' }}>
            Annuler
          </button>
        </div>
      )}
      {isRdv && !plus24h && (
        <p className="text-[10px] text-gray-400 flex items-center gap-1">
          <span>🔒</span> Annulation impossible moins de {annulLimiteH}h avant — contactez le professionnel
        </p>
      )}
    </div>
  );
}

// ── DayView ───────────────────────────────────────────────────────────────────

const TIMELINE_START = 7;
const TIMELINE_END   = 20;
const TIMELINE_PX    = 780; // height of the full grid in px
const TOTAL_MIN      = (TIMELINE_END - TIMELINE_START) * 60;

function minutesFromTop(iso: string): number {
  const d = new Date(iso);
  return (d.getHours() - TIMELINE_START) * 60 + d.getMinutes();
}

function DayView({ date, events, tasks, onNavigate, onDelete, onAnnuler, onModifier, onNavigateToAnimal, onToggleTask, uid, onUpdated, isGarde = false, proProfileId = null }: {
  date: Date;
  events: AgendaEvent[];
  tasks: Task[];
  onNavigate: (dir: 'prev' | 'next') => void;
  onDelete: (id: number) => void;
  onAnnuler: (e: AgendaEvent) => void;
  onModifier: (e: AgendaEvent) => void;
  onNavigateToAnimal: (id: string | number | null | undefined) => void;
  onToggleTask: (t: Task) => void;
  uid: string;
  onUpdated: () => void;
  isGarde?: boolean;
  proProfileId?: string | null;
}) {
  const HOURS = Array.from({ length: TIMELINE_END - TIMELINE_START + 1 }, (_, i) => i + TIMELINE_START);
  const today = new Date();
  const isToday = date.toDateString() === today.toDateString();

  // Garde à domicile — occupation du jour affiché « 🏠 N/Cap places ce
  // jour-là ». Capacité = creneaux_pro.capacite (défaut 1) ; occupation =
  // gardes-journée confirmées/demandées ce jour, déjà dans `events`. Vue
  // groupée par séjour (arrivée/départ) : voir Registre visites, réservé
  // à la garde — cette page reste générique à tous les métiers.
  const [gardeCap, setGardeCap] = useState(1);
  useEffect(() => {
    if (!isGarde) return;
    let alive = true;
    const dateStr = `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
    let q = supabase.from('creneaux_pro').select('capacite').eq('pro_uid', uid).eq('statut', 'disponible').eq('date', dateStr);
    if (proProfileId) q = q.eq('pro_profile_id', proProfileId) as typeof q;
    q.then(({ data }) => {
      if (!alive) return;
      const max = (data ?? []).reduce((m, r) => Math.max(m, (r as { capacite: number | null }).capacite ?? 1), 1);
      setGardeCap(max);
    });
    return () => { alive = false; };
  }, [isGarde, uid, proProfileId, date]);

  const estGardeJournee = (motif?: string | null) => {
    const m = (motif ?? '').toLowerCase();
    return m.includes('garde') && (m.includes('journ'));
  };
  const gardeOccupees = isGarde
    ? events.filter(e => estGardeJournee(e.rdv?.motif) && (e.rdv?.statut === 'confirme' || e.rdv?.statut === 'demande')).length
    : 0;

  return (
    <div className="space-y-4">
      {/* Navigation jour */}
      <div className="bg-white rounded-2xl shadow-sm border border-gray-100 px-4 py-3">
        <div className="flex items-center justify-between">
          <button onClick={() => onNavigate('prev')} className="p-2 rounded-lg hover:bg-gray-100 transition-colors text-[#0C5C6C] text-xl font-light">‹</button>
          <div className="text-center">
            <span className="font-bold text-sm capitalize" style={{ fontFamily: 'Galey, sans-serif', color: '#1E2025' }}>
              {date.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' })}
            </span>
            {isToday && (
              <span className="ml-2 text-[10px] font-bold bg-[#0C5C6C] text-white px-2 py-0.5 rounded-full">Aujourd&apos;hui</span>
            )}
          </div>
          <button onClick={() => onNavigate('next')} className="p-2 rounded-lg hover:bg-gray-100 transition-colors text-[#0C5C6C] text-xl font-light">›</button>
        </div>
      </div>

      {/* Tâches du jour */}
      {tasks.length > 0 && (
        <DayTasksSection tasks={tasks} uid={uid} onToggle={onToggleTask} onUpdated={onUpdated} />
      )}

      {/* Timeline */}
      <div className="bg-white rounded-2xl shadow-sm border border-gray-100 overflow-hidden">
        {events.length === 0 && (
          <p className="text-center text-gray-400 text-sm py-8" style={{ fontFamily: 'Galey, sans-serif' }}>
            Aucun événement ce jour
          </p>
        )}
        <div className="relative select-none" style={{ height: TIMELINE_PX }}>
          {/* Hour grid lines */}
          {HOURS.map(h => (
            <div key={h} className="absolute left-0 right-0 flex items-start pointer-events-none"
              style={{ top: `${((h - TIMELINE_START) / (TIMELINE_END - TIMELINE_START)) * 100}%` }}>
              <span className="text-[10px] text-gray-400 w-12 pl-2 flex-shrink-0" style={{ marginTop: -8 }}>{String(h).padStart(2, '0')}:00</span>
              <div className="flex-1 border-t border-gray-100 mt-0" />
            </div>
          ))}

          {/* Events */}
          {events.map(e => {
            const mins = minutesFromTop(e.date_debut);
            const dur = e.duree_minutes ?? e.rdv?.duree_minutes ?? 30;
            const topPct = Math.max(0, mins) / TOTAL_MIN * 100;
            const heightPct = Math.max(0.5, dur / TOTAL_MIN * 100);
            const color = colorFor(e);
            const animalId = e.animal_id ?? e.rdv?.animal_id;
            const isRdv = !!e.rdv_id;
            const statut = e.rdv?.statut ?? '';
            return (
              <div key={e.id}
                onClick={() => animalId ? onNavigateToAnimal(animalId) : undefined}
                className="absolute rounded-xl px-2.5 py-1.5 overflow-hidden shadow-sm transition-shadow hover:shadow-md"
                style={{
                  left: 52, right: 8,
                  top: `${topPct}%`,
                  height: `max(44px, ${heightPct}%)`,
                  background: `${color}18`,
                  borderLeft: `3px solid ${color}`,
                  cursor: animalId ? 'pointer' : 'default',
                }}>
                <div className="flex items-start justify-between gap-1">
                  <div className="min-w-0">
                    <p className="text-xs font-bold truncate leading-tight" style={{ color, fontFamily: 'Galey, sans-serif' }}>
                      {TYPE_ICON[e.type] ?? '📅'} {e.titre}
                    </p>
                    <p className="text-[10px] text-gray-500 leading-tight">
                      {fmtTimeRange(e.date_debut, dur)}
                    </p>
                    {e.rdv?.motif && <p className="text-[10px] text-gray-400 truncate leading-tight">{e.rdv.motif}</p>}
                    {isGarde && estGardeJournee(e.rdv?.motif) && (
                      <p className="text-[10px] font-bold truncate leading-tight" style={{ color: '#0C5C6C' }}>
                        🏠 {gardeOccupees}/{gardeCap} place{gardeCap > 1 ? 's' : ''} ce jour-là
                      </p>
                    )}
                  </div>
                  {isRdv && statut && (
                    <span className="text-[9px] font-bold flex-shrink-0 px-1.5 py-0.5 rounded-full"
                      style={{
                        background: statut === 'confirme' ? '#dcfce7' : statut === 'annule' ? '#fee2e2' : '#fef9c3',
                        color: statut === 'confirme' ? '#16a34a' : statut === 'annule' ? '#dc2626' : '#ca8a04',
                      }}>
                      {statut === 'confirme' ? '✓' : statut === 'annule' ? '✗' : '⏳'}
                    </span>
                  )}
                </div>
                {animalId && (
                  <p className="text-[9px] text-gray-400 mt-0.5">Tap → fiche animal</p>
                )}
              </div>
            );
          })}
        </div>
      </div>
    </div>
  );
}

// ── WeekView ──────────────────────────────────────────────────────────────────
// Grille 7 colonnes (jours) × heures — pendant de DayView (même constantes de
// timeline) affichant toute la semaine d'un coup, façon Google Agenda.

function mondayOf(d: Date): Date {
  const day = d.getDay(); // 0 = dimanche
  const diff = day === 0 ? -6 : 1 - day;
  const m = new Date(d);
  m.setDate(d.getDate() + diff);
  m.setHours(0, 0, 0, 0);
  return m;
}

const WEEK_DAY_ABBR = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];

function WeekView({ date, eventsForDate, onNavigate, onSelectDay, onNavigateToAnimal }: {
  date: Date;
  eventsForDate: (d: Date) => AgendaEvent[];
  onNavigate: (dir: 'prev' | 'next') => void;
  onSelectDay: (d: Date) => void;
  onNavigateToAnimal: (id: string | number | null | undefined) => void;
}) {
  const HOURS = Array.from({ length: TIMELINE_END - TIMELINE_START + 1 }, (_, i) => i + TIMELINE_START);
  const monday = mondayOf(date);
  const days = Array.from({ length: 7 }, (_, i) => { const d = new Date(monday); d.setDate(monday.getDate() + i); return d; });
  const sunday = days[6];
  const today = new Date();
  const sameMonth = monday.getMonth() === sunday.getMonth();
  const label = sameMonth
    ? `Semaine du ${monday.getDate()} au ${sunday.toLocaleDateString('fr-FR', { day: 'numeric', month: 'long' })}`
    : `Semaine du ${monday.toLocaleDateString('fr-FR', { day: 'numeric', month: 'short' })} au ${sunday.toLocaleDateString('fr-FR', { day: 'numeric', month: 'short' })}`;

  return (
    <div className="space-y-4">
      {/* Navigation semaine */}
      <div className="bg-white rounded-2xl shadow-sm border border-gray-100 px-4 py-3">
        <div className="flex items-center justify-between">
          <button onClick={() => onNavigate('prev')} className="p-2 rounded-lg hover:bg-gray-100 transition-colors text-[#0C5C6C] text-xl font-light">‹</button>
          <span className="font-bold text-sm capitalize" style={{ fontFamily: 'Galey, sans-serif', color: '#1E2025' }}>{label}</span>
          <button onClick={() => onNavigate('next')} className="p-2 rounded-lg hover:bg-gray-100 transition-colors text-[#0C5C6C] text-xl font-light">›</button>
        </div>
      </div>

      <div className="bg-white rounded-2xl shadow-sm border border-gray-100 overflow-hidden">
        <div className="overflow-x-auto">
          <div className="flex" style={{ minWidth: 60 + 7 * 108 }}>
            {/* Colonne des heures — partagée par tous les jours */}
            <div className="flex-shrink-0" style={{ width: 44 }}>
              <div style={{ height: 40 }} />
              <div className="relative" style={{ height: TIMELINE_PX }}>
                {HOURS.map(h => (
                  <span key={h} className="absolute text-[10px] text-gray-400"
                    style={{ top: `calc(${((h - TIMELINE_START) / (TIMELINE_END - TIMELINE_START)) * 100}% - 7px)`, right: 6 }}>
                    {String(h).padStart(2, '0')}h
                  </span>
                ))}
              </div>
            </div>

            {days.map((day, i) => {
              const isToday = day.toDateString() === today.toDateString();
              const isSelected = day.toDateString() === date.toDateString();
              const evts = eventsForDate(day);
              return (
                <div key={i} className="flex-shrink-0 border-l border-gray-50" style={{ width: 108 }}>
                  <button onClick={() => onSelectDay(day)}
                    className="w-full flex flex-col items-center justify-center rounded-xl mx-0.5 transition-colors"
                    style={{ height: 36, marginTop: 2, background: isSelected ? '#0C5C6C' : isToday ? '#0C5C6C1a' : 'transparent' }}>
                    <span className="text-[10px] font-semibold" style={{ color: isSelected ? 'rgba(255,255,255,0.7)' : '#9CA3AF' }}>{WEEK_DAY_ABBR[i]}</span>
                    <span className="text-sm font-bold" style={{ color: isSelected ? 'white' : '#1E2025' }}>{day.getDate()}</span>
                  </button>
                  <div className="relative mx-0.5 border border-gray-100 rounded-lg" style={{ height: TIMELINE_PX }}>
                    {HOURS.map(h => (
                      <div key={h} className="absolute left-0 right-0 border-t border-gray-50"
                        style={{ top: `${((h - TIMELINE_START) / (TIMELINE_END - TIMELINE_START)) * 100}%` }} />
                    ))}
                    {isToday && today.getHours() >= TIMELINE_START && today.getHours() < TIMELINE_END && (
                      <div className="absolute left-0 right-0 border-t border-red-400"
                        style={{ top: `${(minutesFromTop(today.toISOString()) / TOTAL_MIN) * 100}%` }} />
                    )}
                    {evts.map(e => {
                      const mins = minutesFromTop(e.date_debut);
                      const dur = e.duree_minutes ?? e.rdv?.duree_minutes ?? 30;
                      const topPct = Math.max(0, mins) / TOTAL_MIN * 100;
                      const heightPct = Math.max(0.5, dur / TOTAL_MIN * 100);
                      // Hauteur réelle approx. (TIMELINE_PX = hauteur totale de la
                      // grille) — sous ~26px, le titre + l'heure ne tiennent pas
                      // tous les deux : on garde l'heure (l'info la plus utile
                      // d'un coup d'œil) et on masque le titre plutôt que de
                      // laisser l'heure coupée par overflow-hidden.
                      const approxPx = Math.max(16, (heightPct / 100) * TIMELINE_PX);
                      const color = colorFor(e);
                      const animalId = e.animal_id ?? e.rdv?.animal_id;
                      const statut = e.rdv?.statut ?? '';
                      const isTermine = statut === 'termine' || statut === 'annule';
                      const textColor = isTermine ? '#9CA3AF' : 'white';
                      return (
                        <div key={e.id}
                          onClick={() => animalId ? onNavigateToAnimal(animalId) : undefined}
                          className="absolute rounded-md px-1 py-0.5 overflow-hidden"
                          style={{
                            left: 2, right: 2,
                            top: `${topPct}%`,
                            height: `max(16px, ${heightPct}%)`,
                            background: isTermine ? '#f3f4f6' : color,
                            cursor: animalId ? 'pointer' : 'default',
                          }}>
                          {approxPx < 26 ? (
                            <p className="text-[8px] font-bold truncate leading-tight" style={{ color: textColor, fontFamily: 'Galey, sans-serif' }}>
                              {fmtTimeRange(e.date_debut, dur)}
                            </p>
                          ) : (
                            <>
                              <p className="text-[8.5px] font-bold truncate leading-tight" style={{ color: textColor, fontFamily: 'Galey, sans-serif' }}>
                                {e.titre}
                              </p>
                              <p className="text-[8px] truncate leading-tight" style={{ color: isTermine ? '#9CA3AF' : 'rgba(255,255,255,0.75)' }}>
                                {fmtTimeRange(e.date_debut, dur)}
                              </p>
                            </>
                          )}
                        </div>
                      );
                    })}
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      </div>
    </div>
  );
}

// ── AddModal ──────────────────────────────────────────────────────────────────

function AddModal({ uid, profileId, source, types, onClose, onSaved }: { uid: string; profileId: string; source: string; types: string[]; onClose: () => void; onSaved: () => void }) {
  const [titre, setTitre]   = useState('');
  // Animaux concernés (présents seulement), recherche par nom.
  const [animaux, setAnimaux] = useState<AnimalElevage[] | null>(null);
  const [choisis, setChoisis] = useState<string[]>([]);
  const [recherche, setRecherche] = useState('');
  useEffect(() => { animauxPourAgenda(source, profileId, uid).then(setAnimaux).catch(() => setAnimaux([])); }, [source, profileId, uid]);
  const visibles = (animaux ?? []).filter(a => a.nom.toLowerCase().includes(recherche.trim().toLowerCase()));
  const nomsChoisis = (animaux ?? []).filter(a => choisis.includes(a.id)).map(a => a.nom);
  const [type, setType]     = useState('autre');
  const [date, setDate]     = useState(() => new Date().toISOString().slice(0, 16));
  const [notes, setNotes]   = useState('');
  const [saving, setSaving] = useState(false);

  async function save() {
    if (!titre.trim()) return;
    setSaving(true);
    // Animaux : nommés dans le titre (visibles partout), animal_id = le premier,
    // animaux_ids = la liste (migration_agenda_events_animaux).
    const t = titre.trim();
    const titreFinal = nomsChoisis.length && !nomsChoisis.every(n => t.includes(n)) ? `${t} — ${nomsChoisis.join(', ')}` : t;
    await supabase.from('agenda_events').insert({
      uid,
      titre: titreFinal,
      type,
      date_debut: new Date(date).toISOString(),
      notes: notes.trim() || null,
      pro_profile_id: profileId || null,
      ...(choisis.length ? { animal_id: choisis[0] } : {}),
      ...(choisis.length > 1 ? { animaux_ids: choisis } : {}),
    });
    setSaving(false);
    onSaved();
  }

  return (
    <div className="fixed inset-0 bg-black/40 z-50 flex items-end md:items-center justify-center p-4">
      <div className="bg-white rounded-2xl w-full max-w-md p-6 space-y-4">
        <div className="flex items-center justify-between">
          <h2 className="font-bold text-base text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>Nouvel événement</h2>
          <button onClick={onClose} className="text-gray-400 hover:text-gray-600 text-xl">×</button>
        </div>
        <input
          value={titre} onChange={e => setTitre(e.target.value)}
          placeholder="Titre *"
          className="w-full px-4 py-2.5 rounded-xl bg-gray-50 border border-gray-100 text-sm outline-none focus:border-[#0C5C6C]"
          style={{ fontFamily: 'Galey, sans-serif' }}
        />
        <div className="flex flex-wrap gap-2">
          {types.map(t => (
            <button key={t} onClick={() => setType(t)}
              className="px-3 py-1.5 rounded-full text-xs font-semibold transition-colors"
              style={{
                background: type === t ? TYPE_COLOR[t] : `${TYPE_COLOR[t]}18`,
                color: type === t ? 'white' : TYPE_COLOR[t],
                fontFamily: 'Galey, sans-serif',
              }}>
              {TYPE_ICON[t]} {TYPE_LABEL[t]}
            </button>
          ))}
        </div>
        <input
          type="datetime-local" value={date} onChange={e => setDate(e.target.value)}
          className="w-full px-4 py-2.5 rounded-xl bg-gray-50 border border-gray-100 text-sm outline-none focus:border-[#0C5C6C]"
          style={{ fontFamily: 'Galey, sans-serif' }}
        />
        {animaux && animaux.length > 0 && (
          <div>
            <p className="text-xs font-bold text-[#0C5C6C] mb-1" style={{ fontFamily: 'Galey, sans-serif' }}>
              Animaux concernés (facultatif){choisis.length ? ` — ${choisis.length} choisi${choisis.length > 1 ? 's' : ''}` : ''}
            </p>
            <input value={recherche} onChange={e => setRecherche(e.target.value)} placeholder="Rechercher par nom…"
              className="w-full px-3 py-2 rounded-xl bg-gray-50 border border-gray-100 text-sm outline-none focus:border-[#0C5C6C] mb-1.5" />
            <div className="max-h-40 overflow-y-auto border border-gray-100 rounded-xl divide-y divide-gray-50">
              {visibles.length === 0 ? <p className="text-xs text-gray-400 p-3">Aucun animal</p> : visibles.map(a => (
                <label key={a.id} className="flex items-center gap-2 px-3 py-1.5 text-sm cursor-pointer hover:bg-gray-50">
                  <input type="checkbox" checked={choisis.includes(a.id)}
                    onChange={e => setChoisis(c => e.target.checked ? [...c, a.id] : c.filter(x => x !== a.id))} />
                  <span className="flex-1">{a.nom}</span>
                  {a.espece && <span className="text-xs text-gray-400">{a.espece}</span>}
                </label>
              ))}
            </div>
          </div>
        )}
        <textarea
          value={notes} onChange={e => setNotes(e.target.value)}
          placeholder="Notes (optionnel)"
          rows={2}
          className="w-full px-4 py-2.5 rounded-xl bg-gray-50 border border-gray-100 text-sm outline-none focus:border-[#0C5C6C] resize-none"
          style={{ fontFamily: 'Galey, sans-serif' }}
        />
        <button onClick={save} disabled={saving || !titre.trim()}
          className="w-full py-3 rounded-xl text-white font-bold text-sm transition-opacity disabled:opacity-50"
          style={{ background: '#0C5C6C', fontFamily: 'Galey, sans-serif' }}>
          {saving ? 'Enregistrement…' : 'Enregistrer'}
        </button>
      </div>
    </div>
  );
}
