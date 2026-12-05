'use client';
// Accueil pension : poste de pilotage du jour. Données réelles et modules
// EXISTANTS uniquement : séjours (pension_entrees), hébergements
// (enclos_chenil), tâches (taches_elevage, profil_source 'pension'), journal
// (pension_updates). Miroir appli : lib/pages/pro/pension_dashboard.dart.
import { useActualisationAuto } from '@/hooks/useActualisationAuto';
import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { supabase } from '@/lib/supabase';
import { apiFetch } from '@/lib/api-fetch';
import { useAuth } from '@/lib/auth-context';
import { useActiveProfile } from '@/hooks/useActiveProfile';
import ArriveeDepartModal, { type SejourPension } from '@/components/pension/ArriveeDepartModal';
import AccepterSejourModal from '@/components/pension/AccepterSejourModal';
import FinalisationSejourModal from '@/components/pension/FinalisationSejourModal';
import TachesPensionJour from '@/components/pension/TachesPensionJour';
import { Kpi, Section, EnteteAccueil, Tuile, Icone } from '@/components/dashboard/kit';

const TEAL = '#0C5C6C';
const VERT = '#2E7D5E';
const AMBRE = '#D97706';
const ROUGE = '#B3261E';
const VIOLET = '#7B5EA7';

interface Sejour extends SejourPension {
  date_entree: string; date_sortie_prevue: string | null; statut: string; pro_profile_id?: string | null;
  arrivee_reelle_le?: string | null;
}
interface Demande { id: string; type_demande?: string | null; prolonge_demande_id?: string | null; client_uid?: string | null; client_profile_id?: string | null; animal_id: string; animal_nom: string | null; espece?: string | null; heure_arrivee?: string | null; heure_depart?: string | null; nouveau_pensionnaire?: boolean | null; hebergement?: string | null; date_arrivee: string; date_depart: string; essai_date: string | null; message: string | null }
interface Logement { id: string; nom: string; capacite: number | null }
interface Tache { id: string; titre: string | null; date: string; animal_id: string | null; animal_nom: string | null }
interface Animal { id: string; nom: string | null; photo_url: string | null }
/** Visite de la pension demandée par un client (rdv, motif « Visite de la pension »). */
interface Visite { id: string; date_heure: string; statut: string; client: string; animal: string | null; premiere: boolean | null }

const iso = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const jm = (s?: string | null) => s ? new Date(s).toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' }) : '';

export default function PensionDashboard({ nom, avatar }: { nom: string; avatar: string | null }) {
  const { user } = useAuth();
  const uid = user?.uid ?? '';
  const pid = useActiveProfile();
  const [loading, setLoading] = useState(true);
  const [nbProtocoles, setNbProtocoles] = useState<number | null>(null);
  const [sejours, setSejours] = useState<Sejour[]>([]);
  const [logements, setLogements] = useState<Logement[]>([]);
  const [taches, setTaches] = useState<Tache[]>([]);
  const [incidents, setIncidents] = useState<{ id: string; note: string | null }[]>([]);
  const [animaux, setAnimaux] = useState<Record<string, Animal>>({});
  const [action, setAction] = useState<{ sejour: Sejour; mode: 'arrivee' | 'depart' } | null>(null);
  const [now, setNow] = useState(() => new Date());
  // Demandes de séjour des clients (à accepter / refuser).
  const [demandes, setDemandes] = useState<Demande[]>([]);
  // Demandes : séjours, essais (séjour avec date d'essai) et visites de la pension.
  const [visites, setVisites] = useState<Visite[]>([]);
  const [ongletDemandes, setOngletDemandes] = useState<'sejours' | 'essais' | 'prolongations' | 'visites' | null>(null);
  // Demande qui chevauche un autre séjour du même animal : id → texte (acceptation bloquée).
  const [conflits, setConflits] = useState<Record<string, string>>({});
  const [decision, setDecision] = useState('');
  // Acceptation : logement attribué à chaque animal (AccepterSejourModal).
  const [aAccepter, setAAccepter] = useState<Demande[] | null>(null);
  // Après l'arrivée / le départ : finalisation par étapes (contrat, facture).
  const [finalisation, setFinalisation] = useState<{ sejour: Sejour; mode: 'arrivee' | 'depart'; autres?: string[] } | null>(null);

  const charger = useCallback(async () => {
    if (!uid) return;
    const t = new Date();
    const jour = new Date(t.getFullYear(), t.getMonth(), t.getDate());
    let tq = supabase.from('taches_elevage').select('id, titre, date, animal_id, animal_nom').eq('profil_source', 'pension')
      .neq('statut', 'fait').lte('date', iso(jour));
    tq = pid ? tq.eq('eleveur_profile_id', pid) : tq.eq('uid_eleveur', uid);
    let dq = supabase.from('pension_demandes').select('*')
      .eq('pro_uid', uid).eq('statut', 'demande');
    if (pid) dq = dq.eq('pro_profile_id', pid);
    const dRes = await dq.order('date_arrivee');
    const dems = dRes.error ? [] : (dRes.data ?? []) as Demande[];
    setDemandes(dems);
    // Chevauchements : séjours en cours / à venir et autres demandes du même animal.
    try {
      const aVoir = dems.filter(d => d.type_demande !== 'prolongation');
      const aids = [...new Set(aVoir.map(d => d.animal_id))];
      const { data: es } = aids.length ? await supabase.from('pension_entrees').select('animal_id, animal_nom, date_entree, date_sortie_prevue, essai')
        .eq('pro_uid', uid).eq('statut', 'en_pension').in('animal_id', aids) : { data: [] };
      const entrees = ((es ?? []) as { animal_id: string; animal_nom: string | null; date_entree: string; date_sortie_prevue: string | null; essai?: boolean | null }[]).filter(e => e.essai !== true);
      const cf: Record<string, string> = {};
      for (const d of aVoir) {
        const autres = [
          ...entrees.filter(e => String(e.animal_id) === String(d.animal_id) && e.date_entree < d.date_depart && (!e.date_sortie_prevue || e.date_sortie_prevue > d.date_arrivee))
            .map(e => ({ du: e.date_entree, au: e.date_sortie_prevue })),
          ...dems.filter(x => x.id !== d.id && String(x.animal_id) === String(d.animal_id) && x.date_arrivee < d.date_depart && x.date_depart > d.date_arrivee
            && !(x.client_uid === d.client_uid && x.date_arrivee === d.date_arrivee && x.date_depart === d.date_depart))
            .map(x => ({ du: x.date_arrivee, au: x.date_depart })),
        ];
        if (autres.length) cf[d.id] = `${d.animal_nom ?? 'Cet animal'} : chevauche le séjour du ${jm(autres[0].du)}${autres[0].au ? ` au ${jm(autres[0].au)}` : ''}`;
      }
      setConflits(cf);
    } catch { setConflits({}); }
    // Visites de la pension : à confirmer, et confirmées à venir.
    try {
      let vq = supabase.from('rdv').select('id, date_heure, statut, client_uid, client_profile_id, client_nom_manuel, animal_id, animal_nom_manuel, premiere_visite')
        .eq('pro_uid', uid).ilike('motif', 'Visite de la pension%').in('statut', ['demande', 'confirme'])
        .gte('date_heure', new Date(Date.now() - 3600_000).toISOString());
      if (pid) vq = vq.eq('pro_profile_id', pid);
      const { data: vs } = await vq.order('date_heure').limit(30);
      const lignes = (vs ?? []) as { id: string; date_heure: string; statut: string; client_profile_id: string | null; client_nom_manuel: string | null; animal_id: string | null; animal_nom_manuel: string | null; premiere_visite?: boolean | null }[];
      const pids = [...new Set(lignes.map(v => v.client_profile_id).filter((x): x is string => !!x))];
      const aids = [...new Set(lignes.map(v => v.animal_id).filter((x): x is string => !!x))];
      const [{ data: ps }, { data: as }] = await Promise.all([
        pids.length ? supabase.from('user_profiles_complet').select('id, firstname, lastname, nom').in('id', pids) : Promise.resolve({ data: [] }),
        aids.length ? supabase.from('animaux').select('id, nom').in('id', aids) : Promise.resolve({ data: [] }),
      ]);
      const nomP = new Map(((ps ?? []) as { id: string; firstname?: string | null; lastname?: string | null; nom?: string | null }[])
        .map(p => [p.id, `${p.firstname ?? ''} ${p.lastname ?? ''}`.trim() || p.nom || 'Client']));
      const nomA = new Map(((as ?? []) as { id: string; nom: string | null }[]).map(a => [a.id, a.nom]));
      setVisites(lignes.map(v => ({
        id: v.id, date_heure: v.date_heure, statut: v.statut,
        client: (v.client_profile_id && nomP.get(v.client_profile_id)) || v.client_nom_manuel || 'Client',
        animal: (v.animal_id && nomA.get(v.animal_id)) || v.animal_nom_manuel || null, premiere: v.premiere_visite ?? null,
      })));
    } catch { setVisites([]); }
    const [sRes, lRes, tRes, iRes] = await Promise.all([
      supabase.from('pension_entrees').select('*').eq('pro_uid', uid).eq('statut', 'en_pension')
        .lte('date_entree', iso(new Date(jour.getTime() + 30 * 86400000))).order('date_entree'),
      supabase.from('enclos_chenil').select('id, nom, capacite').eq('uid_eleveur', uid).order('nom'),
      tq.order('date'),
      supabase.from('pension_updates').select('id, note').eq('pro_uid', uid).eq('incident', true)
        .gte('created_at', new Date(jour.getTime() - 2 * 86400000).toISOString()),
    ]);
    const s = ((sRes.data ?? []) as Sejour[]).filter(x => !pid || !x.pro_profile_id || x.pro_profile_id === pid);
    const ids = [...new Set(s.map(x => x.animal_id).filter(Boolean) as string[])];
    const { data: a } = ids.length ? await supabase.from('animaux').select('id, nom, photo_url').in('id', ids) : { data: [] };
    const an: Record<string, Animal> = {};
    for (const x of (a ?? []) as Animal[]) an[String(x.id)] = x;
    setSejours(s); setLogements((lRes.data ?? []) as Logement[]); setTaches((tRes.data ?? []) as Tache[]);
    setIncidents(iRes.error ? [] : (iRes.data ?? []) as { id: string; note: string | null }[]);
    setAnimaux(an); setNow(new Date()); setLoading(false);
  }, [uid, pid]);

  useEffect(() => {
    if (!uid) return;
    // eslint-disable-next-line react-hooks/set-state-in-effect
    charger();
  }, [uid, charger]);
  // Nouvelles demandes sans recharger la page.
  useActualisationAuto(uid ? charger : null);

  // Demandes d'un même client aux mêmes dates (plusieurs animaux) : un bloc,
  // acceptées ou refusées ensemble.
  const groupes = Object.values(demandes.reduce<Record<string, Demande[]>>((acc, d) => {
    const cle = `${d.client_uid ?? d.id}|${d.client_profile_id ?? ''}|${d.date_arrivee}|${d.date_depart}`;
    (acc[cle] ??= []).push(d);
    return acc;
  }, {}));

  async function decider(g: Demande[], accepter: boolean, forcer = false, motifDefaut = '') {
    let motif: string | null = null;
    if (!accepter) {
      motif = window.prompt('Motif pour le client (facultatif) : complet à ces dates…', motifDefaut);
      if (motif === null) return;
    }
    setDecision(g[0].id);
    const r = await apiFetch('/api/pension/sejour', { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action: 'decider', demandeId: g[0].id, demandeIds: g.map(d => d.id), accepter, ...(motif ? { motif } : {}), ...(forcer ? { forcer: true } : {}) }) });
    const j = await r.json().catch(() => ({})) as { error?: string; complet?: boolean };
    setDecision('');
    // Hébergements pleins sur une partie du séjour : accepter quand même ?
    if (r.status === 409 && j.complet && accepter && !forcer) {
      if (window.confirm(`${j.error}\nAccepter quand même ${g.length > 1 ? 'ces séjours' : 'ce séjour'} ?`)) decider(g, true, true);
      return;
    }
    if (!r.ok) { window.alert(j.error ?? 'Action impossible'); return; }
    charger();
  }

  const jour = iso(now);
  // Présent = arrivée enregistrée (un séjour réservé n'est pas une présence).
  const presents = sejours.filter(s => s.date_entree <= jour && !!s.arrivee_reelle_le);
  const arriveesManquees = sejours.filter(s => s.date_entree < jour && !s.arrivee_reelle_le);
  const arrivees = sejours.filter(s => s.date_entree === jour);
  const departs = sejours.filter(s => s.date_sortie_prevue === jour);
  const aConfirmer = arrivees.filter(s => !s.arrivee_reelle_le);
  const aCloturer = sejours.filter(s => s.date_sortie_prevue && s.date_sortie_prevue < jour);
  const enRetard = taches.filter(t => t.date < jour);
  const nomA = (s: Sejour) => (s.animal_id && animaux[s.animal_id]?.nom) || s.animal_nom || 'Animal';
  const occupes = new Set(presents.map(s => s.logement_id).filter(Boolean) as string[]);
  const reserves = new Set(sejours.filter(s => s.date_entree > jour && s.logement_id && !occupes.has(s.logement_id)).map(s => s.logement_id as string));
  const capacite = logements.reduce((t, l) => t + (l.capacite ?? 1), 0);
  const alertes = [
    ...arriveesManquees.map(s => ({ cle: `a${s.id}`, texte: `Arrivée prévue le ${jm(s.date_entree)} non enregistrée — ${nomA(s)}`, onClick: () => setAction({ sejour: s, mode: 'arrivee' }) })),
    ...aCloturer.map(s => ({ cle: `d${s.id}`, texte: `Départ prévu le ${jm(s.date_sortie_prevue)} non clôturé — ${nomA(s)}`, onClick: () => setAction({ sejour: s, mode: 'depart' }) })),
    ...(enRetard.length ? [{ cle: 'taches', texte: `${enRetard.length} tâche${enRetard.length > 1 ? 's' : ''} en retard (soins, traitements…)`, href: '/mes-taches' }] : []),
    ...incidents.map(i => ({ cle: `i${i.id}`, texte: `Incident signalé${i.note ? ` : ${i.note}` : ''}`, href: '/pension/registre' })),
  ];

  return (
    <div className="min-h-screen bg-[#F6F7F5]" style={{ fontFamily: 'Galey, sans-serif' }}>
      <div className="max-w-6xl mx-auto px-4 py-5 space-y-5">
        <EnteteAccueil nom={nom} avatar={avatar} sousTitre="Pension animalière" avatarHref="/profil"
          actions={
            <span className="hidden sm:inline-flex items-center gap-2 text-sm text-[#1E2025] bg-white border border-[#E5E8E6] rounded-full px-3.5 py-2">
              <Icone nom="calendrier" taille={16} />
              <span className="first-letter:uppercase">{now.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })}</span>
            </span>
          } />

        {loading ? (
          <div className="flex justify-center py-20"><div className="w-8 h-8 border-2 border-[#0C5C6C] border-t-transparent rounded-full animate-spin" /></div>
        ) : (
          <>
            <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
              <Kpi valeur={presents.length} label="Animaux présents" icone="patte" href="/pension/registre?mouvement=presents" />
              <Kpi valeur={arrivees.length} label="Arrivées aujourd'hui" icone="fleche" teinte={VERT} actif={aConfirmer.length > 0} href="/pension/registre?mouvement=arrivees" />
              <Kpi valeur={departs.length} label="Départs aujourd'hui" icone="fleche" teinte={VIOLET} href="/pension/registre?mouvement=departs" />
              <Kpi valeur={logements.length ? occupes.size : presents.length}
                label={logements.length ? `Occupés / ${logements.length} hébergements` : 'Occupation (sans box)'}
                icone="logement" teinte={AMBRE} href="/pension/planning" />
            </div>
            {logements.length > 0 && capacite > 0 && (
              <p className="text-xs text-gray-500 -mt-2">{presents.length} animal{presents.length > 1 ? 'aux' : ''} pour une capacité de {capacite} place{capacite > 1 ? 's' : ''}</p>
            )}

            {(demandes.length > 0 || visites.length > 0) && (() => {
              // Séjours, essais (séjour avec une date d'essai) et visites de la pension.
              const estProlong = (g: Demande[]) => g.every(x => x.type_demande === 'prolongation');
              const groupesProlong = groupes.filter(estProlong);
              const groupesEssais = groupes.filter(g => !estProlong(g) && g.some(x => !!x.essai_date));
              const groupesSejours = groupes.filter(g => !estProlong(g) && !g.some(x => !!x.essai_date));
              const onglets = [
                ['sejours', 'Séjours', groupesSejours.length], ['essais', 'Essais', groupesEssais.length],
                ['prolongations', 'Prolongations', groupesProlong.length], ['visites', 'Visites', visites.length],
              ] as const;
              const actif = ongletDemandes ?? (onglets.find(o => o[2] > 0)?.[0] ?? 'sejours');
              return (
              <Section titre="Demandes" icone={<Icone nom="calendrier" taille={18} />} compteur={demandes.length + visites.length}>
                <div className="flex gap-1.5 mb-2 flex-wrap">
                  {onglets.map(([k, l, n]) => (
                    <button key={k} onClick={() => setOngletDemandes(k)}
                      className={`text-xs font-semibold px-3 py-1.5 rounded-full border ${actif === k ? 'text-white' : 'text-gray-600 border-gray-200'}`}
                      style={actif === k ? { background: '#0C5C6C', borderColor: '#0C5C6C' } : undefined}>
                      {l}{n ? ` (${n})` : ''}
                    </button>
                  ))}
                </div>
                {actif !== 'visites' && (
                  <Link href="/pension/sejours" className="block text-xs font-semibold text-[#0C5C6C] mb-1">Gérer toutes les demandes (arrhes, essais) →</Link>
                )}
                {actif === 'sejours' && (groupesSejours.length === 0 ? <p className="text-sm text-gray-400 py-2">Aucune demande de séjour.</p> : (
                <div className="divide-y divide-gray-100">
                  {groupesSejours.map(g => {
                    const d = g[0];
                    return (
                    <div key={d.id} className="py-2.5 flex flex-wrap items-center gap-2">
                      <div className="flex-1 min-w-[180px]">
                        {g.map(x => (
                          <p key={x.id} className="text-sm font-bold text-[#1E2025]">
                            <Link href={`/pension/fiche/${x.animal_id}`} className="hover:underline">{x.animal_nom ?? 'Animal'}</Link>
                            {x.nouveau_pensionnaire === true && <span className="font-semibold text-xs text-[#D97706]"> · nouveau pensionnaire</span>}
                            {x.nouveau_pensionnaire === false && <span className="font-normal text-xs text-gray-500"> · déjà venu (selon le client)</span>}
                            {x.hebergement && <span className="font-normal text-xs text-gray-500"> · {x.hebergement === 'pre' ? 'pré' : 'box'} souhaité</span>}
                          </p>
                        ))}
                        <p className="text-xs text-gray-500">{g.length > 1 ? `${g.length} animaux · ` : ''}Du {jm(d.date_arrivee)}{d.heure_arrivee ? ` (${d.heure_arrivee.replace(':', 'h')})` : ''} au {jm(d.date_depart)}{d.heure_depart ? ` (${d.heure_depart.replace(':', 'h')})` : ''}{d.essai_date ? ` · essai le ${jm(d.essai_date)}` : ''}</p>
                        {d.message && <p className="text-xs text-gray-500 italic">« {d.message} »</p>}
                        {g.some(x => conflits[x.id]) && (
                          <p className="text-xs font-semibold mt-1 rounded-lg px-2 py-1" style={{ background: '#FEF3C7', color: '#B45309' }}>
                            {g.filter(x => conflits[x.id]).map(x => conflits[x.id]).join(' · ')} — acceptation impossible.
                          </p>
                        )}
                      </div>
                      {g.length === 1 && <Link href={`/pension/fiche/${d.animal_id}`} className="text-xs font-semibold text-[#0C5C6C]">Fiche</Link>}
                      <button disabled={decision === d.id} onClick={() => decider(g, false, false, g.some(x => conflits[x.id])
                        ? 'Ces dates chevauchent un séjour déjà prévu : prolongez ou modifiez ce séjour depuis vos demandes.' : '')} className="text-xs font-semibold text-gray-500 px-2 py-1">Refuser</button>
                      <button disabled={decision === d.id || g.some(x => conflits[x.id])} onClick={() => setAAccepter(g)}
                        className="text-xs font-bold text-white rounded-full px-3 py-1.5 disabled:opacity-50" style={{ background: VERT }}>{g.length > 1 ? `Accepter les ${g.length}` : 'Accepter'}</button>
                    </div>
                    );
                  })}
                </div>))}
                {actif === 'essais' && (groupesEssais.length === 0 ? <p className="text-sm text-gray-400 py-2">Aucune demande avec essai.</p> : (
                <div className="divide-y divide-gray-100">
                  {groupesEssais.map(g => {
                    const d = g[0];
                    return (
                    <div key={d.id} className="py-2.5 flex flex-wrap items-center gap-2">
                      <div className="flex-1 min-w-[180px]">
                        {g.map(x => (
                          <p key={x.id} className="text-sm font-bold text-[#1E2025]">
                            <Link href={`/pension/fiche/${x.animal_id}`} className="hover:underline">{x.animal_nom ?? 'Animal'}</Link>
                            {x.nouveau_pensionnaire === true && <span className="font-semibold text-xs text-[#D97706]"> · nouveau pensionnaire</span>}
                            {x.nouveau_pensionnaire === false && <span className="font-normal text-xs text-gray-500"> · déjà venu (selon le client)</span>}
                            {x.hebergement && <span className="font-normal text-xs text-gray-500"> · {x.hebergement === 'pre' ? 'pré' : 'box'} souhaité</span>}
                          </p>
                        ))}
                        <p className="text-xs text-gray-500">{g.length > 1 ? `${g.length} animaux · ` : ''}Du {jm(d.date_arrivee)}{d.heure_arrivee ? ` (${d.heure_arrivee.replace(':', 'h')})` : ''} au {jm(d.date_depart)}{d.heure_depart ? ` (${d.heure_depart.replace(':', 'h')})` : ''}{d.essai_date ? ` · essai le ${jm(d.essai_date)}` : ''}</p>
                        {d.message && <p className="text-xs text-gray-500 italic">« {d.message} »</p>}
                        {g.some(x => conflits[x.id]) && (
                          <p className="text-xs font-semibold mt-1 rounded-lg px-2 py-1" style={{ background: '#FEF3C7', color: '#B45309' }}>
                            {g.filter(x => conflits[x.id]).map(x => conflits[x.id]).join(' · ')} — acceptation impossible.
                          </p>
                        )}
                      </div>
                      {g.length === 1 && <Link href={`/pension/fiche/${d.animal_id}`} className="text-xs font-semibold text-[#0C5C6C]">Fiche</Link>}
                      <button disabled={decision === d.id} onClick={() => decider(g, false, false, g.some(x => conflits[x.id])
                        ? 'Ces dates chevauchent un séjour déjà prévu : prolongez ou modifiez ce séjour depuis vos demandes.' : '')} className="text-xs font-semibold text-gray-500 px-2 py-1">Refuser</button>
                      <button disabled={decision === d.id || g.some(x => conflits[x.id])} onClick={() => setAAccepter(g)}
                        className="text-xs font-bold text-white rounded-full px-3 py-1.5 disabled:opacity-50" style={{ background: VERT }}>{g.length > 1 ? `Accepter les ${g.length}` : 'Accepter'}</button>
                    </div>
                    );
                  })}
                </div>))}
                {actif === 'prolongations' && (groupesProlong.length === 0 ? <p className="text-sm text-gray-400 py-2">Aucune demande de prolongation.</p> : (
                  <div className="divide-y divide-gray-100">
                    {groupesProlong.map(g => {
                      const d = g[0];
                      return (
                        <div key={d.id} className="py-2.5 flex flex-wrap items-center gap-2">
                          <div className="flex-1 min-w-[180px]">
                            <p className="text-sm font-bold text-[#1E2025]">{g.map(x => x.animal_nom ?? 'Animal').join(', ')}</p>
                            <p className="text-xs text-gray-500">Prolongation : départ repoussé du {jm(d.date_arrivee)} au {jm(d.date_depart)}{d.heure_depart ? ` (${d.heure_depart.replace(':', 'h')})` : ''}</p>
                            {d.message && <p className="text-xs text-gray-500 italic">« {d.message} »</p>}
                          </div>
                          <button disabled={decision === d.id} onClick={() => decider(g, false)} className="text-xs font-semibold text-gray-500 px-2 py-1">Refuser</button>
                          <button disabled={decision === d.id} onClick={() => decider(g, true)}
                            className="text-xs font-bold text-white rounded-full px-3 py-1.5 disabled:opacity-50" style={{ background: VERT }}>Accepter</button>
                        </div>
                      );
                    })}
                  </div>
                ))}
                {actif === 'visites' && (
                  <div>
                    <Link href="/mes-rdv" className="block text-xs font-semibold text-[#0C5C6C] mb-1">Répondre dans Mes RDV →</Link>
                    {visites.length === 0 ? <p className="text-sm text-gray-400 py-2">Aucune visite demandée ni prévue.</p> : (
                      <div className="divide-y divide-gray-100">
                        {visites.map(v => (
                          <div key={v.id} className="py-2.5 flex flex-wrap items-center gap-2">
                            <div className="flex-1 min-w-[180px]">
                              <p className="text-sm font-bold text-[#1E2025]">{v.client}{v.animal ? <span className="font-normal text-gray-500"> · {v.animal}</span> : null}
                                {v.premiere === true && <span className="font-semibold text-xs text-[#D97706]"> · première visite</span>}</p>
                              <p className="text-xs text-gray-500">{new Date(v.date_heure).toLocaleString('fr-FR', { weekday: 'short', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })}</p>
                            </div>
                            <span className="text-[11px] font-semibold px-2 py-0.5 rounded-full"
                              style={v.statut === 'demande' ? { background: '#FEF3C7', color: '#B45309' } : { background: '#E7F2EC', color: VERT }}>
                              {v.statut === 'demande' ? 'À confirmer' : 'Confirmée'}
                            </span>
                          </div>
                        ))}
                      </div>
                    )}
                  </div>
                )}
              </Section>
              );
            })()}

            {alertes.length > 0 && (
              <Section titre="À traiter" icone={<Icone nom="cloche" taille={18} />} compteur={alertes.length}>
                <div className="space-y-1">
                  {alertes.slice(0, 5).map(a => 'href' in a && a.href ? (
                    <Link key={a.cle} href={a.href} className="flex items-center gap-2 py-1.5 text-sm text-[#1E2025]">
                      <span style={{ color: ROUGE }}>●</span><span className="flex-1">{a.texte}</span>
                    </Link>
                  ) : (
                    <button key={a.cle} onClick={'onClick' in a ? a.onClick : undefined} className="w-full text-left flex items-center gap-2 py-1.5 text-sm text-[#1E2025]">
                      <span style={{ color: ROUGE }}>●</span><span className="flex-1">{a.texte}</span>
                    </button>
                  ))}
                </div>
              </Section>
            )}

            {/* Arrivées / départs et animaux présents : cartes du haut (pas de bloc en doublon). */}
            <div className="grid lg:grid-cols-2 gap-5 items-start">
              <div className="contents">
                {/* Protocoles des pensionnaires présents : valider, attribuer à un employé. */}
                <Section titre="Protocoles du jour" icone={<Icone nom="valide" taille={18} />} compteur={nbProtocoles ?? undefined}
                  action={<Link href="/pension/taches" className="text-sm font-semibold text-[#0C5C6C] hover:underline">Toutes →</Link>}>
                  {uid && <TachesPensionJour compact proUid={uid} proProfileId={pid || null} monUid={uid} monProfileId={pid || null} onChange={setNbProtocoles} />}
                </Section>
                <Section titre="Tâches et soins à faire" icone={<Icone nom="valide" taille={18} />} compteur={taches.length}
                  action={<Link href="/mes-taches" className="text-sm font-semibold text-[#0C5C6C] hover:underline">Mes tâches →</Link>}>
                  {taches.length === 0 ? <p className="text-sm text-gray-400">Rien à faire pour l&apos;instant.</p> : (
                    <div className="space-y-1.5">
                      {taches.slice(0, 8).map(t => (
                        <p key={t.id} className="text-sm text-[#1E2025] flex items-center gap-2">
                          <span style={{ color: t.date < jour ? ROUGE : '#9CA3AF' }}>○</span>
                          <span className="flex-1">{[t.titre ?? 'Tâche', t.animal_nom].filter(Boolean).join(' · ')}</span>
                          {t.date < jour && <span className="text-[11px]" style={{ color: ROUGE }}>depuis le {jm(t.date)}</span>}
                        </p>
                      ))}
                    </div>
                  )}
                </Section>
                <Section titre="Occupation des hébergements" icone={<Icone nom="logement" taille={18} />}
                  action={<Link href="/pension/planning" className="text-sm font-semibold text-[#0C5C6C] hover:underline">Planning →</Link>}>
                  {logements.length === 0 ? (
                    <p className="text-sm text-gray-500">Pension sans box individuel : {presents.length} animal{presents.length > 1 ? 'aux' : ''} présent{presents.length > 1 ? 's' : ''}.</p>
                  ) : (
                    <div className="grid grid-cols-3 text-center">
                      {([['Disponibles', Math.max(0, logements.length - occupes.size - reserves.size), VERT], ['Occupés', occupes.size, TEAL], ['Réservés', reserves.size, AMBRE]] as const).map(([l, v, c]) => (
                        <div key={l}><p className="text-2xl font-bold" style={{ color: c }}>{v}</p><p className="text-xs text-gray-500">{l}</p></div>
                      ))}
                    </div>
                  )}
                </Section>
              </div>
            </div>

            <Section titre="Accès rapides" icone={<Icone nom="eclair" taille={18} />}>
              <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
                <Tuile href="/pension/registre" icone="plus" label="Nouvelle réservation" />
                <Tuile href="/pension/planning" icone="calendrier" label="Planning des hébergements" />
                <Tuile href="/pension/sejours" icone="calendrier" label="Demandes de séjour" />
                <Tuile href="/pension/registre?mouvement=a_enregistrer" icone="calendrier" label="Arrivées à enregistrer" />
                <Tuile href="/pension/entree-sortie" icone="fleche" label="Entrées / sorties" />
                <Tuile href="/pension/registre" icone="patte" label="Animaux présents" teinte={VERT} />
              </div>
            </Section>
          </>
        )}
      </div>
      {aAccepter && uid && (
        <AccepterSejourModal groupe={aAccepter} uid={uid} proProfileId={pid || null} couleur={VERT}
          onClose={() => setAAccepter(null)} onDone={() => { setAAccepter(null); charger(); }} />
      )}
      {action && (
        <ArriveeDepartModal sejour={action.sejour} mode={action.mode} uid={uid}
          onClose={() => setAction(null)} onDone={ids => { setFinalisation({ sejour: action.sejour, mode: action.mode, autres: (ids ?? []).filter(i => i !== action.sejour.id) }); setAction(null); charger(); }} />
      )}
      {finalisation && (
        <FinalisationSejourModal entree={finalisation.sejour as unknown as Parameters<typeof FinalisationSejourModal>[0]['entree']} mode={finalisation.mode} autresIds={finalisation.autres}
          proProfileId={pid || null} pensionNom={nom || 'Votre pension'} onClose={() => { setFinalisation(null); charger(); }} />
      )}
    </div>
  );
}
