'use client';
// Collectes & solidarité : appels aux dons des associations (consultation et
// participation pour tous). Onglets « en cours » / « terminées ».
// Miroir appli : lib/pages/annonces/collectes/collectes_feed_page.dart.

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { supabase } from '@/lib/supabase';
import { useTypeProfilActif } from '@/hooks/useTypeProfilActif';
import { useFavorisCollectes } from '@/lib/collectes-favoris';
import { correspondRecherche } from '@/components/annonces/GestionAnnonces';
import CarteCollecte from '@/components/collectes/CarteCollecte';
import { Icone, BORDURE } from '@/components/dashboard/kit';
import { SELECT_COLLECTE, estEnCours, estTerminee, type Collecte, type TypeCollecte } from '@/lib/collectes';

type Onglet = 'en_cours' | 'terminees';

export default function CollectesPage() {
  const { type: typeProfil } = useTypeProfilActif();
  const { favoris, basculer } = useFavorisCollectes();
  const [rows, setRows] = useState<Collecte[] | null>(null);
  const [onglet, setOnglet] = useState<Onglet>('en_cours');
  const [type, setType] = useState<'' | TypeCollecte>('');
  const [recherche, setRecherche] = useState('');
  const [favorisSeuls, setFavorisSeuls] = useState(false);

  useEffect(() => {
    supabase.from('collectes').select(SELECT_COLLECTE).in('statut', ['publiee', 'cloturee'])
      .eq('masquee_moderation', false)
      .order('publiee_at', { ascending: false, nullsFirst: false })
      .then(({ data }) => setRows((data ?? []) as Collecte[]));
  }, []);

  const enCours = (rows ?? []).filter(c => estEnCours(c));
  const terminees = (rows ?? []).filter(c => estTerminee(c))
    .sort((a, b) => (b.cloturee_at ?? b.date_fin ?? '').localeCompare(a.cloturee_at ?? a.date_fin ?? ''));
  const liste = (onglet === 'en_cours' ? enCours : terminees)
    .filter(c => !type || c.type_collecte === type)
    .filter(c => !favorisSeuls || favoris.has(c.id))
    .filter(c => correspondRecherche(recherche, c.titre, c.nom_association, c.ville, c.description));

  const ongletCls = (actif: boolean) => `px-4 py-3 text-sm font-semibold border-b-2 transition-colors ${actif ? 'border-[#0C5C6C] text-[#0C5C6C]' : 'border-transparent text-gray-500 hover:text-[#1E2025]'}`;
  const champ = 'h-11 border bg-white rounded-xl text-sm text-[#1E2025] focus:outline-none focus:border-[#0C5C6C]';

  return (
    <div className="bg-[#F6F7F5] min-h-screen" style={{ fontFamily: 'Galey, sans-serif' }}>
      <div className="max-w-6xl mx-auto px-4 sm:px-6 py-6 sm:py-8">
        <div className="flex flex-wrap items-end justify-between gap-3">
          <div>
            <h1 className="text-2xl sm:text-[28px] font-bold text-[#1E2025]">Collectes & solidarité</h1>
            <p className="text-sm text-gray-600 mt-1 max-w-2xl">Soutenez les associations de protection animale : dons financiers sur HelloAsso, ou matériel dont elles ont besoin. PetsMatch ne prélève aucune commission.</p>
          </div>
          {typeProfil === 'association' && (
            <Link href="/annonces/collectes/creer"
              className="inline-flex items-center gap-2 bg-[#0C5C6C] hover:bg-[#094F5D] text-white text-sm font-semibold px-4 py-2.5 rounded-xl">
              <Icone nom="plus" taille={17} /> Créer une collecte
            </Link>
          )}
        </div>

        <div className="flex gap-2 mt-5 border-b" style={{ borderColor: BORDURE }} role="tablist">
          <button role="tab" aria-selected={onglet === 'en_cours'} className={ongletCls(onglet === 'en_cours')} onClick={() => setOnglet('en_cours')}>
            Collectes en cours{rows ? ` (${enCours.length})` : ''}
          </button>
          <button role="tab" aria-selected={onglet === 'terminees'} className={ongletCls(onglet === 'terminees')} onClick={() => setOnglet('terminees')}>
            Collectes terminées{rows ? ` (${terminees.length})` : ''}
          </button>
        </div>

        <div className="flex flex-col sm:flex-row gap-2 mt-4">
          <div className="relative flex-1">
            <span className="absolute left-3 top-1/2 -translate-y-1/2 text-gray-400"><Icone nom="recherche" taille={18} /></span>
            <input value={recherche} onChange={e => setRecherche(e.target.value)} placeholder="Rechercher une collecte, une association, une ville…"
              className={`${champ} w-full pl-10 pr-3`} style={{ borderColor: BORDURE }} />
          </div>
          <select value={type} onChange={e => setType(e.target.value as '' | TypeCollecte)} className={`${champ} px-3 sm:w-48`} style={{ borderColor: BORDURE }} aria-label="Type de collecte">
            <option value="">Tous les types</option>
            <option value="financiere">Dons financiers</option>
            <option value="materielle">Dons matériels</option>
          </select>
          <button type="button" onClick={() => setFavorisSeuls(v => !v)} aria-pressed={favorisSeuls}
            className={`${champ} px-4 inline-flex items-center justify-center gap-2 font-semibold ${favorisSeuls ? 'bg-[#E8F4F6] text-[#0C5C6C] border-[#0C5C6C]' : ''}`}
            style={favorisSeuls ? undefined : { borderColor: BORDURE }}>
            <Icone nom="coeur" taille={16} /> Mes favoris
          </button>
        </div>

        {rows === null ? (
          <div className="flex justify-center py-16"><div className="w-8 h-8 border-2 border-[#0C5C6C] border-t-transparent rounded-full animate-spin" /></div>
        ) : liste.length === 0 ? (
          <div className="bg-white rounded-2xl py-12 px-6 text-center mt-5" style={{ border: `1px solid ${BORDURE}` }}>
            <span className="w-11 h-11 mx-auto mb-3 rounded-full bg-[#F1ECFB] text-[#6D3FC8] flex items-center justify-center"><Icone nom="solidarite" /></span>
            <p className="text-sm text-gray-500">
              {recherche.trim() || type || favorisSeuls ? 'Aucune collecte ne correspond à votre recherche.'
                : onglet === 'en_cours' ? 'Aucune collecte en cours pour le moment.' : 'Aucune collecte terminée.'}
            </p>
          </div>
        ) : (
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4 mt-5">
            {liste.map(c => <CarteCollecte key={c.id} c={c} favori={favoris.has(c.id)} onFavori={() => basculer(c.id)} />)}
          </div>
        )}
      </div>
    </div>
  );
}
