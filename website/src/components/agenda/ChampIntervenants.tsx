'use client';
// Champ « Intervenants » : noms sélectionnés, bouton ouvrant la sélection
// multiple (cases à cocher + « Valider la sélection »).
// Miroir appli : ChampIntervenants (lib/utils/intervenants.dart).

import { useState } from 'react';
import type { Personne } from '@/lib/intervenants';

export default function ChampIntervenants({ personnes, selection, onChange, className = '' }: {
  personnes: Personne[];
  selection: string[];
  onChange: (uids: string[]) => void;
  className?: string;
}) {
  const [ouvert, setOuvert] = useState(false);
  const [brouillon, setBrouillon] = useState<string[]>([]);
  const choisis = selection.filter(u => personnes.some(p => p.uid === u));

  function ouvrir() { setBrouillon(choisis); setOuvert(true); }
  function valider() {
    // Ordre de la liste (le premier reste l'intervenant principal).
    onChange(personnes.filter(p => brouillon.includes(p.uid)).map(p => p.uid));
    setOuvert(false);
  }

  return (
    <>
      <button type="button" onClick={ouvrir} aria-haspopup="dialog"
        className={`w-full min-h-[42px] flex items-center gap-2 border border-gray-200 rounded-xl px-3 py-2 text-left bg-white hover:border-[#0C5C6C]/50 ${className}`}>
        <span className="flex-1 min-w-0 flex flex-wrap gap-1.5">
          {choisis.length === 0
            ? <span className="text-sm text-gray-400">Aucun intervenant</span>
            : choisis.map(u => (
                <span key={u} className="text-xs font-semibold px-2.5 py-1 rounded-full bg-[#E8F4F6] text-[#0C5C6C]">
                  {personnes.find(p => p.uid === u)?.nom}
                </span>
              ))}
        </span>
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} className="text-gray-400 flex-shrink-0" aria-hidden>
          <path d="M6 9l6 6 6-6" strokeLinecap="round" strokeLinejoin="round" />
        </svg>
      </button>

      {ouvert && (
        <div className="fixed inset-0 z-[70] bg-black/40 flex items-end sm:items-center justify-center p-4" onClick={() => setOuvert(false)}>
          <div className="bg-white rounded-2xl w-full max-w-sm p-5 shadow-xl" onClick={e => e.stopPropagation()}
            role="dialog" aria-modal="true" aria-label="Intervenants" style={{ fontFamily: 'Galey, sans-serif' }}>
            <div className="flex items-center justify-between gap-2">
              <h3 className="text-lg font-bold text-[#1E2025]">Intervenants</h3>
              {brouillon.length > 0 && (
                <button type="button" onClick={() => setBrouillon([])} className="text-sm text-gray-500 hover:underline">Tout décocher</button>
              )}
            </div>
            <p className="text-sm text-gray-500 mt-0.5">Sélectionnez une ou plusieurs personnes.</p>
            <div className="mt-3 max-h-72 overflow-y-auto -mx-1">
              {personnes.map(p => (
                <label key={p.uid} className="flex items-center gap-3 min-h-11 px-1 rounded-lg cursor-pointer hover:bg-gray-50 text-[15px] text-[#1E2025]">
                  <input type="checkbox" checked={brouillon.includes(p.uid)} className="w-5 h-5 accent-[#0C5C6C]"
                    onChange={e => setBrouillon(b => e.target.checked ? [...b, p.uid] : b.filter(x => x !== p.uid))} />
                  {p.nom}
                </label>
              ))}
            </div>
            <button type="button" onClick={valider}
              className="w-full mt-4 min-h-11 rounded-xl text-sm font-semibold text-white bg-[#0C5C6C] hover:bg-[#094F5D]">
              {brouillon.length === 0 ? 'Valider (aucun intervenant)' : `Valider la sélection (${brouillon.length})`}
            </button>
          </div>
        </div>
      )}
    </>
  );
}
