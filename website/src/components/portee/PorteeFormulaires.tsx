'use client';

// Fenêtres de saisie du tableau de bord de portée : observation, alimentation
// et sevrage, réglages (photo, seuils des pesées).
// Miroir appli : portee_dashboard_page.dart.
import { useState, type ReactNode } from 'react';
import { supabase } from '@/lib/supabase';
import { uploadPhoto } from '@/lib/upload-media';
import { useAuth } from '@/lib/auth-context';
import { moiIntervenant } from '@/lib/registre-source';
import Icone from '@/components/portee/Icone';
import { enregistrerReglagesPortee, type AlimentationPortee, type ObservationPortee } from '@/lib/portee-donnees';
import {
  CATEGORIES_OBSERVATION, MODES_ALIMENTATION, jourLocal, type ChiotPortee, type ReglagesPortee,
} from '@/lib/portee-suivi';

const iCls = 'w-full border border-gray-200 rounded-lg px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30 focus:border-[#0C5C6C]';
const lCls = 'block text-xs font-semibold text-gray-600 mb-1';

function Fenetre({ titre, icone, onClose, children, pied }: { titre: string; icone: string; onClose: () => void; children: ReactNode; pied: ReactNode }) {
  return (
    <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/40 p-0 sm:p-4" role="dialog" aria-modal="true" aria-label={titre}>
      <div className="bg-white w-full sm:max-w-lg max-h-[94vh] flex flex-col rounded-t-2xl sm:rounded-2xl">
        <div className="flex items-center gap-3 px-5 pt-5 pb-3 border-b border-gray-100">
          <Icone nom={icone} className="w-5 h-5 text-[#0C5C6C]" />
          <h2 className="flex-1 font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>{titre}</h2>
          <button type="button" onClick={onClose} className="p-1.5 rounded-lg text-gray-400 hover:bg-gray-100" aria-label="Fermer"><Icone nom="fermer" className="w-5 h-5" /></button>
        </div>
        <div className="overflow-y-auto px-5 py-4 space-y-4">{children}</div>
        <div className="px-5 py-4 border-t border-gray-100">{pied}</div>
      </div>
    </div>
  );
}

function Pied({ erreur, saving, libelle, onClose, onValider, desactive }: { erreur: string; saving: boolean; libelle: string; onClose: () => void; onValider: () => void; desactive?: boolean }) {
  return (
    <>
      {erreur && <p className="text-sm text-red-600 mb-3" role="alert">{erreur}</p>}
      <div className="flex justify-end gap-3">
        <button type="button" onClick={onClose} className="h-10 px-4 rounded-lg border border-gray-200 text-sm font-semibold text-gray-600 hover:bg-gray-50">Annuler</button>
        <button type="button" onClick={onValider} disabled={saving || desactive}
          className="h-10 px-4 rounded-lg bg-[#0C5C6C] hover:bg-[#094F5D] text-white text-sm font-semibold disabled:opacity-50">
          {saving ? 'Enregistrement…' : libelle}
        </button>
      </div>
    </>
  );
}

// ── Observation ──────────────────────────────────────────────────────────────

export function ObservationModal({ pid, chiots, initial, onClose, onSaved }: {
  pid: string;
  chiots: ChiotPortee[];
  /** Observation à corriger (son auteur uniquement). */
  initial?: ObservationPortee | null;
  onClose: () => void;
  onSaved: () => void;
}) {
  const { user, userData } = useAuth();
  const [date, setDate] = useState(initial?.date ?? jourLocal());
  const [categorie, setCategorie] = useState(initial?.categorie ?? 'generale');
  const [commentaire, setCommentaire] = useState(initial?.commentaire ?? '');
  const [ids, setIds] = useState<string[]>(initial?.animaux_ids ?? []);
  const [photos, setPhotos] = useState<string[]>(initial?.photos ?? []);
  const [fichiers, setFichiers] = useState<File[]>([]);
  const [saving, setSaving] = useState(false);
  const [erreur, setErreur] = useState('');

  const basculer = (id: string) => setIds(v => (v.includes(id) ? v.filter(x => x !== id) : [...v, id]));

  async function valider() {
    if (!commentaire.trim()) { setErreur('Le commentaire est obligatoire.'); return; }
    if (date > jourLocal()) { setErreur("La date de l'observation ne peut pas être dans le futur."); return; }
    if (!user) return;
    setSaving(true); setErreur('');
    try {
      const nouvelles = await Promise.all(fichiers.map((f, i) => uploadPhoto(f, `animaux/${user.uid}/portee_${pid.replace(/[^\w-]/g, '')}_${Date.now()}_${i}.jpg`)));
      const ligne = {
        portee_id: pid, date, categorie, commentaire: commentaire.trim(),
        animaux_ids: ids.length === chiots.length ? [] : ids,
        photos: [...photos, ...nouvelles],
      };
      const { error } = initial
        ? await supabase.from('portee_observations').update(ligne).eq('id', initial.id)
        : await supabase.from('portee_observations').insert({ ...ligne, auteur_nom: moiIntervenant(userData) || null });
      if (error) throw new Error(error.message);
      onSaved();
    } catch (e) {
      setErreur(`Enregistrement impossible : ${(e as Error).message}`);
      setSaving(false);
    }
  }

  return (
    <Fenetre titre={initial ? "Modifier l'observation" : 'Observation de portée'} icone="note" onClose={onClose}
      pied={<Pied erreur={erreur} saving={saving} libelle="Enregistrer" onClose={onClose} onValider={valider} />}>
      <div className="grid grid-cols-2 gap-3">
        <label className={lCls}>Date
          <input type="date" value={date} max={jourLocal()} onChange={e => setDate(e.target.value)} className={`${iCls} mt-1 font-normal`} />
        </label>
        <label className={lCls}>Catégorie
          <select value={categorie} onChange={e => setCategorie(e.target.value)} className={`${iCls} mt-1 font-normal bg-white`}>
            {CATEGORIES_OBSERVATION.map(c => <option key={c.value} value={c.value}>{c.label}</option>)}
          </select>
        </label>
      </div>
      <label className={lCls}>Commentaire *
        <textarea value={commentaire} onChange={e => setCommentaire(e.target.value)} rows={3} className={`${iCls} mt-1 font-normal resize-none`}
          placeholder="Ex : début d'ouverture des yeux pour deux chiots" />
      </label>
      <div>
        <p className={lCls}>Chiots concernés</p>
        <div className="flex flex-wrap gap-1.5">
          {chiots.map(c => {
            const on = ids.includes(c.id);
            return (
              <button key={c.id} type="button" onClick={() => basculer(c.id)} aria-pressed={on}
                className={`text-xs font-semibold px-2.5 py-1 rounded-lg border ${on ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]' : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'}`}>
                {c.nom?.trim() || 'Sans nom'}
              </button>
            );
          })}
        </div>
        <p className="text-[11px] text-gray-500 mt-1">Aucun sélectionné : l&apos;observation concerne toute la portée.</p>
      </div>
      <div>
        <p className={lCls}>Photos</p>
        <div className="flex flex-wrap gap-2">
          {photos.map(url => (
            <div key={url} className="relative w-16 h-16 rounded-lg overflow-hidden bg-gray-100">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={url} alt="" className="w-full h-full object-cover" />
              <button type="button" onClick={() => setPhotos(p => p.filter(x => x !== url))} aria-label="Retirer la photo"
                className="absolute top-0.5 right-0.5 bg-white/90 rounded p-0.5 text-gray-600"><Icone nom="fermer" className="w-3 h-3" /></button>
            </div>
          ))}
          {fichiers.map((f, i) => (
            <div key={i} className="relative w-16 h-16 rounded-lg overflow-hidden bg-gray-100">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={URL.createObjectURL(f)} alt="" className="w-full h-full object-cover" />
              <button type="button" onClick={() => setFichiers(p => p.filter((_, j) => j !== i))} aria-label="Retirer la photo"
                className="absolute top-0.5 right-0.5 bg-white/90 rounded p-0.5 text-gray-600"><Icone nom="fermer" className="w-3 h-3" /></button>
            </div>
          ))}
          {photos.length + fichiers.length < 6 && (
            <label className="w-16 h-16 rounded-lg border border-dashed border-gray-300 flex items-center justify-center text-gray-400 hover:border-[#0C5C6C] hover:text-[#0C5C6C] cursor-pointer">
              <Icone nom="photo" className="w-5 h-5" titre="Ajouter une photo" />
              <input type="file" accept="image/*" multiple className="sr-only"
                onChange={e => { const l = [...(e.target.files ?? [])]; setFichiers(p => [...p, ...l].slice(0, 6 - photos.length)); e.target.value = ''; }} />
            </label>
          )}
        </div>
      </div>
    </Fenetre>
  );
}

// ── Alimentation & sevrage ───────────────────────────────────────────────────

export function AlimentationModal({ pid, actuelle, onClose, onSaved }: {
  pid: string;
  actuelle: AlimentationPortee | null;
  onClose: () => void;
  onSaved: () => void;
}) {
  const { userData } = useAuth();
  const [dateEffet, setDateEffet] = useState(jourLocal());
  const [mode, setMode] = useState(actuelle?.mode ?? 'maternel');
  const [sevrage, setSevrage] = useState(actuelle?.date_debut_sevrage ?? '');
  const [aliment, setAliment] = useState(actuelle?.aliment ?? '');
  const [frequence, setFrequence] = useState(actuelle?.frequence ?? '');
  const [quantites, setQuantites] = useState(actuelle?.quantites ?? '');
  const [complements, setComplements] = useState(actuelle?.complements ?? '');
  const [digestif, setDigestif] = useState(actuelle?.observations_digestives ?? '');
  const [saving, setSaving] = useState(false);
  const [erreur, setErreur] = useState('');

  async function valider() {
    if (dateEffet > jourLocal()) { setErreur("La date du changement ne peut pas être dans le futur."); return; }
    setSaving(true); setErreur('');
    const v = (s: string) => s.trim() || null;
    // Nouvelle ligne à chaque modification : l'historique reste intact.
    const { error } = await supabase.from('portee_alimentation').insert({
      portee_id: pid, date_effet: dateEffet, mode, date_debut_sevrage: sevrage || null,
      aliment: v(aliment), frequence: v(frequence), quantites: v(quantites), complements: v(complements),
      observations_digestives: v(digestif), auteur_nom: moiIntervenant(userData) || null,
    });
    setSaving(false);
    if (error) { setErreur(`Enregistrement impossible : ${error.message}`); return; }
    onSaved();
  }

  return (
    <Fenetre titre="Alimentation et sevrage" icone="repas" onClose={onClose}
      pied={<Pied erreur={erreur} saving={saving} libelle="Enregistrer" onClose={onClose} onValider={valider} />}>
      <div className="grid grid-cols-2 gap-3">
        <label className={lCls}>En vigueur depuis le
          <input type="date" value={dateEffet} max={jourLocal()} onChange={e => setDateEffet(e.target.value)} className={`${iCls} mt-1 font-normal`} />
        </label>
        <label className={lCls}>Début du sevrage
          <input type="date" value={sevrage} onChange={e => setSevrage(e.target.value)} className={`${iCls} mt-1 font-normal`} />
        </label>
      </div>
      <label className={lCls}>Mode d&apos;alimentation
        <select value={mode} onChange={e => setMode(e.target.value)} className={`${iCls} mt-1 font-normal bg-white`}>
          {MODES_ALIMENTATION.map(m => <option key={m.value} value={m.value}>{m.label}</option>)}
        </select>
      </label>
      <label className={lCls}>Aliment utilisé
        <input value={aliment} onChange={e => setAliment(e.target.value)} placeholder="Marque, gamme, lait maternisé…" className={`${iCls} mt-1 font-normal`} />
      </label>
      <div className="grid grid-cols-2 gap-3">
        <label className={lCls}>Fréquence des repas
          <input value={frequence} onChange={e => setFrequence(e.target.value)} placeholder="Ex : 4 repas / jour" className={`${iCls} mt-1 font-normal`} />
        </label>
        <label className={lCls}>Quantités
          <input value={quantites} onChange={e => setQuantites(e.target.value)} placeholder="Ex : 40 g / chiot / repas" className={`${iCls} mt-1 font-normal`} />
        </label>
      </div>
      <label className={lCls}>Compléments alimentaires
        <input value={complements} onChange={e => setComplements(e.target.value)} className={`${iCls} mt-1 font-normal`} />
      </label>
      <label className={lCls}>Observations digestives
        <textarea value={digestif} onChange={e => setDigestif(e.target.value)} rows={2} className={`${iCls} mt-1 font-normal resize-none`} />
      </label>
      <p className="text-[11px] text-gray-500">L&apos;ancienne alimentation reste consultable dans l&apos;historique.</p>
    </Fenetre>
  );
}

// ── Réglages : photo et seuils ───────────────────────────────────────────────

export function ReglagesPorteeModal({ pid, photoUrl, reglages, onClose, onSaved }: {
  pid: string;
  photoUrl: string | null;
  reglages: ReglagesPortee;
  onClose: () => void;
  onSaved: () => void;
}) {
  const { user } = useAuth();
  const [stag, setStag] = useState(String(reglages.seuil_stagnation_pct).replace('.', ','));
  const [perte, setPerte] = useState(String(reglages.seuil_perte_pct).replace('.', ','));
  const [delai, setDelai] = useState(String(reglages.delai_pesee_jours));
  const [fichier, setFichier] = useState<File | null>(null);
  const [saving, setSaving] = useState(false);
  const [erreur, setErreur] = useState('');

  async function valider() {
    const s = parseFloat(stag.replace(',', '.')), p = parseFloat(perte.replace(',', '.')), d = parseInt(delai, 10);
    if (!(s >= 0) || !(p >= 0) || !(d >= 1)) { setErreur('Valeurs invalides : nombres positifs attendus (délai : 1 jour minimum).'); return; }
    if (!user) return;
    setSaving(true); setErreur('');
    try {
      const photo = fichier ? await uploadPhoto(fichier, `animaux/${user.uid}/portee_${pid.replace(/[^\w-]/g, '')}_couverture.jpg`) : photoUrl;
      const e = await enregistrerReglagesPortee(pid, { photo_url: photo, seuil_stagnation_pct: s, seuil_perte_pct: p, delai_pesee_jours: d });
      if (e) throw new Error(e);
      onSaved();
    } catch (e) {
      setErreur(`Enregistrement impossible : ${(e as Error).message}`);
      setSaving(false);
    }
  }

  return (
    <Fenetre titre="Réglages de la portée" icone="reglages" onClose={onClose}
      pied={<Pied erreur={erreur} saving={saving} libelle="Enregistrer" onClose={onClose} onValider={valider} />}>
      <div>
        <p className={lCls}>Photo de la portée</p>
        <div className="flex items-center gap-3">
          <div className="w-20 h-16 rounded-lg overflow-hidden bg-[#EDF2F2] flex items-center justify-center text-[#8B9FA1]">
            {fichier || photoUrl
              // eslint-disable-next-line @next/next/no-img-element
              ? <img src={fichier ? URL.createObjectURL(fichier) : photoUrl!} alt="" className="w-full h-full object-cover" />
              : <Icone nom="image" className="w-6 h-6" />}
          </div>
          <label className="h-9 px-3 inline-flex items-center gap-1.5 rounded-lg border border-gray-200 text-sm font-semibold text-[#0C5C6C] hover:bg-gray-50 cursor-pointer">
            <Icone nom="photo" />Choisir une photo
            <input type="file" accept="image/*" className="sr-only" onChange={e => setFichier(e.target.files?.[0] ?? null)} />
          </label>
        </div>
      </div>
      <div className="border-t border-gray-100 pt-4">
        <p className="text-sm font-semibold text-[#1F2A2E]">Seuils de vigilance des pesées</p>
        <p className="text-xs text-gray-500 mt-0.5 mb-3">Ils servent à signaler un chiot à surveiller. Ce n&apos;est pas un diagnostic : en cas de doute, demandez l&apos;avis de votre vétérinaire.</p>
        <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
          <label className={lCls}>Stagnation sous (% / jour)
            <input inputMode="decimal" value={stag} onChange={e => setStag(e.target.value)} className={`${iCls} mt-1 font-normal`} />
          </label>
          <label className={lCls}>Perte au-delà de (%)
            <input inputMode="decimal" value={perte} onChange={e => setPerte(e.target.value)} className={`${iCls} mt-1 font-normal`} />
          </label>
          <label className={lCls}>Pesée manquante après (jours)
            <input inputMode="numeric" value={delai} onChange={e => setDelai(e.target.value)} className={`${iCls} mt-1 font-normal`} />
          </label>
        </div>
      </div>
    </Fenetre>
  );
}
