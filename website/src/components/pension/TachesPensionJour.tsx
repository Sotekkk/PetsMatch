'use client';
// Pension : tâches de protocole du jour et en retard des séjours en cours,
// regroupées par tâche — valider (une tâche ou tout le groupe) et attribuer
// à un employé. Page /pension/taches et tableau de bord pension (compact).
// Miroir appli : PensionTachesJour (lib/pages/pro/pension_taches_jour_page.dart).
import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import {
  attribuerTachesPension, chargerTachesPension, employesPension, validerTachesPension,
  type EmployePension, type GroupeTaches,
} from '@/lib/pension-taches-jour';

const TEAL = '#0C5C6C';
const ROUGE = '#B3261E';
const jm = (iso: string) => { const [, m, d] = iso.slice(0, 10).split('-'); return `${d}/${m}`; };

export default function TachesPensionJour({ proUid, proProfileId, monUid, monProfileId, compact = false, onChange }: {
  proUid: string; proProfileId: string | null; monUid: string; monProfileId: string | null;
  /** Tableau de bord : 4 groupes au plus, lien vers la page complète. */
  compact?: boolean; onChange?: (nb: number) => void;
}) {
  const [groupes, setGroupes] = useState<GroupeTaches[] | null>(null);
  const [employes, setEmployes] = useState<EmployePension[]>([]);
  const [enCours, setEnCours] = useState<string | null>(null);
  const [erreur, setErreur] = useState('');

  const charger = useCallback(async () => {
    const [g, e] = await Promise.all([chargerTachesPension(proUid, proProfileId), employesPension(proUid, proProfileId)]);
    setGroupes(g); setEmployes(e);
    onChange?.(g.reduce((n, x) => n + x.taches.length, 0));
  }, [proUid, proProfileId, onChange]);
  useEffect(() => { void charger(); }, [charger]);

  async function agir(cle: string, f: () => Promise<void>) {
    setEnCours(cle); setErreur('');
    try { await f(); await charger(); } catch (e) { setErreur(`Action impossible : ${(e as Error).message}`); }
    setEnCours(null);
  }
  const nomEmp = (uid: string | null) => employes.find(e => e.uid === uid)?.nom ?? (uid === proUid ? 'Moi' : uid ? 'Employé' : null);

  const choixEmploye = (ids: string[], valeur: string | null, cle: string, petit = false) => employes.length > 0 && (
    <select value={valeur ?? ''} disabled={enCours === cle}
      onChange={e => { const emp = employes.find(x => x.uid === e.target.value) ?? null; void agir(cle, () => attribuerTachesPension(ids, emp)); }}
      className={`border border-gray-200 rounded-lg bg-white text-gray-700 ${petit ? 'text-[11px] px-1.5 py-0.5' : 'text-xs px-2 py-1'}`}>
      <option value="">{petit ? 'Attribuer…' : 'Attribuer le groupe…'}</option>
      {employes.map(e => <option key={e.uid} value={e.uid}>{e.nom}</option>)}
    </select>
  );

  if (groupes === null) return <p className="text-sm text-gray-400">Chargement…</p>;
  if (groupes.length === 0) return <p className="text-sm text-gray-400">Aucune tâche de protocole à faire.</p>;
  const visibles = compact ? groupes.slice(0, 4) : groupes;

  return (
    <div className="space-y-3" style={{ fontFamily: 'Galey, sans-serif' }}>
      {erreur && <p className="text-sm text-red-700 bg-red-50 rounded-xl px-3 py-2">{erreur}</p>}
      {visibles.map(g => {
        const cleG = `${g.titre}|${g.retard}`;
        const ids = g.taches.map(x => x.id);
        const memeEmp = g.taches.every(x => x.assigned_to === g.taches[0].assigned_to) ? g.taches[0].assigned_to : null;
        return (
          <div key={cleG} className="border border-gray-100 rounded-xl p-3">
            <div className="flex flex-wrap items-center gap-2">
              <p className="flex-1 min-w-[140px] text-sm font-bold text-[#1E2025]">
                {g.titre}{g.retard && <span className="ml-1.5 text-[11px] font-semibold" style={{ color: ROUGE }}>en retard</span>}
              </p>
              {choixEmploye(ids, memeEmp, `${cleG}|a`)}
              <button disabled={enCours === `${cleG}|v`} onClick={() => void agir(`${cleG}|v`, () => validerTachesPension(ids, monUid, monProfileId))}
                className="text-xs font-semibold text-white px-3 py-1 rounded-lg disabled:opacity-50" style={{ background: TEAL }}>
                {enCours === `${cleG}|v` ? '…' : g.taches.length > 1 ? `Tout valider (${g.taches.length})` : 'Valider'}
              </button>
            </div>
            {!compact && (
              <div className="mt-2 divide-y divide-gray-50">
                {g.taches.map(x => (
                  <div key={x.id} className="flex flex-wrap items-center gap-2 py-1.5">
                    <span className="flex-1 min-w-[120px] text-sm text-gray-700">
                      {x.lieu || x.animal_nom || 'Pension'}
                      {g.retard && <span className="text-[11px] text-gray-400"> · {jm(x.date_prevue)}</span>}
                      {x.assigned_to && <span className="text-[11px] text-[#0C5C6C]"> · {nomEmp(x.assigned_to)}</span>}
                    </span>
                    {choixEmploye([x.id], x.assigned_to, `${x.id}|a`, true)}
                    <button disabled={enCours === `${x.id}|v`} onClick={() => void agir(`${x.id}|v`, () => validerTachesPension([x.id], monUid, monProfileId))}
                      className="text-[11px] font-semibold px-2 py-0.5 rounded-lg border disabled:opacity-50" style={{ color: TEAL, borderColor: TEAL }}>
                      {enCours === `${x.id}|v` ? '…' : 'Valider'}
                    </button>
                  </div>
                ))}
              </div>
            )}
            {compact && (
              <p className="mt-1 text-xs text-gray-500">
                {g.taches.map(x => x.lieu || x.animal_nom || 'Pension').filter((v, i, a) => a.indexOf(v) === i).join(', ')}
                {memeEmp && <span className="text-[#0C5C6C]"> · {nomEmp(memeEmp)}</span>}
              </p>
            )}
          </div>
        );
      })}
      {compact && (
        <Link href="/pension/taches" className="block text-sm font-semibold text-[#0C5C6C] hover:underline">
          {groupes.length > 4 ? `Voir les ${groupes.length} tâches →` : 'Détail par logement et animal →'}
        </Link>
      )}
    </div>
  );
}
