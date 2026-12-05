'use client';
import { arreterRecurrence, definirRecurrence, jourIso, recurrenceActive, resumeSemaine, type RecurrenceActive, type SemaineTypeCreneau } from '@/lib/creneaux-recurrence';
import { accorderAccesRdv, idsAnimauxDuRdv } from '@/lib/acces-rdv';
import HospitalisesDuJour from '@/components/rdv/HospitalisesDuJour';
import { SOUS_TYPES_INTERVENTION, CONSIGNES_PREOP_DEFAUT, libelleIntervention, consignesPreopDefaut, lierChirurgieRdv, envoyerConsignesPreop } from '@/lib/intervention';
import { historiqueTrie, historiqueFiltre, ligneHospitalisation } from '@/lib/historique-rdv';
import { estDansPanneau, MSG_PANNEAU_FERMER, signalerPanneau } from '@/lib/panneau';
import DossierSeanceModal, { type RdvDossier } from '@/components/photographe/DossierSeanceModal';
import { animauxDetailRdv, animauxFichesRdv, dureeRdvLabel, ligneAnimalRdv, type AnimalRdv } from '@/lib/rdv-animaux';
import { rouvrirRdv, MESSAGE_CONFIRMER_TERMINE } from '@/lib/rdv-reouvrir';
import ComptesRendusAnimauxRdv from '@/components/rdv/ComptesRendusAnimauxRdv';
import { useEspaceClinique } from '@/lib/espace-clinique';
import { preparerFactureOsteo } from '@/lib/seance-osteo';
import MotifAnnulationChamp from '@/components/rdv/MotifAnnulationChamp';
import FinConsultationModal from '@/components/rdv/FinConsultationModal';
import NouveauPatientModal from '@/components/pro/NouveauPatientModal';
import DocumentProModal from '@/components/pro/DocumentProModal';
import DossierEducationModal from '@/components/education/DossierEducationModal';
import DossierToilettageModal from '@/components/toilettage/DossierToilettageModal';
import { dureeImposeeGarde } from '@/lib/garde-facturation';

import { useState, useEffect, useCallback, useRef } from 'react';
import { useRouter } from 'next/navigation';
import { useAuth } from '@/lib/auth-context';
import { supabase } from '@/lib/supabase';
import { useActiveProfile } from '@/hooks/useActiveProfile';
import OwnerContactButton from '@/components/pro/OwnerContactButton';
import { typeFromMotif } from '@/lib/agenda-type';
import PlanningClinique from '@/components/rdv/PlanningClinique';
import PlanningEmployes from '@/components/rdv/PlanningEmployes';
import FormuleVetRequise from '@/components/pro/FormuleVetRequise';
import HistoriquePatient from '@/components/pro/HistoriquePatient';
import { retardsEnCascade } from '@/lib/retards-rdv';
import { LieuSalleSelect, LIEU_AUTO, LIEU_DOMICILE, champsLieu, champsPoste, lieuInitial, sallesSontPostes, useSallesDispo } from '@/components/rdv/SallesClinique';
import { trouverUtilisateurParEmail, type UtilisateurTrouve } from '@/lib/user-lookup';
import { apiFetch } from '@/lib/api-fetch';
import { httpsCallable } from 'firebase/functions';
import { functions } from '@/lib/firebase';
import { familleGarde, FAMILLES_GARDE } from '@/lib/compte-rendu-garde';
import ApresAcceptationGardeModal from '@/components/garde/ApresAcceptationGardeModal';
import PlanningCours from '@/components/education/PlanningCours';
import PanneauPage from '@/components/PanneauPage';
import DossierSoinsModal from '@/components/rdv/DossierSoinsModal';

// ── Constants ──────────────────────────────────────────────────────────────────

const TEAL   = '#0C5C6C';
const GREEN  = '#6E9E57';
const ORANGE = '#FF9800';

const JOURS = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];
const MOIS  = ['jan', 'fév', 'mar', 'avr', 'mai', 'jun', 'jul', 'aoû', 'sep', 'oct', 'nov', 'déc'];

const STATUT_STYLE: Record<string, { bg: string; color: string; label: string }> = {
  demande:            { bg: '#FFF3E0', color: '#e08000',  label: 'Demande'       },
  contre_proposition: { bg: '#E3F2FD', color: '#1565C0',  label: 'Contre-prop.'  },
  confirme:           { bg: '#E8F5E9', color: '#388E3C',  label: 'Confirmé'      },
  termine:            { bg: '#F5F5F5', color: '#757575',  label: 'Terminé'       },
  annule:             { bg: '#FFEBEE', color: '#d32f2f',  label: 'Annulé'        },
  refuse:             { bg: '#FFEBEE', color: '#d32f2f',  label: 'Refusé'        },
  no_show:            { bg: '#FFF8E1', color: '#F57F17',  label: 'No-show'       },
};

const PRO_TITLE: Record<string, string> = {
  veterinaire:      'Mes rendez-vous',
  sante:            'Mes rendez-vous',
  pension:          'Gestion des RDV',
  garde:            'Mes RDV de garde',
  education:        'Agenda & RDV',
  toilettage:       'Mes RDV toilettage',
  comportementaliste: 'Mes séances',
  osteo:            'Mes séances',
  photographe:      'Mes séances photo',
  marechal_ferrant: 'Mes interventions',
};

// ── Types ──────────────────────────────────────────────────────────────────────

interface Rdv {
  id: string;
  pro_uid: string;
  client_uid: string;
  pro_profile_id?: string | null;
  client_profile_id?: string | null;
  animal_id?: string | null;
  date_heure: string;
  motif?: string | null;
  statut: string;
  notes_annulation?: string | null;
  notes_pro?: string | null;
  notes_client?: string | null;
  client_nom_manuel?: string | null;
  client_telephone_manuel?: string | null;
  client_email_manuel?: string | null;
  duree_minutes?: number | null;
  premiere_visite?: boolean | null;
  lieu?: string | null;
  lieu_lat?: number | null;
  lieu_lng?: number | null;
  instructeur_profile_id?: string | null;
  /** Clinique : client « peu importe », pas encore attribué. */
  praticien_indifferent?: boolean | null;
  salle_id?: string | null;
  animal_nom_manuel?: string | null;
  termine_at?: string | null;
  /** RDV « Intervention » : dépôt et récupération réels. */
  intervention_type?: string | null;
  admis_le?: string | null;
  sortie_le?: string | null;
  /** Pet-sitting : série de passages d'une même demande (migration_garde_demande_serie.sql). */
  serie_id?: string | null;
  animaux_ids?: unknown[] | null;
  /** Plusieurs animaux : motif et durée de chacun (migration_rdv_animaux_detail.sql). */
  animaux_detail?: unknown;
  acces_logement?: string | null;
  /** Facture émise pour ce RDV. */
  facture_id?: string | null;
  /** Demandes : tous les passages de la série (affichée en une carte). */
  serie?: Rdv[];
  /** Retard estimé en cascade (minutes), calculé à l'affichage. */
  retardMin?: number;
  clientName?: string;
  animalNom?: string;
  visitCount?: number;
}

interface Employe {
  profileId: string;
  nom: string;
}

type SlotStatus = 'disponible' | 'bloque';

// ── Helpers ────────────────────────────────────────────────────────────────────

function fmtDate(iso: string) {
  return new Date(iso).toLocaleDateString('fr-FR', { weekday: 'long', day: '2-digit', month: 'long', year: 'numeric' });
}
function fmtHeure(iso: string) {
  return new Date(iso).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
}
function getMonday(d: Date): Date {
  const day = d.getDay();
  const diff = day === 0 ? -6 : 1 - day;
  const mon = new Date(d);
  mon.setDate(d.getDate() + diff);
  mon.setHours(0, 0, 0, 0);
  return mon;
}
function toDateStr(d: Date): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

// ── Modal Accepter ─────────────────────────────────────────────────────────────

const hm = (d: Date) => d.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });

/** RDV confirmés du même profil (et du même praticien en clinique) qui
 *  chevauchent [debut ; debut + duree[ — miroir de _conflitsCreneau (appli). */
async function conflitsCreneau(rdv: Rdv, debut: Date, duree: number, praticien: string): Promise<string[]> {
  if (!rdv.pro_profile_id) return [];
  const fin = new Date(debut.getTime() + duree * 60000);
  const { data } = await supabase.from('rdv')
    .select('id, date_heure, duree_minutes, motif, animal_nom_manuel, client_nom_manuel, instructeur_profile_id')
    .eq('pro_profile_id', rdv.pro_profile_id).eq('statut', 'confirme').neq('id', rdv.id)
    .gte('date_heure', new Date(debut.getTime() - 12 * 3600000).toISOString()).lt('date_heure', fin.toISOString());
  return ((data ?? []) as { date_heure: string; duree_minutes: number | null; motif: string | null; animal_nom_manuel: string | null; client_nom_manuel: string | null; instructeur_profile_id: string | null }[])
    .filter(r => new Date(new Date(r.date_heure).getTime() + (r.duree_minutes ?? 30) * 60000) > debut
      && (r.instructeur_profile_id ?? '') === (praticien ?? ''))
    .map(r => {
      const d = new Date(r.date_heure);
      const qui = [r.motif, r.animal_nom_manuel ?? r.client_nom_manuel].filter(Boolean).join(' · ');
      return `${hm(d)} – ${hm(new Date(d.getTime() + (r.duree_minutes ?? 30) * 60000))}${qui ? ` : ${qui}` : ''}`;
    });
}

function AccepterModal({ rdv, proName, onClose, onDone }: {
  rdv: Rdv; proName: string; onClose: () => void; onDone: (confirme?: boolean) => void;
}) {
  const [mode, setMode]     = useState<'confirme' | 'contre_proposition'>('confirme');
  const [hour, setHour]     = useState(new Date(rdv.date_heure).getHours());
  // Heure demandée reprise à la minute près (12 h 15 restait 12 h 00) — miroir appli.
  const [minute, setMinute] = useState(new Date(rdv.date_heure).getMinutes());
  const [date, setDate]     = useState(new Date(rdv.date_heure).toLocaleDateString('sv-SE'));
  // « Promenade 30 min » : la durée suit la prestation (une demande ancienne
  // pouvait porter la longueur du créneau, ex. 15 min).
  const [dureeSaisie, setDuree] = useState(dureeImposeeGarde(rdv.motif) ?? rdv.duree_minutes ?? 60);
  // Plusieurs animaux : durée réglable par animal, durée du RDV = la somme.
  const [detail, setDetail] = useState<AnimalRdv[]>(() => animauxDetailRdv(rdv));
  const duree = detail.length > 0 ? detail.reduce((s, a) => s + (a.duree_minutes ?? 30), 0) : dureeSaisie;
  const [saving, setSaving] = useState(false);
  // Clinique : vétérinaire à qui attribuer la demande ('' = titulaire).
  const [praticiens, setPraticiens] = useState<{ id: string; nom: string }[]>([]);
  const [attribue, setAttribue] = useState(rdv.praticien_indifferent ? '' : (rdv.instructeur_profile_id ?? ''));
  // Clinique : lieu = à domicile ou une salle (disponibilité sur le créneau).
  // « automatique » = salle affectée au praticien choisi sur son créneau.
  const [lieuChoix, setLieuChoix] = useState(lieuInitial(rdv) === LIEU_DOMICILE ? LIEU_DOMICILE : LIEU_AUTO);
  const debutChoisi = new Date(`${date}T${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}:00`);
  const sallesDispo = useSallesDispo(rdv.statut === 'demande' ? rdv.pro_profile_id : null,
    isNaN(debutChoisi.getTime()) ? null : debutChoisi, duree, rdv.id);
  const avecSalles = (sallesDispo?.length ?? 0) > 0;
  // Salon (toiletteur) : postes au lieu de salles.
  const postes = sallesSontPostes(sallesDispo);

  useEffect(() => {
    if (rdv.statut !== 'demande' || !rdv.pro_profile_id) return;
    supabase.rpc('pm_praticiens_clinique', { p_pro_profile_id: rdv.pro_profile_id }).then(({ data }) => {
      setPraticiens(((data ?? []) as { praticien_profile_id: string | null; nom: string | null }[])
        .map(p => ({ id: p.praticien_profile_id ?? '', nom: p.nom?.trim() || 'Vétérinaire' })));
    });
  }, [rdv.statut, rdv.pro_profile_id]);

  async function handleSubmit() {
    setSaving(true);
    try {
      const newDt     = new Date(`${date}T${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}:00`);
      const newStatut = mode === 'confirme' ? 'confirme' : 'contre_proposition';
      // Créneau déjà occupé (autre RDV confirmé sur la durée prévue) : prévenir.
      if (mode === 'confirme') {
        const praticien = (rdv.praticien_indifferent || praticiens.length > 1) ? attribue : (rdv.instructeur_profile_id ?? '');
        const conflits = await conflitsCreneau(rdv, newDt, duree, praticien);
        if (conflits.length && !confirm(`Créneau déjà occupé : sur la durée prévue (${hm(newDt)} – ${hm(new Date(newDt.getTime() + duree * 60000))}), ce RDV chevauche :\n\n${conflits.join('\n')}\n\nAccepter quand même ?`)) {
          setSaving(false);
          return;
        }
      }

      const maj = {
        statut: newStatut, date_heure: newDt.toISOString(), duree_minutes: duree,
        ...(mode === 'confirme' && avecSalles ? (postes ? champsPoste(lieuChoix) : champsLieu(lieuChoix, rdv.lieu)) : {}),
        ...(detail.length > 0 ? { animaux_detail: detail } : {}),
      };
      if (mode === 'confirme' && avecSalles) {
        // Salle choisie occupée → refus en base : on prévient sans valider.
        const { error } = await supabase.from('rdv').update({
          ...maj,
          ...(rdv.praticien_indifferent || praticiens.length > 1 ? { instructeur_profile_id: attribue || null, praticien_indifferent: false } : {}),
        }).eq('id', rdv.id);
        if (error) {
          alert(error.code === 'P0001' ? error.message : `Erreur : ${error.message}`);
          setSaving(false);
          return;
        }
      } else if (mode === 'confirme' && (rdv.praticien_indifferent || praticiens.length > 1)) {
        // Clinique : RDV attribué au vétérinaire choisi ; s'il n'est pas libre
        // (contrôle en base), il reste attribué comme avant.
        const { error } = await supabase.from('rdv').update({ ...maj, instructeur_profile_id: attribue || null, praticien_indifferent: false }).eq('id', rdv.id);
        if (error?.code === 'P0001') {
          await supabase.from('rdv').update({ ...maj, praticien_indifferent: false }).eq('id', rdv.id);
          alert("Ce vétérinaire n'est pas libre à cette heure : le RDV reste attribué comme avant.");
        } else if (error) throw error;
      } else {
        await supabase.from('rdv').update(maj).eq('id', rdv.id);
      }

      if (mode === 'confirme') {
        // Fiche des animaux accessible au pro dès la confirmation (miroir appli _autoGrantAccess).
        await accorderAccesRdv(rdv as unknown as Parameters<typeof accorderAccesRdv>[0]);
        await supabase.from('agenda_events').upsert({
          uid: rdv.client_uid,
          titre: `RDV${rdv.animalNom ? ` — ${rdv.animalNom}` : ''}`,
          type: typeFromMotif(rdv.motif), date_debut: newDt.toISOString(),
          duree_minutes: duree, rdv_id: rdv.id,
          animal_id: rdv.animal_id ?? null,
          pro_profile_id: rdv.client_profile_id ?? null,
        }, { onConflict: 'rdv_id' });

        await supabase.from('agenda_events').delete()
          .eq('uid', rdv.pro_uid).eq('couleur', `rdv:${rdv.id}`);
        await supabase.from('agenda_events').insert({
          uid: rdv.pro_uid,
          titre: `RDV avec ${rdv.clientName ?? 'Client'}`,
          type: typeFromMotif(rdv.motif), date_debut: newDt.toISOString(),
          duree_minutes: duree, couleur: `rdv:${rdv.id}`,
          animal_id: rdv.animal_id ?? null,
          pro_profile_id: rdv.pro_profile_id ?? null,
        });

        await supabase.from('notifications').insert({
          uid: rdv.client_uid, type: 'rdv_confirme',
          title: `RDV confirmé par ${proName}`,
          body: `Votre rendez-vous est confirmé pour le ${fmtDate(newDt.toISOString())} à ${fmtHeure(newDt.toISOString())}`,
          ...(rdv.client_profile_id ? { profile_id: rdv.client_profile_id } : {}),
          data: { rdv_id: rdv.id, ...((rdv as { animal_id?: unknown }).animal_id ? { animal_id: String((rdv as { animal_id?: unknown }).animal_id) } : {}) }, read: false,
        });
      } else {
        await supabase.from('notifications').insert({
          uid: rdv.client_uid, type: 'rdv_contre_proposition',
          title: 'Contre-proposition de créneau',
          body: `${proName} propose un autre créneau : ${fmtDate(newDt.toISOString())} à ${fmtHeure(newDt.toISOString())}`,
          ...(rdv.client_profile_id ? { profile_id: rdv.client_profile_id } : {}),
          data: { rdv_id: rdv.id, ...((rdv as { animal_id?: unknown }).animal_id ? { animal_id: String((rdv as { animal_id?: unknown }).animal_id) } : {}) }, read: false,
        });
      }
      onDone(mode === 'confirme');
    } catch { /* ignore */ } finally { setSaving(false); }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/50 px-4" onClick={onClose}>
      <div className="bg-white rounded-t-3xl sm:rounded-2xl shadow-2xl w-full max-w-md p-6 space-y-5" onClick={e => e.stopPropagation()}>
        <h2 className="font-bold text-lg text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>Accepter le RDV</h2>
        {mode === 'confirme' && avecSalles && sallesDispo && (
          <div>
            <label className="text-xs font-semibold text-gray-500 block" style={{ fontFamily: 'Galey, sans-serif' }}>{postes ? 'Poste' : 'Lieu'}</label>
            <LieuSalleSelect salles={sallesDispo} value={lieuChoix} onChange={setLieuChoix} />
          </div>
        )}
        {mode === 'confirme' && praticiens.length > 1 && (
          <div>
            <label className="text-xs font-semibold text-gray-500 block mb-1" style={{ fontFamily: 'Galey, sans-serif' }}>
              Attribuer à{rdv.praticien_indifferent ? ' (le client a choisi « peu importe »)' : ''}
            </label>
            <select value={attribue} onChange={e => setAttribue(e.target.value)}
              className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm bg-white focus:outline-none focus:border-[#2E7D5E]"
              style={{ fontFamily: 'Galey, sans-serif' }}>
              {praticiens.map(p => <option key={p.id} value={p.id}>{p.nom}</option>)}
            </select>
          </div>
        )}

        <div className="bg-gray-50 rounded-xl p-3 text-sm text-gray-600">
          <p className="font-semibold">{rdv.clientName ?? '—'}{rdv.animalNom ? ` · ${rdv.animalNom}` : ''}</p>
          <p className="text-xs text-gray-400 mt-0.5">Demandé : {fmtDate(rdv.date_heure)} à {fmtHeure(rdv.date_heure)}</p>
          {rdv.motif && <p className="text-xs text-gray-400">Motif : {rdv.motif}</p>}
        </div>

        <div className="flex gap-2 bg-gray-100 rounded-xl p-1">
          {(['confirme', 'contre_proposition'] as const).map(m => (
            <button key={m} onClick={() => setMode(m)}
              className="flex-1 py-2 text-sm font-semibold rounded-lg transition-all"
              style={{ background: mode === m ? 'white' : 'transparent', color: mode === m ? TEAL : '#6b7280', fontFamily: 'Galey, sans-serif' }}>
              {m === 'confirme' ? 'Confirmer' : 'Autre créneau'}
            </button>
          ))}
        </div>

        {mode === 'contre_proposition' && (
          <div>
            <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Date</label>
            <input type="date" value={date} onChange={e => setDate(e.target.value)}
              className="mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none" />
          </div>
        )}

        <div>
          <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Heure</label>
          <div className="flex gap-2 mt-2">
            <select value={hour} onChange={e => setHour(Number(e.target.value))}
              className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none">
              {Array.from({ length: 14 }, (_, i) => i + 7).map(h => (
                <option key={h} value={h}>{String(h).padStart(2, '0')}h</option>
              ))}
            </select>
            <select value={minute} onChange={e => setMinute(Number(e.target.value))}
              className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none">
              {[...new Set([0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, minute])].sort((a, b) => a - b).map(m => (
                <option key={m} value={m}>{String(m).padStart(2, '0')}</option>
              ))}
            </select>
          </div>
        </div>

        {detail.length > 0 ? (
          <div style={{ fontFamily: 'Galey, sans-serif' }}>
            <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Durée par animal</label>
            <p className="text-xs text-gray-400 mt-0.5">Durée totale : {dureeRdvLabel(duree)}</p>
            <div className="mt-2 space-y-1.5">
              {detail.map((a, i) => (
                <div key={a.id} className="flex items-center gap-2">
                  <span className="flex-1 min-w-0">
                    <span className="block text-sm font-semibold text-[#1E2025] truncate">{a.nom}</span>
                    {a.motif && <span className="block text-xs text-gray-400 truncate">{a.motif}</span>}
                  </span>
                  <select value={a.duree_minutes ?? 30} aria-label={`Durée pour ${a.nom}`}
                    onChange={e => setDetail(d => d.map((x, j) => j === i ? { ...x, duree_minutes: Number(e.target.value) } : x))}
                    className="border border-gray-200 rounded-xl px-2.5 py-1.5 text-sm font-semibold bg-white focus:outline-none" style={{ color: TEAL }}>
                    {[...new Set([5, 10, 15, 20, 30, 45, 60, 75, 90, 120, a.duree_minutes ?? 30])].sort((x, y) => x - y).map(d => (
                      <option key={d} value={d}>{dureeRdvLabel(d)}</option>
                    ))}
                  </select>
                </div>
              ))}
            </div>
          </div>
        ) : (
        <div>
          <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Durée</label>
          <div className="flex flex-wrap gap-2 mt-2">
            {[15, 30, 45, 60, 90, 120].map(d => (
              <button key={d} onClick={() => setDuree(d)}
                className="px-3 py-1.5 rounded-lg text-xs font-semibold border transition-colors"
                style={{ background: duree === d ? TEAL : 'white', color: duree === d ? 'white' : '#1E2025', borderColor: duree === d ? TEAL : '#e5e7eb', fontFamily: 'Galey, sans-serif' }}>
                {d < 60 ? `${d} min` : d === 60 ? '1 h' : `${d / 60} h`}
              </button>
            ))}
          </div>
        </div>
        )}

        <div className="flex gap-3 pt-1">
          <button onClick={onClose} className="flex-1 py-2.5 rounded-xl text-sm text-gray-600 border border-gray-200 hover:bg-gray-50 font-semibold">
            Annuler
          </button>
          <button onClick={handleSubmit} disabled={saving}
            className="flex-1 py-2.5 rounded-xl text-sm text-white font-semibold disabled:opacity-50"
            style={{ background: TEAL, fontFamily: 'Galey, sans-serif' }}>
            {saving ? '…' : mode === 'confirme' ? '✓ Confirmer' : 'Proposer'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Modal Modifier (RDV confirmé) ───────────────────────────────────────────────

function ModifierModal({ rdv, proName, activeProfileId, onClose, onDone }: {
  rdv: Rdv; proName: string; activeProfileId: string; onClose: () => void; onDone: () => void;
}) {
  const [date, setDate]     = useState(rdv.date_heure.slice(0, 10));
  const [hour, setHour]     = useState(new Date(rdv.date_heure).getHours());
  const [minute, setMinute] = useState(new Date(rdv.date_heure).getMinutes());
  const [duree, setDuree]   = useState(rdv.duree_minutes ?? 60);
  const [motif, setMotif]   = useState(rdv.motif ?? '');
  const [lieu, setLieu]     = useState(rdv.lieu ?? '');
  const [notes, setNotes]   = useState(rdv.notes_pro ?? '');
  const [instructeurProfileId, setInstructeurProfileId] = useState(rdv.instructeur_profile_id ?? '');
  const [employes, setEmployes] = useState<Employe[]>([]);
  const [saving, setSaving] = useState(false);
  // Clinique avec salles : lieu = à domicile (adresse facultative) ou une salle.
  const [lieuChoix, setLieuChoix] = useState(lieuInitial(rdv));
  const debutModifie = new Date(`${date}T${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}:00`);
  const sallesDispo = useSallesDispo(rdv.pro_profile_id, isNaN(debutModifie.getTime()) ? null : debutModifie, duree, rdv.id);
  // Salon (toiletteur) : postes (champ à part, le lieu reste libre).
  const postes = sallesSontPostes(sallesDispo);
  const avecSalles = (sallesDispo?.length ?? 0) > 0 && !postes;

  useEffect(() => {
    if (!activeProfileId) return;
    (async () => {
      const { data: emps } = await supabase.from('employes')
        .select('uid_employe, employe_profile_id').eq('eleveur_profile_id', activeProfileId).eq('actif', true);
      if (!emps || emps.length === 0) return;
      const profileIds = emps.map(e => (e as { employe_profile_id: string | null }).employe_profile_id).filter(Boolean) as string[];
      if (profileIds.length === 0) return;
      const { data: profs } = await supabase.from('user_profiles_complet').select('id, uid').in('id', profileIds);
      const uidByProfileId: Record<string, string> = {};
      for (const p of (profs ?? [])) {
        const rec = p as { id: string; uid: string };
        uidByProfileId[rec.id] = rec.uid;
      }
      const uids = Object.values(uidByProfileId);
      if (uids.length === 0) return;
      const { data: users } = await supabase.from('users_complet').select('uid, firstname, lastname').in('uid', uids);
      const nameByUid: Record<string, string> = {};
      for (const u of (users ?? [])) {
        const rec = u as { uid: string; firstname?: string; lastname?: string };
        nameByUid[rec.uid] = `${rec.firstname ?? ''} ${rec.lastname ?? ''}`.trim();
      }
      const result: Employe[] = profileIds.map(pid => ({
        profileId: pid,
        nom: nameByUid[uidByProfileId[pid]] || 'Employé',
      }));
      setEmployes(result);
    })();
  }, [activeProfileId]);

  async function handleSubmit() {
    const newDt0 = new Date(`${date}T${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}:00`);
    if (isNaN(newDt0.getTime())) { alert('Date et heure obligatoires.'); return; }
    // Vétérinaire au bloc ou indisponible sur le nouveau créneau (temps d'intervention d'un autre RDV).
    if (rdv.pro_profile_id) {
      const fin0 = new Date(newDt0.getTime() + duree * 60000);
      const { data: oc } = await supabase.rpc('pm_plages_occupees', { p_pro_profile_id: rdv.pro_profile_id, p_debut: newDt0.toISOString(), p_fin: fin0.toISOString() });
      const bloque = ((oc ?? []) as { date_heure: string; statut: string; motif: string | null; praticien_profile_id: string | null }[])
        .find(o => (o.statut === 'occupation' || o.statut === 'indisponible') && (o.praticien_profile_id ?? '') === (instructeurProfileId || ''));
      if (bloque && bloque.statut === 'occupation' && /^Intervention/.test(bloque.motif ?? '')) { alert(`Ce créneau est pris par une intervention (bloc) du vétérinaire (${bloque.motif}). Choisissez un autre horaire.`); return; }
      if (bloque && !window.confirm(`Le vétérinaire est pris à ce moment (${bloque.statut === 'occupation' ? (bloque.motif || 'bloc') : 'indisponible'}, ${new Date(bloque.date_heure).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })}). Déplacer quand même ?`)) return;
    }
    setSaving(true);
    try {
      const newDt = new Date(`${date}T${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}:00`);

      // Ne re-géocode que si le lieu a changé, pour éviter un appel réseau
      // inutile à chaque modification qui ne touche pas l'adresse.
      let lieuLat = rdv.lieu_lat ?? null;
      let lieuLng = rdv.lieu_lng ?? null;
      const lieuTrimmed = avecSalles && lieuChoix !== LIEU_DOMICILE ? '' : lieu.trim();
      if (lieuTrimmed && lieuTrimmed !== (rdv.lieu ?? '')) {
        try {
          const res = await fetch(`https://api-adresse.data.gouv.fr/search/?q=${encodeURIComponent(lieuTrimmed)}&limit=1`);
          const json = await res.json();
          const coords = json?.features?.[0]?.geometry?.coordinates;
          if (coords) { lieuLng = coords[0]; lieuLat = coords[1]; } else { lieuLat = null; lieuLng = null; }
        } catch { lieuLat = null; lieuLng = null; }
      } else if (!lieuTrimmed) {
        lieuLat = null; lieuLng = null;
      }

      // Intervention déplacée : bloc et récupération décalés d'autant (horaires
      // cohérents, contrôlés en base), salle / indisponibilité du bloc aussi.
      const decal = newDt.getTime() - new Date(rdv.date_heure).getTime();
      const { data: inter } = decal !== 0
        ? await supabase.from('rdv').select('intervention_type, bloc_debut, bloc_fin, heure_recuperation').eq('id', rdv.id).maybeSingle()
        : { data: null };
      const iv = inter as { intervention_type: string | null; bloc_debut: string | null; bloc_fin: string | null; heure_recuperation: string | null } | null;
      const plus = (d: string | null) => d ? new Date(Date.parse(d) + decal).toISOString() : null;
      const { error: errMaj } = await supabase.from('rdv').update({
        date_heure: newDt.toISOString(), duree_minutes: duree,
        ...(iv?.intervention_type ? { bloc_debut: plus(iv.bloc_debut), bloc_fin: plus(iv.bloc_fin), heure_recuperation: plus(iv.heure_recuperation) } : {}),
        motif: motif.trim() || null, lieu: lieuTrimmed || null,
        lieu_lat: lieuLat, lieu_lng: lieuLng,
        notes_pro: notes.trim() || null,
        instructeur_profile_id: instructeurProfileId || null,
        // Clinique : salle choisie / à domicile ; « automatique » → la base choisit.
        ...(avecSalles ? { ...champsLieu(lieuChoix, rdv.lieu, lieuTrimmed), ...(lieuChoix === LIEU_DOMICILE && lieuTrimmed ? { lieu: lieuTrimmed, lieu_lat: lieuLat, lieu_lng: lieuLng } : {}) } : {}),
        ...(postes ? champsPoste(lieuChoix) : {}),
        reminder_48h_sent: false, reminder_24h_sent: false,
        reminder_1h_sent: false, reminder_15min_sent: false,
      }).eq('id', rdv.id);
      if (errMaj) {
        alert(errMaj.code === 'P0001' ? errMaj.message : `Erreur : ${errMaj.message}`);
        setSaving(false);
        return;
      }
      if (iv?.intervention_type && iv.bloc_debut && iv.bloc_fin) {
        const majBloc = { debut: plus(iv.bloc_debut), fin: plus(iv.bloc_fin) };
        const { error: eOcc } = await supabase.from('occupations_salle').update(majBloc).eq('rdv_id', rdv.id);
        await supabase.from('agenda_events').update({ date_debut: majBloc.debut, date_fin: majBloc.fin }).eq('couleur', `bloc:${rdv.id}`);
        if (eOcc) alert(`RDV déplacé, mais la salle de bloc n’a pas pu suivre : ${eOcc.message}`);
      }

      await supabase.from('agenda_events').upsert({
        uid: rdv.client_uid,
        titre: `RDV${rdv.animalNom ? ` — ${rdv.animalNom}` : ''}`,
        type: typeFromMotif(motif), date_debut: newDt.toISOString(),
        duree_minutes: duree, rdv_id: rdv.id,
        animal_id: rdv.animal_id ?? null,
        pro_profile_id: rdv.client_profile_id ?? null,
      }, { onConflict: 'rdv_id' });

      await supabase.from('agenda_events').delete()
        .eq('uid', rdv.pro_uid).eq('couleur', `rdv:${rdv.id}`);
      await supabase.from('agenda_events').insert({
        uid: rdv.pro_uid,
        titre: `RDV avec ${rdv.clientName ?? 'Client'}`,
        type: typeFromMotif(motif), date_debut: newDt.toISOString(),
        duree_minutes: duree, couleur: `rdv:${rdv.id}`,
        animal_id: rdv.animal_id ?? null,
        pro_profile_id: rdv.pro_profile_id ?? null,
      });

      await supabase.from('notifications').insert({
        uid: rdv.client_uid, type: 'rdv_modifie',
        title: `RDV modifié par ${proName}`,
        body: `Votre rendez-vous a été mis à jour : ${fmtDate(newDt.toISOString())} à ${fmtHeure(newDt.toISOString())}${lieu.trim() ? ` — ${lieu.trim()}` : ''}`,
        ...(rdv.client_profile_id ? { profile_id: rdv.client_profile_id } : {}),
        data: { rdv_id: rdv.id, ...((rdv as { animal_id?: unknown }).animal_id ? { animal_id: String((rdv as { animal_id?: unknown }).animal_id) } : {}) }, read: false,
      });
      onDone();
    } catch { /* ignore */ } finally { setSaving(false); }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/50 px-4" onClick={onClose}>
      <div className="bg-white rounded-t-3xl sm:rounded-2xl shadow-2xl w-full max-w-md p-6 space-y-5 max-h-[90vh] overflow-y-auto" onClick={e => e.stopPropagation()}>
        <h2 className="font-bold text-lg text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>Modifier le RDV</h2>

        <div className="bg-gray-50 rounded-xl p-3 text-sm text-gray-600">
          <p className="font-semibold">{rdv.clientName ?? '—'}{rdv.animalNom ? ` · ${rdv.animalNom}` : ''}</p>
        </div>

        <div>
          <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Date</label>
          <input type="date" value={date} onChange={e => setDate(e.target.value)}
            className="mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none" />
        </div>

        <div>
          <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Heure</label>
          <div className="flex gap-2 mt-2">
            <select value={hour} onChange={e => setHour(Number(e.target.value))}
              className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none">
              {Array.from({ length: 14 }, (_, i) => i + 7).map(h => (
                <option key={h} value={h}>{String(h).padStart(2, '0')}h</option>
              ))}
            </select>
            <select value={minute} onChange={e => setMinute(Number(e.target.value))}
              className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none">
              {[...new Set([0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55, minute])].sort((a, b) => a - b).map(m => (
                <option key={m} value={m}>{String(m).padStart(2, '0')}</option>
              ))}
            </select>
          </div>
        </div>

        <div>
          <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Durée</label>
          <div className="flex flex-wrap gap-2 mt-2">
            {[15, 30, 45, 60, 90, 120].map(d => (
              <button key={d} onClick={() => setDuree(d)}
                className="px-3 py-1.5 rounded-lg text-xs font-semibold border transition-colors"
                style={{ background: duree === d ? TEAL : 'white', color: duree === d ? 'white' : '#1E2025', borderColor: duree === d ? TEAL : '#e5e7eb', fontFamily: 'Galey, sans-serif' }}>
                {d < 60 ? `${d} min` : d === 60 ? '1 h' : `${d / 60} h`}
              </button>
            ))}
          </div>
        </div>

        <div>
          <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Motif</label>
          <input value={motif} onChange={e => setMotif(e.target.value)}
            className="mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none" />
        </div>

        <div>
          <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Lieu</label>
          {avecSalles && sallesDispo ? (
            <>
              <LieuSalleSelect salles={sallesDispo} value={lieuChoix} onChange={setLieuChoix} />
              {lieuChoix === LIEU_DOMICILE && (
                <input value={lieu.toLowerCase().includes('domicile') ? '' : lieu} onChange={e => setLieu(e.target.value)} placeholder="Adresse du domicile (facultatif)"
                  className="mt-2 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none" />
              )}
            </>
          ) : (
          <input value={lieu} onChange={e => setLieu(e.target.value)} placeholder="Au cabinet, au domicile du client…"
            className="mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none" />
          )}
        </div>

        {postes && sallesDispo && (
          <div>
            <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Poste</label>
            <LieuSalleSelect salles={sallesDispo} value={lieuChoix === LIEU_DOMICILE ? LIEU_AUTO : lieuChoix} onChange={setLieuChoix} />
          </div>
        )}

        {employes.length > 0 && (
          <div>
            <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Intervenant assigné</label>
            <select value={instructeurProfileId} onChange={e => setInstructeurProfileId(e.target.value)}
              className="mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none">
              <option value="">Moi</option>
              {employes.map(e => <option key={e.profileId} value={e.profileId}>{e.nom}</option>)}
            </select>
          </div>
        )}

        <div>
          <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Notes (optionnel)</label>
          <textarea value={notes} onChange={e => setNotes(e.target.value)} rows={2}
            className="mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none resize-none" />
        </div>

        <div className="flex gap-3 pt-1">
          <button onClick={onClose} className="flex-1 py-2.5 rounded-xl text-sm text-gray-600 border border-gray-200 hover:bg-gray-50 font-semibold">
            Annuler
          </button>
          <button onClick={handleSubmit} disabled={saving}
            className="flex-1 py-2.5 rounded-xl text-sm text-white font-semibold disabled:opacity-50"
            style={{ background: TEAL, fontFamily: 'Galey, sans-serif' }}>
            {saving ? '…' : '✓ Enregistrer'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Modal Nouveau RDV (saisi par le pro) ─────────────────────────────────────
// Miroir de l'appli (_showNouveauRdvDialog / _creerRdvManuel, pro_agenda.dart) :
// client qui appelle → RDV directement confirmé ; rattaché à son compte
// PetsMatch s'il en a un, sinon e-mail de confirmation + invitation.

const DUREES_MANUEL = [15, 30, 45, 60, 90];
// Garde sur plusieurs jours : une ligne rdv par jour (comme la réservation en ligne), regroupées
// en séjour dans le registre (lib/garde-sejours.ts). Miroir appli : _creerSejourGarde.
const MOTIF_GARDE_JOUR = 'Garde à domicile (journée)';
const DUREE_GARDE_JOUR = 480;
const MAX_JOURS_SEJOUR = 92;

/** Ligne de pm_mes_clients : animal (null = client de RDV sans fiche) et
 *  client — compte PetsMatch (clientUid) ou coordonnées saisies par le pro. */
type ClientFichier = { animalId: string | null; animalNom: string; espece: string; puce: string; clientNom: string;
  tel: string; email: string; clientUid: string | null; clientProfileId: string | null };

const sansAccents = (s: string) => s.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase();

function NouveauRdvModal({ proUid, profileId, proName, catPro, initial, onClose, onDone }: {
  proUid: string; profileId: string; proName: string; catPro: string;
  /** Depuis le planning : date-heure, praticien ('' = titulaire) et salle ;
   *  depuis la fiche d'un patient : animal (propriétaire pré-rempli) et motif. */
  initial?: { date?: Date; praticien?: string | null; salle?: string | null; animalId?: string; motif?: string; intervention?: string; sejour?: boolean;
    /** Prochain RDV d'un dossier à plusieurs animaux : à cocher (prestation et durée de chacun reprises). */
    animaux?: AnimalRdv[] };
  onClose: () => void; onDone: () => void;
}) {
  // Animaux proposés (au moins deux) et ceux cochés — miroir appli : _showNouveauRdvDialog.
  const animauxRdv = (initial?.animaux ?? []).filter(a => a.id);
  const [animauxCoches, setAnimauxCoches] = useState<string[]>(() => animauxRdv.map(a => a.id));
  const choisis = animauxRdv.filter(a => animauxCoches.includes(a.id));
  const d0 = initial?.date ?? new Date();
  // Vétérinaire : RDV « Intervention » (détartrage, stérilisation…) — dépôt,
  // récupération prévue, temps d'intervention, consignes au propriétaire.
  const [intervention, setIntervention] = useState<string>(initial?.intervention ?? '');
  const [heureRecup, setHeureRecup] = useState('17:00');
  // Récupération un autre jour (hospitalisation) : vide = jour du dépôt.
  const [dateRecup, setDateRecup] = useState('');
  const [blocHeure, setBlocHeure] = useState('');
  const [blocDuree, setBlocDuree] = useState(60);
  const [consignes, setConsignes] = useState('');
  const [consignesModifiees, setConsignesModifiees] = useState(false);
  const [consignesDefaut, setConsignesDefaut] = useState<Record<string, string>>(CONSIGNES_PREOP_DEFAUT);
  // Salle de bloc (salles de type « chirurgie ») : réservée pendant le temps d'intervention.
  const [sallesBloc, setSallesBloc] = useState<{ id: string; nom: string }[]>([]);
  const [salleBloc, setSalleBloc] = useState('');
  useEffect(() => {
    if (catPro !== 'veterinaire' || !profileId) return;
    supabase.from('salles_clinique').select('id, nom').eq('clinique_profile_id', profileId).eq('actif', true).eq('type_salle', 'chirurgie').order('ordre')
      .then(({ data }) => { const l = (data ?? []) as { id: string; nom: string }[]; setSallesBloc(l); if (l.length) setSalleBloc(l[0].id); });
  }, [catPro, profileId]);
  useEffect(() => { if (catPro === 'veterinaire') consignesPreopDefaut(profileId).then(setConsignesDefaut).catch(() => {}); }, [catPro, profileId]);
  useEffect(() => {
    if (!intervention) return;
    if (!consignesModifiees) setConsignes(consignesDefaut[intervention] ?? '');
    setBlocDuree(SOUS_TYPES_INTERVENTION.find(t => t.key === intervention)?.duree ?? 60);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [intervention, consignesDefaut]);
  const [clientNom, setClientNom] = useState('');
  const [clientTel, setClientTel] = useState('');
  const [clientEmail, setClientEmail] = useState('');
  const [animalNom, setAnimalNom] = useState('');
  const [motif, setMotif] = useState(initial?.motif ?? '');
  const [sejour, setSejour] = useState(catPro === 'garde' && !!initial?.sejour);
  const [dateFinSejour, setDateFinSejour] = useState('');
  const [notes, setNotes] = useState('');
  const [date, setDate] = useState(toDateStr(d0));
  const [heure, setHeure] = useState(`${String(d0.getHours()).padStart(2, '0')}:${String(Math.floor(d0.getMinutes() / 15) * 15).padStart(2, '0')}`);
  const [duree, setDuree] = useState(() => {
    const t = animauxRdv.reduce((s, a) => s + Number(a.duree_minutes ?? 0), 0);
    return animauxRdv.length > 1 && t > 0 ? t : 30;
  });
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // Compte PetsMatch existant (e-mail / téléphone exacts)
  const [searching, setSearching] = useState(false);
  const [searched, setSearched] = useState(false);
  const [found, setFound] = useState<{ uid: string; nom: string; profileId: string } | null>(null);
  const [linked, setLinked] = useState<{ uid: string; nom: string; profileId: string } | null>(null);
  // Clinique : praticien et salle
  const [praticiens, setPraticiens] = useState<{ id: string; nom: string }[]>([]);
  const [salles, setSalles] = useState<{ id: string; nom: string }[]>([]);
  const [praticien, setPraticien] = useState(initial?.praticien ?? '');
  const [salle, setSalle] = useState(initial?.salle ?? '');
  // Mes clients (tous métiers, pm_mes_clients) : fichier, animaux suivis et
  // clients des RDV passés — recherche par animal, propriétaire, téléphone, puce.
  const [patients, setPatients] = useState<ClientFichier[]>([]);
  const [patientId, setPatientId] = useState('');
  const [recherche, setRecherche] = useState('');
  // Création / rattachement d'une fiche (puce introuvable, fiche d'un autre pro).
  const [ficheModal, setFicheModal] = useState<{ puce?: string; rattacher?: string } | null>(null);
  const [aSelectionner, setASelectionner] = useState<string | null>(null);
  const [rechargerFichier, setRechargerFichier] = useState(0);
  // Puce : retrouve l'animal (une puce = une fiche) et son propriétaire —
  // compte PetsMatch → RDV à son nom (client qui appelle) ; fiche d'un autre
  // pro → rattachée à mes patients.
  const [puce, setPuce] = useState('');
  const [puceCherche, setPuceCherche] = useState(false);
  const [puceIntrouvable, setPuceIntrouvable] = useState(false);
  const [puceRes, setPuceRes] = useState<{ animalId: string; nom: string; espece: string; detenteur: string; ownerUid: string | null;
    ownerProfileId: string | null; ownerNom: string; aVous: boolean; dejaLie: boolean } | null>(null);
  // Planning du jour choisi + créneaux libres (créneaux ouverts moins RDV pris).
  const [rdvsJour, setRdvsJour] = useState<{ debut: Date; duree: number; libelle: string }[]>([]);
  // Temps de bloc (interventions) et indisponibilités du vétérinaire choisi, ce jour-là.
  const [blocsJour, setBlocsJour] = useState<{ debut: Date; duree: number; libelle: string }[]>([]);
  const [libres, setLibres] = useState<string[]>([]);

  useEffect(() => {
    if (!profileId || !date) return;
    let annule = false;
    (async () => {
      const debutJour = new Date(`${date}T00:00:00`), finJour = new Date(`${date}T23:59:59`);
      let cq = supabase.from('creneaux_pro').select('heure_debut, praticien_profile_id')
        .eq('pro_uid', proUid).eq('pro_profile_id', profileId).eq('date', date).eq('statut', 'disponible').order('heure_debut');
      if (praticien) cq = cq.eq('praticien_profile_id', praticien);
      const [{ data: cr }, { data: rv }, { data: oc }] = await Promise.all([cq,
        supabase.from('rdv').select('date_heure, duree_minutes, animal_nom_manuel, client_nom_manuel, motif, instructeur_profile_id')
          .eq('pro_profile_id', profileId).gte('date_heure', debutJour.toISOString()).lte('date_heure', finJour.toISOString())
          .not('statut', 'in', '(annule,refuse)').order('date_heure'),
        supabase.rpc('pm_plages_occupees', { p_pro_profile_id: profileId, p_debut: debutJour.toISOString(), p_fin: finJour.toISOString() })]);
      if (annule) return;
      const blocs = ((oc ?? []) as { date_heure: string; duree_minutes: number; statut: string; motif: string | null; praticien_profile_id: string | null }[])
        .filter(o => (o.statut === 'occupation' || o.statut === 'indisponible') && (o.praticien_profile_id ?? '') === (praticien ?? ''))
        .map(o => ({ debut: new Date(o.date_heure), duree: o.duree_minutes,
          libelle: o.statut === 'occupation' ? (o.motif || 'Bloc / salle occupée') : 'Indisponible' }));
      setBlocsJour(blocs);
      const pris = ((rv ?? []) as { date_heure: string; duree_minutes: number | null; animal_nom_manuel: string | null; client_nom_manuel: string | null; motif: string | null; instructeur_profile_id: string | null }[])
        .filter(r => !praticien || !r.instructeur_profile_id || r.instructeur_profile_id === praticien)
        .map(r => ({ debut: new Date(r.date_heure), duree: r.duree_minutes ?? 30,
          libelle: [r.animal_nom_manuel, r.client_nom_manuel, r.motif].map(x => (x ?? '').trim()).filter(Boolean).join(' · ') || 'RDV' }));
      setRdvsJour([...pris, ...blocs].sort((a, b) => a.debut.getTime() - b.debut.getTime()));
      const heures = [...new Set(((cr ?? []) as { heure_debut: string }[]).map(c => String(c.heure_debut).slice(0, 5)))];
      setLibres(heures.filter(h => {
        const d = new Date(`${date}T${h}:00`), f = new Date(d.getTime() + duree * 60000);
        return d > new Date() && ![...pris, ...blocs].some(p => d < new Date(p.debut.getTime() + p.duree * 60000) && f > p.debut);
      }));
    })();
    return () => { annule = true; };
  }, [date, praticien, duree, profileId, proUid]);

  async function chercherPuce() {
    const n = puce.replace(/[\s-]/g, '');
    if (!n) return;
    setPuceCherche(true); setPuceRes(null); setPuceIntrouvable(false);
    const { data } = await supabase.rpc('pm_puce_existante', { p_identification: n, p_profile: profileId || null });
    const h = ((data ?? []) as { animal_id: string; nom: string | null; espece: string | null; detenteur: string; a_vous: boolean; deja_lie: boolean; owner_uid: string | null; owner_profile_id: string | null }[])[0];
    if (!h) { setPuceCherche(false); setPuceIntrouvable(true); return; }
    let ownerNom = '';
    if (h.owner_profile_id) {
      const { data: up } = await supabase.from('user_profiles_complet').select('firstname, lastname, nom').eq('id', h.owner_profile_id).maybeSingle();
      ownerNom = `${up?.firstname ?? ''} ${up?.lastname ?? ''}`.trim() || String(up?.nom ?? '');
    }
    setPuceRes({ animalId: h.animal_id, nom: h.nom ?? 'Animal', espece: h.espece ?? '', detenteur: h.detenteur,
      ownerUid: h.owner_uid, ownerProfileId: h.owner_profile_id, ownerNom: ownerNom || 'Propriétaire', aVous: h.a_vous, dejaLie: h.deja_lie });
    setPuceCherche(false);
  }

  /** Client choisi dans mes clients : compte PetsMatch → RDV à son nom, sinon coordonnées du fichier. */
  function choisirClient(p: ClientFichier) {
    setPatientId(p.animalId ?? '');
    setAnimalNom(p.animalNom);
    if (p.clientUid && p.clientProfileId) {
      setLinked({ uid: p.clientUid, nom: p.clientNom || 'Client', profileId: p.clientProfileId });
    } else {
      setLinked(null);
      setClientNom(p.clientNom); setClientTel(p.tel); setClientEmail(p.email);
    }
    setRecherche('');
  }

  function utiliserPuce() {
    if (!puceRes) return;
    if (puceRes.aVous || puceRes.dejaLie) {
      // Déjà dans mes clients : animal et propriétaire repris de la fiche.
      const p = patients.find(x => x.animalId === puceRes.animalId);
      if (p) choisirClient(p); else { setPatientId(puceRes.animalId); setAnimalNom(puceRes.nom); }
    } else if (puceRes.ownerUid && puceRes.ownerProfileId) {
      // Compte PetsMatch : RDV au nom du propriétaire (il l'a demandé par téléphone).
      setLinked({ uid: puceRes.ownerUid, nom: puceRes.ownerNom, profileId: puceRes.ownerProfileId });
      setPatientId(puceRes.animalId);
      setAnimalNom(puceRes.nom);
    } else if (puceRes.detenteur === 'pro') {
      // Fiche créée par un autre pro : ajoutée à mes clients, propriétaire à saisir.
      setFicheModal({ rattacher: puceRes.animalId });
      return;
    }
    setPuceRes(null); setPuce('');
  }
  useEffect(() => {
    if (!profileId) return;
    supabase.rpc('pm_mes_clients', { p_profile: profileId }).then(({ data }) => {
      setPatients(((data ?? []) as { animal_id: string | null; animal_nom: string; espece: string; identification: string; client_nom: string;
        telephone: string; email: string; client_uid: string | null; client_profile_id: string | null }[]).map(r => ({
        animalId: r.animal_id, animalNom: r.animal_nom, espece: r.espece, puce: r.identification, clientNom: r.client_nom,
        tel: r.telephone, email: r.email, clientUid: r.client_uid, clientProfileId: r.client_profile_id })));
    });
  }, [profileId, rechargerFichier]);

  // Depuis la fiche d'un patient : animal + propriétaire (client du dernier
  // RDV chez moi, sinon propriétaire principal, sinon fiche client de la
  // clinique) — miroir de _clientDeLAnimal (pro_agenda.dart).
  useEffect(() => {
    const aid = initial?.animalId;
    if (!aid) return;
    let annule = false;
    (async () => {
      const { data: a } = await supabase.from('animaux').select('nom, client_clinique_id').eq('id', aid).maybeSingle();
      if (annule) return;
      setPatientId(aid);
      setAnimalNom(String(a?.nom ?? ''));
      let uid: string | null = null, prof: string | null = null;
      const { data: r } = await supabase.from('rdv')
        .select('client_uid, client_profile_id, client_nom_manuel, client_telephone_manuel, client_email_manuel')
        .eq('pro_profile_id', profileId).eq('animal_id', aid).order('date_heure', { ascending: false }).limit(1).maybeSingle();
      if (r?.client_uid) { uid = r.client_uid as string; prof = (r.client_profile_id as string | null) ?? null; }
      else if (r?.client_nom_manuel) {
        if (!annule) { setClientNom(String(r.client_nom_manuel)); setClientTel(String(r.client_telephone_manuel ?? '')); setClientEmail(String(r.client_email_manuel ?? '')); }
        return;
      }
      if (!uid) {
        const { data: p } = await supabase.from('animaux_proprietes').select('uid_proprio, profile_id_proprio')
          .eq('animal_id', aid).eq('role_proprio', 'principal').eq('statut', 'actif').is('date_fin', null).limit(1).maybeSingle();
        if (p?.uid_proprio) { uid = p.uid_proprio as string; prof = (p.profile_id_proprio as string | null) ?? null; }
      }
      if (uid) {
        const { data: up } = prof ? await supabase.from('user_profiles_complet').select('firstname, lastname, nom').eq('id', prof).maybeSingle() : { data: null };
        const nom = `${up?.firstname ?? ''} ${up?.lastname ?? ''}`.trim() || String(up?.nom ?? '') || 'Propriétaire';
        if (!annule) setLinked({ uid, nom, profileId: prof ?? '' });
      } else if (a?.client_clinique_id) {
        const { data: c } = await supabase.from('clients_clinique').select('nom, prenom, telephone, email').eq('id', a.client_clinique_id).maybeSingle();
        if (c && !annule) { setClientNom(`${c.prenom ?? ''} ${c.nom ?? ''}`.trim()); setClientTel(String(c.telephone ?? '')); setClientEmail(String(c.email ?? '')); }
      }
    })();
    return () => { annule = true; };
  }, [initial?.animalId, profileId]);

  // Fiche créée ou rattachée (nouveau client, puce) : sélectionnée d'office.
  useEffect(() => {
    if (!aSelectionner) return;
    const p = patients.find(x => x.animalId === aSelectionner);
    if (!p) return;
    // eslint-disable-next-line react-hooks/set-state-in-effect
    choisirClient(p); setASelectionner(null);
  }, [patients, aSelectionner]);

  const resultats = (() => {
    const q = sansAccents(recherche.trim());
    if (!q) return [];
    const chiffres = q.replace(/[^0-9]/g, '');
    return patients.filter(p => sansAccents(`${p.animalNom} ${p.clientNom} ${p.email}`).includes(q)
      || (chiffres.length >= 3 && `${p.tel.replace(/[^0-9]/g, '')} ${p.puce.replace(/[^0-9A-Za-z]/g, '')}`.includes(chiffres))).slice(0, 8);
  })();

  useEffect(() => {
    if (catPro !== 'veterinaire' || !profileId) return;
    Promise.all([
      supabase.rpc('pm_praticiens_clinique', { p_pro_profile_id: profileId }),
      supabase.from('salles_clinique').select('id, nom').eq('clinique_profile_id', profileId).eq('actif', true).order('ordre'),
    ]).then(([pr, sa]) => {
      setPraticiens(((pr.data ?? []) as { praticien_profile_id: string | null; nom: string | null }[])
        .map(p => ({ id: p.praticien_profile_id ?? '', nom: p.nom?.trim() || 'Vétérinaire' })));
      setSalles(((sa.data ?? []) as { id: string; nom: string | null }[]).map(s => ({ id: s.id, nom: s.nom ?? 'Salle' })));
    });
  }, [catPro, profileId]);

  async function rechercher() {
    const email = clientEmail.trim(), tel = clientTel.trim();
    if (!email && !tel) return;
    setSearching(true); setFound(null);
    try {
      let u = email ? await trouverUtilisateurParEmail(email) : null;
      if (!u && tel.replace(/[^0-9]/g, '').length >= 9) {
        const { data } = await supabase.rpc('pm_trouver_utilisateur', { p_telephone: tel });
        u = ((data ?? []) as UtilisateurTrouve[])[0] ?? null;
      }
      if (u) {
        const { data: prof } = await supabase.from('user_profiles_complet')
          .select('id').eq('uid', u.uid).eq('profile_type', 'particulier').maybeSingle();
        if (prof?.id) setFound({ uid: u.uid, nom: `${u.firstname ?? ''} ${u.lastname ?? ''}`.trim(), profileId: prof.id as string });
      }
    } finally { setSearching(false); setSearched(true); }
  }

  async function creerSejour() {
    // Fiche obligatoire : retrouvable par puce par les autres pros, récupérée par le client à son inscription.
    if (!patientId) { setError('Une garde se rattache à la fiche de l’animal : choisissez-le (liste de clients ou puce) ou créez sa fiche avec « Nouveau client (sans appli) ».'); return; }
    if (!date || !dateFinSejour || !/^\d{2}:\d{2}$/.test(heure)) { setError('Date d’arrivée, date de départ et heure obligatoires.'); return; }
    if (dateFinSejour < date) { setError('Le départ ne peut pas être avant l’arrivée.'); return; }
    const jours: Date[] = [];
    for (const d = new Date(`${date}T${heure}:00`); toDateStr(d) <= dateFinSejour; d.setDate(d.getDate() + 1)) jours.push(new Date(d));
    if (jours.length > MAX_JOURS_SEJOUR) { setError(`Séjour limité à ${MAX_JOURS_SEJOUR} jours : créez-en un autre à la suite.`); return; }
    setSaving(true); setError(null);
    try {
      const { data: lignes, error: e } = await supabase.from('rdv').insert(jours.map(d => ({
        pro_uid: proUid, pro_profile_id: profileId,
        ...(linked ? { client_uid: linked.uid, client_profile_id: linked.profileId } : {
          client_nom_manuel: clientNom.trim(), client_telephone_manuel: clientTel.trim() || null, client_email_manuel: clientEmail.trim() || null,
        }),
        ...(animalNom.trim() ? { animal_nom_manuel: animalNom.trim() } : {}),
        ...(patientId ? { animal_id: patientId } : {}),
        cree_par_pro: true, date_heure: d.toISOString(), motif: MOTIF_GARDE_JOUR, duree_minutes: DUREE_GARDE_JOUR,
        ...(notes.trim() ? { notes_client: notes.trim() } : {}),
        statut: 'confirme',
      }))).select('id, date_heure');
      if (e || !lignes?.length) throw e ?? new Error('insert');
      const nomClient = linked?.nom || clientNom.trim() || 'Client';
      const fr = (d: Date) => d.toLocaleDateString('fr-FR');
      const periode = jours.length > 1 ? `du ${fr(jours[0])} au ${fr(jours[jours.length - 1])}` : `le ${fr(jours[0])}`;
      const rows = lignes as { id: string; date_heure: string }[];
      await supabase.from('agenda_events').insert(rows.map(l => ({
        uid: proUid, titre: `Garde avec ${nomClient}${animalNom.trim() ? ` — ${animalNom.trim()}` : ''}`,
        type: typeFromMotif(MOTIF_GARDE_JOUR), date_debut: l.date_heure, duree_minutes: DUREE_GARDE_JOUR,
        notes: MOTIF_GARDE_JOUR, couleur: `rdv:${l.id}`, pro_profile_id: profileId,
      })));
      if (linked) {
        await supabase.from('agenda_events').upsert(rows.map(l => ({
          uid: linked.uid, titre: `Garde — ${proName}`, type: typeFromMotif(MOTIF_GARDE_JOUR),
          date_debut: l.date_heure, duree_minutes: DUREE_GARDE_JOUR, notes: proName, rdv_id: l.id, pro_profile_id: linked.profileId,
        })), { onConflict: 'rdv_id' });
        // Une seule notification pour tout le séjour.
        await supabase.from('notifications').insert({
          uid: linked.uid, type: 'rdv_confirme', title: `Garde confirmée par ${proName}`,
          body: `Garde${animalNom.trim() ? ` de ${animalNom.trim()}` : ''} confirmée ${periode}`,
          profile_id: linked.profileId, data: { rdv_id: rows[0].id, ...(patientId ? { animal_id: patientId } : {}) }, read: false,
        });
      } else if (clientEmail.trim()) {
        await apiFetch('/api/rdv/notify-email', {
          method: 'POST', headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ email: clientEmail.trim(), client_nom: clientNom.trim(), pro_nom: proName,
            date_heure: rows[0].date_heure, motif: `Garde à domicile ${periode}`, duree_minutes: DUREE_GARDE_JOUR }),
        }).catch(() => {});
      }
      onDone();
    } catch (e) {
      setError((e as { message?: string })?.message || 'Erreur lors de la création de la garde.');
      setSaving(false);
    }
  }

  async function creer() {
    if (!linked) {
      const manque = [!clientNom.trim() && 'nom', !clientTel.trim() && 'téléphone', !clientEmail.trim() && 'email'].filter(Boolean);
      if (manque.length) { setError(`Champs requis : ${manque.join(', ')}.`); return; }
    }
    if (sejour) { await creerSejour(); return; }
    if (intervention && !patientId) { setError('Une intervention se rattache à la fiche de l’animal : choisissez le patient.'); return; }
    if (!date || !/^\d{2}:\d{2}$/.test(heure)) { setError('Date et heure du rendez-vous obligatoires.'); return; }
    if (intervention) {
      const depot = new Date(`${date}T${heure}:00`);
      const bd = blocHeure ? new Date(`${date}T${blocHeure}:00`) : null;
      const bf = bd ? new Date(bd.getTime() + blocDuree * 60000) : null;
      const rc = heureRecup ? new Date(`${dateRecup || date}T${heureRecup}:00`) : null;
      if (!rc) { setError('Heure de récupération obligatoire.'); return; }
      if (bd && bd < depot) { setError('L’intervention ne peut pas commencer avant le dépôt.'); return; }
      if (rc <= depot) { setError('La récupération doit être après le dépôt.'); return; }
      if (bf && rc < bf) { setError('La récupération doit être après la fin de l’intervention.'); return; }
    }
    // Vétérinaire au bloc ou indisponible sur ce créneau (temps d'intervention d'un autre RDV).
    {
      const d0 = new Date(`${date}T${heure}:00`), f0 = new Date(d0.getTime() + duree * 60000);
      const bloque = blocsJour.find(b => d0 < new Date(b.debut.getTime() + b.duree * 60000) && f0 > b.debut);
      // Temps d'intervention : refusé (bloquant aussi en base) ; autre indisponibilité : à confirmer.
      if (bloque && /^Intervention/.test(bloque.libelle)) { setError(`Ce créneau est pris par une intervention (bloc) du vétérinaire (${bloque.libelle}). Choisissez un autre horaire.`); return; }
      if (bloque && !window.confirm(`Le vétérinaire est pris à ce moment (${bloque.libelle}, ${bloque.debut.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })}). Créer quand même ?`)) return;
    }
    // Temps d'intervention : salle de bloc libre, et vétérinaire sans autre RDV.
    if (intervention && blocHeure) {
      const bd = new Date(`${date}T${blocHeure}:00`), bf = new Date(bd.getTime() + blocDuree * 60000);
      if (salleBloc) {
        const { data: occ } = await supabase.rpc('pm_salle_occupee', { p_salle: salleBloc, p_debut: bd.toISOString(), p_fin: bf.toISOString() });
        if (occ) { setError('La salle de bloc est déjà occupée sur ce créneau : changez l’heure d’intervention ou la salle.'); return; }
      }
      let q = supabase.from('rdv').select('date_heure, duree_minutes, motif').eq('pro_profile_id', profileId).in('statut', ['confirme', 'demande'])
        .lt('date_heure', bf.toISOString()).gte('date_heure', new Date(bd.getTime() - 4 * 3600000).toISOString());
      q = praticien ? q.eq('instructeur_profile_id', praticien) : q.is('instructeur_profile_id', null);
      const { data: autres } = await q;
      const conflit = ((autres ?? []) as { date_heure: string; duree_minutes: number | null; motif: string | null }[])
        .find(x => Date.parse(x.date_heure) + (x.duree_minutes ?? 30) * 60000 > bd.getTime());
      if (conflit && !window.confirm(`Le vétérinaire a déjà un RDV pendant l’intervention (${new Date(conflit.date_heure).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })}${conflit.motif ? ` — ${conflit.motif}` : ''}). Créer quand même ?`)) return;
    }
    setSaving(true); setError(null);
    try {
      const dh = new Date(`${date}T${heure}:00`);
      // Plusieurs animaux cochés : « Arya + Luna » partout (agenda du pro et du client, notification).
      const nomAnimaux = animauxRdv.length > 1 ? choisis.map(a => a.nom).filter(Boolean).join(' + ') : animalNom.trim();
      const motifTxt = motif.trim() || (intervention ? libelleIntervention(intervention) : 'RDV');
      const recup = intervention && heureRecup ? new Date(`${dateRecup || date}T${heureRecup}:00`) : null;
      const bloc = intervention && blocHeure ? new Date(`${date}T${blocHeure}:00`) : null;
      const recupTxt = recup ? `${dateRecup && dateRecup !== date ? `le ${recup.toLocaleDateString('fr-FR', { day: 'numeric', month: 'short' })} ` : ''}${recup.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })}` : '';
      const { data: ins, error: e } = await supabase.from('rdv').insert({
        pro_uid: proUid, pro_profile_id: profileId,
        ...(linked ? { client_uid: linked.uid, client_profile_id: linked.profileId } : {
          client_nom_manuel: clientNom.trim(),
          client_telephone_manuel: clientTel.trim() || null,
          client_email_manuel: clientEmail.trim() || null,
        }),
        ...(animauxRdv.length > 1
          // Animaux cochés : un ou plusieurs (rdv.animaux_ids + animaux_detail).
          ? { animal_id: choisis[0]?.id ?? patientId, animal_nom_manuel: choisis.map(a => a.nom).filter(Boolean).join(' + '),
              ...(choisis.length > 1 ? { animaux_ids: choisis.map(a => a.id),
                // Champs utiles seulement (jamais les marques de décompte d'un forfait du RDV précédent).
                animaux_detail: choisis.map(a => ({ id: a.id, nom: a.nom, motif: a.motif ?? null, motif_cle: a.motif_cle ?? null,
                  duree_minutes: a.duree_minutes ?? null, prestation_id: a.prestation_id ?? null, prix: a.prix ?? null })) } : {}) }
          : {
            ...(nomAnimaux ? { animal_nom_manuel: nomAnimaux } : {}),
            ...(patientId ? { animal_id: patientId } : {}),
          }),
        cree_par_pro: true,
        date_heure: dh.toISOString(),
        motif: motifTxt,
        duree_minutes: duree,
        ...(notes.trim() ? { notes_client: notes.trim() } : {}),
        ...(intervention ? {
          intervention_type: intervention,
          ...(bloc ? { bloc_debut: bloc.toISOString(), bloc_fin: new Date(bloc.getTime() + blocDuree * 60000).toISOString() } : {}),
        } : {}),
        statut: 'confirme',
        ...(praticien ? { instructeur_profile_id: praticien } : {}),
        ...(salle ? { salle_id: salle } : {}),
      }).select('id').single();
      if (e || !ins) throw e ?? new Error('insert');
      const rdvId = ins.id as string;
      const nomClient = linked?.nom || clientNom.trim() || 'Client';
      // Intervention : temps d'intervention bloqué (salle de bloc, sinon vétérinaire indisponible).
      if (intervention && bloc) {
        const finBloc = new Date(bloc.getTime() + blocDuree * 60000);
        const motifBloc = `Intervention — ${motifTxt}${nomAnimaux ? ` — ${nomAnimaux}` : ''}`;
        const { error: eBloc } = salleBloc
          ? await supabase.from('occupations_salle').insert({ clinique_profile_id: profileId, salle_id: salleBloc, debut: bloc.toISOString(),
              fin: finBloc.toISOString(), motif: motifBloc, rdv_id: rdvId, praticien_profile_id: praticien || null, cree_par_uid: proUid })
          : await supabase.from('agenda_events').insert({ uid: proUid, titre: motifBloc, type: 'indisponible', date_debut: bloc.toISOString(),
              date_fin: finBloc.toISOString(), pro_profile_id: profileId, praticien_profile_id: praticien || null, couleur: `bloc:${rdvId}` });
        if (eBloc) alert(`RDV créé, mais le temps d’intervention n’a pas pu être bloqué : ${eBloc.message}`);
      }
      // Intervention : rattachée à la fiche (CR pré-op / opératoire / consignes).
      if (intervention) await lierChirurgieRdv({ id: rdvId, animal_id: patientId, date_heure: dh.toISOString(), motif: motifTxt, pro_uid: proUid, pro_profile_id: profileId, intervention_type: intervention }).catch(() => null);
      const detailIntervention = intervention ? [
        `dépôt ${heure.replace(':', 'h')}`,
        bloc ? `intervention ${blocHeure.replace(':', 'h')}` : '',
        recupTxt ? `récupération vers ${recupTxt.replace(':', 'h')}` : '',
      ].filter(Boolean).join(' · ') : '';

      // Agenda du pro
      await supabase.from('agenda_events').insert({
        uid: proUid, titre: `${intervention ? `Intervention — ${motifTxt}` : 'RDV'} avec ${nomClient}${nomAnimaux ? ` — ${nomAnimaux}` : ''}`,
        type: typeFromMotif(motifTxt), date_debut: dh.toISOString(), duree_minutes: duree,
        notes: intervention ? `${motifTxt} (${detailIntervention})` : motifTxt, couleur: `rdv:${rdvId}`, pro_profile_id: profileId,
      });
      if (linked) {
        // Client PetsMatch : son agenda + notification « RDV confirmé ».
        await supabase.from('agenda_events').upsert({
          uid: linked.uid, titre: intervention ? `Intervention — ${motifTxt} (dépôt)` : `RDV — ${proName}`, type: typeFromMotif(motifTxt),
          date_debut: dh.toISOString(), duree_minutes: duree,
          notes: intervention ? [proName, recupTxt ? `Récupération prévue vers ${recupTxt.replace(':', 'h')}` : '', consignes.trim() ? `Consignes : ${consignes.trim()}` : ''].filter(Boolean).join('\n') : motifTxt,
          rdv_id: rdvId, pro_profile_id: linked.profileId,
        }, { onConflict: 'rdv_id' });
        await supabase.from('notifications').insert({
          uid: linked.uid, type: 'rdv_confirme', title: `RDV confirmé par ${proName}`,
          body: `Votre rendez-vous est confirmé pour le ${dh.toLocaleDateString('fr-FR')} à ${heure.replace(':', 'h')}`,
          // Avec l'animal : copie aux co-propriétaires (fan-out).
          profile_id: linked.profileId, data: { rdv_id: rdvId, ...(patientId ? { animal_id: patientId } : {}) }, read: false,
        });
      } else if (clientEmail.trim()) {
        // E-mail de confirmation + invitation à rejoindre PetsMatch.
        await apiFetch('/api/rdv/notify-email', {
          method: 'POST', headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ email: clientEmail.trim(), client_nom: clientNom.trim(), pro_nom: proName,
            date_heure: dh.toISOString(), motif: motif.trim() || null, duree_minutes: duree }),
        }).catch(() => {});
        // Toiletteur : demande de consignes par e-mail (lien personnel, sans compte).
        if (catPro === 'toilettage') {
          apiFetch('/api/rdv/consignes', { method: 'POST', headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ action: 'demander', rdvId }) }).catch(() => {});
        }
      }
      // Intervention : récupération et consignes posées après coup — la base
      // écrit alors l'agenda de la famille (dépôt + « Récupérer … »).
      if (intervention) {
        await supabase.from('rdv').update({
          ...(recup ? { heure_recuperation: recup.toISOString() } : {}),
          ...(consignes.trim() ? { consignes_preop: consignes.trim() } : {}),
        }).eq('id', rdvId);
        if (consignes.trim()) await envoyerConsignesPreop(rdvId).catch(() => null);
      }
      onDone();
    } catch (e) {
      const msg = (e as { message?: string })?.message;
      setError(msg && /créneau|salle/i.test(msg) ? msg : 'Erreur lors de la création du RDV.');
      setSaving(false);
    }
  }

  const champ = 'mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]';
  const label = 'text-xs font-semibold text-gray-500 uppercase tracking-wide';

  return (
    <div className="fixed inset-0 z-[60] flex items-end sm:items-center justify-center bg-black/50 px-4" onClick={onClose}>
      <div className="bg-white rounded-t-3xl sm:rounded-2xl shadow-2xl w-full max-w-md p-6 space-y-4 max-h-[92vh] overflow-y-auto"
        onClick={e => e.stopPropagation()} style={{ fontFamily: 'Galey, sans-serif' }}>
        <div>
          <h2 className="font-bold text-lg text-[#1E2025]">📅 Nouveau RDV</h2>
          <p className="text-xs text-gray-400 mt-0.5">Pour un client qui appelle. Le RDV est ajouté directement confirmé.</p>
        </div>

        {/* Puce : retrouver l'animal et son propriétaire. */}
        {!linked && (
          <div>
            <label className={label}>Numéro de puce (facultatif)</label>
            <div className="flex gap-2 mt-1">
              <input value={puce} onChange={e => { setPuce(e.target.value); setPuceRes(null); setPuceIntrouvable(false); }} placeholder="250…" inputMode="numeric"
                className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]" />
              <button type="button" onClick={chercherPuce} disabled={puceCherche || !puce.trim()}
                className="px-3 rounded-xl text-sm font-semibold text-white disabled:opacity-40" style={{ background: TEAL }}>
                {puceCherche ? '…' : 'Rechercher'}
              </button>
            </div>
            {puceRes ? (
              <div className="mt-2 rounded-xl p-3 space-y-2" style={{ background: '#0C5C6C0C', border: '1px solid #0C5C6C33' }}>
                <p className="text-sm"><span className="font-semibold">{puceRes.nom}</span>{puceRes.espece ? ` · ${puceRes.espece}` : ''}</p>
                <p className="text-xs text-gray-600">
                  {puceRes.aVous || puceRes.dejaLie ? 'Déjà dans mes clients.'
                    : puceRes.ownerUid ? `Propriétaire : ${puceRes.ownerNom} (compte PetsMatch)`
                    : puceRes.detenteur === 'pro' ? 'Fiche créée par un autre professionnel : propriétaire à renseigner.' : ''}
                </p>
                <button type="button" onClick={utiliserPuce} className="w-full py-2 rounded-xl text-xs font-bold border" style={{ borderColor: TEAL, color: TEAL }}>
                  {puceRes.aVous || puceRes.dejaLie ? 'Utiliser cet animal'
                    : puceRes.ownerUid ? 'Créer le RDV pour ce propriétaire'
                    : puceRes.detenteur === 'pro' ? 'Ajouter à mes clients' : 'Utiliser cet animal'}
                </button>
              </div>
            ) : puceIntrouvable ? (
              <div className="mt-2 rounded-xl p-3 space-y-2" style={{ background: '#0C5C6C0C', border: '1px solid #0C5C6C33' }}>
                <p className="text-xs text-gray-600">Aucun animal avec cette puce sur PetsMatch.</p>
                <button type="button" onClick={() => setFicheModal({ puce: puce.replace(/[\s-]/g, '') })}
                  className="w-full py-2 rounded-xl text-xs font-bold text-white" style={{ background: TEAL }}>
                  Créer sa fiche (propriétaire et animal)
                </button>
              </div>
            ) : null}
          </div>
        )}

        {!linked && (
          <div>
            <label className={label}>Rechercher dans mes clients</label>
            <input value={recherche} onChange={e => setRecherche(e.target.value)} placeholder="Nom de l'animal, du propriétaire, téléphone…"
              className={champ} />
            {recherche.trim() && (
              resultats.length > 0 ? (
                <div className="mt-1 border border-gray-200 rounded-xl overflow-hidden">
                  {resultats.map((p, i) => (
                    <button key={`${p.animalId ?? ''}-${i}`} type="button" onClick={() => choisirClient(p)}
                      className="w-full text-left px-3 py-2 text-sm hover:bg-gray-50 border-b border-gray-50 last:border-0">
                      <span className="font-semibold">{p.animalNom || 'Animal non renseigné'}</span>
                      {p.espece ? <span className="text-gray-400"> · {p.espece}</span> : null}
                      <span className="block text-xs text-gray-500">
                        {[p.clientNom, p.tel, p.clientUid ? 'compte PetsMatch' : ''].filter(Boolean).join(' · ')}
                      </span>
                    </button>
                  ))}
                </div>
              ) : (
                <p className="text-[11px] text-gray-400 mt-1">Aucun client trouvé : recherchez par puce, créez un nouveau client ou saisissez-le ci-dessous.</p>
              )
            )}
            <button type="button" onClick={() => setFicheModal({})} className="text-sm font-semibold mt-2" style={{ color: TEAL }}>
              + {catPro === 'veterinaire' ? 'Nouveau patient (propriétaire sans appli)' : 'Nouveau client (sans appli)'}
            </button>
          </div>
        )}
        {ficheModal && profileId && (
          <NouveauPatientModal cliniqueProfileId={profileId} estClinique={catPro === 'veterinaire'}
            puceInitiale={ficheModal.puce} rattacherAnimalId={ficheModal.rattacher}
            onClose={() => setFicheModal(null)}
            onCree={id => { setFicheModal(null); setPuceRes(null); setPuceIntrouvable(false); setPuce('');
              setASelectionner(id); setRechargerFichier(n => n + 1); }} />
        )}
        {linked ? (
          <div className="flex items-center gap-3 rounded-xl p-3" style={{ background: '#6E9E570C', border: '1px solid #6E9E5733' }}>
            <span>✅</span>
            <div className="flex-1 min-w-0">
              <p className="text-[11px] font-bold text-[#4A7A32]">RDV lié à un compte PetsMatch</p>
              <p className="text-sm font-semibold truncate">{linked.nom}</p>
            </div>
            <button onClick={() => setLinked(null)} className="text-xs text-gray-400 hover:text-gray-600">Détacher</button>
          </div>
        ) : (
          <>
            <div><label className={label}>Nom du client *</label>
              <input value={clientNom} onChange={e => setClientNom(e.target.value)} className={champ} /></div>
            <div><label className={label}>Téléphone *</label>
              <input value={clientTel} onChange={e => { setClientTel(e.target.value); setSearched(false); setFound(null); }} type="tel" className={champ} /></div>
            <div><label className={label}>Email *</label>
              <input value={clientEmail} onChange={e => { setClientEmail(e.target.value); setSearched(false); setFound(null); }} type="email" className={champ} /></div>
            {(clientEmail.trim() || clientTel.trim()) && (
              <button onClick={rechercher} disabled={searching} className="text-xs font-semibold underline" style={{ color: TEAL }}>
                {searching ? 'Recherche…' : '🔎 Ce client a-t-il déjà PetsMatch ?'}
              </button>
            )}
            {found ? (
              <div className="rounded-xl p-3 space-y-2" style={{ background: '#6E9E570C', border: '1px solid #6E9E5733' }}>
                <p className="text-sm font-semibold">Compte trouvé : {found.nom}</p>
                <button onClick={() => { setLinked(found); setFound(null); }}
                  className="w-full py-2 rounded-xl text-xs font-bold border" style={{ borderColor: '#6E9E57', color: '#4A7A32' }}>
                  Rattacher ce RDV à son compte
                </button>
              </div>
            ) : searched && !searching ? (
              <p className="text-[11px] text-gray-400">Aucun compte trouvé — le client recevra un email de confirmation l&apos;invitant à rejoindre PetsMatch.</p>
            ) : null}
          </>
        )}

        {animauxRdv.length > 1 ? (
          <div>
            <label className={label}>Animaux du rendez-vous</label>
            <div className="space-y-1.5 mt-1">
              {animauxRdv.map(a => (
                <label key={a.id} className="flex items-center gap-2 text-sm cursor-pointer">
                  <input type="checkbox" checked={animauxCoches.includes(a.id)} className="w-4 h-4 accent-[#0C5C6C]"
                    onChange={e => {
                      // Au moins un animal ; la durée suit les animaux cochés.
                      const suivants = e.target.checked ? [...animauxCoches, a.id] : animauxCoches.length > 1 ? animauxCoches.filter(x => x !== a.id) : animauxCoches;
                      setAnimauxCoches(suivants);
                      const t = animauxRdv.filter(x => suivants.includes(x.id)).reduce((s, x) => s + Number(x.duree_minutes ?? 0), 0);
                      if (t > 0) setDuree(t);
                    }} />
                  <span className="font-semibold">{a.nom}</span>
                  <span className="text-gray-500">{[a.motif, a.duree_minutes ? `${a.duree_minutes} min` : ''].filter(Boolean).join(' · ')}</span>
                </label>
              ))}
            </div>
          </div>
        ) : (
        <div><label className={label}>Nom de l&apos;animal</label>
          <input value={animalNom} onChange={e => setAnimalNom(e.target.value)} className={champ} /></div>
        )}
        {catPro === 'veterinaire' && (
          <div>
            <label className={label}>Type de rendez-vous</label>
            <div className="flex gap-2 mt-1">
              {[['', 'Consultation'], ['intervention', 'Intervention (anesthésie)']].map(([k, l]) => {
                const actif = k ? !!intervention : !intervention;
                return (
                  <button key={l} type="button"
                    onClick={() => { if (k) { setIntervention('detartrage'); setDuree(15); if (!motif.trim()) setMotif('Détartrage'); } else { setIntervention(''); setDuree(30); } }}
                    className="flex-1 px-3 py-2 rounded-xl text-xs font-semibold border"
                    style={actif ? { background: TEAL, borderColor: TEAL, color: 'white' } : { borderColor: '#D1D5DB', color: '#1E2025' }}>{l}</button>
                );
              })}
            </div>
          </div>
        )}
        {intervention && (
          <div><label className={label}>Intervention</label>
            <select value={intervention} className={`${champ} bg-white`}
              onChange={e => {
                const ancien = libelleIntervention(intervention);
                setIntervention(e.target.value);
                if (!motif.trim() || motif.trim() === ancien) setMotif(libelleIntervention(e.target.value));
              }}>
              {SOUS_TYPES_INTERVENTION.map(t => <option key={t.key} value={t.key}>{t.label}</option>)}
            </select></div>
        )}
        {catPro === 'garde' && (
          <div className="flex gap-2">
            {([[false, 'Visite / promenade'], [true, 'Garde sur plusieurs jours']] as const).map(([v, l]) => (
              <button key={l} type="button" aria-pressed={sejour === v} onClick={() => setSejour(v)}
                className="flex-1 px-3 py-2 rounded-xl text-xs font-semibold border"
                style={sejour === v ? { background: TEAL, borderColor: TEAL, color: 'white' } : { borderColor: TEAL, color: TEAL }}>
                {l}
              </button>
            ))}
          </div>
        )}
        <div className={sejour ? 'hidden' : ''}><label className={label}>Motif</label>
          <input value={motif} onChange={e => setMotif(e.target.value)} className={champ} /></div>

        <div className="grid grid-cols-2 gap-3">
          <div><label className={label}>{sejour ? 'Arrivée' : 'Date'}</label>
            <input type="date" value={date} onChange={e => setDate(e.target.value)} className={champ} /></div>
          <div><label className={label}>{intervention ? 'Heure de dépôt' : sejour ? 'Heure d’arrivée' : 'Heure'}</label>
            <input type="time" step={300} value={heure} onChange={e => setHeure(e.target.value)} className={champ} /></div>
        </div>
        {sejour && (
          <div><label className={label}>Départ prévu</label>
            <input type="date" min={date} value={dateFinSejour} onChange={e => setDateFinSejour(e.target.value)} className={champ} /></div>
        )}
        {/* Créneaux libres du jour (créneaux ouverts moins RDV pris), puis planning du jour pour vérifier. */}
        {libres.length > 0 && (
          <div>
            <label className={label}>Créneaux libres</label>
            <div className="flex flex-wrap gap-1.5 mt-1">
              {libres.map(h => (
                <button key={h} type="button" onClick={() => setHeure(h)}
                  className="px-2.5 py-1 rounded-lg text-xs font-semibold border"
                  style={heure === h ? { background: TEAL, borderColor: TEAL, color: 'white' } : { borderColor: '#D1D5DB', color: '#1E2025' }}>
                  {h.replace(':', 'h')}
                </button>
              ))}
            </div>
          </div>
        )}
        <div className="rounded-xl border border-gray-100 bg-gray-50 px-3 py-2">
          <p className="text-[11px] font-bold text-gray-500 uppercase tracking-wide">Planning du {new Date(`${date}T12:00:00`).toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' })}</p>
          {rdvsJour.length === 0 ? <p className="text-xs text-gray-400 mt-1">Aucun RDV ce jour-là.</p> : (
            <ul className="mt-1 space-y-0.5">
              {rdvsJour.map((r, i) => (
                <li key={i} className="text-xs text-[#1E2025]">
                  <span className="font-semibold">{r.debut.toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })}</span>
                  {' – '}{new Date(r.debut.getTime() + r.duree * 60000).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })} · {r.libelle}
                </li>
              ))}
            </ul>
          )}
        </div>
        <div className={sejour ? 'hidden' : ''}>
          <label className={label}>{intervention ? 'Durée du dépôt' : 'Durée'}</label>
          <div className="flex flex-wrap gap-2 mt-1">
            {DUREES_MANUEL.map(d => (
              <button key={d} onClick={() => setDuree(d)}
                className="px-3.5 py-1.5 rounded-xl text-xs border transition-all"
                style={{ background: duree === d ? TEAL : 'white', color: duree === d ? 'white' : '#1E2025',
                  borderColor: duree === d ? TEAL : '#E4E7E2', fontWeight: duree === d ? 700 : 400 }}>
                {d < 60 ? `${d} min` : d % 60 ? `${Math.floor(d / 60)}h${d % 60}` : `${d / 60} h`}
              </button>
            ))}
          </div>
        </div>

        {intervention && (
          <div className="rounded-xl border border-[#0C5C6C]/20 bg-[#F1F7F8] p-3 space-y-3">
            <div className="grid grid-cols-3 gap-2">
              <div><label className={label}>Intervention à</label>
                <input type="time" step={300} value={blocHeure} onChange={e => setBlocHeure(e.target.value)} className={`${champ} bg-white`} /></div>
              <div><label className={label}>Durée</label>
                <select value={blocDuree} onChange={e => setBlocDuree(Number(e.target.value))} className={`${champ} bg-white`}>
                  {[30, 45, 60, 90, 120, 180, 240].map(m => <option key={m} value={m}>{m < 60 ? `${m} min` : m % 60 ? `${Math.floor(m / 60)}h${m % 60}` : `${m / 60} h`}</option>)}
                </select></div>
              <div><label className={label}>Récupération</label>
                <input type="time" step={300} value={heureRecup} onChange={e => setHeureRecup(e.target.value)} className={`${champ} bg-white`} /></div>
            </div>
            <div><label className={label}>Jour de récupération</label>
              <input type="date" value={dateRecup || date} min={date} onChange={e => setDateRecup(e.target.value === date ? '' : e.target.value)}
                className={`${champ} bg-white`} />
              {dateRecup && dateRecup !== date && <p className="text-[11px] text-gray-500 mt-1">Hospitalisation : l’animal reste à la clinique jusqu’à cette date.</p>}
            </div>
            {blocHeure && (sallesBloc.length > 0 ? (
              <div><label className={label}>Salle de bloc</label>
                <select value={salleBloc} onChange={e => setSalleBloc(e.target.value)} className={`${champ} bg-white`}>
                  {sallesBloc.map(x => <option key={x.id} value={x.id}>{x.nom}</option>)}
                  <option value="">Sans salle (vétérinaire indisponible seulement)</option>
                </select></div>
            ) : (
              <p className="text-[11px] text-gray-500">Pendant l’intervention, le vétérinaire est indiqué indisponible (pas de réservation en ligne sur ce créneau).</p>
            ))}
            <div>
              <label className={label}>Consignes au propriétaire</label>
              <textarea value={consignes} rows={4} onChange={e => { setConsignes(e.target.value); setConsignesModifiees(true); }}
                className={`${champ} bg-white resize-none`} />
              <p className="text-[11px] text-gray-500 mt-1">Envoyées au client à la création du RDV (e-mail, et notification s’il a l’appli), rappelées la veille. Textes par défaut : Mon profil.</p>
            </div>
          </div>
        )}

        {praticiens.length > 1 && (
          <div><label className={label}>Vétérinaire</label>
            <select value={praticien} onChange={e => setPraticien(e.target.value)} className={`${champ} bg-white`}>
              {praticiens.map(p => <option key={p.id} value={p.id}>{p.nom}</option>)}
            </select></div>
        )}
        {salles.length > 0 && (
          <div><label className={label}>Salle</label>
            <select value={salle} onChange={e => setSalle(e.target.value)} className={`${champ} bg-white`}>
              <option value="">Attribuée automatiquement</option>
              {salles.map(s => <option key={s.id} value={s.id}>{s.nom}</option>)}
            </select></div>
        )}

        <div><label className={label}>Notes (optionnel)</label>
          <textarea value={notes} onChange={e => setNotes(e.target.value)} rows={2} className={`${champ} resize-none`} /></div>

        {error && <p className="text-xs text-red-500">{error}</p>}

        <div className="flex gap-3 pt-1">
          <button onClick={onClose} className="flex-1 py-2.5 rounded-xl text-sm text-gray-600 border border-gray-200 hover:bg-gray-50 font-semibold">
            Annuler
          </button>
          <button onClick={creer} disabled={saving}
            className="flex-1 py-2.5 rounded-xl text-sm text-white font-semibold disabled:opacity-50" style={{ background: TEAL }}>
            {saving ? '…' : sejour ? 'Ajouter la garde' : 'Créer le RDV'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Série pet-sitting (rdv.serie_id) — miroir appli _accepterSerie / _refuserSerie ──

function resumeSerie(serie: Rdv[]): string {
  const dates = serie.map(r => new Date(r.date_heure)).sort((a, b) => a.getTime() - b.getTime());
  if (!dates.length) return `${serie.length} passages`;
  const jj = (d: Date) => `${String(d.getDate()).padStart(2, '0')}/${String(d.getMonth() + 1).padStart(2, '0')}`;
  const noms = ['Dim', 'Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam'];
  const jours = [...new Set(dates.map(d => d.getDay()))].sort((a, b) => ((a + 6) % 7) - ((b + 6) % 7));
  const heures = [...new Set(dates.map(d => `${String(d.getHours()).padStart(2, '0')}h${String(d.getMinutes()).padStart(2, '0')}`))].sort();
  return [
    `${serie.length} passages`, `du ${jj(dates[0])} au ${jj(dates[dates.length - 1])}`,
    jours.length < 7 ? jours.map(j => noms[j]).join(', ') : 'tous les jours', heures.join(' et '),
  ].join(' · ');
}

function SerieModal({ serie, mode, proName, onClose, onDone }: {
  serie: Rdv[]; mode: 'accepter' | 'refuser'; proName: string; onClose: () => void; onDone: (acceptee?: boolean) => void;
}) {
  const [motif, setMotif] = useState('');
  const [saving, setSaving] = useState(false);
  const first = serie[0];

  async function valider() {
    setSaving(true);
    try {
      if (mode === 'accepter') {
        for (const r of serie) {
          const duree = dureeImposeeGarde(r.motif) ?? r.duree_minutes ?? 30;
          await supabase.from('rdv').update({ statut: 'confirme', duree_minutes: duree }).eq('id', r.id);
          await accorderAccesRdv(r as unknown as Parameters<typeof accorderAccesRdv>[0]);
          await supabase.from('agenda_events').upsert({
            uid: r.client_uid, titre: `RDV${r.animalNom ? ` — ${r.animalNom}` : ''}`,
            type: typeFromMotif(r.motif), date_debut: r.date_heure, duree_minutes: duree, rdv_id: r.id,
            animal_id: r.animal_id ?? null, pro_profile_id: r.client_profile_id ?? null,
          }, { onConflict: 'rdv_id' });
          await supabase.from('agenda_events').delete().eq('uid', r.pro_uid).eq('couleur', `rdv:${r.id}`);
          await supabase.from('agenda_events').insert({
            uid: r.pro_uid, titre: `RDV avec ${r.clientName ?? 'Client'}`,
            type: typeFromMotif(r.motif), date_debut: r.date_heure, duree_minutes: duree, couleur: `rdv:${r.id}`,
            animal_id: r.animal_id ?? null, pro_profile_id: r.pro_profile_id ?? null,
          });
        }
        await supabase.from('notifications').insert({
          uid: first.client_uid, type: 'rdv_confirme',
          title: `Série confirmée par ${proName}`,
          body: `${first.motif ?? 'Prestation'} : ${resumeSerie(serie)}.`,
          ...(first.client_profile_id ? { profile_id: first.client_profile_id } : {}),
          data: { rdv_id: first.id, serie_id: first.serie_id, ...((first as { animal_id?: unknown }).animal_id ? { animal_id: String((first as { animal_id?: unknown }).animal_id) } : {}) }, read: false,
        });
      } else {
        await supabase.from('rdv').update({ statut: 'annule', notes_annulation: motif || null }).in('id', serie.map(r => r.id));
        await supabase.from('notifications').insert({
          uid: first.client_uid, type: 'rdv_refuse', title: 'Demande refusée',
          body: `${proName} a refusé votre demande (${resumeSerie(serie)})${motif ? ` — Motif : ${motif}` : ''}`,
          ...(first.client_profile_id ? { profile_id: first.client_profile_id } : {}),
          data: { rdv_id: first.id, serie_id: first.serie_id, ...((first as { animal_id?: unknown }).animal_id ? { animal_id: String((first as { animal_id?: unknown }).animal_id) } : {}) }, read: false,
        });
      }
      onDone(mode === 'accepter');
    } catch (e) {
      alert(`Erreur : ${e instanceof Error ? e.message : String(e)}`);
      setSaving(false);
    }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/50 px-4" onClick={onClose}>
      <div className="bg-white rounded-t-3xl sm:rounded-2xl shadow-2xl w-full max-w-sm p-6 space-y-4" onClick={e => e.stopPropagation()}
        style={{ fontFamily: 'Galey, sans-serif' }}>
        <h2 className="font-bold text-lg text-[#1E2025]">{mode === 'accepter' ? 'Accepter la série' : 'Refuser la série'}</h2>
        <div className="bg-gray-50 rounded-xl p-3 text-sm">
          <p className="font-semibold">{first.clientName ?? '—'}{first.animalNom ? ` · ${first.animalNom}` : ''}</p>
          <p className="text-xs text-gray-500 mt-0.5">{first.motif}</p>
          <p className="text-xs mt-1" style={{ color: TEAL }}>{resumeSerie(serie)}</p>
        </div>
        {mode === 'accepter' ? (
          <p className="text-xs text-gray-500">Tous les passages seront confirmés aux horaires demandés. Vous pourrez modifier un passage ensuite depuis « À venir ».</p>
        ) : (
          <MotifAnnulationChamp onChange={setMotif} />
        )}
        <div className="flex gap-3">
          <button onClick={onClose} className="flex-1 py-2.5 rounded-xl text-sm text-gray-600 border border-gray-200 hover:bg-gray-50 font-semibold">Retour</button>
          <button onClick={valider} disabled={saving || (mode !== 'accepter' && !motif)}
            className={`flex-1 py-2.5 rounded-xl text-sm text-white font-semibold disabled:opacity-50 ${mode === 'accepter' ? '' : 'bg-red-500 hover:bg-red-600'}`}
            style={mode === 'accepter' ? { background: TEAL } : undefined}>
            {saving ? '…' : mode === 'accepter' ? 'Tout accepter' : 'Refuser'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Modal Refuser / Annuler ────────────────────────────────────────────────────

function RefuserModal({ rdv, label, type, onClose, onDone }: {
  rdv: Rdv; label: string; type: 'refuse' | 'annule'; onClose: () => void; onDone: () => void;
}) {
  const [motif, setMotif]   = useState('');
  const [saving, setSaving] = useState(false);

  async function handleSubmit() {
    setSaving(true);
    try {
      await supabase.from('rdv').update({ statut: type, notes_annulation: motif || null }).eq('id', rdv.id);
      await supabase.from('agenda_events').delete().eq('rdv_id', rdv.id);
      await supabase.from('agenda_events').delete()
        .eq('uid', rdv.pro_uid).eq('couleur', `rdv:${rdv.id}`);
      await supabase.from('notifications').insert({
        uid: rdv.client_uid,
        type: type === 'refuse' ? 'rdv_refuse' : 'rdv_annule',
        title: type === 'refuse' ? 'Demande de RDV refusée' : 'RDV annulé',
        body: `${type === 'refuse' ? 'Votre demande a été refusée' : 'Votre RDV a été annulé'}${motif ? ` — Motif : ${motif}` : ''}`,
        ...(rdv.client_profile_id ? { profile_id: rdv.client_profile_id } : {}),
        data: { rdv_id: rdv.id, ...((rdv as { animal_id?: unknown }).animal_id ? { animal_id: String((rdv as { animal_id?: unknown }).animal_id) } : {}) }, read: false,
      });
      onDone();
    } catch { /* ignore */ } finally { setSaving(false); }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/50 px-4" onClick={onClose}>
      <div className="bg-white rounded-t-3xl sm:rounded-2xl shadow-2xl w-full max-w-sm p-6 space-y-4" onClick={e => e.stopPropagation()}>
        <h2 className="font-bold text-lg text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>{label} ce RDV</h2>
        <div className="bg-gray-50 rounded-xl p-3 text-sm">
          <p className="font-semibold">{rdv.clientName ?? '—'}</p>
          <p className="text-xs text-gray-400 mt-0.5">{fmtDate(rdv.date_heure)} à {fmtHeure(rdv.date_heure)}</p>
        </div>
        <MotifAnnulationChamp onChange={setMotif} />
        <div className="flex gap-3">
          <button onClick={onClose} className="flex-1 py-2.5 rounded-xl text-sm text-gray-600 border border-gray-200 hover:bg-gray-50 font-semibold">Retour</button>
          <button onClick={handleSubmit} disabled={saving || !motif}
            className="flex-1 py-2.5 rounded-xl text-sm text-white font-semibold bg-red-500 hover:bg-red-600 disabled:opacity-50">
            {saving ? '…' : label}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Carte RDV ──────────────────────────────────────────────────────────────────

function RdvCard({ rdv, tab, myUid, myProfileId, onAccepter, onRefuser, onAnnuler, onTerminer, onRouvrir, onDelete, onOpenAnimal, onModifier, onHistorique, onDossier, libelleDossier, crParAnimal, onFinConsultation, onFacturer, onDocumentPro }: {
  rdv: Rdv;
  /** Tous les pros : charger mon propre compte rendu ou mon contrat (PDF / photo). */
  onDocumentPro?: (mode: 'compte_rendu' | 'contrat') => void;
  /** Vétérinaire : préparer la facture du RDV (comptes rendus, tarifs). */
  onFacturer?: () => void;
  /** Vétérinaire : envoyer CR / ordonnance / facture, facture acquittée. */
  onFinConsultation?: () => void;
  /** RDV à plusieurs animaux : un compte rendu (vétérinaire) ou une séance (ostéo) par animal. */
  crParAnimal?: 'veterinaire' | 'sante';
  tab: 'demandes' | 'a_venir' | 'historique';
  myUid: string;
  myProfileId: string | null;
  onAccepter?: () => void;
  onRefuser?: () => void;
  onAnnuler?: () => void;
  onTerminer?: () => void;
  /** « Terminé » cliqué par erreur : le RDV redevient confirmé. */
  onRouvrir?: () => void;
  onDelete?: () => void;
  onOpenAnimal?: (id: string) => void;
  /** Vétérinaire : historique des consultations du patient. */
  onHistorique?: () => void;
  onModifier?: () => void;
  /** Photographe : dossier de la séance (le client est le propriétaire, pas de fiche santé). */
  onDossier?: () => void;
  libelleDossier?: string;
}) {
  const [confirmDel, setConfirmDel] = useState(false);
  // Plusieurs animaux : choix de la fiche à ouvrir.
  const [choixFiche, setChoixFiche] = useState(false);
  // Fiches : détail du RDV, sinon ses animaux_ids (visite de pension, garde).
  const animauxRdv = animauxFichesRdv(rdv as unknown as Parameters<typeof animauxFichesRdv>[0]);
  const st      = STATUT_STYLE[rdv.statut] ?? { bg: '#F5F5F5', color: '#757575', label: rdv.statut };
  const isFirst = rdv.visitCount === 0;

  return (
    <div className="bg-white rounded-2xl px-4 py-4 shadow-sm border border-gray-100 space-y-3">
      <div className="flex items-start justify-between gap-2">
        <div className="flex-1 min-w-0">
          <div className="flex items-center gap-2 flex-wrap">
            <p className="font-bold text-[#1E2025] text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>
              {rdv.clientName ?? '—'}
            </p>
            <span className="text-xs px-2 py-0.5 rounded-full font-semibold"
              style={{ background: isFirst ? '#FFF8E1' : '#E3F2FD', color: isFirst ? '#F57F17' : '#1565C0', fontFamily: 'Galey, sans-serif' }}>
              {isFirst ? '⭐ 1ère visite' : `🔄 ${rdv.visitCount} visite${(rdv.visitCount ?? 0) > 1 ? 's' : ''}`}
            </span>
          </div>
          {animauxDetailRdv(rdv).length > 0 ? (
            crParAnimal ? <ComptesRendusAnimauxRdv rdvId={rdv.id} animaux={animauxDetailRdv(rdv)} metier={crParAnimal}
              proProfileId={myProfileId} clientNom={rdv.clientName} />
            : animauxDetailRdv(rdv).map(a => (
              <p key={a.id} className="text-xs text-gray-500 mt-0.5">🐾 {ligneAnimalRdv(a)}</p>
            ))
          ) : crParAnimal && rdv.animal_id ? (
            // Un seul animal : compte rendu / séance rattaché(e) au RDV aussi.
            <ComptesRendusAnimauxRdv rdvId={rdv.id} metier={crParAnimal} proProfileId={myProfileId} clientNom={rdv.clientName}
              animaux={[{ id: String(rdv.animal_id), nom: rdv.animalNom ?? 'Animal', motif: rdv.motif ?? null }]} />
          ) : rdv.animalNom && (
            <p className="text-xs text-gray-500 mt-0.5">🐾 {rdv.animalNom}</p>
          )}
          {rdv.statut === 'confirme' && (
            new Date(new Date(rdv.date_heure).getTime() + (rdv.duree_minutes ?? 30) * 60000) < new Date() || (rdv.retardMin ?? 0) >= 5
          ) && (
            <div className="flex flex-wrap gap-1.5 mt-1.5">
              {new Date(new Date(rdv.date_heure).getTime() + (rdv.duree_minutes ?? 30) * 60000) < new Date() && (tab === 'a_venir' || tab === 'historique') && (
                <span className="text-[11px] font-bold px-2 py-0.5 rounded-full" style={{ background: '#FFF4DC', color: '#8A5A00' }}>⏳ À clôturer — marquez-le terminé</span>
              )}
              {(rdv.retardMin ?? 0) >= 5 && (
                <span className="text-[11px] font-bold px-2 py-0.5 rounded-full" style={{ background: '#FDECEA', color: '#B3261E' }}>⏱ Retard estimé +{rdv.retardMin} min</span>
              )}
            </div>
          )}
          <p className="text-sm text-[#0C5C6C] mt-1 font-semibold" style={{ fontFamily: 'Galey, sans-serif' }}>
            {fmtDate(rdv.date_heure)} à {fmtHeure(rdv.date_heure)}
          </p>
          {rdv.duree_minutes && (
            <p className="text-xs text-gray-400">⏱ {rdv.duree_minutes} min</p>
          )}
          {rdv.motif && <p className="text-xs text-gray-400 mt-0.5 truncate">Motif : {rdv.motif}</p>}
          {ligneHospitalisation(rdv) && <p className="text-xs font-semibold text-[#0C5C6C] mt-0.5">{ligneHospitalisation(rdv)}</p>}
          {rdv.serie && (
            <p className="text-xs font-semibold mt-1 px-2.5 py-1.5 rounded-lg" style={{ background: '#E8F3F1', color: TEAL }}>
              🔁 Série : {resumeSerie(rdv.serie)}
            </p>
          )}
          {rdv.praticien_indifferent && rdv.statut === 'demande' && (
            <p className="text-xs font-semibold mt-0.5" style={{ color: '#2E7D5E' }}>🩺 Vétérinaire au choix — à attribuer</p>
          )}
          {rdv.lieu && (
            <p className="text-xs text-gray-400 mt-0.5">
              📍 {rdv.lieu}
              {' · '}
              <a target="_blank" rel="noopener"
                href={`https://www.google.com/maps/search/?api=1&query=${rdv.lieu_lat != null && rdv.lieu_lng != null ? `${rdv.lieu_lat},${rdv.lieu_lng}` : encodeURIComponent(rdv.lieu)}`}
                className="font-semibold" style={{ color: TEAL }}>Itinéraire</a>
            </p>
          )}
          {rdv.notes_annulation && <p className="text-xs text-red-400 mt-0.5">Note : {rdv.notes_annulation}</p>}
          {rdv.notes_client && rdv.notes_client.trim() && (
            <div className="mt-2 rounded-lg border px-2.5 py-2" style={{ borderColor: '#0C5C6C26', background: '#0C5C6C0C' }}>
              <p className="text-[11px] font-bold" style={{ color: TEAL, fontFamily: 'Galey, sans-serif' }}>💬 Message du client</p>
              <p className="text-xs text-gray-600 mt-0.5" style={{ fontFamily: 'Galey, sans-serif' }}>{rdv.notes_client}</p>
            </div>
          )}
        </div>
        <span className="text-xs px-2 py-0.5 rounded-full font-semibold flex-shrink-0"
          style={{ background: st.bg, color: st.color, fontFamily: 'Galey, sans-serif' }}>
          {st.label}
        </span>
      </div>

      {/* Infos client — dispo sur tous les onglets, y compris une demande en attente */}
      {(rdv.animal_id || rdv.client_uid || rdv.client_telephone_manuel) && (
        <div className="flex gap-2 flex-wrap items-center">
          {rdv.animal_id && rdv.client_uid && (
            <OwnerContactButton
              animalId={String(rdv.animal_id)}
              animalNom={rdv.animalNom ?? rdv.clientName ?? 'Animal'}
              ownerUid={rdv.client_uid}
              myUid={myUid}
              myProfileId={myProfileId}
            />
          )}
          {!rdv.client_uid && rdv.client_telephone_manuel && (
            <a href={`tel:${rdv.client_telephone_manuel.replace(/[^0-9+]/g, '')}`}
              className="text-xs font-semibold px-3 py-1.5 rounded-xl border"
              style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}>
              📞 {rdv.client_telephone_manuel}
            </a>
          )}
          {onDossier && (
            <button onClick={onDossier}
              className="text-xs font-semibold px-3 py-1.5 rounded-xl border"
              style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}>
              {libelleDossier ?? 'Dossier de la séance'}
            </button>
          )}
          {rdv.animal_id && !onDossier && (
            <span className="relative inline-block">
              <button onClick={() => animauxRdv.length > 0 ? setChoixFiche(v => !v) : onOpenAnimal?.(String(rdv.animal_id))}
                className="text-xs font-semibold px-3 py-1.5 rounded-xl border"
                style={{ borderColor: '#6E9E57', color: '#6E9E57', fontFamily: 'Galey, sans-serif' }}>
                🐾 {animauxRdv.length > 0 ? `Fiches des animaux (${animauxRdv.length})` : <>Fiche de l&apos;animal</>}
              </button>
              {choixFiche && (
                <span className="absolute left-0 top-full mt-1 z-20 min-w-[180px] bg-white rounded-xl border border-gray-200 shadow-lg py-1 block"
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  {animauxRdv.map(a => (
                    <button key={a.id} onClick={() => { setChoixFiche(false); onOpenAnimal?.(a.id); }}
                      className="block w-full text-left px-3 py-1.5 text-sm text-[#1E2025] hover:bg-gray-50">
                      {a.nom}{a.motif ? <span className="text-xs text-gray-400"> · {a.motif}</span> : null}
                    </button>
                  ))}
                </span>
              )}
            </span>
          )}
          {onFacturer && (
            <button onClick={onFacturer}
              className="text-xs font-semibold px-3 py-1.5 rounded-xl border"
              style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}>
              Facturer
            </button>
          )}
          {onFinConsultation && (
            <button onClick={onFinConsultation}
              className="text-xs font-semibold px-3 py-1.5 rounded-xl border"
              style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}>
              {crParAnimal === 'sante' ? 'Fin de séance' : 'Fin de consultation'}
            </button>
          )}
          {rdv.animal_id && onHistorique && (
            <button onClick={onHistorique}
              className="text-xs font-semibold px-3 py-1.5 rounded-xl border"
              style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}>
              🕘 Historique
            </button>
          )}
          {onDocumentPro && (<>
            <button onClick={() => onDocumentPro('compte_rendu')}
              className="text-xs font-semibold px-3 py-1.5 rounded-xl border"
              style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}>
              Charger mon compte rendu (PDF / photo)
            </button>
            <button onClick={() => onDocumentPro('contrat')}
              className="text-xs font-semibold px-3 py-1.5 rounded-xl border"
              style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}>
              Charger mon contrat (PDF / photo)
            </button>
          </>)}
        </div>
      )}

      <div className="flex gap-2 flex-wrap">
        {tab === 'demandes' && (
          <>
            <button onClick={onAccepter}
              className="flex-1 min-w-[80px] text-xs font-semibold px-3 py-2 rounded-xl text-white"
              style={{ background: TEAL, fontFamily: 'Galey, sans-serif' }}>
              ✓ Accepter
            </button>
            <button onClick={onRefuser}
              className="flex-1 min-w-[80px] text-xs font-semibold px-3 py-2 rounded-xl text-red-600 border border-red-200 hover:bg-red-50"
              style={{ fontFamily: 'Galey, sans-serif' }}>
              ✗ Refuser
            </button>
          </>
        )}
        {tab === 'a_venir' && (
          <>
            <button onClick={onModifier}
              className="text-xs font-semibold px-3 py-2 rounded-xl border"
              style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}>
              ✏️ Modifier
            </button>
            <button onClick={onTerminer}
              className="flex-1 min-w-[80px] text-xs font-semibold px-3 py-2 rounded-xl text-white"
              style={{ background: GREEN, fontFamily: 'Galey, sans-serif' }}>
              ✓ Terminé
            </button>
            <button onClick={onAnnuler}
              className="flex-1 min-w-[80px] text-xs font-semibold px-3 py-2 rounded-xl text-red-600 border border-red-200 hover:bg-red-50"
              style={{ fontFamily: 'Galey, sans-serif' }}>
              Annuler
            </button>
          </>
        )}
        {/* Séance confirmée passée (ostéo…) : elle est dans l'Historique avec
            le badge « À clôturer » — il lui faut le bouton « Terminé ». */}
        {tab === 'historique' && rdv.statut === 'confirme' && (
          <button onClick={onTerminer}
            className="flex-1 min-w-[80px] text-xs font-semibold px-3 py-2 rounded-xl text-white"
            style={{ background: GREEN, fontFamily: 'Galey, sans-serif' }}>
            ✓ Terminé
          </button>
        )}
        {tab === 'historique' && rdv.statut === 'termine' && onRouvrir && (
          <button onClick={onRouvrir}
            className="text-xs font-semibold px-3 py-2 rounded-xl border"
            style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}>
            Annuler « Terminé »
          </button>
        )}
        {tab === 'historique' && (
          <>
            {confirmDel ? (
              <div className="flex gap-2 items-center flex-1">
                <span className="text-xs text-gray-500 flex-1">Supprimer définitivement ?</span>
                <button onClick={() => setConfirmDel(false)}
                  className="px-3 py-1.5 rounded-xl text-xs border border-gray-200">Non</button>
                <button onClick={onDelete}
                  className="px-3 py-1.5 rounded-xl text-xs text-white bg-red-500 font-semibold">Oui</button>
              </div>
            ) : (
              <button onClick={() => setConfirmDel(true)}
                className="text-xs text-red-400 hover:text-red-600 px-3 py-1.5 rounded-xl border border-red-100"
                style={{ fontFamily: 'Galey, sans-serif' }}>
                Supprimer
              </button>
            )}
          </>
        )}
      </div>
    </div>
  );
}

// ── Onglet Créneaux ────────────────────────────────────────────────────────────

// Helpers 15 min (partagés avec /pro/creneaux)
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
interface SlotRange { start: string; end: string; statut: SlotStatus; }
function groupRanges(slotsForDate: { time: string; statut: SlotStatus }[]): SlotRange[] {
  const sorted = [...slotsForDate].sort((a, b) => a.time.localeCompare(b.time));
  if (!sorted.length) return [];
  const ranges: SlotRange[] = [];
  let rStart = sorted[0].time;
  let prevMins = timeToMins(sorted[0].time);
  let curStatut = sorted[0].statut;
  for (let i = 1; i < sorted.length; i++) {
    const curMins = timeToMins(sorted[i].time);
    if (sorted[i].statut === curStatut && curMins === prevMins + 15) {
      prevMins = curMins;
    } else {
      ranges.push({ start: rStart, end: minsToTime(prevMins + 15), statut: curStatut });
      rStart = sorted[i].time; prevMins = curMins; curStatut = sorted[i].statut;
    }
  }
  ranges.push({ start: rStart, end: minsToTime(prevMins + 15), statut: curStatut });
  return ranges;
}

// [praticienId] : vétérinaire employé de la clinique — ses propres créneaux
// (creneaux_pro.praticien_profile_id), miroir appli _praticienCreneaux.
function CreneauxTab({ uid, profileId, praticienId = null }: { uid: string; profileId: string; praticienId?: string | null }) {
  const { user: moi } = useAuth();
  // Semaine type « sans fin » : seulement pour ses propres créneaux (pas en
  // employé d'une clinique, la semaine type appartient au titulaire).
  const sansFinPossible = !!moi && moi.uid === uid;
  const [recurrence, setRecurrence]         = useState<RecurrenceActive | null>(null);
  const [weekStart, setWeekStart]           = useState(() => getMonday(new Date()));
  const [selectedDayIdx, setSelectedDayIdx] = useState(0);
  const [slots, setSlots]                   = useState<Record<string, SlotStatus>>({});
  const [loadingSlots, setLoadingSlots]     = useState(false);
  const [saving, setSaving]                 = useState(false);
  const [replicating, setReplicating]       = useState(false);
  const [showRepModal, setShowRepModal]     = useState(false);
  const [repChoice, setRepChoice]           = useState<'4sem' | 'annee' | 'perso' | 'sans_fin'>('4sem');
  const [repEndDate, setRepEndDate]         = useState('');
  useEffect(() => {
    if (!sansFinPossible) return;
    let annule = false;
    recurrenceActive(uid, profileId || null, praticienId).then(r => { if (!annule) setRecurrence(r); });
    return () => { annule = true; };
  }, [sansFinPossible, uid, profileId, praticienId]);
  // Add-range modal
  const [showAddModal, setShowAddModal]     = useState(false);
  const [addMode, setAddMode]               = useState<SlotStatus>('disponible');
  const [addStart, setAddStart]             = useState('09:00');
  const [addEnd, setAddEnd]                 = useState('10:00');

  const loadSlots = useCallback(async () => {
    setLoadingSlots(true);
    const end = new Date(weekStart);
    end.setDate(weekStart.getDate() + 6);
    try {
      const { data } = await supabase
        .from('creneaux_pro')
        .select('date, heure_debut, statut')
        .eq('pro_uid', uid)
        .eq('pro_profile_id', profileId)
        .match(praticienId ? { praticien_profile_id: praticienId } : {})
        .in('statut', ['disponible', 'bloque'])
        .gte('date', toDateStr(weekStart))
        .lte('date', toDateStr(end));
      const map: Record<string, SlotStatus> = {};
      for (const r of (data ?? []) as { date: string; heure_debut: string; statut: SlotStatus }[]) {
        const hhmm = r.heure_debut.substring(0, 5); // 'HH:MM'
        map[`${r.date}_${hhmm}`] = r.statut;
      }
      setSlots(map);
    } catch { /* ignore */ }
    setLoadingSlots(false);
  }, [uid, profileId, weekStart, praticienId]);

  useEffect(() => { loadSlots(); }, [loadSlots]);

  const days        = Array.from({ length: 7 }, (_, i) => { const d = new Date(weekStart); d.setDate(weekStart.getDate() + i); return d; });
  const selectedDay = days[selectedDayIdx];
  const dateStr     = toDateStr(selectedDay);

  // Plages regroupées pour le jour sélectionné
  const slotsForDay = Object.entries(slots)
    .filter(([k]) => k.startsWith(`${dateStr}_`))
    .map(([k, statut]) => ({ time: k.slice(dateStr.length + 1), statut }));
  const ranges = groupRanges(slotsForDay);

  async function applyRange(start: string, end: string, statut: SlotStatus) {
    if (saving) return;
    setSaving(true);
    let cur = timeToMins(start);
    const endM = timeToMins(end);
    const newSlots: Record<string, SlotStatus> = {};
    const rows: Record<string, unknown>[] = [];
    while (cur < endM) {
      const hhmm = minsToTime(cur);
      const fin  = minsToTime(cur + 15);
      const key  = `${dateStr}_${hhmm}`;
      newSlots[key] = statut;
      rows.push({ pro_uid: uid, pro_profile_id: profileId, ...(praticienId ? { praticien_profile_id: praticienId } : {}), date: dateStr,
        heure_debut: `${hhmm}:00`, heure_fin: `${fin}:00`, statut });
      cur += 15;
    }
    setSlots(s => ({ ...s, ...newSlots }));
    try {
      await supabase.from('creneaux_pro').upsert(rows, { onConflict: 'pro_uid,pro_profile_id,praticien_profile_id,date,heure_debut' });
    } catch {
      setSlots(s => { const n = { ...s }; Object.keys(newSlots).forEach(k => delete n[k]); return n; });
    }
    setSaving(false);
  }

  async function deleteRange(r: SlotRange) {
    let cur = timeToMins(r.start);
    const endM = timeToMins(r.end);
    const hdList: string[] = [];
    const keyList: string[] = [];
    while (cur < endM) {
      const hhmm = minsToTime(cur);
      hdList.push(`${hhmm}:00`);
      keyList.push(`${dateStr}_${hhmm}`);
      cur += 15;
    }
    setSlots(s => { const n = { ...s }; keyList.forEach(k => delete n[k]); return n; });
    try {
      await supabase.from('creneaux_pro').delete()
        .eq('pro_uid', uid).eq('pro_profile_id', profileId)
        .match(praticienId ? { praticien_profile_id: praticienId } : {})
        .eq('date', dateStr).in('heure_debut', hdList);
    } catch { loadSlots(); }
  }

  async function handleReplicate() {
    const weekSlots = Object.entries(slots).filter(([, v]) => v === 'disponible');
    if (!weekSlots.length) return;
    // Sans fin : la semaine affichée devient la semaine type (12 mois, prolongée chaque nuit).
    if (repChoice === 'sans_fin') {
      setReplicating(true); setShowRepModal(false);
      try {
        const semaine: SemaineTypeCreneau[] = weekSlots.map(([key]) => {
          const i = key.lastIndexOf('_');
          const hhmm = key.slice(i + 1);
          return { jour: jourIso(key.slice(0, i)), heure_debut: hhmm, heure_fin: minsToTime(timeToMins(hhmm) + 15) };
        });
        const r = await definirRecurrence({ proProfileId: profileId || null, praticien: praticienId, salle: null, semaine, depuis: toDateStr(new Date()) });
        setRecurrence(await recurrenceActive(uid, profileId || null, praticienId));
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
          rows.push({ pro_uid: uid, pro_profile_id: profileId, ...(praticienId ? { praticien_profile_id: praticienId } : {}), date: toDateStr(tDay),
            heure_debut: `${hhmm}:00`, heure_fin: `${fin}:00`, statut: 'disponible' });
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

  const dispCount = Object.values(slots).filter(v => v === 'disponible').length;

  return (
    <div className="space-y-4">
      {/* Navigation semaine */}
      <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-4">
        <div className="flex items-center justify-between mb-3">
          <button onClick={() => { setSlots({}); setWeekStart(d => { const n = new Date(d); n.setDate(d.getDate() - 7); return n; }); }}
            className="p-2 rounded-lg hover:bg-gray-100 text-lg font-bold" style={{ color: TEAL }}>‹</button>
          <span className="text-sm font-semibold" style={{ fontFamily: 'Galey, sans-serif' }}>
            Semaine du {weekStart.getDate()} {MOIS[weekStart.getMonth()]}
          </span>
          <button onClick={() => { setSlots({}); setWeekStart(d => { const n = new Date(d); n.setDate(d.getDate() + 7); return n; }); }}
            className="p-2 rounded-lg hover:bg-gray-100 text-lg font-bold" style={{ color: TEAL }}>›</button>
        </div>
        <div className="flex gap-1.5 overflow-x-auto pb-1">
          {days.map((day, i) => {
            const sel     = i === selectedDayIdx;
            const isToday = toDateStr(day) === toDateStr(new Date());
            return (
              <button key={i} onClick={() => setSelectedDayIdx(i)}
                className="flex-shrink-0 w-11 py-2 rounded-xl text-center border transition-colors"
                style={{ background: sel ? TEAL : isToday ? `${TEAL}15` : 'white', borderColor: sel ? TEAL : isToday ? TEAL : '#e5e7eb' }}>
                <div className="text-[10px] font-semibold" style={{ color: sel ? 'white' : '#6B7280' }}>
                  {JOURS[day.getDay() === 0 ? 6 : day.getDay() - 1]}
                </div>
                <div className="text-sm font-bold" style={{ color: sel ? 'white' : isToday ? TEAL : '#1F2937' }}>
                  {day.getDate()}
                </div>
              </button>
            );
          })}
        </div>
      </div>

      {/* Actions */}
      <div className="flex gap-2">
        <button onClick={() => setShowAddModal(true)}
          className="flex-1 py-3 rounded-xl text-sm font-semibold text-white flex items-center justify-center gap-2"
          style={{ background: TEAL, fontFamily: 'Galey, sans-serif' }}>
          + Nouvelle plage
        </button>
        <button onClick={() => setShowRepModal(true)} disabled={dispCount === 0 || replicating}
          className="px-4 py-3 rounded-xl text-sm font-semibold border-2 transition-colors disabled:opacity-40"
          style={{ borderColor: TEAL, color: TEAL, fontFamily: 'Galey, sans-serif' }}
          title="Répliquer la semaine">
          🔁
        </button>
      </div>
      {recurrence && (
        <div className="rounded-xl border px-3 py-2.5 text-sm flex flex-wrap items-center gap-2"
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

      {/* Plages du jour */}
      {loadingSlots ? (
        <div className="flex justify-center py-10 text-sm text-gray-400">Chargement…</div>
      ) : ranges.length === 0 ? (
        <div className="bg-white rounded-2xl border border-dashed border-gray-200 p-8 text-center">
          <p className="text-3xl mb-2">🗓</p>
          <p className="text-sm text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>
            Aucune plage configurée
          </p>
          <p className="text-xs text-gray-300 mt-1">Appuyez sur « + Nouvelle plage » pour ajouter une disponibilité ou un blocage</p>
        </div>
      ) : (
        <div className="flex flex-col gap-2">
          {ranges.map((r, i) => {
            const isDisp = r.statut === 'disponible';
            return (
              <div key={i} className="bg-white rounded-2xl px-4 py-3.5 shadow-sm border-2 flex items-center gap-3"
                style={{ borderColor: isDisp ? GREEN : ORANGE }}>
                <div className="flex-1">
                  <p className="text-lg font-bold" style={{ fontFamily: 'Galey, sans-serif', color: isDisp ? '#4A7A32' : '#E65100' }}>
                    {r.start} → {r.end}
                  </p>
                  <span className="text-xs font-semibold px-2 py-0.5 rounded-full"
                    style={{ background: isDisp ? `${GREEN}22` : '#FFF3E0', color: isDisp ? '#4A7A32' : '#E65100' }}>
                    {isDisp ? '✓ Disponible' : '🚫 Bloqué'}
                  </span>
                </div>
                <button onClick={() => deleteRange(r)}
                  className="p-2 rounded-xl hover:bg-red-50 text-red-400 hover:text-red-600 transition-colors text-sm">
                  🗑
                </button>
              </div>
            );
          })}
        </div>
      )}

      {/* Modal — Nouvelle plage */}
      {showAddModal && (
        <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/50 px-4"
          onClick={() => setShowAddModal(false)}>
          <div className="bg-white rounded-t-3xl sm:rounded-2xl shadow-2xl w-full max-w-sm p-6 space-y-5"
            onClick={e => e.stopPropagation()}>
            <h3 className="font-bold text-base text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>
              Nouvelle plage
            </h3>

            {/* Mode */}
            <div className="flex gap-2">
              {(['disponible', 'bloque'] as const).map(m => {
                const col = m === 'disponible' ? GREEN : ORANGE;
                return (
                  <button key={m} onClick={() => setAddMode(m)}
                    className="flex-1 py-2.5 rounded-xl text-sm font-semibold border-2 transition-all"
                    style={{ background: addMode === m ? `${col}18` : 'white', borderColor: addMode === m ? col : '#e5e7eb', color: addMode === m ? (m === 'disponible' ? '#4A7A32' : '#E65100') : '#6B7280', fontFamily: 'Galey, sans-serif' }}>
                    {m === 'disponible' ? '✓ Disponible' : '🚫 Bloqué'}
                  </button>
                );
              })}
            </div>

            {/* Horaires */}
            <div className="flex items-center gap-3">
              <div className="flex-1">
                <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide block mb-1">De</label>
                <input type="time" step="900" value={addStart}
                  onChange={e => setAddStart(snapTo15(e.target.value || addStart))}
                  className="w-full border-2 border-gray-200 rounded-xl px-3 py-3 text-xl font-bold text-center focus:outline-none focus:border-[#0C5C6C] text-[#1E2025]"
                  style={{ fontFamily: 'Galey, sans-serif' }} />
              </div>
              <span className="text-2xl text-gray-400 mt-5">→</span>
              <div className="flex-1">
                <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide block mb-1">À</label>
                <input type="time" step="900" value={addEnd}
                  onChange={e => setAddEnd(snapTo15(e.target.value || addEnd))}
                  className="w-full border-2 border-gray-200 rounded-xl px-3 py-3 text-xl font-bold text-center focus:outline-none focus:border-[#0C5C6C] text-[#1E2025]"
                  style={{ fontFamily: 'Galey, sans-serif' }} />
              </div>
            </div>

            {timeToMins(addEnd) <= timeToMins(addStart) && (
              <p className="text-xs text-red-500 -mt-2">L&apos;heure de fin doit être après l&apos;heure de début.</p>
            )}

            <div className="flex gap-3">
              <button onClick={() => setShowAddModal(false)}
                className="flex-1 py-2.5 rounded-xl border border-gray-200 text-sm font-semibold text-gray-500">
                Annuler
              </button>
              <button
                onClick={async () => {
                  if (timeToMins(addEnd) <= timeToMins(addStart)) return;
                  setShowAddModal(false);
                  await applyRange(addStart, addEnd, addMode);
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
              {([['4sem', '4 semaines suivantes'], ['annee', '12 mois'], ['perso', 'Date personnalisée…'],
                ...(sansFinPossible ? [['sans_fin', 'Sans fin (renouvelé automatiquement)']] : [])] as [typeof repChoice, string][]).map(([v, l]) => (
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
          <div className="bg-white rounded-2xl px-8 py-5 text-sm font-semibold shadow-xl" style={{ color: TEAL }}>Réplication en cours…</div>
        </div>
      )}
    </div>
  );
}

// ── Page principale ────────────────────────────────────────────────────────────

type TabKey = 'demandes' | 'a_venir' | 'historique' | 'creneaux' | 'planning' | 'agenda';

export default function MesRdvPage() {
  const { user, userData, loading } = useAuth();
  // Espace employé : compte de la clinique (proUid) ; vétérinaire → ses RDV.
  const esp = useEspaceClinique();
  const proUid = esp.uid;
  const router      = useRouter();
  const activeProfileId = useActiveProfile();

  const [activeTab, setActiveTab] = useState<TabKey>('demandes');
  const [filtrePrestation, setFiltrePrestation] = useState('tous');
  // Historique : filtre par client / animal, jour, hospitalisations.
  const [rechercheHistorique, setRechercheHistorique] = useState('');
  const [jourHistorique, setJourHistorique] = useState('');
  const [hospitalisationsSeules, setHospitalisationsSeules] = useState(false);
  const [rdvs, setRdvs]           = useState<Rdv[]>([]);
  const [fetching, setFetching]   = useState(true);
  const [catPro, setCatPro]       = useState('');

  const [modalAccepter, setModalAccepter] = useState<Rdv | null>(null);
  const [modalRefuser, setModalRefuser]   = useState<Rdv | null>(null);
  const [modalSerie, setModalSerie]       = useState<{ serie: Rdv[]; mode: 'accepter' | 'refuser' } | null>(null);
  // Pet-sitter : contrat, facture, clés après acceptation (ApresAcceptationGardeModal).
  const [apresAcceptation, setApresAcceptation] = useState<Rdv[] | null>(null);
  const [dossierGarde, setDossierGarde] = useState<Rdv[] | null>(null);
  const [modalModifier, setModalModifier] = useState<Rdv | null>(null);
  const [modalAnnuler, setModalAnnuler]   = useState<Rdv | null>(null);
  const [historiqueRdv, setHistoriqueRdv] = useState<Rdv | null>(null);
  // Vétérinaire / ostéo : dossier de la séance (toutes les étapes du RDV).
  const [dossierSoins, setDossierSoins] = useState<Rdv | null>(null);
  // Vétérinaire / ostéo : dossier à rouvrir au retour d'une action (?rdv=…&dossier=1).
  const [dossierARouvrir, setDossierARouvrir] = useState<string | null>(null);
  // Dossier à rouvrir (?rdv=…&dossier=1, hospitalisés du jour, retour d'une action).
  useEffect(() => {
    if (!dossierARouvrir) return;
    const ouvrir = (r: Rdv) => {
      if (catPro === 'toilettage') setDossierToilettage(r);
      else if (catPro === 'photographe') setDossierRdv(r);
      else setDossierSoins(r);
      setDossierARouvrir(null);
    };
    const r = rdvs.find(x => x.id === dossierARouvrir);
    // eslint-disable-next-line react-hooks/set-state-in-effect
    if (r) { ouvrir(r); return; }
    // RDV hors de la liste chargée (animal hospitalisé depuis un jour précédent…) : lu directement.
    if (fetching) return;
    const id = dossierARouvrir;
    let annule = false;
    (async () => {
      const { data } = await supabase.from('rdv').select('*').eq('id', id).maybeSingle();
      if (annule || !data) return;
      const x = data as Rdv & { animal_id?: string | number | null };
      let animalNom: string | undefined;
      if (x.animal_id != null) animalNom = ((await supabase.from('animaux').select('nom').eq('id', String(x.animal_id)).maybeSingle()).data as { nom?: string } | null)?.nom;
      if (!annule) ouvrir({ ...x, ...(animalNom ? { animalNom } : {}) } as Rdv);
    })();
    return () => { annule = true; };
  }, [dossierARouvrir, rdvs, catPro, fetching]);
  // Nouveau RDV pris depuis le dossier d'une séance ouvert ailleurs (tableau
  // de bord du toiletteur) : ce dossier est rouvert ensuite (?retourDossier=…).
  const [dossierApresNouveau, setDossierApresNouveau] = useState<string | null>(null);
  function rouvrirDossier(id: string) {
    setDossierApresNouveau(null);
    if (catPro === 'education') setDossierEducation({ id, nomClient: '' });
    else setDossierARouvrir(id);
  }
  // Vétérinaire : fin de consultation (envoi des documents, facture acquittée).
  const [finConsultation, setFinConsultation] = useState<Rdv | null>(null);
  const [docPro, setDocPro] = useState<{ rdv: Rdv; mode: 'compte_rendu' | 'contrat'; titre?: string } | null>(null);
  const [dossierRdv, setDossierRdv] = useState<Rdv | null>(null);
  const [dossierToilettage, setDossierToilettage] = useState<Rdv | null>(null);
  // Éducateur : dossier de la séance (rouvert au retour d'une action : ?rdv=…&dossier=1).
  const [dossierEducation, setDossierEducation] = useState<{ id: string; nomClient: string } | null>(null);
  const [modalNouveau, setModalNouveau]   = useState<{ date?: Date; praticien?: string | null; salle?: string | null; animalId?: string; motif?: string; sejour?: boolean; animaux?: AnimalRdv[] } | null>(null);
  // Ouvert depuis la fiche d'un patient : retour à la fiche une fois fini.
  const [retourFiche, setRetourFiche] = useState<string | null>(null);
  const [modifierFocus, setModifierFocus] = useState(false);

  const [aujourdhui, setAujourdhui] = useState<{ id: string; titre: string; date_debut: string; type: string }[]>([]);

  useEffect(() => {
    if (!loading && !user) router.push('/connexion');
  }, [loading, user, router]);

  // Résoudre le cat_pro depuis le profil actif
  useEffect(() => {
    async function resolveCatPro() {
      if (activeProfileId) {
        const { data } = await supabase.from('user_profiles_complet')
          .select('profile_type, cat_pro').eq('id', activeProfileId).single();
        if (data) {
          const r = data as { profile_type: string; cat_pro: string };
          setCatPro(r.profile_type ?? r.cat_pro ?? '');
          return;
        }
      }
      setCatPro(userData?.catPro ?? '');
    }
    resolveCatPro();
  }, [activeProfileId, userData]);

  // Vétérinaire : l'agenda s'ouvre sur « À venir » (une seule fois).
  // Ostéo / santé : coordonnées du cabinet (trajets des retards en cascade).
  const [cabinet, setCabinet] = useState<{ lat: number; lng: number } | null>(null);
  useEffect(() => {
    if ((catPro !== 'sante' && catPro !== 'toilettage') || !activeProfileId) return;
    supabase.from('user_profiles_complet').select('latitude, longitude, lat, lng').eq('id', activeProfileId).maybeSingle()
      .then(({ data }) => {
        const p = data as { latitude?: number | null; longitude?: number | null; lat?: number | null; lng?: number | null } | null;
        const lat = p?.latitude ?? p?.lat, lng = p?.longitude ?? p?.lng;
        setCabinet(lat != null && lng != null ? { lat: Number(lat), lng: Number(lng) } : null);
      });
  }, [catPro, activeProfileId]);
  const [modalRetard, setModalRetard] = useState(false);

  const ongletInitialFait = useRef(false);
  const [rdvFocus, setRdvFocus] = useState<string | null>(null);
  // Page ouverte par-dessus Gérer mes RDV (fiche animal, devis, facture) ; à sa
  // fermeture, le dossier ouvert et la liste se rechargent sans bouger.
  const [panneau, setPanneau] = useState<{ url: string; titre: string } | null>(null);
  const [versionDossier, setVersionDossier] = useState(0);
  useEffect(() => {
    if (ongletInitialFait.current || !catPro) return;
    ongletInitialFait.current = true;
    // Lien depuis l'accueil vétérinaire : ?onglet=…&rdv=… (lu sans
    // useSearchParams, qui exige un Suspense au build).
    const q = new URLSearchParams(window.location.search);
    const onglet = q.get('onglet') as TabKey | null;
    // Ancien lien vers l'onglet Créneaux : page « Mes créneaux ».
    if (onglet === 'creneaux' && !esp.espace) { window.location.replace('/pro/creneaux'); return; }
    if (onglet && ['demandes', 'a_venir', 'historique', 'creneaux', 'planning', 'agenda'].includes(onglet)) setActiveTab(onglet);
    else if (catPro === 'veterinaire') setActiveTab('a_venir');
    setRdvFocus(q.get('rdv'));
    if (q.get('dossier') === '1' && q.get('rdv') && catPro === 'education') setDossierEducation({ id: q.get('rdv')!, nomClient: '' });
    if (q.get('dossier') === '1' && q.get('rdv') && (catPro === 'veterinaire' || catPro === 'sante' || catPro === 'toilettage' || catPro === 'photographe')) setDossierARouvrir(q.get('rdv'));
    setDossierApresNouveau(q.get('retourDossier'));
    setModifierFocus(q.get('modifier') === '1');
    setRetourFiche(q.get('animal'));
    // Accès rapide « Nouveau RDV » de l'accueil, ou depuis la fiche d'un patient.
    if (q.get('nouveau') === '1') {
      const d = q.get('date') ? new Date(q.get('date')!) : null;
      setModalNouveau({ animalId: q.get('animal') ?? undefined, motif: q.get('motif') ?? undefined, sejour: q.get('sejour') === '1', ...(d && !isNaN(d.getTime()) ? { date: d } : {}) });
    }
  }, [catPro]);

  // Depuis la Synthèse d'un patient : « Modifier » ouvre directement le RDV.
  useEffect(() => {
    if (!modifierFocus || !rdvFocus || fetching) return;
    const r = rdvs.find(x => x.id === rdvFocus);
    if (!r) return;
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setModifierFocus(false);
    if (r.statut === 'confirme') setModalModifier(r);
  }, [modifierFocus, rdvFocus, fetching, rdvs]);

  // RDV visé : défile jusqu'à sa carte et la met en avant.
  useEffect(() => {
    if (!rdvFocus || fetching) return;
    const el = document.getElementById(`rdv-${rdvFocus}`);
    if (el) el.scrollIntoView({ behavior: 'smooth', block: 'center' });
  }, [rdvFocus, fetching, activeTab]);

  const proName = userData?.nameElevage ?? userData?.firstname ?? 'Le professionnel';

  /** [silencieux] : actualisation automatique, sans indicateur de chargement. */
  const fetchRdvs = useCallback(async (silencieux = false) => {
    if (!user || !esp.charge) return;
    if (!silencieux) setFetching(true);
    try {
      const { data } = await supabase
        .from('rdv')
        .select('*')
        .eq('pro_uid', proUid)
        .eq('pro_profile_id', activeProfileId)
        .order('date_heure', { ascending: true });

      // Vétérinaire employé : ses RDV (et les « peu importe » en demande).
      const list = ((data ?? []) as Rdv[]).filter(r => !esp.praticien
        || (!!esp.monProfil && r.instructeur_profile_id === esp.monProfil)
        || (r.praticien_indifferent === true && r.statut === 'demande'));
      const clientUids = [...new Set(list.map(r => r.client_uid).filter(Boolean))];
      const clientProfileIds = [...new Set(list.map(r => r.client_profile_id).filter(Boolean) as string[])];
      const animalIds  = [...new Set(list.map(r => r.animal_id).filter(Boolean) as string[])];

      // ⚠ Multi-profil : le nom vient du profil client_profile_id du RDV
      // (pas de name_elevage / is_main, qui affichent le nom d'élevage).
      const [profilesRes, usersRes, animauxRes] = await Promise.all([
        clientProfileIds.length ? supabase.from('user_profiles_complet').select('id, firstname, lastname, nom, profile_type').in('id', clientProfileIds) : Promise.resolve({ data: [] }),
        clientUids.length ? supabase.from('users_complet').select('uid, firstname, lastname, prenom, nom').in('uid', clientUids) : Promise.resolve({ data: [] }),
        animalIds.length  ? supabase.from('animaux').select('id, nom').in('id', animalIds) : Promise.resolve({ data: [] }),
      ]);

      const profilesMap: Record<string, string> = {};
      for (const p of (profilesRes.data ?? [])) {
        const rec = p as { id: string; firstname?: string; lastname?: string; nom?: string; profile_type?: string };
        // Profil particulier : prénom + nom de la personne (le champ « nom »
        // peut porter le nom d'élevage du compte) ; structure : son nom.
        const perso = `${rec.firstname ?? ''} ${rec.lastname ?? ''}`.trim();
        const structure = (rec.nom ?? '').trim();
        const name = rec.profile_type === 'particulier' ? (perso || structure) : (structure || perso);
        if (name) profilesMap[rec.id] = name;
      }
      const usersMap: Record<string, string> = {};
      for (const u of (usersRes.data ?? [])) {
        const rec = u as { uid: string; firstname?: string; lastname?: string; prenom?: string; nom?: string };
        usersMap[rec.uid] = [rec.prenom ?? rec.firstname, rec.nom ?? rec.lastname].filter(Boolean).join(' ') || 'Client';
      }
      const animauxMap: Record<string, string> = {};
      for (const a of (animauxRes.data ?? [])) {
        const rec = a as { id: string; nom?: string };
        if (rec.nom) animauxMap[rec.id] = rec.nom;
      }

      const visitCounts: Record<string, number> = {};
      if (clientUids.length) {
        let histQ = supabase.from('rdv')
          .select('client_uid').eq('pro_uid', proUid)
          .in('client_uid', clientUids).in('statut', ['confirme', 'termine']);
        if (activeProfileId) histQ = histQ.eq('pro_profile_id', activeProfileId);
        const { data: hist } = await histQ;
        for (const h of (hist ?? [])) {
          const cUid = (h as { client_uid: string }).client_uid;
          visitCounts[cUid] = (visitCounts[cUid] ?? 0) + 1;
        }
      }

      setRdvs(list.map(r => ({
        ...r,
        clientName: (r.client_profile_id ? profilesMap[r.client_profile_id] : undefined) ?? usersMap[r.client_uid] ?? undefined,
        // Nom figé à la réservation (animal_nom_manuel) si la fiche n'est pas lisible.
        // Plusieurs animaux : noms figés « Luna + Rex ».
        animalNom:  (Array.isArray(r.animaux_ids) && r.animaux_ids.length > 1 && r.animal_nom_manuel)
          || (r.animal_id ? animauxMap[String(r.animal_id)] : undefined) || r.animal_nom_manuel || undefined,
        visitCount: visitCounts[r.client_uid] ?? 0,
      })));
    } catch { /* ignore */ } finally { setFetching(false); }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [user, activeProfileId, proUid, esp.charge, esp.praticien, esp.monProfil]);

  useEffect(() => { fetchRdvs(); }, [fetchRdvs]);

  // Nouvelles demandes sans recharger la page : toutes les 30 s (onglet
  // visible) et au retour sur l'onglet.
  useEffect(() => {
    const maj = () => { if (document.visibilityState === 'visible') fetchRdvs(true); };
    const t = setInterval(maj, 30000);
    document.addEventListener('visibilitychange', maj);
    window.addEventListener('focus', maj);
    return () => { clearInterval(t); document.removeEventListener('visibilitychange', maj); window.removeEventListener('focus', maj); };
  }, [fetchRdvs]);

  const fetchAujourdhui = useCallback(async () => {
    // Ne pas interroger tant que le profil actif n'est pas résolu — un
    // filtre absent ferait fuiter les séances de tous les profils
    // (ex : pension visible depuis le profil éducation).
    if (!user || !activeProfileId) return;
    const start = new Date(); start.setHours(0, 0, 0, 0);
    const end = new Date(start); end.setDate(end.getDate() + 1);
    try {
      const { data } = await supabase.from('agenda_events').select('id, titre, date_debut, type')
        .eq('uid', proUid)
        .eq('pro_profile_id', activeProfileId)
        .gte('date_debut', start.toISOString()).lt('date_debut', end.toISOString())
        .order('date_debut');
      setAujourdhui((data ?? []) as { id: string; titre: string; date_debut: string; type: string }[]);
    } catch { /* ignore */ }
  }, [user, activeProfileId, proUid]);

  useEffect(() => { fetchAujourdhui(); }, [fetchAujourdhui]);

  async function rouvrir(rdv: Rdv) {
    if (!confirm('Annuler « Terminé » ? Le rendez-vous redevient confirmé. Compte rendu, facture et documents déjà faits ne changent pas.')) return;
    const err = await rouvrirRdv(rdv);
    if (err) { alert(`Impossible de rouvrir le rendez-vous : ${err}`); return; }
    fetchRdvs(true);
  }

  async function marquerTermine(rdv: Rdv, sansConfirmation = false) {
    // Un clic trop rapide arrive vite : confirmation (annulable ensuite dans l'historique).
    if (!sansConfirmation && !confirm(MESSAGE_CONFIRMER_TERMINE)) return;
    // Heure réelle de fin : base des retards en cascade (alerte automatique).
    await supabase.from('rdv').update({ statut: 'termine', termine_at: new Date().toISOString() }).eq('id', rdv.id);
    // Séance terminée → invite la famille à laisser un avis (une seule fois :
    // pas de relance si un avis existe déjà ou si la notif a déjà été postée).
    try {
      // Photographe : l'avis est demandé à la livraison des photos, pas en fin de séance.
      if (user && rdv.client_uid && catPro !== 'photographe') {
        let avisQ = supabase.from('avis_pro').select('id')
          .eq('pro_uid', proUid).eq('client_uid', rdv.client_uid);
        if (rdv.pro_profile_id) avisQ = avisQ.eq('pro_profile_id', rdv.pro_profile_id);
        const [{ data: existingAvis }, { data: dupNotif }] = await Promise.all([
          avisQ.limit(1).maybeSingle(),
          supabase.from('notifications').select('id')
            .eq('uid', rdv.client_uid).eq('type', 'avis_demande')
            .contains('data', { rdv_id: rdv.id }).limit(1).maybeSingle(),
        ]);
        if (!existingAvis && !dupNotif) {
          const proNom = (userData?.nameElevage
            ?? `${userData?.firstname ?? ''} ${userData?.lastname ?? ''}`.trim()) || 'votre professionnel';
          await supabase.from('notifications').insert({
            uid: rdv.client_uid, type: 'avis_demande',
            title: 'Votre avis compte',
            body: `Comment s'est passée votre séance avec ${proNom} ? Laissez un avis.`,
            ...(rdv.client_profile_id ? { profile_id: rdv.client_profile_id } : {}),
            data: {
              rdv_id: rdv.id, pro_uid: proUid,
              ...(rdv.pro_profile_id ? { pro_profile_id: rdv.pro_profile_id } : {}),
              pro_nom: proNom,
              url: `/services/pro/${proUid}?avis=1${rdv.pro_profile_id ? `&profileId=${rdv.pro_profile_id}` : ''}`,
            },
            read: false,
          });
        }
      }
    } catch { /* ignore */ }
    fetchRdvs(true);
  }

  async function deleteRdv(rdvId: string) {
    await supabase.from('agenda_events').delete().eq('rdv_id', rdvId);
    if (user) {
      await supabase.from('agenda_events').delete()
        .eq('uid', proUid).eq('couleur', `rdv:${rdvId}`);
    }
    await supabase.from('rdv').delete().eq('id', rdvId);
    setRdvs(prev => prev.filter(r => r.id !== rdvId));
  }

  function facturerSoins(rdv: Rdv) {
    if (catPro === 'sante') {
      // Ostéo : facture depuis les séances du RDV et les tarifs.
      // Dans le panneau : on revient au dossier de la séance après la facture.
      (async () => {
        try {
          if (activeProfileId && await preparerFactureOsteo(rdv.id, activeProfileId)) setPanneau({ url: '/elevage/facturation', titre: 'Facture' });
          else alert('Impossible de préparer la facture : RDV ou profil introuvable. Rechargez la page.');
        } catch (e) { alert(`Impossible de préparer la facture : ${e instanceof Error ? e.message : 'erreur inconnue'}`); }
      })();
      return;
    }
    setPanneau({ url: `/mes-patients/${encodeURIComponent(String(rdv.animal_id ?? animauxDetailRdv(rdv)[0].id))}?facturerRdv=${encodeURIComponent(rdv.id)}`, titre: 'Facture' });
  }

  async function openAnimalFiche(animalId: string) {
    // RDV de cet animal : en demande, la fiche n'est pas encore partagée ; confirmé
    // avant la mise en place du partage automatique, l'accès est accordé maintenant.
    const duRdv = rdvs.filter(r => idsAnimauxDuRdv(r as unknown as Parameters<typeof idsAnimauxDuRdv>[0]).includes(animalId));
    if (duRdv.length && duRdv.every(r => r.statut === 'demande' || r.statut === 'contre_proposition')) {
      alert("La fiche de l'animal n'est pas encore partagée avec vous : elle devient accessible dès que vous confirmez le rendez-vous.");
      return;
    }
    const confirme = duRdv.find(r => r.statut === 'confirme' || r.statut === 'termine');
    if (confirme) await accorderAccesRdv(confirme as unknown as Parameters<typeof accorderAccesRdv>[0], catPro);
    // Éducateur : fiche en panneau, la liste des RDV reste en place.
    if (catPro === 'education' || catPro === 'veterinaire' || catPro === 'sante') { setPanneau({ url: `/mes-patients/${encodeURIComponent(animalId)}`, titre: 'Fiche animal' }); return; }
    router.push(`/mes-patients/${animalId}`);
  }

  if (loading) return (
    <div className="flex justify-center py-32">
      <div className="w-8 h-8 border-2 border-[#0C5C6C] border-t-transparent rounded-full animate-spin" />
    </div>
  );

  if (!user) return null;

  const now = new Date();
  const demandes   = rdvs.filter(r => r.statut === 'demande' || r.statut === 'contre_proposition');
  // Vétérinaire : un RDV reste « À venir » tant qu'il n'est pas marqué
  // terminé (même passé — « À clôturer ») et porte son retard estimé.
  const estVeto = catPro === 'veterinaire';
  // Ostéo / santé : retard estimé en cascade, trajets compris.
  const retards = estVeto ? retardsEnCascade(rdvs)
    // Toiletteur : même calcul (RDV à domicile possibles).
    : catPro === 'sante' || catPro === 'toilettage' ? retardsEnCascade(rdvs, now, { avecTrajets: true, cabinet }) : {};
  // Tous les pros : un RDV confirmé reste « À venir » jusqu'à « Terminé »
  // (badge « À clôturer » une fois passé) — miroir appli _clotureManuelle.
  const clotureManuelle = true;
  const aVenir     = clotureManuelle
    ? rdvs.filter(r => r.statut === 'confirme').map(r => ({ ...r, retardMin: retards[r.id] }))
    : rdvs.filter(r => r.statut === 'confirme' && new Date(r.date_heure) > now).map(r => ({ ...r, retardMin: retards[r.id] }));
  // Plus récents en haut.
  const historique = historiqueTrie(rdvs.filter(r =>
    r.statut !== 'demande' && r.statut !== 'contre_proposition' &&
    !(r.statut === 'confirme' && (clotureManuelle || new Date(r.date_heure) > now))
  ));

  const TABS: { key: TabKey; label: string; badge: number }[] = [
    // Éducateur : RDV individuels et cours collectifs dans le même calendrier
    // (ex-page Planning des cours).
    ...(catPro === 'education' && !esp.espace ? [{ key: 'agenda' as TabKey, label: 'Agenda', badge: 0 }] : []),
    { key: 'demandes',   label: 'Demandes',   badge: demandes.length   },
    { key: 'a_venir',    label: 'À venir',    badge: aVenir.length     },
    { key: 'historique', label: 'Historique', badge: 0                 },
    // Créneaux : page « Mes créneaux » (/pro/creneaux), sans doublon ici.
    // Seule exception : vétérinaire employé (espace de la clinique), qui gère
    // SES créneaux dans l'agenda de la clinique ; l'ASV n'en a pas.
    ...(esp.espace && esp.praticien ? [{ key: 'creneaux' as TabKey, label: 'Créneaux', badge: 0 }] : []),
    // Clinique : journée en colonnes par praticien / par salle.
    ...(catPro === 'veterinaire' ? [{ key: 'planning' as TabKey, label: 'Planning', badge: 0 }] : []),
    // Salon (toiletteur) : planning de l'équipe, sans salles (propres aux cliniques).
    ...(catPro === 'toilettage' && !esp.espace ? [{ key: 'planning' as TabKey, label: 'Planning équipe', badge: 0 }] : []),
  ];

  // Pet-sitting : une demande en série = une seule carte (acceptée / refusée en une fois).
  const demandesGroupees: Rdv[] = (() => {
    const parSerie: Record<string, Rdv[]> = {};
    for (const r of demandes) if (r.serie_id) (parSerie[r.serie_id] ??= []).push(r);
    const vus = new Set<string>();
    const res: Rdv[] = [];
    for (const r of demandes) {
      const g = r.serie_id ? parSerie[r.serie_id] : null;
      if (!g || g.length < 2) res.push(r);
      else if (!vus.has(r.serie_id!)) { vus.add(r.serie_id!); res.push({ ...r, serie: g }); }
    }
    return res;
  })();
  const listeOnglet = activeTab === 'demandes' ? demandesGroupees : activeTab === 'a_venir' ? aVenir : historique;
  // Pet-sitter : filtre par famille de prestation (présentes seulement) — miroir appli.
  const famillesPresentes = catPro === 'garde' ? FAMILLES_GARDE.filter(f => rdvs.some(r => familleGarde(r.motif) === f.key)) : [];
  const listePrestation = filtrePrestation === 'tous' || catPro !== 'garde'
    ? listeOnglet : listeOnglet.filter(r => familleGarde(r.motif) === filtrePrestation);
  const filtreHistoriqueActif = !!rechercheHistorique.trim() || !!jourHistorique || hospitalisationsSeules;
  const avecFiltreRdv = activeTab === 'historique' || activeTab === 'a_venir';
  const currentList = avecFiltreRdv
    ? historiqueFiltre(listePrestation, { recherche: rechercheHistorique, jour: jourHistorique, hospitalisations: hospitalisationsSeules })
    : listePrestation;
  // Vétérinaire : vue « Hospitalisations », proposée dès qu'il y a une intervention.
  const avecHospitalisations = catPro === 'veterinaire' && listePrestation.some(r => r.intervention_type);

  const pageTitle = PRO_TITLE[catPro] ?? 'Mes rendez-vous';

  return (
    <div className="bg-[#F8F8F6] min-h-screen">
      {/* Header */}
      <div style={{ background: TEAL }} className="text-white px-4 py-6">
        <div className="max-w-3xl mx-auto">
          <div className="flex items-center gap-3 mb-4">
            <button onClick={() => router.back()}
              className="p-2 rounded-lg bg-white/10 hover:bg-white/20 transition-colors">
              ←
            </button>
            <h1 className="text-xl font-bold flex-1" style={{ fontFamily: 'Galey, sans-serif' }}>{pageTitle}</h1>
            <button onClick={() => setModalRetard(true)} title="Prévenir les clients d'un retard"
              className="px-3 py-2 rounded-xl bg-white/10 text-sm font-semibold hover:bg-white/20 transition-colors"
              style={{ fontFamily: 'Galey, sans-serif' }}>
              Signaler un retard
            </button>
            <button onClick={() => setModalNouveau({})}
              className="px-3 py-2 rounded-xl bg-white text-sm font-semibold hover:bg-white/90 transition-colors"
              style={{ color: TEAL, fontFamily: 'Galey, sans-serif' }}>
              ＋ Nouveau RDV
            </button>
          </div>

          {/* Stats rapides */}
          <div className="grid grid-cols-3 gap-2 mb-4">
            <div className="bg-white/10 rounded-xl p-2.5 text-center">
              <p className="text-xl font-bold">{demandes.length}</p>
              <p className="text-[10px] text-white/70">En attente</p>
            </div>
            <div className="bg-white/10 rounded-xl p-2.5 text-center">
              <p className="text-xl font-bold">{aVenir.length}</p>
              <p className="text-[10px] text-white/70">À venir</p>
            </div>
            <div className="bg-white/10 rounded-xl p-2.5 text-center">
              <p className="text-xl font-bold">{historique.length}</p>
              <p className="text-[10px] text-white/70">Historique</p>
            </div>
          </div>

          {/* Tabs */}
          <div className="flex gap-1 bg-white/10 rounded-xl p-1 overflow-x-auto">
            {TABS.map(t => (
              <button key={t.key} onClick={() => setActiveTab(t.key)}
                className="flex-1 shrink-0 whitespace-nowrap py-2 px-2 text-xs font-semibold rounded-lg transition-all flex items-center justify-center gap-1"
                style={{ background: activeTab === t.key ? 'white' : 'transparent', color: activeTab === t.key ? TEAL : 'rgba(255,255,255,0.75)', fontFamily: 'Galey, sans-serif' }}>
                {t.label}
                {t.badge > 0 && (
                  <span className="text-[9px] font-bold px-1.5 py-0.5 rounded-full"
                    style={{ background: activeTab === t.key ? TEAL : 'rgba(255,255,255,0.2)', color: 'white' }}>
                    {t.badge}
                  </span>
                )}
              </button>
            ))}
          </div>
        </div>
      </div>

      <div className="max-w-3xl mx-auto px-4 py-6">
        {/* Séances du jour (RDV + cours collectifs confondus) */}
        {/* Vétérinaire : la journée est déjà dans « À venir ». */}
        {aujourdhui.length > 0 && catPro !== 'veterinaire' && (
          <div className="bg-white rounded-2xl border p-4 mb-4" style={{ borderColor: `${TEAL}33` }}>
            <p className="text-xs font-bold uppercase tracking-wide mb-2.5" style={{ fontFamily: 'Galey, sans-serif', color: TEAL }}>
              📅 Aujourd&apos;hui ({aujourdhui.length})
            </p>
            <div className="space-y-1.5">
              {aujourdhui.map(e => {
                const dh = new Date(e.date_debut);
                const heure = `${String(dh.getHours()).padStart(2, '0')}h${String(dh.getMinutes()).padStart(2, '0')}`;
                const estCollectif = e.type === 'cours_collectif';
                return (
                  <div key={e.id} className="flex items-center gap-2 text-sm">
                    <span className="w-1.5 h-1.5 rounded-full flex-shrink-0" style={{ background: estCollectif ? '#7B5EA7' : TEAL }} />
                    <span className="font-semibold" style={{ fontFamily: 'Galey, sans-serif' }}>{heure}</span>
                    <span className="text-gray-600 truncate" style={{ fontFamily: 'Galey, sans-serif' }}>{e.titre}</span>
                  </div>
                );
              })}
            </div>
          </div>
        )}

        {/* Onglet créneaux */}
        {activeTab === 'creneaux' && user && (
          <CreneauxTab uid={proUid} profileId={activeProfileId ?? ''} praticienId={esp.espace ? esp.monProfil : null} />
        )}

        {/* Planning de la clinique */}
        {activeTab === 'planning' && activeProfileId && catPro !== 'veterinaire' && (
          <PlanningEmployes profileId={activeProfileId} version={rdvs}
            onOuvrirRdv={id => {
              const r = rdvs.find(x => x.id === id);
              if (!r) return;
              if (r.statut === 'demande') setModalAccepter(r);
              else if (r.statut === 'confirme') setModalModifier(r);
            }} />
        )}
        {activeTab === 'planning' && activeProfileId && catPro === 'veterinaire' && (
          <FormuleVetRequise requise="clinique" fonction="Planning de la clinique">
          <PlanningClinique profileId={activeProfileId} version={rdvs} uid={proUid}
            onCreer={(date, praticien, salle) => setModalNouveau({ date, praticien, salle })}
            onOuvrirRdv={id => {
              const r = rdvs.find(x => x.id === id);
              if (!r) return;
              if (r.statut === 'demande') setModalAccepter(r);
              else if (r.statut === 'confirme') setModalModifier(r);
            }} />
          </FormuleVetRequise>
        )}

        {/* Agenda de l'éducateur : RDV + cours collectifs */}
        {activeTab === 'agenda' && catPro === 'education' && !esp.espace && (
          <PlanningCours version={rdvs} onOuvrirRdv={id => {
            const r = rdvs.find(x => x.id === id);
            if (!r) return;
            setActiveTab(r.statut === 'demande' || r.statut === 'contre_proposition' ? 'demandes'
              : historique.some(h => h.id === id) ? 'historique' : 'a_venir');
            setRdvFocus(id);
          }} />
        )}

        {activeTab !== 'creneaux' && activeTab !== 'planning' && activeTab !== 'agenda' && famillesPresentes.length > 1 && (
          <div className="flex flex-wrap gap-2 mb-3">
            {[{ key: 'tous', label: 'Toutes les prestations' }, ...famillesPresentes].map(f => (
              <button key={f.key} type="button" onClick={() => setFiltrePrestation(f.key)}
                className="px-3 py-1.5 rounded-lg text-xs font-semibold border"
                style={filtrePrestation === f.key ? { background: '#0C5C6C', borderColor: '#0C5C6C', color: 'white' } : { borderColor: '#E4E7E2', color: '#1E2025', background: 'white' }}>
                {f.label}
              </button>
            ))}
          </div>
        )}

        {/* À venir et historique : recherche par client / animal, jour, hospitalisations. */}
        {avecFiltreRdv && listePrestation.length > 0 && (
          <div className="bg-white rounded-2xl border border-[#E5E8E6] p-3 mb-4 space-y-2">
            <div className="flex flex-wrap gap-2">
              <input type="search" value={rechercheHistorique} onChange={e => setRechercheHistorique(e.target.value)}
                placeholder="Rechercher un client, un animal, un motif" aria-label="Rechercher un rendez-vous"
                className="flex-1 min-w-[180px] border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]" />
              <input type="date" value={jourHistorique} onChange={e => setJourHistorique(e.target.value)} aria-label="Date"
                className="border border-gray-200 rounded-xl px-3 py-2 text-sm bg-white focus:outline-none focus:border-[#0C5C6C]" />
            </div>
            {(avecHospitalisations || filtreHistoriqueActif) && (
              <div className="flex flex-wrap items-center gap-2">
                {avecHospitalisations && [{ val: false, label: 'Tous les RDV' }, { val: true, label: 'Hospitalisations' }].map(f => (
                  <button key={f.label} type="button" onClick={() => setHospitalisationsSeules(f.val)}
                    className="px-3 py-1.5 rounded-lg text-xs font-semibold border"
                    style={hospitalisationsSeules === f.val ? { background: '#0C5C6C', borderColor: '#0C5C6C', color: 'white' } : { borderColor: '#E4E7E2', color: '#1E2025', background: 'white' }}>
                    {f.label}
                  </button>
                ))}
                {filtreHistoriqueActif && (
                  <>
                    <span className="text-xs text-gray-500">{currentList.length} résultat{currentList.length > 1 ? 's' : ''}</span>
                    <button type="button" onClick={() => { setRechercheHistorique(''); setJourHistorique(''); setHospitalisationsSeules(false); }}
                      className="text-xs font-semibold text-[#0C5C6C]">Effacer le filtre</button>
                  </>
                )}
              </div>
            )}
          </div>
        )}

        {/* Vétérinaire : hospitalisés du jour (interventions) en tête de « À venir ». */}
        {activeTab === 'a_venir' && catPro === 'veterinaire' && activeProfileId && (
          <div className="mb-4">
            <HospitalisesDuJour profileId={activeProfileId} version={versionDossier} onOuvrirDossier={id => setDossierARouvrir(id)} onChange={() => fetchRdvs(true)} />
          </div>
        )}

        {/* Onglets RDV */}
        {activeTab !== 'creneaux' && activeTab !== 'planning' && activeTab !== 'agenda' && (
          fetching ? (
            <div className="flex justify-center py-16">
              <div className="w-7 h-7 border-2 border-[#0C5C6C] border-t-transparent rounded-full animate-spin" />
            </div>
          ) : currentList.length === 0 ? (
            <div className="text-center py-20 text-gray-400">
              <div className="text-5xl mb-4">📅</div>
              <p className="font-semibold" style={{ fontFamily: 'Galey, sans-serif' }}>
                {activeTab === 'demandes' ? 'Aucune demande en attente' : avecFiltreRdv && filtreHistoriqueActif ? 'Aucun RDV pour ce filtre' : activeTab === 'a_venir' ? 'Aucun RDV à venir' : 'Aucun historique'}
              </p>
              {activeTab === 'demandes' && (
                <p className="text-xs mt-2 text-gray-400">Les clients vous enverront des demandes via votre profil</p>
              )}
            </div>
          ) : (
            <div className="space-y-3">
              {currentList.map(rdv => (
                <div key={rdv.id} id={`rdv-${rdv.id}`}
                  className={rdvFocus === rdv.id ? 'rounded-2xl ring-2 ring-[#0C5C6C] ring-offset-2' : undefined}>
                <RdvCard rdv={rdv} tab={activeTab as 'demandes' | 'a_venir' | 'historique'}
                  myUid={user?.uid ?? ''} myProfileId={activeProfileId || null}
                  onAccepter={() => rdv.serie ? setModalSerie({ serie: rdv.serie, mode: 'accepter' }) : setModalAccepter(rdv)}
                  onRefuser={() => rdv.serie ? setModalSerie({ serie: rdv.serie, mode: 'refuser' }) : setModalRefuser(rdv)}
                  onAnnuler={() => setModalAnnuler(rdv)}
                  onTerminer={() => marquerTermine(rdv)}
                  onRouvrir={() => rouvrir(rdv)}
                  onDelete={() => deleteRdv(rdv.id)}
                  onOpenAnimal={openAnimalFiche}
                  onModifier={() => setModalModifier(rdv)}
                  // Véto / ostéo : compte rendu, facture, fin de consultation et
                  // historique dans le dossier de la séance (un seul bouton).
                  onDossier={activeTab === 'demandes' ? undefined
                    : (catPro === 'veterinaire' || catPro === 'sante') && rdv.statut !== 'annule' && rdv.statut !== 'refuse' ? () => setDossierSoins(rdv)
                    : catPro === 'photographe' ? () => setDossierRdv(rdv)
                    : catPro === 'toilettage' ? () => setDossierToilettage(rdv)
                    : catPro === 'education' ? () => setDossierEducation({ id: rdv.id, nomClient: rdv.clientName ?? rdv.client_nom_manuel ?? 'Client' })
                    // Pet-sitter : dossier de la garde (série = une seule garde).
                    : catPro === 'garde' && (rdv.statut === 'confirme' || rdv.statut === 'termine') && rdv.client_uid
                      ? () => setDossierGarde(rdv.serie_id ? rdvs.filter(x => x.serie_id === rdv.serie_id && x.statut !== 'annule' && x.statut !== 'refuse') : [rdv])
                    : undefined}
                  libelleDossier={catPro === 'garde' ? 'Dossier de la garde' : undefined}
                  // Éducateur : compte rendu / contrat dans le dossier de la séance.
                  onDocumentPro={!['education', 'veterinaire', 'sante'].includes(catPro) && activeTab !== 'demandes' && rdv.statut !== 'annule' && rdv.statut !== 'refuse'
                    ? mode => setDocPro({ rdv, mode }) : undefined}
                />
                </div>
              ))}
            </div>
          )
        )}
      </div>

      {dossierRdv && (
        <DossierSeanceModal rdv={dossierRdv as unknown as RdvDossier} nomClient={dossierRdv.clientName ?? dossierRdv.client_nom_manuel ?? 'Client'}
          prestation={dossierRdv.motif?.trim() || 'Séance photo'} animal={dossierRdv.animal_nom_manuel ?? dossierRdv.animalNom}
          depuisAgenda onClose={() => setDossierRdv(null)} onChanged={() => fetchRdvs(true)} />
      )}
      {dossierToilettage && (
        <DossierToilettageModal rdvId={dossierToilettage.id} nomClient={dossierToilettage.clientName ?? dossierToilettage.client_nom_manuel ?? 'Client'}
          animal={dossierToilettage.animalNom} onClose={() => setDossierToilettage(null)} onChanged={() => fetchRdvs(true)}
          onProgrammerRdv={p => setModalNouveau({ animalId: p.animalId, motif: p.motif, animaux: p.animaux })} version={versionDossier} />
      )}
      {dossierEducation && (
        <DossierEducationModal rdvId={dossierEducation.id}
          nomClient={dossierEducation.nomClient || (rdvs.find(x => x.id === dossierEducation.id)?.clientName ?? 'Client')}
          onClose={() => setDossierEducation(null)} onChanged={() => fetchRdvs(true)}
          onOuvrirPage={(url, titre) => setPanneau({ url, titre })} version={versionDossier}
          onProgrammerRdv={p => setModalNouveau({ animalId: p.animalId, motif: p.motif })} />
      )}
      {dossierSoins && (catPro === 'veterinaire' || catPro === 'sante') && (() => {
        const det = animauxDetailRdv(dossierSoins);
        const animaux: AnimalRdv[] = det.length > 0 ? det
          : dossierSoins.animal_id ? [{ id: String(dossierSoins.animal_id), nom: dossierSoins.animalNom ?? 'Animal', motif: dossierSoins.motif ?? null }] : [];
        return (
          <DossierSoinsModal rdvId={dossierSoins.id} metier={catPro} dateHeure={dossierSoins.date_heure}
            nomClient={dossierSoins.clientName ?? dossierSoins.client_nom_manuel ?? 'Client'} animaux={animaux}
            proProfileId={activeProfileId || null} version={versionDossier}
            onClose={() => { setDossierSoins(null); fetchRdvs(true); }}
            onOuvrirPage={(url, titre) => setPanneau({ url, titre })}
            onChargerDoc={mode => setDocPro(mode === 'devis'
              ? { rdv: dossierSoins, mode: 'contrat', titre: `Devis — ${dossierSoins.clientName ?? dossierSoins.client_nom_manuel ?? 'Client'}` }
              : { rdv: dossierSoins, mode })}
            onDevis={catPro === 'veterinaire' ? () => {
              const r = dossierSoins;
              const q = new URLSearchParams({ prefill: '1', rdv: r.id });
              const animalDevis = r.animal_id ?? animauxDetailRdv(r)[0]?.id;
              if (animalDevis) q.set('animal', String(animalDevis));
              if (r.client_uid) q.set('clientUid', r.client_uid);
              if (r.client_profile_id) q.set('clientProfileId', r.client_profile_id);
              const nom = r.clientName ?? r.client_nom_manuel;
              if (nom) q.set('nom', nom);
              if (r.client_email_manuel) q.set('email', r.client_email_manuel);
              if (r.client_telephone_manuel) q.set('tel', r.client_telephone_manuel);
              if (r.motif?.trim()) { q.set('ligneDesc', r.motif.trim()); q.set('ligneQte', '1'); }
              setPanneau({ url: `/education/devis?${q.toString()}`, titre: 'Devis' });
            } : undefined}
            onFacturer={!dossierSoins.facture_id && animaux.length > 0 ? () => facturerSoins(dossierSoins) : undefined}
            onFin={() => setFinConsultation(dossierSoins)}
            onProgrammerRdv={p => setModalNouveau({ animalId: p.animalId, motif: p.motif })}
            onHistorique={catPro === 'veterinaire' && dossierSoins.animal_id ? () => setHistoriqueRdv(dossierSoins) : undefined}
            onFiche={openAnimalFiche} />
        );
      })()}
      {panneau && (
        <PanneauPage url={panneau.url} titre={panneau.titre}
          onClose={() => { setPanneau(null); setVersionDossier(v => v + 1); fetchRdvs(true); }} />
      )}
      {finConsultation && (
        <FinConsultationModal rdvId={finConsultation.id} proProfileId={activeProfileId || null} clientNom={finConsultation.clientName}
          metier={catPro === 'sante' ? 'sante' : 'veterinaire'}
          onClose={() => setFinConsultation(null)} onDone={() => { setFinConsultation(null); setVersionDossier(v => v + 1); fetchRdvs(true); }}
          onTerminer={finConsultation.statut !== 'termine' ? () => marquerTermine(finConsultation, true) : undefined} />
      )}
      {docPro && (
        <DocumentProModal rdv={{ ...docPro.rdv, pro_profile_id: docPro.rdv.pro_profile_id ?? (activeProfileId || null) }} mode={docPro.mode}
          clientNom={docPro.rdv.clientName ?? docPro.rdv.client_nom_manuel ?? 'Client'} animalNom={docPro.rdv.animalNom ?? docPro.rdv.animal_nom_manuel ?? undefined}
          proNom={proName} catPro={catPro} titreParDefaut={docPro.titre} onClose={() => setDocPro(null)} onDone={() => { setDocPro(null); setVersionDossier(v => v + 1); fetchRdvs(true); }} />
      )}
      {historiqueRdv?.animal_id && activeProfileId && (
        <HistoriquePatient animalId={String(historiqueRdv.animal_id)} animalNom={historiqueRdv.animalNom ?? 'Patient'}
          profileId={activeProfileId} onClose={() => setHistoriqueRdv(null)} />
      )}
      {modalRetard && (
        <ModalRetard profileId={activeProfileId} onClose={() => setModalRetard(false)} />
      )}
      {modalNouveau && user && activeProfileId && (
        <NouveauRdvModal proUid={proUid} profileId={activeProfileId} proName={proName} catPro={catPro}
          initial={modalNouveau}
          onClose={() => {
            setModalNouveau(null);
            if (dossierApresNouveau) { rouvrirDossier(dossierApresNouveau); return; }
            if (retourFiche) router.push(`/mes-patients/${retourFiche}`);
          }}
          onDone={() => {
            setModalNouveau(null);
            setVersionDossier(v => v + 1);
            if (dossierApresNouveau) { fetchRdvs(true); rouvrirDossier(dossierApresNouveau); return; }
            // Ouvert depuis la fiche (panneau « RDV de l'intervention ») : retour à la fiche.
            if (estDansPanneau()) { signalerPanneau(MSG_PANNEAU_FERMER); return; }
            if (retourFiche) router.push(`/mes-patients/${retourFiche}`); else fetchRdvs(true);
          }} />
      )}
      {apresAcceptation && (
        <ApresAcceptationGardeModal rdvs={apresAcceptation} proProfileId={activeProfileId || null}
          onClose={() => setApresAcceptation(null)} onOuvrirPage={(url, titre) => setPanneau({ url, titre })} />
      )}
      {dossierGarde && dossierGarde.length > 0 && (
        <ApresAcceptationGardeModal dossier rdvs={dossierGarde} proProfileId={activeProfileId || null}
          onClose={() => setDossierGarde(null)} onChanged={() => fetchRdvs(true)}
          onOuvrirPage={(url, titre) => setPanneau({ url, titre })} />
      )}
      {modalSerie && (
        <SerieModal serie={modalSerie.serie} mode={modalSerie.mode} proName={proName}
          onClose={() => setModalSerie(null)}
          onDone={ok => { const serie = modalSerie.serie; setModalSerie(null); fetchRdvs(true); if (ok && catPro === 'garde') setApresAcceptation(serie); }} />
      )}
      {modalAccepter && (
        <AccepterModal rdv={modalAccepter} proName={proName}
          onClose={() => setModalAccepter(null)}
          onDone={ok => {
            const r = modalAccepter; setModalAccepter(null); fetchRdvs(true);
            if (ok && catPro === 'garde') setApresAcceptation([r]);
            // Toiletteur : le client est invité à préciser ses consignes (notification + e-mail).
            if (ok && catPro === 'toilettage') apiFetch('/api/rdv/consignes', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ action: 'demander', rdvId: r.id }) }).catch(() => {});
          }} />
      )}
      {modalModifier && (
        <ModifierModal rdv={modalModifier} proName={proName} activeProfileId={activeProfileId ?? ''}
          onClose={() => { setModalModifier(null); if (retourFiche) router.push(`/mes-patients/${retourFiche}`); }}
          onDone={() => { setModalModifier(null); if (retourFiche) router.push(`/mes-patients/${retourFiche}`); else fetchRdvs(true); }} />
      )}
      {modalRefuser && (
        <RefuserModal rdv={modalRefuser} label="Refuser" type="refuse"
          onClose={() => setModalRefuser(null)}
          onDone={() => { setModalRefuser(null); fetchRdvs(true); }} />
      )}
      {modalAnnuler && (
        <RefuserModal rdv={modalAnnuler} label="Annuler" type="annule"
          onClose={() => setModalAnnuler(null)}
          onDone={() => { setModalAnnuler(null); fetchRdvs(true); }} />
      )}
    </div>
  );
}

// ── Signaler un retard (même Cloud Function que l'appli : sendRetardNotification) ──
function ModalRetard({ profileId, onClose }: { profileId: string; onClose: () => void }) {
  const [delai, setDelai] = useState(15);
  const [message, setMessage] = useState('');
  const [envoi, setEnvoi] = useState(false);
  const [resultat, setResultat] = useState<string | null>(null);
  async function envoyer() {
    setEnvoi(true);
    try {
      const fn = httpsCallable(functions, 'sendRetardNotification');
      const res = await fn({ delaiMinutes: delai, message: message.trim(), ...(profileId ? { proProfileId: profileId } : {}), praticienProfileId: '*' });
      const n = (res.data as { notified?: number })?.notified ?? 0;
      setResultat(n > 0 ? `Retard signalé — ${n} client(s) prévenu(s).` : 'Retard signalé. Aucun client avec RDV dans les 3 h.');
    } catch (e) {
      setResultat(`Envoi impossible : ${(e as Error).message}`);
    } finally { setEnvoi(false); }
  }
  return (
    <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/40 px-4" onClick={onClose}>
      <div className="bg-white rounded-t-3xl sm:rounded-2xl w-full max-w-md p-5 space-y-3" onClick={e => e.stopPropagation()} style={{ fontFamily: 'Galey, sans-serif' }}>
        <h2 className="font-bold text-lg text-[#1E2025]">Signaler un retard</h2>
        <p className="text-xs text-gray-500">Les clients ayant un RDV dans les 3 prochaines heures sont prévenus (notification).</p>
        <div className="flex flex-wrap gap-2">
          {[10, 15, 20, 30, 45, 60].map(m => (
            <button key={m} onClick={() => setDelai(m)} className="px-3 py-1.5 rounded-lg text-sm font-semibold border"
              style={delai === m ? { background: TEAL, color: 'white', borderColor: TEAL } : { color: '#1E2025', borderColor: '#E4E7E2' }}>
              {m < 60 ? `${m} min` : '1 h'}
            </button>
          ))}
        </div>
        <textarea rows={2} value={message} onChange={e => setMessage(e.target.value)} placeholder="Message (facultatif)"
          className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]" />
        {resultat && <p className="text-sm text-[#1E2025]">{resultat}</p>}
        <div className="flex gap-3">
          <button onClick={onClose} className="flex-1 py-2.5 rounded-xl text-sm text-gray-600 border border-gray-200 font-semibold">Fermer</button>
          {!resultat && (
            <button onClick={envoyer} disabled={envoi} className="flex-1 py-2.5 rounded-xl text-sm text-white font-semibold disabled:opacity-50" style={{ background: TEAL }}>
              {envoi ? '…' : 'Prévenir les clients'}
            </button>
          )}
        </div>
      </div>
    </div>
  );
}
