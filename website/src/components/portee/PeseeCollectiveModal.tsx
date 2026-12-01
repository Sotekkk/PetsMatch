'use client';

// Pesée collective : un tableau, un poids par chiot, une seule validation.
// Chaque pesée rejoint la courbe du chiot (table poids) ; la fiche suit
// (trigger pm_poids_courbe_vers_fiche). Champ vide = chiot non pesé, jamais 0 g.
// Miroir appli : PeseeCollectiveSheet (portee_dashboard_page.dart).
import { useMemo, useRef, useState } from 'react';
import { supabase } from '@/lib/supabase';
import { thumbUrl } from '@/lib/upload-media';
import Icone from '@/components/portee/Icone';
import { estFemelle, estMale, jourLocal, poidsLabel, signe, suiviPoids, type ChiotPortee, type PeseePortee } from '@/lib/portee-suivi';

function lireNombre(v: string): number | null {
  const n = parseFloat(v.replace(',', '.').trim());
  return Number.isFinite(n) && n > 0 ? n : null;
}

export default function PeseeCollectiveModal({ chiots, pesees, onClose, onSaved }: {
  chiots: ChiotPortee[];
  pesees: PeseePortee[];
  onClose: () => void;
  onSaved: () => void;
}) {
  const maintenant = new Date();
  const [jour, setJour] = useState(jourLocal(maintenant));
  const [heure, setHeure] = useState(`${String(maintenant.getHours()).padStart(2, '0')}:${String(maintenant.getMinutes()).padStart(2, '0')}`);
  const derniers = useMemo(() => {
    const m: Record<string, PeseePortee | null> = {};
    for (const c of chiots) m[c.id] = suiviPoids(pesees.filter(p => p.animal_id === c.id)).derniere;
    return m;
  }, [chiots, pesees]);
  const [unite, setUnite] = useState<'g' | 'kg'>(() => Object.values(derniers).some(p => p && p.kg >= 1.5) ? 'kg' : 'g');
  const [valeurs, setValeurs] = useState<Record<string, string>>({});
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [saving, setSaving] = useState(false);
  const [erreur, setErreur] = useState('');
  const champs = useRef<Record<string, HTMLInputElement | null>>({});

  const kgDe = (id: string) => {
    const n = lireNombre(valeurs[id] ?? '');
    return n == null ? null : unite === 'g' ? n / 1000 : n;
  };
  const saisis = chiots.filter(c => kgDe(c.id) != null);
  const invalides = chiots.filter(c => (valeurs[c.id] ?? '').trim() && kgDe(c.id) == null);

  async function valider() {
    if (invalides.length) { setErreur(`Poids illisible pour ${invalides.map(c => c.nom || 'un chiot').join(', ')}.`); return; }
    if (!saisis.length) { setErreur('Renseignez au moins un poids.'); return; }
    if (jour > jourLocal()) { setErreur('La date de pesée ne peut pas être dans le futur.'); return; }
    setSaving(true); setErreur('');
    const lignes = saisis.map(c => ({
      id: crypto.randomUUID(), animal_id: c.id, valeur: Math.round(kgDe(c.id)! * 1000) / 1000, date: jour,
      notes: notes[c.id]?.trim() || null,
      extra_data: { heure, pesee_collective: true },
    }));
    const { error } = await supabase.from('poids').insert(lignes);
    setSaving(false);
    if (error) { setErreur(`Enregistrement impossible : ${error.message}`); return; }
    onSaved();
  }

  function suivant(i: number) {
    const prochain = chiots[i + 1];
    if (prochain) champs.current[prochain.id]?.focus();
  }

  const iCls = 'border border-gray-200 rounded-lg px-2.5 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30 focus:border-[#0C5C6C]';

  return (
    <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/40 p-0 sm:p-4" role="dialog" aria-modal="true" aria-labelledby="titre-pesee">
      <div className="bg-white w-full sm:max-w-3xl max-h-[94vh] flex flex-col rounded-t-2xl sm:rounded-2xl">
        <div className="flex items-center gap-3 px-5 pt-5 pb-3 border-b border-gray-100">
          <Icone nom="balance" className="w-5 h-5 text-[#0C5C6C]" />
          <div className="flex-1">
            <h2 id="titre-pesee" className="font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>Pesée collective</h2>
            <p className="text-xs text-gray-500">Tab ou Entrée pour passer au chiot suivant. Un champ vide n&apos;est pas enregistré.</p>
          </div>
          <button type="button" onClick={onClose} className="p-1.5 rounded-lg text-gray-400 hover:bg-gray-100" aria-label="Fermer"><Icone nom="fermer" className="w-5 h-5" /></button>
        </div>

        <div className="px-5 py-3 flex flex-wrap items-end gap-3 border-b border-gray-100">
          <label className="text-xs font-semibold text-gray-600">Date
            <input type="date" value={jour} max={jourLocal()} onChange={e => setJour(e.target.value)} className={`${iCls} block mt-1`} />
          </label>
          <label className="text-xs font-semibold text-gray-600">Heure
            <input type="time" value={heure} onChange={e => setHeure(e.target.value)} className={`${iCls} block mt-1`} />
          </label>
          <div className="text-xs font-semibold text-gray-600">Unité
            <div className="mt-1 inline-flex rounded-lg border border-gray-200 p-0.5">
              {(['g', 'kg'] as const).map(u => (
                <button key={u} type="button" onClick={() => setUnite(u)}
                  className={`px-3 py-1.5 text-xs font-semibold rounded-md ${unite === u ? 'bg-[#0C5C6C] text-white' : 'text-gray-600'}`}>{u}</button>
              ))}
            </div>
          </div>
        </div>

        <div className="overflow-y-auto flex-1">
          <table className="w-full text-sm">
            <thead className="sticky top-0 bg-gray-50 text-[11px] uppercase tracking-wide text-gray-500">
              <tr>
                <th className="text-left font-semibold px-5 py-2">Chiot</th>
                <th className="text-right font-semibold px-2 py-2 hidden sm:table-cell">Dernier poids</th>
                <th className="text-left font-semibold px-2 py-2">Nouveau poids</th>
                <th className="text-right font-semibold px-2 py-2">Variation</th>
                <th className="text-left font-semibold px-2 pr-5 py-2 hidden md:table-cell">Commentaire</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-gray-100">
              {chiots.map((c, i) => {
                const der = derniers[c.id];
                const kg = kgDe(c.id);
                const diffG = der && kg != null ? Math.round((kg - der.kg) * 1000) : null;
                const pct = der && kg != null && der.kg > 0 ? ((kg - der.kg) / der.kg) * 100 : null;
                const coul = diffG == null ? 'text-gray-400' : diffG < 0 ? 'text-[#B3261E]' : diffG === 0 ? 'text-[#A3610B]' : 'text-[#3F7A2E]';
                return (
                  <tr key={c.id}>
                    <td className="px-5 py-2">
                      <div className="flex items-center gap-2.5">
                        <div className="w-9 h-9 rounded-full overflow-hidden bg-[#EDF2F2] shrink-0 flex items-center justify-center text-[#8B9FA1]">
                          {c.photo_url
                            // eslint-disable-next-line @next/next/no-img-element
                            ? <img src={thumbUrl(c.photo_url, 80)} alt="" className="w-full h-full object-cover" />
                            : <Icone nom="patte" className="w-4 h-4" />}
                        </div>
                        <div className="min-w-0">
                          <p className="font-semibold text-[#1F2A2E] truncate flex items-center gap-1">
                            {c.nom?.trim() || 'Sans nom'}
                            {estMale(c.sexe) && <Icone nom="male" className="w-3.5 h-3.5 text-[#2F7F8F]" titre="Mâle" />}
                            {estFemelle(c.sexe) && <Icone nom="femelle" className="w-3.5 h-3.5 text-[#C0567A]" titre="Femelle" />}
                          </p>
                          <p className="text-[11px] text-gray-500 sm:hidden">{der ? `Dernier : ${poidsLabel(der.kg)}` : 'Jamais pesé'}</p>
                        </div>
                      </div>
                    </td>
                    <td className="px-2 py-2 text-right text-gray-600 hidden sm:table-cell whitespace-nowrap">{der ? poidsLabel(der.kg) : '—'}</td>
                    <td className="px-2 py-2">
                      <div className="flex items-center gap-1">
                        <input ref={el => { champs.current[c.id] = el; }} type="text" inputMode="decimal" autoFocus={i === 0}
                          value={valeurs[c.id] ?? ''} aria-label={`Nouveau poids de ${c.nom || 'ce chiot'}`}
                          onChange={e => setValeurs(v => ({ ...v, [c.id]: e.target.value }))}
                          onKeyDown={e => { if (e.key === 'Enter') { e.preventDefault(); suivant(i); } }}
                          className={`${iCls} w-24 text-right ${(valeurs[c.id] ?? '').trim() && kg == null ? 'border-red-400' : ''}`} />
                        <span className="text-xs text-gray-500">{unite}</span>
                      </div>
                    </td>
                    <td className={`px-2 py-2 text-right whitespace-nowrap font-semibold ${coul}`}>
                      {diffG == null ? '—' : <>{signe(diffG)} g<span className="block text-[11px] font-normal">{signe(pct ?? 0, 1)} %</span></>}
                    </td>
                    <td className="px-2 pr-5 py-2 hidden md:table-cell">
                      <input type="text" value={notes[c.id] ?? ''} onChange={e => setNotes(n => ({ ...n, [c.id]: e.target.value }))}
                        aria-label={`Commentaire pour ${c.nom || 'ce chiot'}`} placeholder="Facultatif" className={`${iCls} w-full`} />
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>

        <div className="px-5 py-4 border-t border-gray-100">
          {erreur && <p className="text-sm text-red-600 mb-3" role="alert">{erreur}</p>}
          <div className="flex items-center gap-3">
            <p className="text-xs text-gray-500 flex-1">{saisis.length}/{chiots.length} chiot{chiots.length > 1 ? 's' : ''} pesé{saisis.length > 1 ? 's' : ''}</p>
            <button type="button" onClick={onClose} className="h-10 px-4 rounded-lg border border-gray-200 text-sm font-semibold text-gray-600 hover:bg-gray-50">Annuler</button>
            <button type="button" onClick={valider} disabled={saving || !saisis.length}
              className="h-10 px-4 rounded-lg bg-[#0C5C6C] hover:bg-[#094F5D] text-white text-sm font-semibold disabled:opacity-50">
              {saving ? 'Enregistrement…' : `Enregistrer ${saisis.length || ''} pesée${saisis.length > 1 ? 's' : ''}`}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
}
