'use client';

import { arreterRecurrence, definirRecurrence, jourIso, recurrenceActive, resumeSemaine, type RecurrenceActive, type SemaineTypeCreneau } from '@/lib/creneaux-recurrence';
import { useState, useEffect, useCallback } from 'react';
import { useRouter } from 'next/navigation';
import { useAuth } from '@/lib/auth-context';
import { supabase } from '@/lib/supabase';
import { useActiveProfileState } from '@/hooks/useActiveProfile';
import CreneauxWeekGrid from '@/components/pro/CreneauxWeekGrid';

const TEAL   = '#0C5C6C';
const GREEN  = '#6E9E57';
const ORANGE = '#FF9800';

const JOURS_FULL = ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'];
const MOIS  = ['jan', 'fév', 'mar', 'avr', 'mai', 'jun', 'jul', 'aoû', 'sep', 'oct', 'nov', 'déc'];

function getMonday(d: Date): Date {
  const day = d.getDay();
  const mon = new Date(d);
  mon.setDate(d.getDate() + (day === 0 ? -6 : 1 - day));
  mon.setHours(0, 0, 0, 0);
  return mon;
}
function toDateStr(d: Date): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}
function sameDay(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
}
function timeToMins(t: string): number {
  const [h, m] = t.split(':').map(Number);
  return h * 60 + m;
}
function minsToTime(m: number): string {
  return `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
}
function snapTo15(t: string): string {
  return minsToTime(Math.floor(timeToMins(t) / 15) * 15);
}

type SlotStatus = 'disponible' | 'bloque';
type TypePrestation = 'individuel' | 'collectif' | null;
type TypeGarde = 'journee' | 'prestation' | null;
interface SlotRange { start: string; end: string; statut: SlotStatus; type?: TypePrestation; domicile?: boolean; typeGarde?: TypeGarde; }

function groupRanges(slotsForDate: { time: string; statut: SlotStatus; type?: TypePrestation; domicile?: boolean; typeGarde?: TypeGarde }[]): SlotRange[] {
  const sorted = [...slotsForDate].sort((a, b) => a.time.localeCompare(b.time));
  if (!sorted.length) return [];
  const ranges: SlotRange[] = [];
  let rStart = sorted[0].time;
  let prevMins = timeToMins(sorted[0].time);
  let curStatut = sorted[0].statut;
  let curType = sorted[0].type ?? null;
  let curDomicile = sorted[0].domicile ?? false;
  let curTypeGarde = sorted[0].typeGarde ?? null;
  for (let i = 1; i < sorted.length; i++) {
    const curMins = timeToMins(sorted[i].time);
    const t = sorted[i].type ?? null;
    const d = sorted[i].domicile ?? false;
    const tg = sorted[i].typeGarde ?? null;
    if (sorted[i].statut === curStatut && t === curType && d === curDomicile && tg === curTypeGarde && curMins === prevMins + 15) {
      prevMins = curMins;
    } else {
      ranges.push({ start: rStart, end: minsToTime(prevMins + 15), statut: curStatut, type: curType, domicile: curDomicile, typeGarde: curTypeGarde });
      rStart = sorted[i].time; prevMins = curMins; curStatut = sorted[i].statut; curType = t; curDomicile = d; curTypeGarde = tg;
    }
  }
  ranges.push({ start: rStart, end: minsToTime(prevMins + 15), statut: curStatut, type: curType, domicile: curDomicile, typeGarde: curTypeGarde });
  return ranges;
}

export default function ProCreneauxPage() {
  const { user, loading } = useAuth();
  const router            = useRouter();
  const { id: activeProfileId, loaded: profileLoaded } = useActiveProfileState();
  // Clinique vétérinaire : créneaux PAR praticien ('' = titulaire) — miroir
  // appli (pro_agenda.dart _praticienCreneaux).
  const [praticiens, setPraticiens] = useState<{ id: string; nom: string }[]>([]);
  const [praticienSel, setPraticienSel] = useState('');
  const praticienOuNull = praticienSel || null;
  // Clinique : salle attribuée aux créneaux ajoutés ('' = aucune).
  const [salles, setSalles] = useState<{ id: string; nom: string }[]>([]);
  const [salleSel, setSalleSel] = useState('');
  const [indispo, setIndispo] = useState<{ titre: string; date: string; debut: string; fin: string; journee: boolean; praticien: string } | null>(null);

  const [weekStart, setWeekStart]           = useState(() => getMonday(new Date()));
  const [slots, setSlots]                   = useState<Record<string, SlotStatus>>({});
  const [loadingSlots, setLoadingSlots]     = useState(false);
  const [saving, setSaving]                 = useState(false);
  const [replicating, setReplicating]       = useState(false);
  const [showRepModal, setShowRepModal]     = useState(false);
  const [repChoice, setRepChoice]           = useState<'4sem' | 'annee' | 'perso' | 'sans_fin'>('4sem');
  // Semaine type « sans fin » de cet agenda (profil + praticien), renouvelée chaque nuit.
  const [recurrence, setRecurrence]         = useState<RecurrenceActive | null>(null);
  const [repEndDate, setRepEndDate]         = useState('');
  const [showCopyModal, setShowCopyModal]   = useState(false);
  const [copySourceDay, setCopySourceDay]   = useState<Date | null>(null);
  const [copyTargetDays, setCopyTargetDays] = useState<Set<string>>(new Set());
  const [copying, setCopying]               = useState(false);
  const [showAddModal, setShowAddModal]     = useState(false);
  const [addDate, setAddDate]               = useState(() => toDateStr(new Date()));
  const [addMode, setAddMode]               = useState<SlotStatus>('disponible');
  const [addStart, setAddStart]             = useState('09:00');
  const [addEnd, setAddEnd]                 = useState('10:00');
  const [addType, setAddType]               = useState<TypePrestation>(null);
  const [addDomicile, setAddDomicile]       = useState(false);
  const [addPrestationId, setAddPrestationId] = useState<string | null>(null);
  const [addTypeGarde, setAddTypeGarde]     = useState<TypeGarde>(null);
  const [addCapacite, setAddCapacite]       = useState(1);
  const [editingKey, setEditingKey]         = useState<{ day: Date; range: SlotRange } | null>(null);
  const [coursCollectifs, setCoursCollectifs] = useState<{ id: string; nom: string }[]>([]);
  const [slotTypes, setSlotTypes]           = useState<Record<string, TypePrestation>>({});
  const [slotDomicile, setSlotDomicile]     = useState<Record<string, boolean>>({});
  const [slotPrestationIds, setSlotPrestationIds] = useState<Record<string, string>>({});
  const [slotTypeGarde, setSlotTypeGarde]   = useState<Record<string, TypeGarde>>({});
  const [slotCapacite, setSlotCapacite]     = useState<Record<string, number>>({});
  const [catPro, setCatPro]                 = useState('');
  const [rdvs, setRdvs]                     = useState<{ date_heure: string; duree_minutes: number | null; motif: string | null }[]>([]);

  useEffect(() => {
    if (!loading && !user) router.push('/connexion');
  }, [loading, user, router]);

  useEffect(() => {
    if (!activeProfileId) return;
    supabase.from('user_profiles_complet').select('profile_type, cat_pro').eq('id', activeProfileId).single()
      .then(({ data }) => setCatPro((data?.profile_type ?? data?.cat_pro ?? '') as string));
  }, [activeProfileId]);

  useEffect(() => {
    if (catPro !== 'veterinaire' || !activeProfileId) return;
    supabase.from('salles_clinique').select('id, nom').eq('clinique_profile_id', activeProfileId).eq('actif', true).order('ordre')
      .then(({ data }) => setSalles((data ?? []) as { id: string; nom: string }[]));
    supabase.rpc('pm_praticiens_clinique', { p_pro_profile_id: activeProfileId }).then(({ data }) => {
      setPraticiens(((data ?? []) as { praticien_profile_id: string | null; nom: string | null }[])
        .filter(p => p.praticien_profile_id)
        .map(p => ({ id: p.praticien_profile_id as string, nom: p.nom?.trim() || 'Vétérinaire' })));
    });
  }, [catPro, activeProfileId]);

  useEffect(() => {
    if (!user || catPro !== 'education') return;
    let q = supabase.from('prestations_education').select('id, nom')
      .eq('pro_uid', user.uid).eq('type', 'collectif').eq('actif', true).eq('reservable', true);
    if (activeProfileId) q = q.eq('pro_profile_id', activeProfileId);
    q.then(({ data }) => setCoursCollectifs((data ?? []) as { id: string; nom: string }[]));
  }, [user, activeProfileId, catPro]);

  useEffect(() => {
    if (!user) return;
    let annule = false;
    recurrenceActive(user.uid, activeProfileId || null, praticienOuNull).then(r => { if (!annule) setRecurrence(r); });
    return () => { annule = true; };
  }, [user, activeProfileId, praticienOuNull]);

  const loadSlots = useCallback(async () => {
    if (!user || !profileLoaded || !activeProfileId) return;
    setLoadingSlots(true);
    const end = new Date(weekStart);
    end.setDate(weekStart.getDate() + 6);
    try {
      const { data } = await supabase
        .from('creneaux_pro')
        .select('date, heure_debut, statut, type_prestation, domicile_ok, prestation_id, type_garde, capacite')
        .eq('pro_uid', user.uid)
        .eq('pro_profile_id', activeProfileId)
        .in('statut', ['disponible', 'bloque'])
        .gte('date', toDateStr(weekStart))
        .lte('date', toDateStr(end))
        // Clinique : créneaux du praticien choisi (titulaire = sans praticien).
        [praticienOuNull ? 'eq' : 'is']('praticien_profile_id', praticienOuNull);
      const map: Record<string, SlotStatus> = {};
      const typeMap: Record<string, TypePrestation> = {};
      const domicileMap: Record<string, boolean> = {};
      const presMap: Record<string, string> = {};
      const typeGardeMap: Record<string, TypeGarde> = {};
      const capaciteMap: Record<string, number> = {};
      for (const r of (data ?? []) as { date: string; heure_debut: string; statut: SlotStatus; type_prestation: TypePrestation; domicile_ok: boolean; prestation_id: string | null; type_garde: TypeGarde; capacite: number | null }[]) {
        const hhmm = r.heure_debut.substring(0, 5);
        const key = `${r.date}_${hhmm}`;
        map[key] = r.statut;
        if (r.type_prestation) typeMap[key] = r.type_prestation;
        if (r.domicile_ok) domicileMap[key] = true;
        if (r.prestation_id) presMap[key] = r.prestation_id;
        if (r.type_garde) typeGardeMap[key] = r.type_garde;
        if ((r.capacite ?? 1) > 1) capaciteMap[key] = r.capacite as number;
      }
      setSlots(map);
      setSlotTypes(typeMap);
      setSlotDomicile(domicileMap);
      setSlotPrestationIds(presMap);
      setSlotTypeGarde(typeGardeMap);
      setSlotCapacite(capaciteMap);

      const { data: rdvRows } = await supabase.from('rdv')
        .select('date_heure, duree_minutes, motif')
        .eq('pro_uid', user.uid).eq('pro_profile_id', activeProfileId)
        .in('statut', ['confirme', 'demande'])
        .gte('date_heure', weekStart.toISOString())
        .lte('date_heure', new Date(end.getFullYear(), end.getMonth(), end.getDate(), 23, 59).toISOString());
      setRdvs((rdvRows ?? []) as typeof rdvs);
    } catch { /* ignore */ }
    setLoadingSlots(false);
  }, [user, profileLoaded, activeProfileId, weekStart, praticienOuNull]);

  useEffect(() => { loadSlots(); }, [loadSlots]);

  const days = Array.from({ length: 7 }, (_, i) => { const d = new Date(weekStart); d.setDate(weekStart.getDate() + i); return d; });

  // Plages + RDV groupés par jour pour la grille semaine (CreneauxWeekGrid).
  const rangesByDay: Record<string, ReturnType<typeof groupRanges>> = {};
  const rdvsByDay: Record<string, typeof rdvs> = {};
  for (const day of days) {
    const key = toDateStr(day);
    const slotsForThatDay = Object.entries(slots)
      .filter(([k]) => k.startsWith(`${key}_`))
      .map(([k, statut]) => ({ time: k.slice(key.length + 1), statut, type: slotTypes[k] ?? null, domicile: slotDomicile[k] ?? false, typeGarde: slotTypeGarde[k] ?? null }));
    rangesByDay[key] = groupRanges(slotsForThatDay);
    rdvsByDay[key] = rdvs.filter(r => toDateStr(new Date(r.date_heure)) === key);
  }

  // Recalcule le résumé "Horaires" (page profil) à partir des créneaux
  // disponibles de la semaine affichée — l'utilisateur ne saisit plus les
  // horaires à la main, ils sont dérivés de ce qui est réellement réservable.
  async function syncHorairesSummary(mergedSlots: Record<string, SlotStatus>) {
    if (!user) return;
    try {
      const horaires: Record<string, string> = {};
      for (const day of days) {
        const ds = toDateStr(day);
        const dispoSlots = Object.entries(mergedSlots)
          .filter(([k, v]) => k.startsWith(`${ds}_`) && v === 'disponible')
          .map(([k]) => ({ time: k.slice(ds.length + 1), statut: 'disponible' as SlotStatus }));
        const ranges = groupRanges(dispoSlots);
        const label = JOURS_FULL[day.getDay() === 0 ? 6 : day.getDay() - 1];
        horaires[label] = ranges.map(r => `${r.start}-${r.end}`).join(' ');
      }
      await supabase.from('user_profiles').update({ horaires }).eq('uid', user.uid).eq('id', activeProfileId);
    } catch { /* ignore — résumé informatif, pas bloquant */ }
  }

  async function applyRange(date: string, start: string, end: string, statut: SlotStatus, type: TypePrestation = null, domicile = false, prestationId: string | null = null, typeGarde: TypeGarde = null, capacite = 1) {
    if (!user || saving) return;
    setSaving(true);
    let cur = timeToMins(start);
    const endM = timeToMins(end);
    const newSlots: Record<string, SlotStatus> = {};
    const newTypes: Record<string, TypePrestation> = {};
    const newDomicile: Record<string, boolean> = {};
    const newPres: Record<string, string> = {};
    const newTypeGarde: Record<string, TypeGarde> = {};
    const newCapacite: Record<string, number> = {};
    const rows: Record<string, unknown>[] = [];
    while (cur < endM) {
      const hhmm = minsToTime(cur);
      const fin  = minsToTime(cur + 15);
      const key = `${date}_${hhmm}`;
      newSlots[key] = statut;
      if (type) newTypes[key] = type;
      newDomicile[key] = domicile;
      if (prestationId) newPres[key] = prestationId;
      if (typeGarde) newTypeGarde[key] = typeGarde;
      if (capacite > 1) newCapacite[key] = capacite;
      rows.push({ pro_uid: user.uid, pro_profile_id: activeProfileId, praticien_profile_id: praticienOuNull, ...(catPro === 'veterinaire' ? { salle_id: salleSel || null } : {}), date,
        heure_debut: `${hhmm}:00`, heure_fin: `${fin}:00`, statut, type_prestation: type, domicile_ok: domicile,
        prestation_id: prestationId, type_garde: typeGarde, capacite });
      cur += 15;
    }
    const merged = { ...slots, ...newSlots };
    setSlots(merged);
    setSlotTypes(prev => ({ ...prev, ...newTypes }));
    setSlotDomicile(prev => ({ ...prev, ...newDomicile }));
    setSlotPrestationIds(prev => {
      const n = { ...prev };
      for (const k of Object.keys(newSlots)) { if (newPres[k]) n[k] = newPres[k]; else delete n[k]; }
      return n;
    });
    setSlotTypeGarde(prev => {
      const n = { ...prev };
      for (const k of Object.keys(newSlots)) { if (newTypeGarde[k]) n[k] = newTypeGarde[k]; else delete n[k]; }
      return n;
    });
    setSlotCapacite(prev => {
      const n = { ...prev };
      for (const k of Object.keys(newSlots)) { if (newCapacite[k]) n[k] = newCapacite[k]; else delete n[k]; }
      return n;
    });
    try {
      await supabase.from('creneaux_pro').upsert(rows, { onConflict: 'pro_uid,pro_profile_id,praticien_profile_id,date,heure_debut' });
      await syncHorairesSummary(merged);
    } catch {
      setSlots(s => { const n = { ...s }; Object.keys(newSlots).forEach(k => delete n[k]); return n; });
    }
    setSaving(false);
  }

  async function deleteRange(date: string, r: SlotRange) {
    if (!user) return;
    let cur = timeToMins(r.start);
    const endM = timeToMins(r.end);
    const hdList: string[] = [];
    const keyList: string[] = [];
    while (cur < endM) {
      const hhmm = minsToTime(cur);
      hdList.push(`${hhmm}:00`);
      keyList.push(`${date}_${hhmm}`);
      cur += 15;
    }
    const merged = { ...slots };
    keyList.forEach(k => delete merged[k]);
    setSlots(merged);
    setSlotDomicile(prev => { const n = { ...prev }; keyList.forEach(k => delete n[k]); return n; });
    setSlotTypes(prev => { const n = { ...prev }; keyList.forEach(k => delete n[k]); return n; });
    setSlotPrestationIds(prev => { const n = { ...prev }; keyList.forEach(k => delete n[k]); return n; });
    setSlotTypeGarde(prev => { const n = { ...prev }; keyList.forEach(k => delete n[k]); return n; });
    setSlotCapacite(prev => { const n = { ...prev }; keyList.forEach(k => delete n[k]); return n; });
    try {
      const del = supabase.from('creneaux_pro').delete()
        .eq('pro_uid', user.uid).eq('pro_profile_id', activeProfileId)
        .eq('date', date).in('heure_debut', hdList);
      await (praticienOuNull ? del.eq('praticien_profile_id', praticienOuNull) : del.is('praticien_profile_id', null));
      await syncHorairesSummary(merged);
    } catch { loadSlots(); }
  }

  async function handleReplicate() {
    if (!user) return;
    const weekSlots = Object.entries(slots).filter(([, v]) => v === 'disponible');
    if (!weekSlots.length) return;
    // Sans fin : la semaine affichée devient la semaine type, générée sur
    // 12 mois puis prolongée chaque nuit par le serveur.
    if (repChoice === 'sans_fin') {
      setReplicating(true); setShowRepModal(false);
      try {
        const semaine: SemaineTypeCreneau[] = weekSlots.map(([key]) => {
          const i = key.lastIndexOf('_');
          const hhmm = key.slice(i + 1);
          return {
            jour: jourIso(key.slice(0, i)), heure_debut: hhmm, heure_fin: minsToTime(timeToMins(hhmm) + 15),
            type_prestation: slotTypes[key] ?? null, domicile_ok: slotDomicile[key] ?? false,
            type_garde: slotTypeGarde[key] ?? null, capacite: slotCapacite[key] ?? 1,
            prestation_id: slotPrestationIds[key] ?? null,
          };
        });
        const r = await definirRecurrence({ proProfileId: activeProfileId || null, praticien: praticienOuNull,
          salle: catPro === 'veterinaire' ? (salleSel || null) : null, semaine, depuis: toDateStr(new Date()) });
        setRecurrence(await recurrenceActive(user.uid, activeProfileId || null, praticienOuNull));
        alert(`Semaine type enregistrée : ${r.crees} créneau(x) créé(s) sur les 12 prochains mois. Ils seront prolongés automatiquement.`);
        loadSlots();
      } catch (e) { alert((e as Error).message); }
      setReplicating(false);
      return;
    }
    let endDate: Date;
    if (repChoice === 'annee') {
      // 12 mois à partir de la semaine affichée (plus « jusqu'au 31 décembre »).
      endDate = new Date(weekStart); endDate.setDate(endDate.getDate() + 365);
    } else if (repChoice === 'perso' && repEndDate) {
      endDate = new Date(repEndDate);
    } else {
      endDate = new Date(weekStart); endDate.setDate(weekStart.getDate() + 28);
    }
    setReplicating(true); setShowRepModal(false);
    try {
      const rows: Record<string, unknown>[] = [];
      let target = new Date(weekStart);
      target.setDate(target.getDate() + 7);
      while (target <= endDate) {
        for (const [key] of weekSlots) {
          const underIdx = key.lastIndexOf('_');
          const datePart = key.slice(0, underIdx);
          const hhmm     = key.slice(underIdx + 1);
          const orig     = new Date(datePart);
          const dayDiff  = Math.round((orig.getTime() - weekStart.getTime()) / 86400000);
          const tDay     = new Date(target);
          tDay.setDate(target.getDate() + dayDiff);
          const fin = minsToTime(timeToMins(hhmm) + 15);
          // Reporter type de cours + option domicile + lien prestation, sinon
          // les copies redeviennent des créneaux individuels génériques.
          rows.push({ pro_uid: user.uid, pro_profile_id: activeProfileId, praticien_profile_id: praticienOuNull, ...(catPro === 'veterinaire' ? { salle_id: salleSel || null } : {}), date: toDateStr(tDay),
            heure_debut: `${hhmm}:00`, heure_fin: `${fin}:00`, statut: 'disponible',
            type_prestation: slotTypes[key] ?? null,
            domicile_ok: slotDomicile[key] ?? false,
            type_garde: slotTypeGarde[key] ?? null,
            capacite: slotCapacite[key] ?? 1,
            ...(slotPrestationIds[key] ? { prestation_id: slotPrestationIds[key] } : {}) });
        }
        target = new Date(target); target.setDate(target.getDate() + 7);
      }
      const seen = new Set<string>();
      const deduped = rows.filter(r => {
        const k = `${r.date}_${r.heure_debut}`;
        return seen.has(k as string) ? false : (seen.add(k as string), true);
      });
      if (deduped.length) await supabase.from('creneaux_pro').upsert(deduped, { onConflict: 'pro_uid,pro_profile_id,praticien_profile_id,date,heure_debut' });
    } catch { /* ignore */ }
    setReplicating(false);
  }

  // Copie les créneaux disponibles d'un jour vers un ou plusieurs autres
  // jours de la MÊME semaine affichée — complémentaire de "Répliquer…"
  // (qui reporte toute la semaine sur les semaines suivantes). Miroir de
  // _copyDay (app, pro_agenda.dart).
  function openCopyDay(day: Date) {
    setCopySourceDay(day);
    setCopyTargetDays(new Set());
    setShowCopyModal(true);
  }

  async function handleCopyDay() {
    if (!user || !copySourceDay || copyTargetDays.size === 0) return;
    const sourceKey = toDateStr(copySourceDay);
    const daySlots = Object.entries(slots).filter(([k, v]) => k.startsWith(`${sourceKey}_`) && v === 'disponible');
    if (!daySlots.length) { setShowCopyModal(false); return; }
    setCopying(true); setShowCopyModal(false);
    try {
      const rows: Record<string, unknown>[] = [];
      for (const targetKey of copyTargetDays) {
        for (const [key] of daySlots) {
          const hhmm = key.slice(sourceKey.length + 1);
          const fin = minsToTime(timeToMins(hhmm) + 15);
          rows.push({ pro_uid: user.uid, pro_profile_id: activeProfileId, praticien_profile_id: praticienOuNull, ...(catPro === 'veterinaire' ? { salle_id: salleSel || null } : {}), date: targetKey,
            heure_debut: `${hhmm}:00`, heure_fin: `${fin}:00`, statut: 'disponible',
            type_prestation: slotTypes[key] ?? null,
            domicile_ok: slotDomicile[key] ?? false,
            type_garde: slotTypeGarde[key] ?? null,
            capacite: slotCapacite[key] ?? 1,
            ...(slotPrestationIds[key] ? { prestation_id: slotPrestationIds[key] } : {}) });
        }
      }
      const seen = new Set<string>();
      const deduped = rows.filter(r => {
        const k = `${r.date}_${r.heure_debut}`;
        return seen.has(k as string) ? false : (seen.add(k as string), true);
      });
      if (deduped.length) await supabase.from('creneaux_pro').upsert(deduped, { onConflict: 'pro_uid,pro_profile_id,praticien_profile_id,date,heure_debut' });
      await loadSlots();
    } catch { /* ignore */ }
    setCopying(false);
    setCopySourceDay(null);
  }

  const dispCount = Object.values(slots).filter(v => v === 'disponible').length;

  if (loading) return <div className="flex items-center justify-center min-h-screen text-gray-400">Chargement…</div>;

  return (
    <div className="max-w-2xl mx-auto px-4 py-6">

      {/* Header */}
      <div className="flex items-center gap-3 mb-5">
        <button onClick={() => router.back()}
          className="p-2 rounded-lg hover:bg-gray-100 transition-colors" style={{ color: TEAL }}>
          ←
        </button>
        <h1 className="text-xl font-bold flex-1" style={{ fontFamily: 'Galey, sans-serif', color: TEAL }}>
          Mes créneaux
        </h1>
        {/* Congé, réunion, formation… : bloque la prise de RDV en ligne */}
        <button onClick={() => setIndispo({ titre: 'Indisponible', date: toDateStr(new Date()), debut: '09:00', fin: '12:00', journee: false, praticien: praticienSel })}
          className="text-sm font-semibold px-3 py-2 rounded-xl border" style={{ borderColor: TEAL, color: TEAL }}>
          📅🚫 Indisponibilité
        </button>
      </div>

      {catPro === 'veterinaire' && praticiens.length > 0 && (
        <div className="mb-4">
          <label className="text-xs font-semibold text-gray-500 block mb-1">Disponibilités de</label>
          <select value={praticienSel} onChange={e => { setSlots({}); setPraticienSel(e.target.value); }}
            className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm bg-white">
            <option value="">Moi</option>
            {praticiens.map(p => <option key={p.id} value={p.id}>{p.nom}</option>)}
          </select>
        </div>
      )}
      {catPro === 'veterinaire' && salles.length > 0 && (
        <div className="mb-4">
          <label className="text-xs font-semibold text-gray-500 block mb-1">Salle sur ces créneaux (ponctuel)</label>
          <select value={salleSel} onChange={e => setSalleSel(e.target.value)}
            className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm bg-white">
            <option value="">Salle par défaut du praticien</option>
            {salles.map(x => <option key={x.id} value={x.id}>{x.nom}</option>)}
          </select>
        </div>
      )}

      {indispo && (
        <div className="fixed inset-0 z-50 bg-black/40 flex items-end sm:items-center justify-center p-4"
          onClick={e => { if (e.target === e.currentTarget) setIndispo(null); }}>
          <div className="bg-white rounded-2xl w-full max-w-sm p-5 space-y-3">
            <p className="font-bold text-[#1F2A2E]">Indisponibilité</p>
            <p className="text-xs text-gray-500">Aucun RDV ne pourra être pris en ligne sur cette période.</p>
            <input className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm" value={indispo.titre}
              onChange={e => setIndispo({ ...indispo, titre: e.target.value })} placeholder="Motif (congé, réunion, formation…)" />
            {catPro === 'veterinaire' && praticiens.length > 0 && (
              <select value={indispo.praticien} onChange={e => setIndispo({ ...indispo, praticien: e.target.value })}
                className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm bg-white">
                <option value="">Moi</option>
                {praticiens.map(p => <option key={p.id} value={p.id}>{p.nom}</option>)}
              </select>
            )}
            <input type="date" className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm" value={indispo.date}
              onChange={e => setIndispo({ ...indispo, date: e.target.value })} />
            <label className="flex items-center gap-2 text-sm">
              <input type="checkbox" checked={indispo.journee} onChange={e => setIndispo({ ...indispo, journee: e.target.checked })} /> Toute la journée
            </label>
            {!indispo.journee && (
              <div className="flex gap-2">
                <input type="time" className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm" value={indispo.debut}
                  onChange={e => setIndispo({ ...indispo, debut: e.target.value })} />
                <input type="time" className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm" value={indispo.fin}
                  onChange={e => setIndispo({ ...indispo, fin: e.target.value })} />
              </div>
            )}
            <div className="flex gap-3 pt-1">
              <button onClick={() => setIndispo(null)} className="flex-1 py-2.5 border border-gray-200 rounded-xl text-sm text-gray-600">Annuler</button>
              <button onClick={async () => {
                if (!user) return;
                const d0 = new Date(`${indispo.date}T${indispo.journee ? '00:00' : indispo.debut}`);
                const d1 = new Date(`${indispo.date}T${indispo.journee ? '23:59' : indispo.fin}`);
                if (d1 <= d0) { alert("L'heure de fin doit être après l'heure de début."); return; }
                const { error } = await supabase.from('agenda_events').insert({
                  uid: user.uid, pro_profile_id: activeProfileId,
                  titre: indispo.titre.trim() || 'Indisponible', type: 'indisponible',
                  date_debut: d0.toISOString(), date_fin: d1.toISOString(),
                  duree_minutes: Math.round((d1.getTime() - d0.getTime()) / 60000),
                  ...(indispo.praticien ? { praticien_profile_id: indispo.praticien } : {}),
                });
                if (error) { alert(error.message); return; }
                setIndispo(null);
                alert('Indisponibilité enregistrée.');
              }} className="flex-1 py-2.5 text-white rounded-xl text-sm font-semibold" style={{ backgroundColor: TEAL }}>Enregistrer</button>
            </div>
          </div>
        </div>
      )}

      {/* Navigation semaine */}
      <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-4 mb-4">
        <div className="flex items-center justify-between mb-3">
          <button onClick={() => { setSlots({}); setWeekStart(d => { const n = new Date(d); n.setDate(d.getDate() - 7); return n; }); }}
            className="p-2 rounded-lg hover:bg-gray-100 transition-colors text-lg font-bold" style={{ color: TEAL }}>‹</button>
          <span className="text-sm font-semibold" style={{ fontFamily: 'Galey, sans-serif' }}>
            Semaine du {weekStart.getDate()} {MOIS[weekStart.getMonth()]}
          </span>
          <button onClick={() => { setSlots({}); setWeekStart(d => { const n = new Date(d); n.setDate(d.getDate() + 7); return n; }); }}
            className="p-2 rounded-lg hover:bg-gray-100 transition-colors text-lg font-bold" style={{ color: TEAL }}>›</button>
        </div>
      </div>

      {/* Actions */}
      <div className="flex gap-2 mb-2">
        <button onClick={() => {
            setEditingKey(null);
            setAddDate(toDateStr(days[0] && days[0] > new Date() ? days[0] : new Date()));
            setAddStart('09:00'); setAddEnd('10:00'); setAddMode('disponible');
            setAddType(null); setAddDomicile(false); setAddPrestationId(null);
            setAddTypeGarde(null); setAddCapacite(1);
            setShowAddModal(true);
          }}
          className="flex-1 py-3 rounded-xl text-sm font-semibold text-white flex items-center justify-center gap-2"
          style={{ background: TEAL, fontFamily: 'Galey, sans-serif' }}>
          + Nouvelle plage
        </button>
        <button onClick={() => setShowRepModal(true)} disabled={dispCount === 0 || replicating}
          className="px-4 py-3 rounded-xl text-sm font-semibold border-2 transition-colors disabled:opacity-40 flex items-center gap-1"
          style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}>
          🔁 Répliquer
        </button>
      </div>
      <p className="text-xs text-gray-400 mb-3" style={{ fontFamily: 'Galey, sans-serif' }}>
        Glissez sur une plage horaire libre pour créer un créneau.
      </p>
      {recurrence && (
        <div className="mb-3 rounded-xl border px-3 py-2.5 text-sm flex flex-wrap items-center gap-2"
          style={{ borderColor: `${TEAL}55`, background: `${TEAL}0D`, fontFamily: 'Galey, sans-serif' }}>
          <span className="flex-1 min-w-[200px] text-gray-700">
            <b style={{ color: TEAL }}>Semaine type active</b> depuis le {new Date(`${recurrence.depuis}T12:00:00`).toLocaleDateString('fr-FR')} — renouvelée automatiquement sur 12 mois.
            <span className="block text-xs text-gray-500">{resumeSemaine(recurrence.semaine)}</span>
          </span>
          <button onClick={() => { setRepChoice('sans_fin'); setShowRepModal(true); }}
            className="text-xs font-semibold px-3 py-1.5 rounded-lg border" style={{ borderColor: TEAL, color: TEAL }}>Modifier</button>
          <button onClick={async () => {
            if (!confirm('Arrêter la semaine type ? Les créneaux ne seront plus prolongés.')) return;
            const suppr = confirm('Supprimer aussi les créneaux libres à venir de cette semaine type ? (OK = supprimer, Annuler = les garder)');
            try {
              const n = await arreterRecurrence(recurrence.id, suppr);
              setRecurrence(null);
              if (suppr) alert(`${n} créneau(x) libre(s) supprimé(s).`);
              loadSlots();
            } catch (e) { alert((e as Error).message); }
          }} className="text-xs font-semibold px-3 py-1.5 rounded-lg border border-gray-200 text-gray-600">Arrêter</button>
        </div>
      )}

      {/* Grille semaine */}
      {loadingSlots ? (
        <div className="flex justify-center py-12 text-sm text-gray-400">Chargement…</div>
      ) : (
        <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-3">
          <CreneauxWeekGrid
            days={days}
            rangesByDay={rangesByDay}
            rdvsByDay={rdvsByDay}
            onCreateRange={(day, start, end) => {
              setEditingKey(null);
              setAddDate(toDateStr(day)); setAddStart(start); setAddEnd(end); setAddMode('disponible');
              setAddType(null); setAddDomicile(false); setAddPrestationId(null);
              setAddTypeGarde(null); setAddCapacite(1);
              setShowAddModal(true);
            }}
            onTapRange={(day, r) => {
              const range = r as SlotRange;
              const key = `${toDateStr(day)}_${range.start}`;
              setEditingKey({ day, range });
              setAddDate(toDateStr(day)); setAddStart(range.start); setAddEnd(range.end); setAddMode(range.statut);
              setAddType(range.type ?? null); setAddDomicile(range.domicile ?? false);
              setAddPrestationId(slotPrestationIds[key] ?? null);
              setAddTypeGarde(range.typeGarde ?? null); setAddCapacite(slotCapacite[key] ?? 1);
              setShowAddModal(true);
            }}
            onCopyDay={openCopyDay}
          />
        </div>
      )}

      {/* Modal — Nouvelle plage */}
      {showAddModal && (
        <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/50 px-4"
          onClick={() => { setShowAddModal(false); setEditingKey(null); }}>
          <div className="bg-white rounded-t-3xl sm:rounded-2xl shadow-2xl w-full max-w-sm p-6 space-y-5"
            onClick={e => e.stopPropagation()}>
            <h3 className="font-bold text-base text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>
              {editingKey ? 'Modifier la plage' : 'Nouvelle plage'}
            </h3>

            {/* Mode Disponible / Bloqué */}
            <div className="flex gap-2">
              {(['disponible', 'bloque'] as const).map(m => {
                const col = m === 'disponible' ? GREEN : ORANGE;
                return (
                  <button key={m} onClick={() => setAddMode(m)}
                    className="flex-1 py-2.5 rounded-xl text-sm font-semibold border-2 transition-all"
                    style={{
                      background: addMode === m ? `${col}18` : 'white',
                      borderColor: addMode === m ? col : '#e5e7eb',
                      color: addMode === m ? (m === 'disponible' ? '#4A7A32' : '#E65100') : '#6B7280',
                      fontFamily: 'Galey, sans-serif',
                    }}>
                    {m === 'disponible' ? '✓ Disponible' : '🚫 Bloqué'}
                  </button>
                );
              })}
            </div>

            {/* Sélecteurs d'heure */}
            <div className="flex items-center gap-3">
              <div className="flex-1">
                <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide block mb-1.5">De</label>
                <input type="time" step="900" value={addStart}
                  onChange={e => setAddStart(snapTo15(e.target.value || addStart))}
                  className="w-full border-2 border-gray-200 rounded-xl px-3 py-3 text-xl font-bold text-center focus:outline-none focus:border-[#0C5C6C] text-[#1E2025]"
                  style={{ fontFamily: 'Galey, sans-serif' }} />
              </div>
              <span className="text-2xl text-gray-400 mt-6">→</span>
              <div className="flex-1">
                <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide block mb-1.5">À</label>
                <input type="time" step="900" value={addEnd}
                  onChange={e => setAddEnd(snapTo15(e.target.value || addEnd))}
                  className="w-full border-2 border-gray-200 rounded-xl px-3 py-3 text-xl font-bold text-center focus:outline-none focus:border-[#0C5C6C] text-[#1E2025]"
                  style={{ fontFamily: 'Galey, sans-serif' }} />
              </div>
            </div>

            {timeToMins(addEnd) <= timeToMins(addStart) && (
              <p className="text-xs text-red-500">L&apos;heure de fin doit être après l&apos;heure de début.</p>
            )}

            {/* Type de prestation (éducateur/comportementaliste uniquement) */}
            {catPro === 'education' && addMode === 'disponible' && (
              <div>
                <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide block mb-1.5">
                  Réservé à
                </label>
                <div className="flex gap-2">
                  {([['individuel', '🎓 Individuel'], ['collectif', '👥 Collectif'], [null, 'Les deux']] as const).map(([v, label]) => (
                    <button key={label} onClick={() => setAddType(v)}
                      className="flex-1 py-2 rounded-xl text-xs font-semibold border-2 transition-all"
                      style={{
                        background: addType === v ? '#7B5EA718' : 'white',
                        borderColor: addType === v ? '#7B5EA7' : '#e5e7eb',
                        color: addType === v ? '#7B5EA7' : '#6B7280',
                        fontFamily: 'Galey, sans-serif',
                      }}>
                      {label}
                    </button>
                  ))}
                </div>
              </div>
            )}

            {catPro === 'education' && addMode === 'disponible' && addType === 'collectif' && coursCollectifs.length > 0 && (
              <div>
                <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide block mb-1.5">
                  Cours associé (optionnel)
                </label>
                <select value={addPrestationId ?? ''} onChange={e => setAddPrestationId(e.target.value || null)}
                  className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm">
                  <option value="">Aucun</option>
                  {coursCollectifs.map(c => <option key={c.id} value={c.id}>{c.nom}</option>)}
                </select>
              </div>
            )}

            {(catPro === 'education' || catPro === 'sante' || catPro === 'toilettage') && addMode === 'disponible' && (() => {
              const accent = catPro === 'education' ? '#7B5EA7' : '#0C5C6C';
              return (
                <div className="rounded-xl p-3 flex items-center justify-between gap-4"
                  style={{ background: `${accent}0F`, border: `1.5px solid ${accent}59` }}>
                  <div className="flex items-center gap-2">
                    <span style={{ color: addDomicile ? accent : '#9CA3AF' }}>🏠</span>
                    <span className="text-sm font-bold text-gray-800" style={{ fontFamily: 'Galey, sans-serif' }}>
                      Proposer ce créneau à domicile
                    </span>
                  </div>
                  <button type="button" onClick={() => setAddDomicile(v => !v)}
                    className="relative w-11 h-6 rounded-full transition-colors flex-shrink-0"
                    style={{ backgroundColor: addDomicile ? accent : '#D1D5DB' }}>
                    <span className="absolute top-0.5 left-0.5 w-5 h-5 bg-white rounded-full transition-transform"
                      style={{ transform: addDomicile ? 'translateX(20px)' : 'translateX(0)' }} />
                  </button>
                </div>
              );
            })()}

            {/* Type de créneau (pet sitting uniquement) — calqué sur l'appli */}
            {catPro === 'garde' && addMode === 'disponible' && (
              <div className="rounded-xl p-3" style={{ background: '#0C5C6C0A', border: `1px solid ${TEAL}33` }}>
                <p className="text-xs font-bold mb-2" style={{ color: TEAL, fontFamily: 'Galey, sans-serif' }}>
                  Type de créneau
                </p>
                <div className="flex flex-wrap gap-2 mb-3">
                  {([[null, 'Les deux'], ['journee', '🌙 Garde à la journée'], ['prestation', '🦮 Promenade & visite']] as const).map(([v, label]) => (
                    <button key={label} type="button" onClick={() => setAddTypeGarde(v)}
                      className="px-3 py-1.5 rounded-full text-xs font-semibold border-2 transition-all"
                      style={{
                        background: addTypeGarde === v ? TEAL : '#F3F4F6',
                        borderColor: addTypeGarde === v ? TEAL : '#e5e7eb',
                        color: addTypeGarde === v ? 'white' : '#6B7280',
                        fontFamily: 'Galey, sans-serif',
                      }}>
                      {label}
                    </button>
                  ))}
                </div>
                <div className="flex items-center justify-between">
                  <span className="text-xs font-semibold" style={{ color: TEAL, fontFamily: 'Galey, sans-serif' }}>
                    {addTypeGarde === 'prestation' ? 'Prestations simultanées' : 'Nombre de places'}
                  </span>
                  <div className="flex items-center gap-3">
                    <button type="button" disabled={addCapacite <= 1} onClick={() => setAddCapacite(c => Math.max(1, c - 1))}
                      className="w-7 h-7 rounded-full border flex items-center justify-center disabled:opacity-30"
                      style={{ borderColor: TEAL, color: TEAL }}>−</button>
                    <span className="text-sm font-bold w-5 text-center" style={{ fontFamily: 'Galey, sans-serif' }}>{addCapacite}</span>
                    <button type="button" disabled={addCapacite >= 10} onClick={() => setAddCapacite(c => Math.min(10, c + 1))}
                      className="w-7 h-7 rounded-full border flex items-center justify-center disabled:opacity-30"
                      style={{ borderColor: TEAL, color: TEAL }}>+</button>
                  </div>
                </div>
              </div>
            )}

            <div className="flex gap-3">
              {editingKey && (
                <button
                  onClick={async () => {
                    setShowAddModal(false);
                    await deleteRange(toDateStr(editingKey.day), editingKey.range);
                    setEditingKey(null);
                  }}
                  className="flex-1 py-2.5 rounded-xl border-2 border-red-200 text-sm font-semibold text-red-500">
                  Supprimer
                </button>
              )}
              <button onClick={() => { setShowAddModal(false); setEditingKey(null); }}
                className="flex-1 py-2.5 rounded-xl border border-gray-200 text-sm font-semibold text-gray-500">
                Annuler
              </button>
              <button
                onClick={async () => {
                  if (timeToMins(addEnd) <= timeToMins(addStart)) return;
                  setShowAddModal(false);
                  if (editingKey) await deleteRange(toDateStr(editingKey.day), editingKey.range);
                  await applyRange(addDate, addStart, addEnd, addMode, addMode === 'disponible' ? addType : null, addMode === 'disponible' && addDomicile,
                    addMode === 'disponible' && addType === 'collectif' ? addPrestationId : null,
                    addMode === 'disponible' ? addTypeGarde : null,
                    addMode === 'disponible' ? addCapacite : 1);
                  await loadSlots();
                  setEditingKey(null);
                  setAddType(null);
                  setAddDomicile(false);
                  setAddPrestationId(null);
                  setAddTypeGarde(null);
                  setAddCapacite(1);
                }}
                disabled={saving || timeToMins(addEnd) <= timeToMins(addStart)}
                className="flex-1 py-2.5 rounded-xl text-sm font-semibold text-white disabled:opacity-50"
                style={{ background: addMode === 'disponible' ? GREEN : ORANGE, fontFamily: 'Galey, sans-serif' }}>
                {saving ? '…' : 'Appliquer'}
              </button>
            </div>
          </div>
        </div>
      )}

      {/* Modal répliquer */}
      {showRepModal && (
        <div className="fixed inset-0 bg-black/40 flex items-center justify-center z-50 p-4">
          <div className="bg-white rounded-2xl p-6 w-full max-w-sm shadow-xl">
            <h3 className="font-bold text-base mb-1" style={{ fontFamily: 'Galey, sans-serif' }}>Répliquer les créneaux</h3>
            <p className="text-sm text-gray-500 mb-4">{dispCount} créneau(x) disponibles à répliquer.</p>
            <div className="flex flex-col gap-2.5 mb-5">
              {([['4sem', '4 semaines suivantes'], ['annee', '12 mois'], ['perso', 'Date personnalisée…'], ['sans_fin', 'Sans fin (renouvelé automatiquement)']] as const).map(([v, l]) => (
                <label key={v} className="flex items-center gap-2 cursor-pointer text-sm font-medium" style={{ fontFamily: 'Galey, sans-serif' }}>
                  <input type="radio" name="rep" checked={repChoice === v} onChange={() => setRepChoice(v)} style={{ accentColor: TEAL }} />
                  {l}
                </label>
              ))}
              {repChoice === 'perso' && (
                <input type="date" value={repEndDate} onChange={e => setRepEndDate(e.target.value)}
                  className="mt-1 px-3 py-2 border border-gray-200 rounded-xl text-sm w-full focus:outline-none" />
              )}
              {repChoice === 'sans_fin' && (
                <p className="text-xs text-gray-500" style={{ fontFamily: 'Galey, sans-serif' }}>
                  Cette semaine devient votre semaine type : créneaux créés sur 12 mois, puis prolongés chaque nuit. Les créneaux que vous supprimez (congés) ne reviennent pas.
                  {recurrence ? ' Elle remplace la semaine type actuelle (créneaux libres à venir remplacés, réservations gardées).' : ''}
                </p>
              )}
            </div>
            <div className="flex gap-2">
              <button onClick={() => setShowRepModal(false)}
                className="flex-1 py-2.5 rounded-xl border border-gray-200 text-sm font-semibold text-gray-500">Annuler</button>
              <button onClick={handleReplicate}
                className="flex-1 py-2.5 rounded-xl text-sm font-semibold text-white" style={{ background: TEAL }}>Répliquer</button>
            </div>
          </div>
        </div>
      )}

      {replicating && (
        <div className="fixed inset-0 bg-black/20 flex items-center justify-center z-50">
          <div className="bg-white rounded-2xl px-8 py-5 text-sm font-semibold shadow-xl"
            style={{ fontFamily: 'Galey, sans-serif', color: TEAL }}>
            Réplication en cours…
          </div>
        </div>
      )}

      {/* Modal copier un jour vers d'autres jours de la semaine */}
      {showCopyModal && copySourceDay && (
        <div className="fixed inset-0 bg-black/40 flex items-center justify-center z-50 p-4"
          onClick={() => setShowCopyModal(false)}>
          <div className="bg-white rounded-2xl p-6 w-full max-w-sm shadow-xl" onClick={e => e.stopPropagation()}>
            <h3 className="font-bold text-base mb-1" style={{ fontFamily: 'Galey, sans-serif' }}>
              Copier {JOURS_FULL[copySourceDay.getDay() === 0 ? 6 : copySourceDay.getDay() - 1]} vers…
            </h3>
            <p className="text-sm text-gray-500 mb-4">Choisissez un ou plusieurs jours de cette semaine.</p>
            <div className="flex flex-col gap-2.5 mb-5">
              {days.filter(d => !sameDay(d, copySourceDay)).map(d => {
                const key = toDateStr(d);
                const checked = copyTargetDays.has(key);
                return (
                  <label key={key} className="flex items-center gap-2 cursor-pointer text-sm font-medium" style={{ fontFamily: 'Galey, sans-serif' }}>
                    <input type="checkbox" checked={checked} style={{ accentColor: TEAL }}
                      onChange={() => setCopyTargetDays(prev => {
                        const n = new Set(prev);
                        if (n.has(key)) n.delete(key); else n.add(key);
                        return n;
                      })} />
                    {JOURS_FULL[d.getDay() === 0 ? 6 : d.getDay() - 1]} {d.getDate()} {MOIS[d.getMonth()]}
                  </label>
                );
              })}
            </div>
            <div className="flex gap-2">
              <button onClick={() => setShowCopyModal(false)}
                className="flex-1 py-2.5 rounded-xl border border-gray-200 text-sm font-semibold text-gray-500">Annuler</button>
              <button onClick={handleCopyDay} disabled={copyTargetDays.size === 0}
                className="flex-1 py-2.5 rounded-xl text-sm font-semibold text-white disabled:opacity-40" style={{ background: TEAL }}>Copier</button>
            </div>
          </div>
        </div>
      )}

      {copying && (
        <div className="fixed inset-0 bg-black/20 flex items-center justify-center z-50">
          <div className="bg-white rounded-2xl px-8 py-5 text-sm font-semibold shadow-xl"
            style={{ fontFamily: 'Galey, sans-serif', color: TEAL }}>
            Copie en cours…
          </div>
        </div>
      )}
    </div>
  );
}
