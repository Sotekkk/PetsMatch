'use client';

// Courbes de poids de la portée : une courbe par chiot (couleur stable),
// pesées réelles uniquement — un intervalle sans pesée plus long que le
// délai de la portée est tracé en pointillés, sans point inventé.
import { useMemo, useState } from 'react';
import Link from 'next/link';
import {
  ageJours, fmtDate, libelleJ, peseesTriees, poidsLabel, suiviPoids, COULEUR_NIVEAU,
  type ChiotPortee, type PeseePortee, type ReglagesPortee,
} from '@/lib/portee-suivi';

const PERIODES = [
  { v: 0, label: 'Tout' }, { v: 7, label: '7 j' }, { v: 14, label: '14 j' }, { v: 30, label: '30 j' },
];

export default function CourbesPortee({ chiots, pesees, couleurs, naissance, reglages, hauteur = 240, compact = false, lienFiche }: {
  chiots: ChiotPortee[];
  pesees: PeseePortee[];
  couleurs: Record<string, string>;
  naissance: string | null;
  reglages: ReglagesPortee;
  hauteur?: number;
  /** Tableau de bord : légende réduite. */
  compact?: boolean;
  lienFiche: (id: string) => string;
}) {
  const [masques, setMasques] = useState<Set<string>>(new Set());
  const [periode, setPeriode] = useState(0);
  const [survol, setSurvol] = useState<{ id: string; i: number } | null>(null);

  const parChiot = useMemo(() => {
    const m: Record<string, PeseePortee[]> = {};
    for (const p of pesees) (m[p.animal_id] ??= []).push(p);
    for (const k of Object.keys(m)) m[k] = peseesTriees(m[k]);
    return m;
  }, [pesees]);

  const avecPesees = chiots.filter(c => (parChiot[c.id] ?? []).length > 0);
  const visibles = avecPesees.filter(c => !masques.has(c.id));

  const derniereDate = useMemo(() => pesees.reduce((m, p) => (p.date > m ? p.date : m), ''), [pesees]);
  const debut = periode && derniereDate ? new Date(new Date(derniereDate).getTime() - periode * 86400000).toISOString().slice(0, 16) : '';

  // Abscisse : âge en jours (date de naissance connue) ou jours depuis la 1re pesée.
  const origine = naissance ?? pesees.map(p => p.date).sort()[0] ?? null;
  const x = (iso: string) => (origine ? (new Date(iso).getTime() - new Date(origine.slice(0, 10) + 'T00:00').getTime()) / 86400000 : 0);

  const series = visibles.map(c => ({
    c, pts: (parChiot[c.id] ?? []).filter(p => !debut || p.date >= debut).map(p => ({ p, x: x(p.date), y: p.kg })),
  })).filter(s => s.pts.length);

  const W = 640, H = hauteur, L = 50, R = 14, T = 14, B = 28;
  const w = W - L - R, h = H - T - B;
  const tous = series.flatMap(s => s.pts);
  let minX = Math.min(...tous.map(p => p.x)), maxX = Math.max(...tous.map(p => p.x));
  let minY = Math.min(...tous.map(p => p.y)), maxY = Math.max(...tous.map(p => p.y));
  if (!tous.length) { minX = 0; maxX = 1; minY = 0; maxY = 1; }
  if (maxX - minX < 1) { maxX = minX + 1; }
  const padY = Math.max((maxY - minY) * 0.12, maxY * 0.05, 0.01);
  minY = Math.max(0, minY - padY); maxY = maxY + padY;
  const cx = (v: number) => L + ((v - minX) / (maxX - minX)) * w;
  const cy = (v: number) => T + h - ((v - minY) / (maxY - minY)) * h;
  const enG = maxY < 1.2;
  const axeY = (kg: number) => (enG ? `${Math.round(kg * 1000)} g` : `${kg.toFixed(1).replace('.', ',')} kg`);
  const ticksX = Array.from({ length: 6 }, (_, i) => minX + ((maxX - minX) * i) / 5);
  const ticksY = Array.from({ length: 5 }, (_, i) => minY + ((maxY - minY) * i) / 4);

  const sel = survol ? series.find(s => s.c.id === survol.id)?.pts[survol.i] : undefined;
  const basculer = (id: string) => setMasques(prev => {
    const n = new Set(prev);
    if (n.has(id)) n.delete(id); else n.add(id);
    return n;
  });

  if (!avecPesees.length) {
    return <p className="text-sm text-gray-500 py-10 text-center">Aucune pesée enregistrée pour l&apos;instant.</p>;
  }

  return (
    <div>
      <div className="flex flex-wrap items-center justify-between gap-2 mb-2">
        <div className="inline-flex rounded-lg border border-gray-200 p-0.5" role="group" aria-label="Période">
          {PERIODES.map(p => (
            <button key={p.v} type="button" onClick={() => setPeriode(p.v)}
              className={`px-2.5 py-1 text-xs font-semibold rounded-md ${periode === p.v ? 'bg-[#0C5C6C] text-white' : 'text-gray-600 hover:bg-gray-50'}`}>
              {p.label}
            </button>
          ))}
        </div>
        <div className="flex items-center gap-3 text-[11px] text-gray-500">
          <span className="inline-flex items-center gap-1"><span className="w-2.5 h-2.5 rounded-full border-2 border-[#B3261E]" />Perte</span>
          <span className="inline-flex items-center gap-1"><span className="w-2.5 h-2.5 rounded-full border-2 border-[#D98A2B]" />Stagnation</span>
          <span className="inline-flex items-center gap-1"><span className="w-4 border-t-2 border-dashed border-gray-400" />Pesée manquante</span>
        </div>
      </div>
      <div className={compact ? '' : 'lg:flex lg:gap-4'}>
        <div className="relative flex-1 min-w-0">
          <svg viewBox={`0 0 ${W} ${H}`} className="w-full h-auto" role="img" aria-label="Courbes de poids des chiots" onMouseLeave={() => setSurvol(null)}>
            {ticksY.map((v, i) => (
              <g key={i}>
                <line x1={L} x2={W - R} y1={cy(v)} y2={cy(v)} stroke="#EEF0F1" />
                <text x={L - 6} y={cy(v) + 3} textAnchor="end" fontSize="10" fill="#8B9599">{axeY(v)}</text>
              </g>
            ))}
            {ticksX.map((v, i) => (
              <text key={i} x={cx(v)} y={H - 8} textAnchor="middle" fontSize="10" fill="#8B9599">
                {naissance ? libelleJ(Math.round(v)) : `${Math.round(v)} j`}
              </text>
            ))}
            {series.map(({ c, pts }) => {
              const col = couleurs[c.id] ?? '#2F7F8F';
              return (
                <g key={c.id}>
                  {pts.slice(1).map((pt, i) => {
                    const prev = pts[i];
                    const trou = pt.x - prev.x > reglages.delai_pesee_jours;
                    return <line key={i} x1={cx(prev.x)} y1={cy(prev.y)} x2={cx(pt.x)} y2={cy(pt.y)} stroke={col} strokeWidth={2}
                      strokeDasharray={trou ? '4 4' : undefined} strokeLinecap="round" opacity={survol && survol.id !== c.id ? 0.35 : 1} />;
                  })}
                  {pts.map((pt, i) => {
                    const niv = i > 0 ? suiviPoids([pts[i - 1].p, pt.p], reglages).niveau : 'insuffisant';
                    const anneau = niv === 'perte' ? '#B3261E' : niv === 'stagnation' ? '#D98A2B' : null;
                    return (
                      <g key={pt.p.id} onMouseEnter={() => setSurvol({ id: c.id, i })} onClick={() => setSurvol({ id: c.id, i })} style={{ cursor: 'pointer' }}>
                        <circle cx={cx(pt.x)} cy={cy(pt.y)} r={10} fill="transparent" />
                        {anneau && <circle cx={cx(pt.x)} cy={cy(pt.y)} r={6.5} fill="white" stroke={anneau} strokeWidth={2} />}
                        <circle cx={cx(pt.x)} cy={cy(pt.y)} r={survol?.id === c.id && survol.i === i ? 4.5 : 3.2} fill={col} />
                      </g>
                    );
                  })}
                </g>
              );
            })}
          </svg>
          {sel && survol && (() => {
            const c = chiots.find(k => k.id === survol.id);
            const age = ageJours(c?.date_naissance ?? naissance, sel.p.date);
            const gauche = (cx(sel.x) / W) * 100;
            return (
              <div className="pointer-events-none absolute z-10 bg-white border border-gray-200 shadow-md rounded-lg px-3 py-2 text-xs"
                style={{ left: `${Math.min(Math.max(gauche, 12), 78)}%`, top: `${(cy(sel.y) / H) * 100}%`, transform: 'translate(-50%, calc(-100% - 10px))' }}>
                <p className="font-semibold text-[#1F2A2E] flex items-center gap-1.5">
                  <span className="w-2 h-2 rounded-full" style={{ background: couleurs[survol.id] }} />{c?.nom?.trim() || 'Sans nom'}
                </p>
                <p className="text-[#1F2A2E] font-bold mt-0.5">{poidsLabel(sel.y)}</p>
                <p className="text-gray-500">{fmtDate(sel.p.date)}{sel.p.date.slice(11, 16) !== '12:00' ? ` à ${sel.p.date.slice(11, 16)}` : ''}{age != null ? ` · ${libelleJ(age)}` : ''}</p>
              </div>
            );
          })()}
        </div>
        <ul className={compact ? 'mt-2 flex flex-wrap gap-x-3 gap-y-1' : 'mt-3 lg:mt-0 lg:w-56 flex flex-wrap lg:flex-col gap-x-3 gap-y-1.5'}>
          {avecPesees.map(c => {
            const s = suiviPoids(parChiot[c.id] ?? [], reglages);
            const off = masques.has(c.id);
            return (
              <li key={c.id} className="flex items-center gap-1.5 text-xs">
                <button type="button" onClick={() => basculer(c.id)} aria-pressed={!off}
                  className={`inline-flex items-center gap-1.5 rounded px-1 py-0.5 hover:bg-gray-50 ${off ? 'text-gray-400' : 'text-[#1F2A2E]'}`}
                  title={off ? 'Afficher la courbe' : 'Masquer la courbe'}>
                  <span className="w-2.5 h-2.5 rounded-full border-2" style={{ borderColor: couleurs[c.id], background: off ? 'transparent' : couleurs[c.id] }} />
                  <span className={`font-semibold ${off ? 'line-through' : ''}`}>{c.nom?.trim() || 'Sans nom'}</span>
                </button>
                {!compact && s.derniere && (
                  <span className="text-gray-500">{poidsLabel(s.derniere.kg)}
                    {s.niveau !== 'insuffisant' && <span style={{ color: COULEUR_NIVEAU[s.niveau].fg }}> ({s.variationPct! >= 0 ? '+' : '−'}{Math.abs(s.variationPct!).toFixed(0)} %)</span>}
                  </span>
                )}
                {!compact && <Link href={lienFiche(c.id)} className="text-[#0C5C6C] hover:underline ml-auto lg:ml-1">Courbe</Link>}
              </li>
            );
          })}
        </ul>
      </div>
    </div>
  );
}
