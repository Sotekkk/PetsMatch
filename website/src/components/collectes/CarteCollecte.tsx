'use client';
// Carte publique d'une collecte (fil « Collectes & solidarité », profil public
// de l'association) : visuel, type, titre, association, objectif et
// progression quand les données sont disponibles, bouton de participation,
// favori. Miroir appli : lib/pages/annonces/collectes/carte_collecte.dart.

import Link from 'next/link';
import { Icone, BORDURE, OMBRE } from '@/components/dashboard/kit';
import {
  TYPES_COLLECTE, besoinsTries, estEnCours, euros, jaugeFinanciere, libelleStatut, progressionBesoin,
  nombre, type Collecte,
} from '@/lib/collectes';

export const VIOLET = '#6D3FC8';
export const VERT_COLLECTE = '#2F7D3A';

export function PuceTypeCollecte({ type }: { type: Collecte['type_collecte'] }) {
  const f = type === 'financiere';
  return (
    <span className="inline-flex items-center gap-1.5 text-xs font-semibold px-2.5 py-1 rounded-full"
      style={f ? { color: '#9F1239', background: '#FFE4E6' } : { color: VERT_COLLECTE, background: '#EAF5EC' }}>
      <Icone nom={f ? 'euro' : 'caisse'} taille={13} />{TYPES_COLLECTE[type].libelle}
    </span>
  );
}

/** Barre de progression (reçu plein, promis en clair). */
export function Barre({ pct, promis = 0, couleur }: { pct: number; promis?: number; couleur: string }) {
  return (
    <div className="h-2 rounded-full bg-[#ECEEF0] overflow-hidden flex" aria-hidden>
      <div className="h-full" style={{ width: `${Math.min(100, pct)}%`, background: couleur }} />
      {promis > 0 && <div className="h-full" style={{ width: `${promis}%`, background: `${couleur}55` }} />}
    </div>
  );
}

export function BoutonDonHelloAsso({ url, plein = true }: { url: string; plein?: boolean }) {
  return (
    <a href={url} target="_blank" rel="noopener noreferrer"
      className={`w-full min-h-11 inline-flex items-center justify-center gap-2 rounded-xl text-sm font-semibold transition-colors ${plein ? 'text-white hover:opacity-90' : 'hover:bg-[#F1ECFB]'}`}
      style={plein ? { background: VIOLET } : { color: VIOLET, border: `1px solid ${VIOLET}66` }}>
      Faire un don sur HelloAsso <Icone nom="externe" taille={16} />
    </a>
  );
}

export default function CarteCollecte({ c, favori, onFavori }: { c: Collecte; favori?: boolean; onFavori?: () => void }) {
  const href = `/annonces/collectes/${c.id}`;
  const jauge = jaugeFinanciere(c);
  const besoins = besoinsTries(c);
  const enCours = estEnCours(c);
  return (
    <article className={`bg-white rounded-2xl overflow-hidden flex flex-col ${OMBRE}`} style={{ border: `1px solid ${BORDURE}` }}>
      <div className="relative">
        <Link href={href} className="block aspect-[16/9] bg-[#F1ECFB] text-[#6D3FC8] flex items-center justify-center overflow-hidden">
          {c.photos?.[0]
            // eslint-disable-next-line @next/next/no-img-element
            ? <img src={c.photos[0]} alt={c.titre} className="w-full h-full object-cover" />
            : <Icone nom="solidarite" taille={48} />}
        </Link>
        {onFavori && (
          <button type="button" onClick={onFavori} aria-pressed={!!favori} aria-label={favori ? 'Retirer des favoris' : 'Ajouter aux favoris'}
            className="absolute top-2.5 right-2.5 w-10 h-10 rounded-full bg-white/95 shadow flex items-center justify-center"
            style={{ color: favori ? '#E11D48' : '#1E2025' }}>
            <svg width="20" height="20" viewBox="0 0 24 24" fill={favori ? 'currentColor' : 'none'} stroke="currentColor" strokeWidth={1.7} aria-hidden>
              <path d="M12 20s-7-4.4-9-9a5 5 0 019-3 5 5 0 019 3c-2 4.6-9 9-9 9z" strokeLinejoin="round" />
            </svg>
          </button>
        )}
      </div>
      <div className="p-4 flex-1 flex flex-col gap-2">
        <div className="flex flex-wrap items-center gap-1.5">
          <PuceTypeCollecte type={c.type_collecte} />
          {!enCours && <span className="text-xs font-semibold px-2.5 py-1 rounded-full bg-[#F3F4F6] text-[#6B7280]">{libelleStatut(c)}</span>}
        </div>
        <Link href={href} className="min-w-0">
          <h3 className="font-bold text-[17px] leading-snug text-[#1E2025] line-clamp-2">{c.titre}</h3>
        </Link>
        {c.nom_association && <p className="text-sm font-semibold text-[#0C5C6C] truncate">{c.nom_association}{c.ville ? <span className="font-normal text-gray-500"> · {c.ville}</span> : null}</p>}
        {c.description && <p className="text-sm text-gray-600 line-clamp-2">{c.description}</p>}

        {c.type_collecte === 'financiere' ? (
          <div className="mt-auto pt-1 space-y-2.5">
            {jauge ? (
              <div>
                <div className="flex items-baseline justify-between gap-2 mb-1.5">
                  <span className="font-bold text-[#1E2025] tabular-nums">{euros(jauge.collecte)} <span className="font-normal text-gray-500">sur {euros(jauge.objectif)}</span></span>
                  <span className="text-sm font-bold tabular-nums" style={{ color: VIOLET }}>{jauge.pourcentage} %</span>
                </div>
                <Barre pct={jauge.pourcentage} couleur={VIOLET} />
              </div>
            ) : c.objectif_montant ? (
              <p className="text-sm text-[#1E2025]">Objectif : <b className="tabular-nums">{euros(c.objectif_montant)}</b></p>
            ) : null}
            {enCours && c.helloasso_url && <BoutonDonHelloAsso url={c.helloasso_url} />}
          </div>
        ) : (
          <div className="mt-auto pt-1 space-y-2.5">
            {besoins.slice(0, 3).map(b => {
              const p = progressionBesoin(b);
              return (
                <div key={b.id} className="grid grid-cols-[minmax(0,1fr)_5.5rem_auto] items-center gap-2.5 text-sm">
                  <span className="truncate text-[#1E2025]">{b.designation}{b.unite ? <span className="text-gray-500"> ({b.unite})</span> : null}</span>
                  <Barre pct={p.recu} promis={p.promis} couleur={VERT_COLLECTE} />
                  <span className="tabular-nums text-gray-600 text-right">{nombre(b.quantite_recue)} / {nombre(b.quantite_recherchee)}</span>
                </div>
              );
            })}
            {besoins.length > 3 && <p className="text-xs text-gray-500">et {besoins.length - 3} autre{besoins.length - 3 > 1 ? 's' : ''} besoin{besoins.length - 3 > 1 ? 's' : ''}</p>}
            {enCours && (
              <Link href={`${href}#participer`}
                className="w-full min-h-11 inline-flex items-center justify-center gap-2 rounded-xl text-sm font-semibold hover:opacity-90"
                style={{ color: VERT_COLLECTE, background: '#EAF5EC', border: '1px solid #CFE6D4' }}>
                <Icone nom="valide" taille={16} /> Je participe
              </Link>
            )}
          </div>
        )}
      </div>
    </article>
  );
}

/** Résumé court pour un partage (titre + association). */
export const texteResumeCollecte = (c: Collecte) =>
  `${c.titre}${c.nom_association ? ` — ${c.nom_association}` : ''}`;
