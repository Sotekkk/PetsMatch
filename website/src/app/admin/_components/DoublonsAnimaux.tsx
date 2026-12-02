'use client';
// Administration — doublons de fiches animaux : groupes (même identification,
// ou même nom + date de naissance sur le même compte), fiches côte à côte avec
// ce qui leur est rattaché ; « Fusionner » (choix de la fiche gardée, aperçu,
// tout ou rien côté serveur) ou « Prévenir le propriétaire ».
// Route : /api/admin/animaux/doublons (migration_admin_doublons_animaux.sql).
import { useCallback, useEffect, useState } from 'react';
import { apiFetch } from '@/lib/api-fetch';
import { Badge, fmtDate, typeBadge } from './ui';

interface Ref { tbl: string; col: string; nb: number }
interface Fiche {
  id: string; nom: string | null; espece: string | null; race: string | null; sexe: string | null;
  identification: string | null; date_naissance: string | null; statut: string | null; photo_url: string | null;
  created_at: string | null; proprietaire: { nom: string; type: string | null }; refs: Ref[];
}
interface Groupe { cle: string; motif: string; fiches: Fiche[] }

const TEAL = '#0C5C6C';
const LIB: Record<string, string> = {
  animaux_proprietes: 'propriétaires', vaccinations: 'vaccins', vermifuges: 'vermifuges', antiparasitaires: 'antiparasitaires',
  traitements: 'traitements', poids: 'pesées', documents_animaux: 'documents', registre_sanitaire: 'registre sanitaire',
  registre_mouvements: 'registre E/S', journal_medical: 'journal médical', gestations: 'gestations', cessions: 'cessions',
  plan_taches: 'tâches', visites: 'visites', animal_access: 'accès pros', annonces: 'annonces', pension_entrees: 'séjours pension',
  rdv: 'rendez-vous', chaleurs: 'chaleurs', saillies: 'saillies',
};

export default function DoublonsAnimaux() {
  const [groupes, setGroupes] = useState<Groupe[] | null>(null);
  const [erreur, setErreur] = useState('');
  const [garder, setGarder] = useState<Record<string, string>>({});
  const [enCours, setEnCours] = useState<string | null>(null);
  const [message, setMessage] = useState('');

  const charger = useCallback(async () => {
    setErreur('');
    const r = await apiFetch('/api/admin/animaux/doublons');
    const j = await r.json().catch(() => ({})) as { groupes?: Groupe[]; error?: string };
    if (!r.ok) { setErreur(j.error ?? 'Chargement impossible'); setGroupes([]); return; }
    const gs = j.groupes ?? [];
    setGroupes(gs);
    // Fiche gardée proposée : celle qui a le plus d'éléments rattachés (sinon la plus ancienne).
    setGarder(Object.fromEntries(gs.map(g => [g.cle,
      [...g.fiches].sort((a, b) => total(b) - total(a))[0].id])));
  }, []);
  useEffect(() => { void charger(); }, [charger]);

  const total = (f: Fiche) => f.refs.reduce((n, r) => n + Number(r.nb), 0);

  async function fusionner(g: Groupe) {
    const k = garder[g.cle];
    const gardee = g.fiches.find(f => f.id === k);
    const autres = g.fiches.filter(f => f.id !== k);
    if (!gardee) return;
    const detail = autres.map(f => `« ${f.nom || 'sans nom'} » (${f.refs.map(r => `${r.nb} ${LIB[r.tbl] ?? r.tbl}`).join(', ') || 'rien de rattaché'})`).join('\n');
    if (!confirm(`Garder « ${gardee.nom || 'sans nom'} » et y fusionner :\n${detail}\n\nTout ce qui est rattaché passe sur la fiche gardée, ses champs vides sont complétés, puis le doublon est supprimé. Continuer ?`)) return;
    setEnCours(g.cle); setMessage('');
    const bilans: string[] = [];
    for (const f of autres) {
      const r = await apiFetch('/api/admin/animaux/doublons', {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ action: 'fusionner', garder: k, supprimer: f.id }),
      });
      const j = await r.json().catch(() => ({})) as { bilan?: { deplaces: number; lignes_en_double_supprimees: number; champs_completes: number }; error?: string };
      if (!r.ok) { bilans.push(`${f.nom || f.id} : ${j.error ?? 'échec'}`); continue; }
      bilans.push(`${f.nom || f.id} fusionné : ${j.bilan?.deplaces ?? 0} élément(s) déplacé(s), ${j.bilan?.champs_completes ?? 0} champ(s) complété(s)`);
    }
    setMessage(bilans.join(' · '));
    setEnCours(null);
    await charger();
  }

  async function prevenir(g: Groupe) {
    setEnCours(`${g.cle}|p`); setMessage('');
    const r = await apiFetch('/api/admin/animaux/doublons', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action: 'prevenir', ids: g.fiches.map(f => f.id) }),
    });
    const j = await r.json().catch(() => ({})) as { prevenus?: number; error?: string };
    setMessage(r.ok ? `${j.prevenus ?? 0} propriétaire(s) prévenu(s).` : (j.error ?? 'Envoi impossible'));
    setEnCours(null);
  }

  if (groupes === null) return <div className="flex justify-center py-16"><div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" /></div>;
  return (
    <div className="space-y-3">
      {erreur && <p className="text-sm text-red-700 bg-red-50 rounded-xl px-3 py-2">{erreur}</p>}
      {message && <p className="text-sm text-[#0C5C6C] bg-[#0C5C6C]/5 rounded-xl px-3 py-2">{message}</p>}
      {groupes.length === 0 && !erreur && <p className="text-sm text-gray-400 py-10 text-center">Aucun doublon détecté.</p>}
      {groupes.map(g => (
        <div key={g.cle} className="bg-white rounded-2xl border border-gray-100 p-4">
          <div className="flex flex-wrap items-center gap-2 mb-3">
            <Badge label={g.motif === 'identification' ? 'Même identification' : 'Même nom et date de naissance — à vérifier'}
              color={g.motif === 'identification' ? '#dc2626' : '#D97706'} />
            <span className="text-sm text-gray-500">{g.fiches.length} fiches</span>
            <div className="ml-auto flex gap-2">
              <button disabled={!!enCours} onClick={() => void prevenir(g)}
                className="text-sm px-3 py-1.5 rounded-xl border border-gray-200 hover:bg-gray-50 disabled:opacity-50">Prévenir le propriétaire</button>
              <button disabled={!!enCours} onClick={() => void fusionner(g)}
                className="text-sm px-3 py-1.5 rounded-xl text-white disabled:opacity-50" style={{ background: TEAL }}>
                {enCours === g.cle ? 'Fusion…' : 'Fusionner'}
              </button>
            </div>
          </div>
          <div className="grid gap-3" style={{ gridTemplateColumns: `repeat(auto-fit, minmax(220px, 1fr))` }}>
            {g.fiches.map(f => (
              <label key={f.id} className={`rounded-xl border p-3 cursor-pointer ${garder[g.cle] === f.id ? 'border-[#0C5C6C] bg-[#0C5C6C]/5' : 'border-gray-100'}`}>
                <div className="flex items-center gap-2">
                  <input type="radio" name={g.cle} checked={garder[g.cle] === f.id} onChange={() => setGarder(x => ({ ...x, [g.cle]: f.id }))} />
                  <span className="text-xs font-semibold" style={{ color: TEAL }}>{garder[g.cle] === f.id ? 'Fiche gardée' : 'Doublon'}</span>
                </div>
                <div className="flex items-center gap-2 mt-2">
                  {f.photo_url ? <img src={f.photo_url} alt="" className="w-12 h-12 rounded-lg object-cover" />
                    : <div className="w-12 h-12 rounded-lg bg-gray-100" />}
                  <div className="min-w-0">
                    <p className="font-semibold text-gray-800 truncate">{f.nom || 'Sans nom'}</p>
                    <p className="text-xs text-gray-400 truncate">{[f.espece, f.race, f.sexe].filter(Boolean).join(' · ')}</p>
                  </div>
                </div>
                <dl className="mt-2 text-xs text-gray-600 space-y-0.5">
                  <div><span className="text-gray-400">Identification : </span><span className="font-mono">{f.identification || '—'}</span></div>
                  <div><span className="text-gray-400">Né le : </span>{f.date_naissance ? fmtDate(f.date_naissance) : '—'}</div>
                  <div className="flex items-center gap-1 flex-wrap"><span className="text-gray-400">Propriétaire : </span>{f.proprietaire.nom} {typeBadge(f.proprietaire.type)}</div>
                  <div><span className="text-gray-400">Statut : </span>{f.statut || '—'} · <span className="text-gray-400">créée le </span>{fmtDate(f.created_at)}</div>
                  <div><span className="text-gray-400">Rattaché : </span>{f.refs.length ? f.refs.map(r => `${r.nb} ${LIB[r.tbl] ?? r.tbl}`).join(', ') : 'rien'}</div>
                  <div className="font-mono text-[10px] text-gray-300 break-all">{f.id}</div>
                </dl>
              </label>
            ))}
          </div>
        </div>
      ))}
    </div>
  );
}
