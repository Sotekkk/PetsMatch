'use client';
// Mes séjours en pension (client) : demandes de séjour du profil actif, statut,
// annulation ou changement de dates tant que la pension n'a pas répondu,
// demande de prolongation d'un séjour accepté. Miroir appli :
// MesSejoursPensionPage (pension_reservation_page.dart).
import { MoyensPaiementDuPro } from '@/components/pro/MoyensPaiement';
import { useCallback, useEffect, useState } from 'react';
import { useRouter } from 'next/navigation';
import { supabase } from '@/lib/supabase';
import { apiFetch } from '@/lib/api-fetch';
import { useAuth } from '@/lib/auth-context';
import { useActiveProfile } from '@/hooks/useActiveProfile';

interface Demande {
  id: string; pro_profile_id: string | null; client_profile_id: string | null; animal_nom: string | null;
  date_arrivee: string; date_depart: string; essai_date: string | null; statut: string; motif_refus: string | null;
  type_demande?: string | null; prolonge_demande_id?: string | null;
}

const STATUTS: Record<string, [string, string]> = {
  demande: ['En attente de la pension', '#D97706'],
  acceptee: ['Confirmé', '#2E7D5E'],
  refusee: ['Non accepté', '#B3261E'],
  annulee: ['Annulé', '#9CA3AF'],
};
const jour = (s: string | null) => s ? new Date(`${s}T12:00:00`).toLocaleDateString('fr-FR', { day: 'numeric', month: 'short', year: 'numeric' }) : '';

export default function MesSejoursPage() {
  const { user, loading } = useAuth();
  const router = useRouter();
  const pid = useActiveProfile();
  const [demandes, setDemandes] = useState<Demande[] | null>(null);
  const [pensions, setPensions] = useState<Record<string, string>>({});
  const [enCours, setEnCours] = useState('');
  // Formulaire ouvert sous une demande : changer les dates (en attente) ou prolonger (acceptée).
  const [edition, setEdition] = useState<{ id: string; mode: 'modifier' | 'prolonger'; arrivee: string; depart: string } | null>(null);
  const aujourdhui = new Date().toISOString().slice(0, 10);

  useEffect(() => { if (!loading && !user) router.push('/connexion'); }, [loading, user, router]);

  const charger = useCallback(async () => {
    if (!user) return;
    let data: unknown[] | null; let error: unknown;
    ({ data, error } = await supabase.from('pension_demandes')
      .select('id, pro_profile_id, client_profile_id, animal_nom, date_arrivee, date_depart, essai_date, statut, motif_refus, type_demande, prolonge_demande_id')
      .eq('client_uid', user.uid).order('date_arrivee', { ascending: false }));
    // Colonnes de la prolongation absentes (migration_pension_prolongation.sql).
    if (error) ({ data } = await supabase.from('pension_demandes')
      .select('id, pro_profile_id, client_profile_id, animal_nom, date_arrivee, date_depart, essai_date, statut, motif_refus')
      .eq('client_uid', user.uid).order('date_arrivee', { ascending: false }));
    // Profil actif : ses demandes (les anciennes sans profil restent visibles).
    const liste = ((data ?? []) as Demande[]).filter(d => !pid || !d.client_profile_id || d.client_profile_id === pid);
    const ids = [...new Set(liste.map(d => d.pro_profile_id).filter(Boolean) as string[])];
    const { data: ps } = ids.length ? await supabase.from('user_profiles').select('id, nom').in('id', ids) : { data: [] };
    const noms: Record<string, string> = {};
    for (const p of (ps ?? []) as { id: string; nom: string | null }[]) noms[p.id] = p.nom ?? 'Pension';
    setPensions(noms);
    setDemandes(liste);
  }, [user, pid]);

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect
    charger();
  }, [charger]);

  async function annuler(d: Demande) {
    if (!window.confirm(`Annuler la demande de séjour pour ${d.animal_nom ?? 'votre animal'} ? La pension sera prévenue.`)) return;
    setEnCours(d.id);
    const r = await apiFetch('/api/pension/sejour', { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action: 'annuler', demandeId: d.id }) });
    const j = await r.json().catch(() => ({})) as { error?: string };
    setEnCours('');
    if (!r.ok) { window.alert(j.error ?? 'Annulation impossible'); return; }
    charger();
  }

  // Demandes du même séjour (même pension, mêmes dates, même statut) : traitées ensemble.
  const memeSejour = (d: Demande) => (demandes ?? []).filter(x => x.pro_profile_id === d.pro_profile_id && x.statut === d.statut
    && x.date_arrivee === d.date_arrivee && x.date_depart === d.date_depart && (x.type_demande ?? 'sejour') === (d.type_demande ?? 'sejour'));

  async function valider() {
    if (!edition) return;
    const d = (demandes ?? []).find(x => x.id === edition.id);
    if (!d) return;
    const groupe = memeSejour(d);
    setEnCours(d.id);
    const r = await apiFetch('/api/pension/sejour', { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(edition.mode === 'modifier'
        ? { action: 'modifier', demandeIds: groupe.map(x => x.id), dateArrivee: edition.arrivee, dateDepart: edition.depart }
        : { action: 'prolonger', demandeIds: groupe.map(x => x.id), dateDepart: edition.depart }) });
    const j = await r.json().catch(() => ({})) as { error?: string };
    setEnCours('');
    if (!r.ok) { window.alert(j.error ?? 'Action impossible'); return; }
    window.alert(edition.mode === 'modifier' ? 'Dates modifiées : la pension est prévenue.' : 'Demande de prolongation envoyée à la pension.');
    setEdition(null);
    charger();
  }

  return (
    <div className="max-w-2xl mx-auto px-4 py-6" style={{ fontFamily: 'Galey, sans-serif' }}>
      <h1 className="text-2xl font-bold text-[#0C5C6C] mb-4">Mes séjours en pension</h1>
      {demandes === null ? (
        <p className="text-sm text-gray-400">Chargement…</p>
      ) : demandes.length === 0 ? (
        <p className="text-sm text-gray-500">Aucune demande de séjour. Réservez depuis la fiche d&apos;une pension dans l&apos;annuaire des pros.</p>
      ) : (
        <div className="bg-white rounded-2xl border border-gray-100 divide-y divide-gray-100">
          {demandes.map(d => {
            const [lib, coul] = STATUTS[d.statut] ?? STATUTS.demande;
            return (
              <div key={d.id} className="p-4">
                <div className="flex items-start gap-3">
                  <p className="flex-1 font-bold text-sm text-[#1E2025]">{d.animal_nom ?? 'Animal'} · {pensions[d.pro_profile_id ?? ''] ?? 'Pension'}</p>
                  <span className="text-xs font-semibold" style={{ color: coul }}>{lib}</span>
                </div>
                <p className="text-sm text-gray-600 mt-0.5">{d.type_demande === 'prolongation'
                  ? `Prolongation : départ repoussé du ${jour(d.date_arrivee)} au ${jour(d.date_depart)}`
                  : `Du ${jour(d.date_arrivee)} au ${jour(d.date_depart)}${d.essai_date ? ` · essai le ${jour(d.essai_date)}` : ''}`}</p>
                {d.statut === 'refusee' && d.motif_refus && <p className="text-xs text-gray-500 mt-0.5">Motif : {d.motif_refus}</p>}
                {d.statut !== 'refusee' && d.statut !== 'annulee' && <div className="mt-1.5"><MoyensPaiementDuPro proProfileId={d.pro_profile_id} /></div>}
                <div className="flex flex-wrap gap-x-4 mt-1">
                  {d.statut === 'demande' && d.type_demande !== 'prolongation' && (
                    <button onClick={() => setEdition({ id: d.id, mode: 'modifier', arrivee: d.date_arrivee, depart: d.date_depart })}
                      className="text-sm font-semibold text-[#0C5C6C]">Modifier les dates</button>
                  )}
                  {d.statut === 'acceptee' && d.type_demande !== 'prolongation' && d.date_depart >= aujourdhui && (
                    <button onClick={() => setEdition({ id: d.id, mode: 'prolonger', arrivee: d.date_arrivee, depart: d.date_depart })}
                      className="text-sm font-semibold text-[#0C5C6C]">Demander une prolongation</button>
                  )}
                  {d.statut === 'demande' && (
                    <button onClick={() => annuler(d)} disabled={enCours === d.id} className="text-sm font-semibold text-[#B3261E] disabled:opacity-50">
                      {enCours === d.id ? 'Annulation…' : 'Annuler la demande'}
                    </button>
                  )}
                </div>
                {edition?.id === d.id && (
                  <div className="mt-2 rounded-xl border border-gray-200 p-3 space-y-2">
                    <p className="text-xs text-gray-500">
                      {edition.mode === 'modifier'
                        ? `Nouvelles dates${memeSejour(d).length > 1 ? ` pour les ${memeSejour(d).length} animaux de cette demande` : ''} : la pension est prévenue et répond à la demande modifiée.`
                        : `Nouvelle date de départ${memeSejour(d).length > 1 ? ` pour les ${memeSejour(d).length} animaux de ce séjour` : ''} : la pension accepte ou refuse la prolongation.`}
                    </p>
                    <div className="flex flex-wrap gap-2 items-end">
                      {edition.mode === 'modifier' && (
                        <label className="text-xs text-gray-600">Arrivée
                          <input type="date" value={edition.arrivee} min={aujourdhui} onChange={e => setEdition({ ...edition, arrivee: e.target.value })}
                            className="block border border-gray-200 rounded-lg px-2 py-1.5 text-sm" />
                        </label>
                      )}
                      <label className="text-xs text-gray-600">{edition.mode === 'modifier' ? 'Départ' : 'Nouveau départ'}
                        <input type="date" value={edition.depart} min={edition.mode === 'prolonger' ? d.date_depart : edition.arrivee}
                          onChange={e => setEdition({ ...edition, depart: e.target.value })}
                          className="block border border-gray-200 rounded-lg px-2 py-1.5 text-sm" />
                      </label>
                      <button onClick={valider} disabled={enCours === d.id}
                        className="text-sm font-semibold text-white rounded-lg px-3 py-1.5 bg-[#0C5C6C] disabled:opacity-50">
                        {enCours === d.id ? '…' : edition.mode === 'modifier' ? 'Enregistrer' : 'Envoyer la demande'}
                      </button>
                      <button onClick={() => setEdition(null)} className="text-sm text-gray-500 px-2 py-1.5">Annuler</button>
                    </div>
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}
