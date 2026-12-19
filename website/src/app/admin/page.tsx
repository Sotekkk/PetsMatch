'use client';

import { useEffect, useState, useCallback } from 'react';
import Link from 'next/link';
import { collection, getDocs, doc, getDoc, deleteDoc, updateDoc } from 'firebase/firestore';
import { auth, db } from '@/lib/firebase';
import { supabase } from '@/lib/supabase';
import { useAuth } from '@/lib/auth-context';
import { notifyProfileValidated, sendNotification } from '@/lib/notifications';
import AnimauxTab from './_components/AnimauxTab';
import AlimentsTab from './_components/AlimentsTab';
import AnnoncesToutesTab from './_components/AnnoncesToutesTab';
import ConsommationTab from './_components/ConsommationTab';
import StockageTab from './_components/StockageTab';
import StoryMusicTab from './_components/StoryMusicTab';
import InfluenceursTab from './_components/InfluenceursTab';
import PubsStoriesTab from './_components/PubsStoriesTab';
import LieuxPetFriendlyTab from './_components/LieuxPetFriendlyTab';
import NaturalPlacesTousTab from './_components/NaturalPlacesTousTab';
import NaturalPlacesCyanoTab from './_components/NaturalPlacesCyanoTab';
import DemandesRetraitLieuxTab from './_components/DemandesRetraitLieuxTab';
import AvisContestesTab from './_components/AvisContestesTab';
import PlanEditor from './_components/PlanEditor';
import { apiFetch } from '@/lib/api-fetch';

import LienDocument from '@/components/LienDocument';
import { acacedFinValidite } from '@/components/AcacedActualisation';
// ─── Types ────────────────────────────────────────────────────────────────────

interface FireUser {
  uid: string; firstname?: string; lastname?: string; email?: string;
  isAdmin?: boolean; isElevage?: boolean; isPro?: boolean;
  profilePictureUrl?: string; siret?: string; phone_number?: string;
}

interface ProfileEntry {
  uid: string; isSecondary: boolean; profileTableId?: string;
  firstName: string; lastName: string; email: string; photoUrl: string;
  catPro: string; statutPro: string; nameElevage: string; professionPro: string;
  especesAcceptees: string[]; certifications: { nom?: string; organisme?: string }[];
  rayonIntervention?: number; isAdmin?: boolean; isElevage?: boolean; isAssociation?: boolean;
  isPremium?: boolean; siret?: string;
  /** Inscription jamais finalisée (e-mail jamais validé) — Cloud Function inscriptionsNonValidees. */
  emailNonValide?: boolean;
}

// Catégorie unique d'un profil pour le filtre admin — éleveur/association
// priment sur catPro (ils sont exclus de proCategory), sinon le métier pro,
// sinon particulier. Les admins ne rentrent dans aucune catégorie (bouton
// « Admins » à part) ; les profils secondaires ne sont plus isolés dans leur
// propre case, juste signalés par un badge sur la carte.
function entryCategory(e: ProfileEntry): string {
  if (e.isElevage) return 'eleveur';
  if (e.isAssociation) return 'association';
  if (e.catPro) return e.catPro;
  return 'particulier';
}

interface Stats {
  utilisateurs: number; animaux: number; annonces: number;
  annoncesActives: number; signalementsEnAttente: number; profilsEnAttente: number;
  particuliers: number; eleveurs: number;
  parEspece: Record<string, number>;
}

interface Signalement {
  id: string; reporter_uid: string;
  target_type: 'user' | 'annonce' | 'profil_pro' | 'balade_ludique' | 'groupe_post' | 'lieu' | 'lieu_avis' | 'collecte';
  target_id: string; raison: string; description?: string; groupe_id?: string | null;
  statut: 'en_attente' | 'traite' | 'rejete';
  admin_note?: string; created_at: string; handled_at?: string; handled_by?: string;
}

interface ConvReport {
  id: string; conversation_id: string; reported_by_uid: string;
  reason: string; details?: string; status: string; created_at: string;
}
/** Conversation signalée : qui signale, qui est signalé (api/admin/moderation?type=conv_reports_contexte). */
interface PersonneSignalement {
  uid: string; nom: string; profil: string | null; nb_valides: number;
  /** Signalements faits par la personne (conversations + contenus / profils). */
  faits?: { total: number; valides: number; rejetes: number; en_attente: number };
}
interface ConvContexte { reporter: PersonneSignalement; signale: PersonneSignalement | null }
interface ConvMessage {
  id: string; sender_id: string; text?: string; msg_type: string;
  created_at: string; image_url?: string;
}

interface SignalementAlerte {
  target_type: string; target_id: string;
  nb_signalements: number; premier_signalement: string; dernier_signalement: string;
}

// ACACED d'une association : dans certifications.
function acacedCert(r: Record<string, unknown>): { numero?: string; date_obtention?: string; date_renouvellement?: string } | undefined {
  const c = r['certifications'];
  return Array.isArray(c) ? (c as { nom?: string; numero?: string; date_obtention?: string; date_renouvellement?: string }[]).find(x => x?.nom === 'ACACED') : undefined;
}

// Validité ACACED (10 ans après l'obtention ou la dernière actualisation),
// pour la validation : à vérifier avant de valider un profil.
function etatAcaced(d: { acacedDateObtention?: string | null; acacedDateRenewal?: string | null; acacedActuUrl?: string | null }):
  { court: string; long: string; couleur: string; fond: string } | null {
  const base = d.acacedDateRenewal || d.acacedDateObtention;
  const fin = acacedFinValidite(base);
  if (!fin) return null;
  const finTxt = fin.toLocaleDateString('fr-FR');
  if (fin.getTime() < Date.now()) {
    return { court: 'ACACED expiré', couleur: 'text-red-600', fond: 'bg-red-50 border border-red-200 text-red-700',
      long: `ACACED expiré depuis le ${finTxt}${d.acacedDateRenewal ? '' : " : aucune formation d'actualisation déclarée"}.` };
  }
  if (d.acacedDateRenewal && !d.acacedActuUrl) {
    return { court: 'Actualisation sans attestation', couleur: 'text-orange-600', fond: 'bg-orange-50 border border-orange-200 text-orange-700',
      long: `Actualisation déclarée, valable jusqu'au ${finTxt}, mais l'attestation n'est pas jointe.` };
  }
  return { court: d.acacedDateRenewal ? 'ACACED actualisé' : 'ACACED valide', couleur: 'text-green-600', fond: 'bg-green-50 border border-green-200 text-green-700',
    long: `ACACED valable jusqu'au ${finTxt}${d.acacedDateRenewal ? ' (après actualisation)' : ''}.` };
}

interface DossierEntry {
  uid: string;
  firstname: string; lastname: string; email: string;
  /** Contact du pro (profil, sinon compte) : e-mail de contact et téléphone. */
  emailContact: string | null; tel: string | null;
  siret: string | null;
  kbisUrl: string | null; acacedDocUrl: string | null; acaced: string | null;
  statutsUrl?: string | null; arretePrefUrl?: string | null;
  /** ACACED : dates (AAAA-MM-JJ) + attestation de la formation d'actualisation + diplôme. */
  acacedDateObtention?: string | null; acacedDateRenewal?: string | null;
  acacedActuUrl?: string | null; diplomeUrl?: string | null;
  catPro: string | null; professionPro: string | null;
  certifications: { nom?: string; organisme?: string; numero?: string; date_obtention?: string; date_renouvellement?: string }[] | null;
  isElevage: boolean; isPro: boolean;
  nameElevage: string | null;
  createdAt: string | null;
  rejectionReason: string | null;
  isSecondary?: boolean; profileTableId?: string;
}

type AdminTab = 'dashboard' | 'signalements' | 'dossiers' | 'comptes' | 'utilisateurs' | 'animaux' | 'aliments' | 'annonces' | 'consommation' | 'stockage' | 'lieux_naturels' | 'tarification' | 'signalements_conv' | 'story_music' | 'avis_contestes' | 'influenceurs' | 'pubs_stories' | 'lieux_petfriendly';
// 'tous' / 'en_attente' / 'admin' sont des filtres transverses ; toute autre
// valeur est une catégorie dynamique (eleveur, association, particulier, ou
// un métier pro), générée depuis les données — cf. entryCategory().
type FilterType = string;
type SigFilter = 'en_attente' | 'traite' | 'rejete';

// ─── Constantes ───────────────────────────────────────────────────────────────

const CAT_LABELS: Record<string, string> = {
  sante: 'Santé', veterinaire: 'Vétérinaire', education: 'Éducation',
  garde: 'Pet sitter / Promeneur', pension: 'Pension', toilettage: 'Toilettage',
  photographe: 'Photographe', marechal_ferrant: 'Maréchal-ferrant',
  referencement: 'Commerce / Animalerie', autre: 'Autre',
  eleveur: 'Éleveur', association: 'Association', taxi_animalier: 'Taxi animalier',
};

// `profile_type` sert de catégorie pro pour les vrais métiers (veterinaire,
// toilettage…). 'particulier', 'eleveur' et 'association' ne sont PAS des
// catégories pro : ils ont leurs propres badges / branches. Sans ce filtre, un
// profil particulier ressort en « Pro » dans l'admin (isPro = !!catPro).
const NON_PRO_TYPES = new Set(['particulier', 'eleveur', 'association']);
function proCategory(row: { profile_type?: string | null; cat_pro?: string | null }): string {
  const raw = row.profile_type ?? row.cat_pro ?? '';
  if (!NON_PRO_TYPES.has(raw)) return raw;
  const cp = row.cat_pro ?? '';
  return NON_PRO_TYPES.has(cp) ? '' : cp;
}

const STATUT_STYLE: Record<string, { label: string; color: string; bg: string }> = {
  actif:      { label: 'Actif',      color: '#16a34a', bg: '#dcfce7' },
  suspendu:   { label: 'Suspendu',   color: '#ea580c', bg: '#ffedd5' },
  refuse:     { label: 'Refusé',     color: '#dc2626', bg: '#fee2e2' },
  en_attente: { label: 'En attente', color: '#2563eb', bg: '#dbeafe' },
};

const ACHAT_STATUT_STYLE: Record<string, { label: string; color: string; bg: string }> = {
  paye:       { label: 'Payé',       color: '#16a34a', bg: '#dcfce7' },
  rembourse:  { label: 'Remboursé',  color: '#dc2626', bg: '#fee2e2' },
  en_attente: { label: 'En attente', color: '#d97706', bg: '#fef3c7' },
};

const RAISON_LABELS: Record<string, string> = {
  contenu_inapproprie: 'Contenu inapproprié',
  spam:               'Spam / Arnaque',
  faux_profil:        'Faux profil',
  maltraitance:       'Maltraitance animale',
  autre:              'Autre',
};

const TARGET_LABELS: Record<string, string> = {
  user: 'Utilisateur', annonce: 'Annonce', profil_pro: 'Profil pro', balade_ludique: 'Balade ludique',
  groupe_post: 'Publication de groupe', lieu: 'Lieu pet-friendly', lieu_avis: 'Avis sur un lieu',
  collecte: 'Collecte & solidarité',
};

/** Contexte d'un signalement (api/admin/moderation?type=signalements_contexte). */
interface SigContexte {
  reporter: { uid: string; nom: string; nb_valides?: number; faits?: PersonneSignalement['faits'] };
  /** Signalements validés de l'auteur du contenu / du profil visé (si connu). */
  auteur_nb_valides?: number | null;
  cible: null | {
    nom?: string; extrait?: string; image_url?: string | null;
    auteur?: { uid: string; nom: string }; groupe_id?: string; groupe_nom?: string; lieu_id?: string;
  };
}

// Règles proposées pour motiver une sanction (communiquées à la personne).
const REGLES_MODERATION = [
  'Vente ou don d\'animaux interdit à cet endroit',
  'Contenu inapproprié ou choquant',
  'Propos injurieux, harcèlement ou discrimination',
  'Spam ou publicité non autorisée',
  'Arnaque ou tentative de fraude',
  'Maltraitance animale',
  'Fausse information ou usurpation d\'identité',
  'Hors sujet par rapport au groupe',
  'Signalements abusifs ou répétés',
  'Autre (préciser)',
];

/** Décision sur un signalement : retirer le contenu, avertir, suspendre ou
 *  bloquer l'auteur — toujours avec la règle enfreinte, transmise à la personne. */
function PanneauSanction({ sig, ctx, onFait }: { sig: Signalement; ctx?: SigContexte; onFait: (resume: string) => void }) {
  // Cible : l'auteur du contenu / le profil signalé, ou la personne qui signale (signalements abusifs).
  const [cible, setCible] = useState<'auteur' | 'reporter'>('auteur');
  const [regle, setRegle] = useState('');
  const [precisions, setPrecisions] = useState('');
  const [supprimerContenu, setSupprimer] = useState(sig.target_type !== 'user');
  const supprimer = cible === 'auteur' && supprimerContenu;
  const [sanction, setSanction] = useState<'aucune' | 'avertissement' | 'suspension' | 'blocage'>('avertissement');
  const [jours, setJours] = useState(7);
  const [envoi, setEnvoi] = useState(false);
  const [erreur, setErreur] = useState('');
  const peutSupprimer = sig.target_type !== 'user' && cible === 'auteur';
  const pret = !!regle && (regle !== 'Autre (préciser)' || precisions.trim().length > 0) && (supprimer || sanction !== 'aucune');

  async function appliquer() {
    if (sanction === 'blocage' && !confirm(cible === 'reporter' ? `Bloquer définitivement le compte de ${ctx?.reporter.nom ?? 'la personne qui signale'} ?` : 'Bloquer définitivement ce compte ?')) return;
    setEnvoi(true); setErreur('');
    try {
      const r = await apiFetch('/api/admin/moderation', {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ action: 'signalement_sanction', id: sig.id, regle, precisions, supprimer: peutSupprimer && supprimer, sanction, jours, cible }),
      });
      const j = await r.json().catch(() => ({})) as { error?: string; faits?: string[] };
      if (!r.ok) { setErreur(j.error ?? 'Action impossible.'); return; }
      onFait((j.faits ?? []).join(', '));
    } finally { setEnvoi(false); }
  }

  const choix = (v: typeof sanction, label: string, aide: string) => (
    <label className={`flex items-start gap-2.5 p-2.5 rounded-xl border cursor-pointer ${sanction === v ? 'border-[#0C5C6C] bg-[#E8F4F6]' : 'border-gray-200 hover:bg-gray-50'}`}>
      <input type="radio" name="sanction" checked={sanction === v} onChange={() => setSanction(v)} className="mt-0.5 accent-[#0C5C6C]" />
      <span><span className="block text-sm font-semibold text-[#1F2A2E]">{label}</span><span className="block text-xs text-gray-500">{aide}</span></span>
    </label>
  );

  return (
    <div className="border border-gray-200 rounded-2xl p-4 space-y-3">
      <p className="text-sm font-bold text-[#1F2A2E]">Décision</p>
      <div className="flex gap-1.5">
        {([['auteur', sig.target_type === 'user' ? 'Profil signalé' : 'Auteur du contenu'], ['reporter', 'Personne qui signale']] as const).map(([v, l]) => (
          <button key={v} type="button"
            onClick={() => { setCible(v); if (v === 'reporter') { if (!regle) setRegle('Signalements abusifs ou répétés'); if (sanction === 'aucune') setSanction('avertissement'); } }}
            className={`flex-1 px-2 py-1.5 rounded-lg text-xs font-semibold border ${cible === v ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]' : 'bg-white text-gray-600 border-gray-200'}`}>{l}</button>
        ))}
      </div>
      {cible === 'reporter' && (
        <p className="text-xs text-gray-500">Sanction de {ctx?.reporter.nom ?? 'la personne qui signale'} ; le signalement sera classé comme rejeté.</p>
      )}
      <div>
        <label htmlFor="regle" className="text-xs font-semibold text-gray-600 block mb-1">Règle enfreinte *</label>
        <select id="regle" value={regle} onChange={e => setRegle(e.target.value)}
          className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm bg-white">
          <option value="">Choisir…</option>
          {REGLES_MODERATION.map(r => <option key={r} value={r}>{r}</option>)}
        </select>
      </div>
      <div>
        <label htmlFor="precisions" className="text-xs font-semibold text-gray-600 block mb-1">
          Précisions envoyées à la personne{regle === 'Autre (préciser)' ? ' *' : ' (facultatif)'}
        </label>
        <textarea id="precisions" value={precisions} onChange={e => setPrecisions(e.target.value)} rows={2}
          className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm resize-none" />
      </div>
      {peutSupprimer && (
        <label className="flex items-center gap-2.5 text-sm font-semibold text-[#1F2A2E] cursor-pointer">
          <input type="checkbox" checked={supprimerContenu} onChange={e => setSupprimer(e.target.checked)} className="w-4 h-4 accent-[#B42318]" />
          {sig.target_type === 'lieu' ? 'Masquer la fiche du lieu' : sig.target_type === 'lieu_avis' ? "Masquer l'avis" : sig.target_type === 'collecte' ? 'Masquer la collecte' : `Supprimer ${sig.target_type === 'groupe_post' ? 'la publication' : sig.target_type === 'annonce' ? 'l\'annonce' : 'la balade'}`}
        </label>
      )}
      <div className="space-y-2">
        {cible === 'auteur' && choix('aucune', 'Aucune sanction sur le compte', 'Seulement le retrait du contenu, avec le motif.')}
        {choix('avertissement', 'Avertir', 'Message d\'avertissement avec la règle enfreinte.')}
        {choix('suspension', 'Suspendre le compte', 'Accès bloqué pendant la durée choisie, puis rétabli automatiquement.')}
        {sanction === 'suspension' && (
          <div className="pl-7">
            <label htmlFor="jours" className="text-xs font-semibold text-gray-600 mr-2">Durée</label>
            <select id="jours" value={jours} onChange={e => setJours(Number(e.target.value))}
              className="border border-gray-200 rounded-lg px-2 py-1.5 text-sm bg-white">
              {[1, 3, 7, 15, 30, 90].map(j => <option key={j} value={j}>{j} jour{j > 1 ? 's' : ''}</option>)}
            </select>
          </div>
        )}
        {choix('blocage', 'Bloquer le compte', 'Blocage définitif (réactivable depuis la fiche du compte).')}
      </div>
      {erreur && <p className="text-xs text-red-600">{erreur}</p>}
      <button type="button" onClick={appliquer} disabled={!pret || envoi}
        className="w-full py-2.5 rounded-xl bg-[#0C5C6C] hover:bg-[#094F5D] disabled:opacity-40 text-white text-sm font-bold">
        {envoi ? 'Application…' : cible === 'reporter' ? 'Appliquer, prévenir la personne et rejeter le signalement' : 'Appliquer et prévenir la personne'}
      </button>
    </div>
  );
}

/** Signalements faits par une personne : total, validés, rejetés, en attente
 *  (+ alerte si beaucoup de rejets : signalements abusifs possibles). */
function CompteursSignalements({ faits }: { faits?: PersonneSignalement['faits'] }) {
  if (!faits) return null;
  return (<>
    <div className="mt-1.5 grid grid-cols-4 gap-1 text-center">
      {([['Signalements faits', faits.total, '#1F2A2E'], ['Validés', faits.valides, '#15803d'],
        ['Rejetés', faits.rejetes, faits.rejetes ? '#B42318' : '#6B7280'], ['En attente', faits.en_attente, '#b45309']] as const).map(([l, n, c]) => (
        <div key={l} className="rounded-lg bg-white border border-gray-100 py-1">
          <p className="text-sm font-bold" style={{ color: c }}>{n}</p>
          <p className="text-[10px] text-gray-500 leading-tight">{l}</p>
        </div>
      ))}
    </div>
    {faits.rejetes >= 3 && faits.rejetes >= faits.valides && (
      <p className="mt-1.5 text-xs font-semibold text-[#B42318]">Beaucoup de signalements rejetés : signalements abusifs possibles.</p>
    )}
  </>);
}

/** Décision sur une conversation signalée, avant de la marquer traitée :
 *  avertir, suspendre (durée), bloquer ou supprimer le compte de la personne
 *  signalée — toujours avec la règle enfreinte (sauf suppression). */
function DecisionConversation({ report, signale: personneSignalee, reporter, onFait, onSupprimerCompte }: {
  report: ConvReport; signale: PersonneSignalement | null; reporter: PersonneSignalement | null;
  onFait: (resume: string) => void; onSupprimerCompte: (uid: string) => Promise<boolean>;
}) {
  // Cible de l'action : la personne signalée, ou celle qui signale (signalements abusifs).
  const [cible, setCible] = useState<'signale' | 'reporter'>('signale');
  const signale = cible === 'reporter' ? reporter : personneSignalee;
  const [regle, setRegle] = useState('');
  const [precisions, setPrecisions] = useState('');
  const [sanction, setSanction] = useState<'avertissement' | 'suspension' | 'blocage' | 'suppression'>('avertissement');
  const [jours, setJours] = useState(7);
  const [envoi, setEnvoi] = useState(false);
  const [erreur, setErreur] = useState('');
  const pret = !!signale && (sanction === 'suppression' || (!!regle && (regle !== 'Autre (préciser)' || precisions.trim().length > 0)));

  async function appel(corps: Record<string, unknown>) {
    const r = await apiFetch('/api/admin/moderation', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action: 'conv_report_sanction', id: report.id, ...corps }),
    });
    const j = await r.json().catch(() => ({})) as { error?: string; faits?: string[] };
    if (!r.ok) throw new Error(j.error ?? 'Action impossible.');
    return (j.faits ?? []).join(', ');
  }

  async function appliquer() {
    if (!signale) return;
    if (sanction === 'blocage' && !confirm(`Bloquer définitivement le compte de ${signale.nom} ?`)) return;
    setEnvoi(true); setErreur('');
    try {
      if (sanction === 'suppression') {
        // Suppression du compte (confirmations « SUPPRIMER »), puis signalement traité.
        if (!await onSupprimerCompte(signale.uid)) return;
        await appel({ sanction: 'aucune', statut: cible === 'reporter' ? 'dismissed' : 'reviewed' });
        onFait('compte supprimé');
      } else {
        onFait(await appel({ sanction, regle, precisions, jours, cible }));
      }
    } catch (e) { setErreur((e as Error).message); } finally { setEnvoi(false); }
  }

  const choix = (v: typeof sanction, label: string, aide: string) => (
    <label className={`flex items-start gap-2.5 p-2.5 rounded-xl border cursor-pointer ${sanction === v ? (v === 'suppression' ? 'border-[#B42318] bg-red-50' : 'border-[#0C5C6C] bg-[#E8F4F6]') : 'border-gray-200 hover:bg-gray-50'}`}>
      <input type="radio" name={`sanction-${report.id}`} checked={sanction === v} onChange={() => setSanction(v)} className="mt-0.5 accent-[#0C5C6C]" />
      <span><span className="block text-sm font-semibold text-[#1F2A2E]">{label}</span><span className="block text-xs text-gray-500">{aide}</span></span>
    </label>
  );

  const choixCible = (
    <div className="flex gap-1.5">
      {([['signale', 'Personne signalée'], ['reporter', 'Personne qui signale']] as const).map(([v, l]) => (
        <button key={v} type="button" onClick={() => { setCible(v); if (v === 'reporter' && !regle) setRegle('Signalements abusifs ou répétés'); }}
          className={`flex-1 px-2 py-1.5 rounded-lg text-xs font-semibold border ${cible === v ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]' : 'bg-white text-gray-600 border-gray-200'}`}>{l}</button>
      ))}
    </div>
  );
  if (!signale) return (
    <div className="border border-gray-200 rounded-2xl p-3 space-y-2.5">
      {choixCible}
      <p className="text-xs text-gray-400">Personne introuvable (conversation supprimée ?).</p>
    </div>
  );
  return (
    <div className="border border-gray-200 rounded-2xl p-3 space-y-2.5">
      {choixCible}
      <p className="text-sm font-bold text-[#1F2A2E]">Action sur le compte de {signale.nom}</p>
      {cible === 'reporter' && <p className="text-xs text-gray-500">Le signalement sera classé comme rejeté.</p>}
      <div className="space-y-2">
        {choix('avertissement', 'Alerter l’utilisateur', 'Message d’avertissement avec la règle enfreinte.')}
        {choix('suspension', 'Suspendre son compte', 'Accès bloqué pendant la durée choisie, puis rétabli automatiquement.')}
        {sanction === 'suspension' && (
          <div className="pl-7">
            <label htmlFor={`jours-${report.id}`} className="text-xs font-semibold text-gray-600 mr-2">Durée</label>
            <select id={`jours-${report.id}`} value={jours} onChange={e => setJours(Number(e.target.value))}
              className="border border-gray-200 rounded-lg px-2 py-1.5 text-sm bg-white">
              {[1, 3, 7, 15, 30, 90].map(j => <option key={j} value={j}>{j} jour{j > 1 ? 's' : ''}</option>)}
            </select>
          </div>
        )}
        {choix('blocage', 'Bloquer son compte', 'Blocage définitif (réactivable depuis la fiche du compte).')}
        {choix('suppression', 'Supprimer son compte', 'Suppression définitive du compte et de ses données.')}
      </div>
      {sanction !== 'suppression' && (<>
        <div>
          <label htmlFor={`regle-${report.id}`} className="text-xs font-semibold text-gray-600 block mb-1">Règle enfreinte *</label>
          <select id={`regle-${report.id}`} value={regle} onChange={e => setRegle(e.target.value)}
            className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm bg-white">
            <option value="">Choisir…</option>
            {REGLES_MODERATION.map(r => <option key={r} value={r}>{r}</option>)}
          </select>
        </div>
        <div>
          <label htmlFor={`precisions-${report.id}`} className="text-xs font-semibold text-gray-600 block mb-1">
            Précisions envoyées à la personne{regle === 'Autre (préciser)' ? ' *' : ' (facultatif)'}
          </label>
          <textarea id={`precisions-${report.id}`} value={precisions} onChange={e => setPrecisions(e.target.value)} rows={2}
            className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm resize-none" />
        </div>
      </>)}
      {erreur && <p className="text-xs text-red-600">{erreur}</p>}
      <button type="button" onClick={appliquer} disabled={!pret || envoi}
        className={`w-full py-2.5 rounded-xl disabled:opacity-40 text-white text-sm font-bold ${sanction === 'suppression' ? 'bg-[#B42318] hover:bg-[#912018]' : 'bg-[#0C5C6C] hover:bg-[#094F5D]'}`}>
        {envoi ? 'Application…' : sanction === 'suppression'
          ? `Supprimer le compte et ${cible === 'reporter' ? 'rejeter le signalement' : 'marquer traité'}`
          : `Appliquer, prévenir la personne et ${cible === 'reporter' ? 'rejeter le signalement' : 'marquer traité'}`}
      </button>
    </div>
  );
}

/** Liens : publication / profil signalé + profil de la personne qui signale. */
function SigLiens({ sig, ctx, detail }: { sig: Signalement; ctx?: SigContexte; detail?: boolean }) {
  const lien = 'text-xs text-[#0C5C6C] hover:underline font-semibold';
  const groupeId = ctx?.cible?.groupe_id ?? sig.groupe_id;
  return (
    <div className={detail ? 'space-y-2' : 'mt-1.5 space-y-1'} onClick={e => e.stopPropagation()}>
      {sig.target_type === 'groupe_post' && ctx?.cible && (
        <div className="bg-gray-50 border border-gray-100 rounded-xl px-3 py-2">
          <p className="text-[11px] text-gray-400">
            {ctx.cible.groupe_nom ? `Groupe « ${ctx.cible.groupe_nom} »` : 'Groupe'}
            {ctx.cible.auteur && <> · publié par <Link href={`/profil/${ctx.cible.auteur.uid}`} target="_blank" className="text-[#0C5C6C] hover:underline">{ctx.cible.auteur.nom}</Link></>}
          </p>
          {ctx.cible.extrait && <p className={`text-xs text-gray-700 mt-0.5 ${detail ? '' : 'line-clamp-2'}`}>{ctx.cible.extrait}</p>}
          {detail && ctx.cible.image_url && (
            // eslint-disable-next-line @next/next/no-img-element
            <img src={ctx.cible.image_url} alt="" className="mt-2 max-h-48 rounded-lg object-contain" />
          )}
        </div>
      )}
      {sig.target_type === 'groupe_post' && !ctx?.cible && detail && (
        <p className="text-xs text-gray-400">Publication supprimée ou introuvable.</p>
      )}
      <div className="flex flex-wrap gap-x-4 gap-y-1">
        {sig.target_type === 'groupe_post' && groupeId && (
          <Link href={`/communaute/groupes/${groupeId}#post-${sig.target_id}`} target="_blank" className={lien}>Voir la publication ↗</Link>
        )}
        {sig.target_type === 'lieu_avis' && ctx?.cible && (<>
          <span className="block w-full text-xs text-gray-700 bg-gray-50 border border-gray-100 rounded-xl px-3 py-2">
            Avis de {ctx.cible.auteur?.nom ?? 'un membre'} : « {ctx.cible.extrait} »
          </span>
          {ctx.cible.lieu_id && <Link href={`/animal-friendly/${ctx.cible.lieu_id}`} target="_blank" className={lien}>Voir la fiche du lieu ↗</Link>}
        </>)}
        {sig.target_type === 'lieu' && (
          <Link href={`/animal-friendly/${sig.target_id}`} target="_blank" className={lien}>Voir la fiche du lieu ↗</Link>
        )}
        {sig.target_type === 'user' && (
          <Link href={`/profil/${sig.target_id}`} target="_blank" className={lien}>
            Voir le profil signalé{ctx?.cible?.nom ? ` (${ctx.cible.nom})` : ''} ↗
          </Link>
        )}
        <Link href={`/profil/${sig.reporter_uid}`} target="_blank" className={lien}>
          Signalé par {ctx?.reporter.nom ?? 'la personne'} ↗
        </Link>
      </div>
    </div>
  );
}

// ─── Page principale ──────────────────────────────────────────────────────────

export default function AdminPage() {
  const { user, loading: authLoading } = useAuth();
  const [isAdmin, setIsAdmin] = useState<boolean | null>(null);
  const [tab, setTab] = useState<AdminTab>('dashboard');

  // Dashboard
  const [stats, setStats] = useState<Stats | null>(null);
  const [alertes, setAlertes] = useState<SignalementAlerte[]>([]);

  // Signalements
  const [signalements, setSignalements] = useState<Signalement[]>([]);
  const [sigContexte, setSigContexte] = useState<Record<string, SigContexte>>({});
  const [sigFilter, setSigFilter] = useState<SigFilter>('en_attente');
  const [sigLoading, setSigLoading] = useState(false);
  const [selectedSig, setSelectedSig] = useState<Signalement | null>(null);
  const [adminNote, setAdminNote] = useState('');
  const [sigSaving, setSigSaving] = useState(false);

  // Dossiers
  const [dossiers, setDossiers] = useState<DossierEntry[]>([]);
  const [refusedDossiers, setRefusedDossiers] = useState<DossierEntry[]>([]);
  const [dossierTab, setDossierTab] = useState<'en_attente' | 'refuse'>('en_attente');
  const [dossierCatFilter, setDossierCatFilter] = useState<string>('tous');
  const [dossiersLoading, setDossiersLoading] = useState(false);
  const [dossierSaving, setDossierSaving] = useState<string | null>(null);
  const [selectedDossier, setSelectedDossier] = useState<DossierEntry | null>(null);
  const [showRefusModal, setShowRefusModal] = useState(false);
  const [refusMotif, setRefusMotif] = useState('');

  // Validation automatique SIRET/RNA
  interface ValidationInfo { score: number; reasons: string[]; autoValidated: boolean }
  const [validationChecking, setValidationChecking] = useState<string | null>(null);
  const [validationCache, setValidationCache] = useState<Record<string, ValidationInfo>>({});

  // Utilisateurs
  const [entries, setEntries] = useState<ProfileEntry[]>([]);
  const [usersLoading, setUsersLoading] = useState(false);
  const [filter, setFilter] = useState<FilterType>('tous');
  const [search, setSearch] = useState('');
  const [selected, setSelected] = useState<ProfileEntry | null>(null);

  // Annonces en attente / suspectes / suspendues
  interface AnnonceAdmin { id: string; titre?: string; espece?: string; race?: string; nom_eleveur?: string; uid_eleveur?: string; created_at?: string; photos?: string[]; type_vente?: string; is_suspect?: boolean; suspect_reasons?: string[]; statut?: string; vues?: number; }
  const [annoncesEnAttente, setAnnoncesEnAttente] = useState<AnnonceAdmin[]>([]);
  const [avisContestesEnAttente, setAvisContestesEnAttente] = useState(0);
  const [annoncesSuspectes, setAnnoncesSuspectes] = useState<AnnonceAdmin[]>([]);
  const [annoncesSuspendues, setAnnoncesSuspendues] = useState<AnnonceAdmin[]>([]);
  const [annoncesLoading, setAnnoncesLoading] = useState(false);
  const [annoncesTab, setAnnoncesTab] = useState<'attente' | 'suspectes' | 'suspendues' | 'toutes'>('attente');

  // Lieux naturels en attente de validation
  interface NaturalPlaceAdmin {
    id: string; nom: string; categorie: string; adresse?: string | null; description?: string | null;
    lat: number | null; lng: number | null; photo_url?: string | null;
    submitted_by_uid?: string | null; created_at?: string | null; nom_soumetteur?: string;
  }
  const [naturalPlacesEnAttente, setNaturalPlacesEnAttente] = useState<NaturalPlaceAdmin[]>([]);
  const [naturalPlacesLoading, setNaturalPlacesLoading] = useState(false);
  const [naturalPlaceSaving, setNaturalPlaceSaving] = useState<string | null>(null);
  const [naturalPlacesSubTab, setNaturalPlacesSubTab] = useState<'lieux' | 'equipements' | 'photos' | 'cyano' | 'retraits' | 'tous'>('lieux');
  const [cyanoAVerifier, setCyanoAVerifier] = useState(0);
  const [retraitsNaturels, setRetraitsNaturels] = useState(0);

  interface PhotoSuggestionAdmin {
    id: string; place_id: string; photo_url: string;
    submitted_by_uid?: string | null; created_at?: string | null;
    nom_lieu?: string; nom_soumetteur?: string;
  }
  const [photoSuggestions, setPhotoSuggestions] = useState<PhotoSuggestionAdmin[]>([]);
  const [photoSuggestionsLoading, setPhotoSuggestionsLoading] = useState(false);
  const [photoSaving, setPhotoSaving] = useState<string | null>(null);

  interface AmenitySuggestionAdmin {
    id: string; place_id: string; field: string; value: boolean; photo_url: string;
    submitted_by_uid?: string | null; created_at?: string | null;
    nom_lieu?: string; nom_soumetteur?: string;
  }
  const [amenitySuggestions, setAmenitySuggestions] = useState<AmenitySuggestionAdmin[]>([]);
  const [amenitySuggestionsLoading, setAmenitySuggestionsLoading] = useState(false);
  const [amenitySaving, setAmenitySaving] = useState<string | null>(null);

  // Tarification
  interface PlanAdmin { id: string; profil_type: string; plan_code: string; label: string; prix_mensuel: number; prix_annuel: number; max_annonces: number; duree_annonce_jours: number; auto_publish: boolean; stripe_price_id_mensuel?: string; stripe_price_id_annuel?: string; actif: boolean; }
  interface ProduitAdmin { id: string; code: string; label: string; prix: number; duree_heures?: number; description?: string; stripe_price_id?: string; actif: boolean; }
  const [plans, setPlans] = useState<PlanAdmin[]>([]);
  const [produits, setProduits] = useState<ProduitAdmin[]>([]);
  const [tarifCatFilter, setTarifCatFilter] = useState<string>('tous');
  const [tarifLoading, setTarifLoading] = useState(false);
  const [editingPlan, setEditingPlan] = useState<PlanAdmin | null>(null);
  const [editingProduit, setEditingProduit] = useState<ProduitAdmin | null>(null);
  const [tarifSaving, setTarifSaving] = useState(false);
  const [selectedAnnonceAdmin, setSelectedAnnonceAdmin] = useState<AnnonceAdmin | null>(null);
  const [annonceSaving, setAnnonceSaving] = useState<string | null>(null);

  // Signalements conversations
  const [convReports, setConvReports] = useState<ConvReport[]>([]);
  const [convFilter, setConvFilter] = useState<'pending' | 'reviewed' | 'dismissed'>('pending');
  const [convLoading, setConvLoading] = useState(false);
  const [selectedConvReport, setSelectedConvReport] = useState<ConvReport | null>(null);
  const [convMessages, setConvMessages] = useState<ConvMessage[]>([]);
  const [convMessagesLoading, setConvMessagesLoading] = useState(false);
  const [convSaving, setConvSaving] = useState<string | null>(null);
  const [convCtx, setConvCtx] = useState<Record<string, ConvContexte>>({});
  // Utilisateurs : signalements validés par compte (filtre « Signalés »).
  const [nbSignalements, setNbSignalements] = useState<Record<string, number>>({});

  // ── Admin check ──────────────────────────────────────────────────────────────
  useEffect(() => {
    if (!user) { setIsAdmin(false); return; }
    getDoc(doc(db, 'users', user.uid)).then(snap => {
      setIsAdmin(snap.exists() && snap.data()?.isAdmin === true);
    });
  }, [user]);

  // ── Stats (RPC SECURITY DEFINER — bypasse les RLS) ───────────────────────────
  const loadStats = useCallback(async () => {
    const { data: rpc } = await supabase.rpc('get_admin_stats');
    const r = (rpc ?? {}) as Record<string, unknown>;
    setStats({
      utilisateurs:          Number(r['total_profils']               ?? 0),
      animaux:               Number(r['total_animaux']               ?? 0),
      annonces:              Number(r['total_annonces']              ?? 0),
      annoncesActives:       Number(r['annonces_actives']            ?? 0),
      signalementsEnAttente: Number(r['total_signalements_en_attente'] ?? 0),
      // Recalculé ci-dessous avec la règle de la liste des dossiers.
      profilsEnAttente:      Number(r['profils_en_attente']          ?? 0),
      particuliers:          Number(r['particuliers']                ?? 0),
      eleveurs:              Number(r['eleveurs']                    ?? 0),
      parEspece:             (r['par_espece'] as Record<string, number>) ?? {},
    });

    // Pastille « Dossiers » : même règle que la liste (profils pros non
    // validés et non refusés) — get_admin_stats compte par compte (users),
    // d'où un écart (ex. 4 affichés pour 3 dossiers).
    const { count: nbDossiers } = await supabase.from('user_profiles_complet')
      .select('id', { count: 'exact', head: true })
      .not('profile_type', 'is', null).neq('profile_type', 'particulier')
      .not('is_validate', 'is', true).not('statut_pro', 'eq', 'refuse');
    if (nbDossiers != null) setStats(prev => prev ? { ...prev, profilsEnAttente: nbDossiers } : prev);

    const { data: alertesData } = await supabase.from('signalements_alertes').select('*');
    setAlertes((alertesData ?? []) as SignalementAlerte[]);

    const { count: avisContestesCount } = await supabase
      .from('avis_pro_contests').select('id', { count: 'exact', head: true }).eq('statut', 'en_attente');
    setAvisContestesEnAttente(avisContestesCount ?? 0);
  }, []);

  // ── Signalements ─────────────────────────────────────────────────────────────
  const loadSignalements = useCallback(async (statut: SigFilter) => {
    setSigLoading(true);
    try {
      const { data } = await supabase
        .from('signalements').select('*')
        .eq('statut', statut)
        .order('created_at', { ascending: statut !== 'en_attente' });
      const liste = (data ?? []) as Signalement[];
      setSignalements(liste);
      if (liste.length) {
        try {
          const r = await apiFetch(`/api/admin/moderation?type=signalements_contexte&ids=${liste.map(s => s.id).join(',')}`);
          if (r.ok) setSigContexte(((await r.json()) as { items: Record<string, SigContexte> }).items ?? {});
        } catch { /* liens de base quand même */ }
      }
    } finally {
      setSigLoading(false);
    }
  }, []);

  async function handleSigAction(sig: Signalement, newStatut: 'traite' | 'rejete') {
    setSigSaving(true);
    try {
      await supabase.from('signalements').update({
        statut: newStatut,
        admin_note: adminNote.trim() || null,
        handled_at: new Date().toISOString(),
        handled_by: user?.uid,
      }).eq('id', sig.id);
      setSignalements(prev => prev.filter(s => s.id !== sig.id));
      if (stats) setStats(prev => prev ? { ...prev, signalementsEnAttente: Math.max(0, prev.signalementsEnAttente - 1) } : prev);
      setSelectedSig(null);
      setAdminNote('');
      // Rafraîchir les alertes
      const { data } = await supabase.from('signalements_alertes').select('*');
      setAlertes((data ?? []) as SignalementAlerte[]);
    } finally {
      setSigSaving(false);
    }
  }

  // ── Utilisateurs ─────────────────────────────────────────────────────────────
  const loadUsers = useCallback(async () => {
    setUsersLoading(true);
    apiFetch('/api/admin/moderation?type=comptes_signales')
      .then(r => r.ok ? r.json() : { counts: {} })
      .then((j: { counts?: Record<string, number> }) => setNbSignalements(j.counts ?? {}))
      .catch(() => { /* compteurs indisponibles */ });
    try {
      const snap = await getDocs(collection(db, 'users'));
      const fireMap: Record<string, FireUser> = {};
      snap.docs.forEach(d => { fireMap[d.id] = { uid: d.id, ...d.data() as object } as FireUser; });

      // is_premium/email n'ont pas d'équivalent fiable sur user_profiles — seuls
      // champs encore lus depuis users (comportement déjà établi ailleurs dans
      // l'admin : identité/abonnement reste sur users).
      const { data: usersMeta } = await supabase.from('users_complet').select('uid, email, is_premium');
      const usersMetaByUid = new Map((usersMeta ?? []).map(u => [u.uid, u]));

      const { data: profileRows } = await supabase.from('user_profiles_complet').select(
        'id, uid, is_main, profile_type, cat_pro, statut_pro, rayon_intervention, especes_acceptees, certifications, nom, firstname, lastname, profession_pro, avatar_url, profile_picture_url_pro, siret'
      ).not('profile_type', 'is', null);

      const allEntries: ProfileEntry[] = [];

      const mainRowByUid = new Map((profileRows ?? []).filter(r => r.is_main).map(r => [r.uid, r]));

      snap.docs.forEach(d => {
        const fire = fireMap[d.id];
        const meta = usersMetaByUid.get(d.id);
        const row = mainRowByUid.get(d.id);
        allEntries.push({
          uid: d.id, isSecondary: false, profileTableId: row?.id,
          firstName: fire.firstname ?? '', lastName: fire.lastname ?? '', email: fire.email ?? meta?.email ?? '',
          photoUrl: row?.profile_picture_url_pro ?? row?.avatar_url ?? fire.profilePictureUrl ?? '',
          catPro: proCategory(row ?? {}),
          statutPro: row?.statut_pro ?? 'actif',
          nameElevage: row?.nom ?? '',
          professionPro: row?.profession_pro ?? '',
          especesAcceptees: (row?.especes_acceptees as string[]) ?? [],
          certifications: (row?.certifications as { nom?: string; organisme?: string }[]) ?? [],
          rayonIntervention: row?.rayon_intervention,
          isAdmin: fire.isAdmin,
          // Le flag Firestore `isElevage` ne reflète que le profil actif au
          // dernier sync (un compte multi-profils — admin de test, pro qui a
          // aussi un profil éleveur — peut donc l'avoir à false alors qu'il a
          // bien un profil éleveur). La ligne Supabase `user_profiles` (row)
          // est la source de vérité, comme pour isAssociation ci-dessous.
          isElevage: row?.profile_type === 'eleveur',
          isAssociation: row?.profile_type === 'association',
          isPremium: meta?.is_premium ?? false,
          siret: row?.siret ?? '',
        });
      });

      // Comptes inscrits via le site web (Supabase uniquement, pas de doc Firestore)
      for (const [uid, row] of mainRowByUid) {
        if (fireMap[uid]) continue; // déjà ajouté ci-dessus
        const meta = usersMetaByUid.get(uid);
        allEntries.push({
          uid, isSecondary: false, profileTableId: row.id,
          firstName: (row.firstname as string) ?? '',
          lastName:  (row.lastname  as string) ?? '',
          email:     meta?.email ?? '',
          photoUrl:  row.profile_picture_url_pro ?? row.avatar_url ?? '',
          catPro:    proCategory(row),
          statutPro: row.statut_pro ?? 'actif',
          nameElevage:    row.nom ?? '',
          professionPro:  row.profession_pro ?? '',
          especesAcceptees: (row.especes_acceptees as string[]) ?? [],
          certifications:   (row.certifications as { nom?: string; organisme?: string }[]) ?? [],
          rayonIntervention: row.rayon_intervention as number | undefined,
          isAdmin:   false,
          isElevage: row.profile_type === 'eleveur',
          isAssociation: row.profile_type === 'association',
          isPremium: meta?.is_premium ?? false,
          siret:     row.siret ?? '',
        });
      }

      for (const row of (profileRows ?? [])) {
        if (row.is_main) continue; // déjà couvert ci-dessus
        const fire = fireMap[row.uid] ?? {};
        allEntries.push({
          uid: row.uid, isSecondary: true, profileTableId: row.id,
          firstName: (fire as FireUser).firstname ?? '', lastName: (fire as FireUser).lastname ?? '',
          email: (fire as FireUser).email ?? '', photoUrl: row.avatar_url ?? (fire as FireUser).profilePictureUrl ?? '',
          catPro: proCategory(row), statutPro: row.statut_pro ?? 'en_attente',
          nameElevage: row.nom ?? '', professionPro: row.profession_pro ?? '',
          especesAcceptees: (row.especes_acceptees as string[]) ?? [],
          certifications: (row.certifications as { nom?: string; organisme?: string }[]) ?? [],
          rayonIntervention: row.rayon_intervention,
          isElevage: row.profile_type === 'eleveur',
          isAssociation: row.profile_type === 'association',
        });
      }
      allEntries.sort((a, b) => {
        const aW = a.statutPro === 'en_attente' ? 0 : 1;
        const bW = b.statutPro === 'en_attente' ? 0 : 1;
        if (aW !== bW) return aW - bW;
        return `${a.firstName} ${a.lastName}`.localeCompare(`${b.firstName} ${b.lastName}`);
      });
      // Inscriptions non finalisées (e-mail jamais validé) : marquées, pas cachées
      // (purge automatique après 3 jours par purgerInscriptionsAbandonnees).
      try {
        const jeton = await auth.currentUser?.getIdToken();
        const r = await fetch('https://europe-west1-petsmatch-eb96d.cloudfunctions.net/inscriptionsNonValidees', {
          headers: { Authorization: `Bearer ${jeton ?? ''}` },
        });
        if (r.ok) {
          const nonValides = new Set(((await r.json()) as { uids?: string[] }).uids ?? []);
          allEntries.forEach(e => { if (nonValides.has(e.uid)) e.emailNonValide = true; });
        }
      } catch { /* liste affichée sans l'étiquette */ }
      setEntries(allEntries);
    } finally {
      setUsersLoading(false);
    }
  }, []);

  async function setStatut(entry: ProfileEntry, statut: string) {
    // Activer/Suspendre = statut du COMPTE, pas d'un profil isolé : ça doit
    // s'appliquer à tous les profils de l'uid, sinon un compte "bloqué"
    // reste utilisable via un autre de ses profils. Refuser/En attente
    // restent le workflow de validation PRO d'un profil précis (inchangé).
    const accountWide = statut === 'actif' || statut === 'suspendu';
    if (accountWide) {
      await supabase.from('user_profiles').update({ statut_pro: statut }).eq('uid', entry.uid);
      setEntries(prev => prev.map(e => e.uid === entry.uid ? { ...e, statutPro: statut } : e));
      if (selected?.uid === entry.uid) setSelected(prev => prev ? { ...prev, statutPro: statut } : null);
    } else if (entry.profileTableId) {
      await supabase.from('user_profiles').update({ statut_pro: statut }).eq('id', entry.profileTableId);
      setEntries(prev => prev.map(e => {
        if (e.profileTableId === entry.profileTableId && e.uid === entry.uid)
          return { ...e, statutPro: statut };
        return e;
      }));
      if (selected?.uid === entry.uid && selected?.profileTableId === entry.profileTableId)
        setSelected(prev => prev ? { ...prev, statutPro: statut } : null);
    }
    // Refresh stats via RPC
    const { data: rpc } = await supabase.rpc('get_admin_stats');
    const r = (rpc ?? {}) as Record<string, unknown>;
    setStats(prev => prev ? { ...prev, profilsEnAttente: Number(r['profils_en_attente'] ?? prev.profilsEnAttente) } : prev);
  }

  async function deleteEntry(entry: ProfileEntry) {
    if (entry.isSecondary && entry.profileTableId) {
      if (!confirm('Supprimer ce profil secondaire ?')) return;
      await supabase.from('user_profiles').delete().eq('id', entry.profileTableId);
      setEntries(prev => prev.filter(e => e.profileTableId !== entry.profileTableId));
      setSelected(null);
    } else if (await supprimerCompteUid(entry.uid)) {
      setEntries(prev => prev.filter(e => e.uid !== entry.uid));
      setSelected(null);
    }
  }

  /** Suppression définitive d'un compte (double confirmation) — true si supprimé. */
  async function supprimerCompteUid(uid: string): Promise<boolean> {
      if (!confirm('Supprimer ce compte définitivement ?')) return false;
      if (prompt('Tapez SUPPRIMER pour confirmer') !== 'SUPPRIMER') return false;
      try {
        // adminUid requis par l'edge function (sinon rejet immédiat) — et son
        // retour doit être vérifié : functions.invoke() ne lève pas d'exception
        // sur une réponse d'erreur, il fallait lire { error }/{ data.success }.
        // Sans ça, la suite s'exécutait quand même : le doc Firestore
        // disparaissait de l'admin (illusion de succès) alors que le compte
        // Firebase Auth + Supabase restait bien vivant.
        const { data, error } = await supabase.functions.invoke('delete-user', {
          body: { uid, adminUid: user!.uid },
        });
        if (error) {
          // FunctionsHttpError expose la Response brute dans `.context` — son
          // .message générique ("non-2xx status code") ne dit jamais POURQUOI ;
          // le vrai message est dans le corps JSON renvoyé par la function.
          let detail = error.message as string;
          try {
            const body = await (error as { context?: Response }).context?.json();
            if (body?.error) detail = body.error as string;
          } catch { /* corps non-JSON ou déjà consommé */ }
          throw new Error(detail);
        }
        if (!data?.success) throw new Error(data?.error ?? 'Échec de la suppression');
        await deleteDoc(doc(db, 'users', uid));
        setEntries(prev => prev.filter(e => e.uid !== uid));
        return true;
      } catch (e) { alert(`Erreur : ${e}`); return false; }
  }

  // ── Dossiers ─────────────────────────────────────────────────────────────────
  function mapProfileRows(rows: Record<string, unknown>[], fireMap: Record<string, FireUser>): DossierEntry[] {
    return rows.map((r) => {
      const fire = fireMap[r['uid'] as string] ?? {};
      const ptype = (r['profile_type'] as string) ?? '';
      const isMain = (r['is_main'] as boolean) ?? false;
      return {
        uid:            r['uid'] as string,
        profileTableId: r['id'] as string,
        firstname:      (fire as FireUser).firstname ?? (r['firstname'] as string) ?? '',
        lastname:       (fire as FireUser).lastname  ?? (r['lastname']  as string) ?? '',
        email:          (fire as FireUser).email     ?? (r['email']     as string) ?? '',
        emailContact:   ((r['email_contact'] as string) || '').trim() || null,
        tel:            ((r['phone_number'] as string) || (r['phone'] as string) || (fire as FireUser).phone_number || '').trim() || null,
        siret:          (r['siret'] as string) ?? null,
        kbisUrl:        (r['kbis_url'] as string) ?? null,
        acacedDocUrl:   (r['acaced_doc_url'] as string) ?? null,
        // Association : statuts + arrêté préfectoral (dépôt depuis le profil).
        statutsUrl:     (r['statuts_url'] as string) ?? null,
        arretePrefUrl:  (r['arrete_prefectoral_url'] as string) ?? null,
        // N° ACACED : colonne du profil, sinon certifications (association).
        acaced:         (r['acaced'] as string) || (r['acaced_numero'] as string) || acacedCert(r)?.numero || null,
        acacedDateObtention: (r['acaced_date_obtention'] as string) || acacedCert(r)?.date_obtention || null,
        acacedDateRenewal:   (r['acaced_date_renewal'] as string) || acacedCert(r)?.date_renouvellement || null,
        acacedActuUrl:  (r['acaced_actualisation_url'] as string) ?? null,
        diplomeUrl:     (r['diplome_url'] as string) ?? null,
        catPro:         (r['cat_pro'] as string) ?? ptype ?? null,
        professionPro:  (r['profession_pro'] as string) ?? null,
        certifications: (r['certifications'] as DossierEntry['certifications']) ?? null,
        isElevage:      ptype === 'eleveur',
        isPro:          ptype !== 'particulier',
        nameElevage:    (r['nom'] as string) ?? null,
        createdAt:      (r['created_at'] as string) ?? null,
        rejectionReason:(r['rejection_reason'] as string) ?? null,
        isSecondary:    !isMain,
      };
    });
  }

  const loadDossiers = useCallback(async () => {
    setDossiersLoading(true);
    try {
      const dossierCols = 'id, uid, is_main, profile_type, cat_pro, profession_pro, certifications, nom, siret, rna, firstname, lastname, email_contact, phone_number, phone, kbis_url, acaced_doc_url, acaced_actualisation_url, diplome_url, statuts_url, arrete_prefectoral_url, acaced, acaced_numero, acaced_date_obtention, acaced_date_renewal, rejection_reason, created_at, is_validate, statut_pro';
      const [
        { data: pending, error: err1 },
        { data: refused, error: err2 },
      ] = await Promise.all([
        supabase
          .from('user_profiles_complet')
          .select(dossierCols)
          .not('profile_type', 'is', null)
          .neq('profile_type', 'particulier')
          .not('is_validate', 'is', true)
          .not('statut_pro', 'eq', 'refuse')
          .order('created_at', { ascending: true }),
        supabase
          .from('user_profiles_complet')
          .select(dossierCols)
          .not('profile_type', 'is', null)
          .neq('profile_type', 'particulier')
          .eq('statut_pro', 'refuse')
          .order('created_at', { ascending: false }),
      ]);

      if (err1) console.error('[dossiers] user_profiles pending:', err1.message);
      if (err2) console.error('[dossiers] user_profiles refused:', err2.message);

      const snap = await getDocs(collection(db, 'users'));
      const fireMap: Record<string, FireUser> = {};
      snap.docs.forEach(d => { fireMap[d.id] = { uid: d.id, ...d.data() as object } as FireUser; });

      setDossiers(mapProfileRows((pending ?? []) as Record<string, unknown>[], fireMap));
      setRefusedDossiers(mapProfileRows((refused ?? []) as Record<string, unknown>[], fireMap));
    } finally {
      setDossiersLoading(false);
    }
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  async function approveDossier(d: DossierEntry) {
    const saveKey = d.profileTableId ?? d.uid;
    setDossierSaving(saveKey);
    try {
      if (d.profileTableId) {
        await supabase.from('user_profiles').update({ statut_pro: 'actif', is_validate: true, rejection_reason: null }).eq('id', d.profileTableId);
      }
      if (!d.isSecondary) {
        // Vérification de compte (Firestore) — liée au profil principal uniquement.
        await updateDoc(doc(db, 'users', d.uid), { isValidate: true, verificationStatus: 'approved' });
      }
      const profileType = d.isElevage ? 'eleveur' : (d.catPro ?? '');
      await notifyProfileValidated(d.uid, profileType);
      if (d.email) {
        apiFetch('/api/admin/profil-notify-email', {
          method: 'POST', headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ email: d.email, firstname: d.firstname, approved: true }),
        }).catch(() => {});
      }
      setDossiers(prev => prev.filter(x =>
        x.profileTableId !== d.profileTableId
      ));
      setStats(prev => prev ? { ...prev, profilsEnAttente: Math.max(0, prev.profilsEnAttente - 1) } : prev);
      setSelectedDossier(null);
    } finally {
      setDossierSaving(null);
    }
  }

  async function refuseDossier(d: DossierEntry, motif: string) {
    const saveKey = d.profileTableId ?? d.uid;
    setDossierSaving(saveKey);
    try {
      if (d.profileTableId) {
        await supabase.from('user_profiles').update({
          statut_pro: 'refuse', is_validate: false, rejection_reason: motif.trim() || null,
        }).eq('id', d.profileTableId);
      }
      if (!d.isSecondary) {
        await updateDoc(doc(db, 'users', d.uid), { isValidate: false, verificationStatus: 'rejected' });
      }
      const profileType = d.isElevage ? 'eleveur' : (d.catPro ?? '');
      const LABELS: Record<string, string> = {
        eleveur: 'Éleveur', association: 'Association', veterinaire: 'Vétérinaire',
        sante: 'Santé animale', education: 'Éducation', garde: 'Garde',
        pension: 'Pension', toilettage: 'Toilettage', photographe: 'Photographe',
        marechal_ferrant: 'Maréchal-ferrant',
      };
      await sendNotification({
        uid: d.uid,
        type: 'profil_refuse',
        title: 'Profil non approuvé',
        body: motif.trim()
          ? `Votre profil ${LABELS[profileType] ?? profileType} n'a pas été approuvé. Motif : ${motif.trim()}`
          : `Votre profil ${LABELS[profileType] ?? profileType} n'a pas été approuvé. Contactez le support pour plus d'informations.`,
        profileType,
      });
      if (d.email) {
        apiFetch('/api/admin/profil-notify-email', {
          method: 'POST', headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ email: d.email, firstname: d.firstname, approved: false, reason: motif.trim() }),
        }).catch(() => {});
      }
      setDossiers(prev => prev.filter(x =>
        x.profileTableId !== d.profileTableId
      ));
      setStats(prev => prev ? { ...prev, profilsEnAttente: Math.max(0, prev.profilsEnAttente - 1) } : prev);
      setSelectedDossier(null);
      setShowRefusModal(false);
      setRefusMotif('');
    } finally {
      setDossierSaving(null);
    }
  }

  // Clé du cache de vérification — LA MÊME à l'écriture et à la lecture
  // (avant : écrit sous profileTableId, lu sous uid pour un profil principal
  // → résultat jamais affiché, « rien ne se passe »).
  const validationKey = (d: DossierEntry) => d.profileTableId ?? d.uid;

  async function runAutoValidate(d: DossierEntry) {
    const key = validationKey(d);
    setValidationChecking(key);
    try {
      const res = await apiFetch('/api/admin/validate-profile', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          // Un compte peut avoir plusieurs profils user_profiles (éleveur, pension,
          // éducateur…) — sans profileId, l'API renvoyait le premier profil trouvé
          // pour ce uid (ex : SIRET de l'élevage) au lieu du profil réellement testé.
          ...(d.profileTableId ? { profileId: d.profileTableId } : { uid: d.uid }),
          adminUid: user?.uid,
        }),
      });
      const json = await res.json() as { error?: string; results?: { profileId: string; score: number; reasons: string[]; autoValidated: boolean; skipped?: boolean; reason?: string }[] };
      if (!res.ok || json.error) {
        alert(`Vérification automatique impossible : ${json.error ?? res.status}`);
        return;
      }
      const result = json.results?.[0];
      if (!result) { alert('Vérification automatique : aucun résultat renvoyé.'); return; }
      if (result.skipped) { alert(`Vérification automatique non applicable (${result.reason ?? 'profil ignoré'}).`); return; }
      if (result && !result.skipped) {
        setValidationCache(prev => ({ ...prev, [key]: { score: result.score, reasons: result.reasons, autoValidated: result.autoValidated } }));
        if (result.autoValidated) {
          // Retirer du dossier en attente
          setDossiers(prev => prev.filter(x =>
            x.profileTableId !== d.profileTableId
          ));
          setStats(prev => prev ? { ...prev, profilsEnAttente: Math.max(0, prev.profilsEnAttente - 1) } : prev);
          if (selectedDossier?.uid === d.uid) setSelectedDossier(null);
        }
      }
    } catch {
      alert('Erreur lors de la vérification automatique');
    } finally {
      setValidationChecking(null);
    }
  }

  async function reconsiderDossier(d: DossierEntry) {
    const saveKey = d.profileTableId ?? d.uid;
    setDossierSaving(saveKey);
    try {
      if (d.profileTableId) {
        await supabase.from('user_profiles').update({
          statut_pro: 'en_attente', rejection_reason: null,
        }).eq('id', d.profileTableId);
      }
      if (!d.isSecondary) {
        await updateDoc(doc(db, 'users', d.uid), { verificationStatus: 'pending' });
      }
      setRefusedDossiers(prev => prev.filter(x => x.profileTableId !== d.profileTableId));
      setStats(prev => prev ? { ...prev, profilsEnAttente: prev.profilsEnAttente + 1 } : prev);
      setSelectedDossier(null);
    } finally {
      setDossierSaving(null);
    }
  }

  // ── Annonces en attente ──────────────────────────────────────────────────────
  const loadAnnoncesEnAttente = useCallback(async () => {
    setAnnoncesLoading(true);
    try {
      const { data } = await supabase
        .from('annonces')
        .select('id, titre, espece, race, uid_eleveur, created_at, photos, type_vente')
        .eq('statut', 'en_attente')
        .order('created_at', { ascending: true });
      const rows = (data ?? []) as Record<string, unknown>[];
      const uids = [...new Set(rows.map(a => a['uid_eleveur']).filter(Boolean))] as string[];
      const nameMap: Record<string, string> = {};
      if (uids.length > 0) {
        const snap = await getDocs(collection(db, 'users'));
        snap.docs.forEach(d => {
          const fd = d.data() as Record<string, unknown>;
          const rawName = (fd['nameElevage'] as string | undefined) ?? `${fd['firstname'] ?? ''} ${fd['lastname'] ?? ''}`.trim();
          nameMap[d.id] = rawName || d.id;
        });
      }
      setAnnoncesEnAttente(rows.map(a => ({
        id: a['id'] as string,
        titre: a['titre'] as string | undefined,
        espece: a['espece'] as string | undefined,
        race: a['race'] as string | undefined,
        uid_eleveur: a['uid_eleveur'] as string | undefined,
        nom_eleveur: a['uid_eleveur'] ? (nameMap[a['uid_eleveur'] as string] ?? a['uid_eleveur'] as string) : undefined,
        created_at: a['created_at'] as string | undefined,
        photos: a['photos'] as string[] | undefined,
        type_vente: a['type_vente'] as string | undefined,
      })));
    } finally {
      setAnnoncesLoading(false);
    }
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  async function approveAnnonce(id: string) {
    setAnnonceSaving(id);
    try {
      const res = await apiFetch('/api/admin/annonces', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ uid: user!.uid, annonce_id: id, action: 'approve' }),
      });
      if (res.ok) {
        setAnnoncesEnAttente(prev => prev.filter(a => a.id !== id));
        setSelectedAnnonceAdmin(null);
      }
    } finally { setAnnonceSaving(null); }
  }

  async function rejectAnnonce(id: string) {
    setAnnonceSaving(id);
    try {
      const res = await apiFetch('/api/admin/annonces', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ uid: user!.uid, annonce_id: id, action: 'reject' }),
      });
      if (res.ok) {
        setAnnoncesEnAttente(prev => prev.filter(a => a.id !== id));
        setSelectedAnnonceAdmin(null);
      }
    } finally { setAnnonceSaving(null); }
  }

  const loadAnnoncesSuspectes = useCallback(async () => {
    setAnnoncesLoading(true);
    try {
      const res = await apiFetch('/api/admin/annonces?type=suspectes');
      const { annonces } = await res.json() as { annonces: AnnonceAdmin[] };
      setAnnoncesSuspectes(annonces ?? []);
    } finally { setAnnoncesLoading(false); }
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  const loadAnnoncesSuspendues = useCallback(async () => {
    setAnnoncesLoading(true);
    try {
      const res = await apiFetch('/api/admin/annonces?type=suspendues');
      const { annonces } = await res.json() as { annonces: AnnonceAdmin[] };
      setAnnoncesSuspendues(annonces ?? []);
    } finally { setAnnoncesLoading(false); }
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  async function suspendAnnonce(id: string) {
    setAnnonceSaving(id);
    try {
      const res = await apiFetch('/api/admin/annonces', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ uid: user!.uid, annonce_id: id, action: 'suspend' }),
      });
      if (res.ok) setAnnoncesSuspectes(prev => prev.filter(a => a.id !== id));
    } finally { setAnnonceSaving(null); }
  }

  async function restoreAnnonce(id: string) {
    setAnnonceSaving(id);
    try {
      const res = await apiFetch('/api/admin/annonces', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ uid: user!.uid, annonce_id: id, action: 'restore' }),
      });
      if (res.ok) setAnnoncesSuspendues(prev => prev.filter(a => a.id !== id));
    } finally { setAnnonceSaving(null); }
  }

  // ── Lieux naturels ────────────────────────────────────────────────────────────
  const loadNaturalPlacesEnAttente = useCallback(async () => {
    setNaturalPlacesLoading(true);
    try {
      const { data } = await supabase
        .from('natural_places')
        .select('id, nom, categorie, adresse, description, lat, lng, photo_url, submitted_by_uid, created_at')
        .eq('statut', 'en_attente')
        .order('created_at', { ascending: true });
      const rows = (data ?? []) as NaturalPlaceAdmin[];
      const uids = [...new Set(rows.map(r => r.submitted_by_uid).filter(Boolean))] as string[];
      const nameMap: Record<string, string> = {};
      if (uids.length > 0) {
        const snap = await getDocs(collection(db, 'users'));
        snap.docs.forEach(d => {
          const fd = d.data() as Record<string, unknown>;
          const rawName = `${fd['firstname'] ?? ''} ${fd['lastname'] ?? ''}`.trim();
          nameMap[d.id] = rawName || d.id;
        });
      }
      setNaturalPlacesEnAttente(rows.map(r => ({
        ...r,
        nom_soumetteur: r.submitted_by_uid ? (nameMap[r.submitted_by_uid] ?? r.submitted_by_uid) : '—',
      })));
    } finally {
      setNaturalPlacesLoading(false);
    }
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  async function approveNaturalPlace(place: NaturalPlaceAdmin) {
    setNaturalPlaceSaving(place.id);
    try {
      const { error } = await supabase.from('natural_places').update({ statut: 'valide' }).eq('id', place.id);
      if (!error) {
        setNaturalPlacesEnAttente(prev => prev.filter(p => p.id !== place.id));
        if (place.submitted_by_uid) {
          await sendNotification({
            uid: place.submitted_by_uid,
            type: 'lieu_naturel_valide',
            title: 'Lieu validé !',
            body: `Ton lieu "${place.nom}" a été validé et est maintenant visible par tous.`,
            data: { lieuId: place.id },
          });
        }
      }
    } finally { setNaturalPlaceSaving(null); }
  }

  async function rejectNaturalPlace(place: NaturalPlaceAdmin) {
    const motif = window.prompt('Raison du refus (optionnel) :', '') ?? '';
    setNaturalPlaceSaving(place.id);
    try {
      const { error } = await supabase.from('natural_places')
        .update({ statut: 'refuse', rejection_reason: motif || null }).eq('id', place.id);
      if (!error) {
        setNaturalPlacesEnAttente(prev => prev.filter(p => p.id !== place.id));
        if (place.submitted_by_uid) {
          await sendNotification({
            uid: place.submitted_by_uid,
            type: 'lieu_naturel_refuse',
            title: 'Lieu non validé',
            body: `Ton lieu "${place.nom}" n'a pas été validé.${motif ? ` Raison : ${motif}` : ''}`,
            data: { lieuId: place.id },
          });
        }
      }
    } finally { setNaturalPlaceSaving(null); }
  }

  const AMENITY_LABELS: Record<string, string> = {
    has_eau: '💧 Eau potable', has_parking: '🅿️ Parking', has_fontaine: '⛲ Fontaine',
    has_poubelle: '🗑️ Poubelles', parcours_ombre: '🌳 Parcours ombragé', baignade_possible: '🏊 Baignade',
  };

  const loadAmenitySuggestions = useCallback(async () => {
    setAmenitySuggestionsLoading(true);
    try {
      const { data } = await supabase
        .from('natural_place_amenity_suggestions')
        .select('id, place_id, field, value, photo_url, submitted_by_uid, created_at')
        .eq('statut', 'en_attente')
        .order('created_at', { ascending: true });
      const rows = (data ?? []) as AmenitySuggestionAdmin[];

      const placeIds = [...new Set(rows.map(r => r.place_id))];
      const placeNames: Record<string, string> = {};
      if (placeIds.length > 0) {
        const { data: places } = await supabase.from('natural_places').select('id, nom').in('id', placeIds);
        (places ?? []).forEach((p: { id: string; nom: string }) => { placeNames[p.id] = p.nom; });
      }

      const uids = [...new Set(rows.map(r => r.submitted_by_uid).filter(Boolean))] as string[];
      const nameMap: Record<string, string> = {};
      if (uids.length > 0) {
        const snap = await getDocs(collection(db, 'users'));
        snap.docs.forEach(d => {
          const fd = d.data() as Record<string, unknown>;
          const rawName = `${fd['firstname'] ?? ''} ${fd['lastname'] ?? ''}`.trim();
          nameMap[d.id] = rawName || d.id;
        });
      }

      setAmenitySuggestions(rows.map(r => ({
        ...r,
        nom_lieu: placeNames[r.place_id] ?? '—',
        nom_soumetteur: r.submitted_by_uid ? (nameMap[r.submitted_by_uid] ?? r.submitted_by_uid) : '—',
      })));
    } finally {
      setAmenitySuggestionsLoading(false);
    }
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  async function approveAmenitySuggestion(s: AmenitySuggestionAdmin) {
    setAmenitySaving(s.id);
    try {
      const { error: e1 } = await supabase.from('natural_places').update({ [s.field]: s.value }).eq('id', s.place_id);
      const { error: e2 } = await supabase.from('natural_place_amenity_suggestions').update({ statut: 'valide' }).eq('id', s.id);
      if (!e1 && !e2) {
        setAmenitySuggestions(prev => prev.filter(x => x.id !== s.id));
        if (s.submitted_by_uid) {
          await sendNotification({
            uid: s.submitted_by_uid,
            type: 'amenity_valide',
            title: 'Signalement validé !',
            body: `Ton signalement "${AMENITY_LABELS[s.field] ?? s.field}" pour "${s.nom_lieu}" a été validé.`,
            data: { lieuId: s.place_id },
          });
        }
      }
    } finally { setAmenitySaving(null); }
  }

  async function rejectAmenitySuggestion(s: AmenitySuggestionAdmin) {
    const motif = window.prompt('Raison du refus (optionnel) :', '') ?? '';
    setAmenitySaving(s.id);
    try {
      const { error } = await supabase.from('natural_place_amenity_suggestions')
        .update({ statut: 'refuse', rejection_reason: motif || null }).eq('id', s.id);
      if (!error) {
        setAmenitySuggestions(prev => prev.filter(x => x.id !== s.id));
        if (s.submitted_by_uid) {
          await sendNotification({
            uid: s.submitted_by_uid,
            type: 'amenity_refuse',
            title: 'Signalement non validé',
            body: `Ton signalement "${AMENITY_LABELS[s.field] ?? s.field}" pour "${s.nom_lieu}" n'a pas été validé.${motif ? ` Raison : ${motif}` : ''}`,
            data: { lieuId: s.place_id },
          });
        }
      }
    } finally { setAmenitySaving(null); }
  }

  const loadPhotoSuggestions = useCallback(async () => {
    setPhotoSuggestionsLoading(true);
    try {
      const { data } = await supabase
        .from('natural_place_photo_suggestions')
        .select('id, place_id, photo_url, submitted_by_uid, created_at')
        .eq('statut', 'en_attente')
        .order('created_at', { ascending: true });
      const rows = (data ?? []) as PhotoSuggestionAdmin[];

      const placeIds = [...new Set(rows.map(r => r.place_id))];
      const placeNames: Record<string, string> = {};
      if (placeIds.length > 0) {
        const { data: places } = await supabase.from('natural_places').select('id, nom').in('id', placeIds);
        (places ?? []).forEach((p: { id: string; nom: string }) => { placeNames[p.id] = p.nom; });
      }

      const uids = [...new Set(rows.map(r => r.submitted_by_uid).filter(Boolean))] as string[];
      const nameMap: Record<string, string> = {};
      if (uids.length > 0) {
        const snap = await getDocs(collection(db, 'users'));
        snap.docs.forEach(d => {
          const fd = d.data() as Record<string, unknown>;
          const rawName = `${fd['firstname'] ?? ''} ${fd['lastname'] ?? ''}`.trim();
          nameMap[d.id] = rawName || d.id;
        });
      }

      setPhotoSuggestions(rows.map(r => ({
        ...r,
        nom_lieu: placeNames[r.place_id] ?? '—',
        nom_soumetteur: r.submitted_by_uid ? (nameMap[r.submitted_by_uid] ?? r.submitted_by_uid) : '—',
      })));
    } finally {
      setPhotoSuggestionsLoading(false);
    }
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  async function approvePhotoSuggestion(s: PhotoSuggestionAdmin) {
    setPhotoSaving(s.id);
    try {
      const { data: place } = await supabase.from('natural_places')
        .select('photos, photo_url').eq('id', s.place_id).single();
      const nextPhotos = [...((place?.photos as string[] | null) ?? []), s.photo_url];
      const { error: e1 } = await supabase.from('natural_places').update({
        photos: nextPhotos,
        ...(place?.photo_url ? {} : { photo_url: s.photo_url }),
      }).eq('id', s.place_id);
      const { error: e2 } = await supabase.from('natural_place_photo_suggestions').update({ statut: 'valide' }).eq('id', s.id);
      if (!e1 && !e2) {
        setPhotoSuggestions(prev => prev.filter(x => x.id !== s.id));
        if (s.submitted_by_uid) {
          await sendNotification({
            uid: s.submitted_by_uid,
            type: 'photo_lieu_validee',
            title: 'Photo validée !',
            body: `Ta photo de "${s.nom_lieu}" a été validée et est maintenant visible par tous.`,
            data: { lieuId: s.place_id },
          });
        }
      }
    } finally { setPhotoSaving(null); }
  }

  async function rejectPhotoSuggestion(s: PhotoSuggestionAdmin) {
    const motif = window.prompt('Raison du refus (optionnel) :', '') ?? '';
    setPhotoSaving(s.id);
    try {
      const { error } = await supabase.from('natural_place_photo_suggestions')
        .update({ statut: 'refuse', rejection_reason: motif || null }).eq('id', s.id);
      if (!error) {
        setPhotoSuggestions(prev => prev.filter(x => x.id !== s.id));
        if (s.submitted_by_uid) {
          await sendNotification({
            uid: s.submitted_by_uid,
            type: 'photo_lieu_refusee',
            title: 'Photo non validée',
            body: `Ta photo de "${s.nom_lieu}" n'a pas été validée.${motif ? ` Raison : ${motif}` : ''}`,
            data: { lieuId: s.place_id },
          });
        }
      }
    } finally { setPhotoSaving(null); }
  }

  // ── Tarification ─────────────────────────────────────────────────────────────
  const loadTarification = useCallback(async () => {
    setTarifLoading(true);
    try {
      const [{ data: plansData }, { data: produitsData }] = await Promise.all([
        supabase.from('plans_tarifaires').select('*').order('profil_type').order('prix_mensuel'),
        supabase.from('produits_ponctuels').select('*').order('prix'),
      ]);
      setPlans((plansData ?? []) as PlanAdmin[]);
      setProduits((produitsData ?? []) as ProduitAdmin[]);
    } finally {
      setTarifLoading(false);
    }
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  async function savePlan(plan: PlanAdmin) {
    setTarifSaving(true);
    try {
      const res = await apiFetch('/api/admin/tarification', {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          uid: user!.uid,
          type: 'plan',
          id: plan.id,
          data: {
            label: plan.label,
            prix_mensuel: plan.prix_mensuel,
            prix_annuel: plan.prix_annuel,
            max_annonces: plan.max_annonces,
            duree_annonce_jours: plan.duree_annonce_jours,
            auto_publish: plan.auto_publish,
            stripe_price_id_mensuel: plan.stripe_price_id_mensuel || null,
            stripe_price_id_annuel: plan.stripe_price_id_annuel || null,
            actif: plan.actif,
          },
        }),
      });
      const json = await res.json().catch(() => ({}));
      if (res.ok) {
        // Ne PAS ré-écrire localement avec `plan` : si un price ID Stripe a été
        // créé automatiquement côté serveur (getOrCreatePlanProduct), la valeur
        // saisie par l'admin ne le contient pas encore — sans ce rechargement,
        // le nouveau price ID reste invisible tant qu'on ne clique pas sur
        // « Rafraîchir » (le plan a pourtant bien été sauvegardé).
        await loadTarification();
        setEditingPlan(null);
      } else {
        alert(`Erreur lors de l'enregistrement : ${json.error ?? res.statusText}`);
      }
    } catch (err) {
      alert(`Erreur réseau : ${err instanceof Error ? err.message : String(err)}`);
    } finally { setTarifSaving(false); }
  }

  const loadConvReports = useCallback(async (status: string) => {
    setConvLoading(true);
    try {
      const { data } = await supabase.from('conversation_reports')
        .select('*').eq('status', status).order('created_at', { ascending: false });
      const liste = (data ?? []) as ConvReport[];
      setConvReports(liste);
      if (liste.length) {
        const r = await apiFetch(`/api/admin/moderation?type=conv_reports_contexte&ids=${liste.map(x => x.id).join(',')}`);
        const j = await r.json().catch(() => ({})) as { items?: Record<string, ConvContexte> };
        setConvCtx(prev => ({ ...prev, ...(j.items ?? {}) }));
      }
    } finally { setConvLoading(false); }
  }, []);

  async function loadConvMessages(convId: string) {
    setConvMessagesLoading(true);
    setConvMessages([]);
    try {
      const { data } = await supabase.from('messages')
        .select('id, sender_id, text, msg_type, created_at, image_url')
        .eq('conversation_id', convId)
        .order('created_at', { ascending: true });
      setConvMessages((data ?? []) as ConvMessage[]);
    } finally { setConvMessagesLoading(false); }
  }

  async function handleConvReportAction(report: ConvReport, newStatus: 'reviewed' | 'dismissed') {
    setConvSaving(report.id);
    try {
      const r = await apiFetch('/api/admin/moderation', {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ action: 'conv_report_sanction', id: report.id, sanction: 'aucune', statut: newStatus }),
      });
      if (!r.ok) { alert(((await r.json().catch(() => ({}))) as { error?: string }).error ?? 'Action impossible.'); return; }
      setConvReports(prev => prev.filter(r => r.id !== report.id));
      if (selectedConvReport?.id === report.id) { setSelectedConvReport(null); setConvMessages([]); }
    } finally { setConvSaving(null); }
  }

  async function saveProduit(produit: ProduitAdmin) {
    setTarifSaving(true);
    try {
      const res = await apiFetch('/api/admin/tarification', {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          uid: user!.uid,
          type: 'produit',
          id: produit.id,
          data: {
            label: produit.label,
            prix: produit.prix,
            duree_heures: produit.duree_heures ?? null,
            description: produit.description ?? null,
            stripe_price_id: produit.stripe_price_id || null,
            actif: produit.actif,
          },
        }),
      });
      const json = await res.json().catch(() => ({}));
      if (res.ok) {
        // Rechargement : le price ID peut avoir été créé côté serveur.
        await loadTarification();
        setEditingProduit(null);
      } else {
        alert(`Erreur lors de l'enregistrement : ${json.error ?? res.statusText}`);
      }
    } catch (err) {
      alert(`Erreur réseau : ${err instanceof Error ? err.message : String(err)}`);
    } finally { setTarifSaving(false); }
  }

  // ── Chargement par onglet ────────────────────────────────────────────────────
  useEffect(() => {
    if (!isAdmin) return;
    if (tab === 'dashboard') loadStats();
    if (tab === 'signalements') loadSignalements(sigFilter);
    if (tab === 'dossiers' && dossiers.length === 0 && refusedDossiers.length === 0) loadDossiers();
    if ((tab === 'utilisateurs' || tab === 'comptes') && entries.length === 0) loadUsers();
    if (tab === 'annonces') { loadAnnoncesEnAttente(); loadAnnoncesSuspectes(); loadAnnoncesSuspendues(); }
    if (tab === 'lieux_naturels') { loadNaturalPlacesEnAttente(); loadAmenitySuggestions(); loadPhotoSuggestions(); }
    if (tab === 'tarification') loadTarification();
    if (tab === 'signalements_conv') loadConvReports(convFilter);
  }, [isAdmin, tab]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    if (isAdmin && tab === 'signalements') loadSignalements(sigFilter);
  }, [sigFilter]); // eslint-disable-line react-hooks/exhaustive-deps

  // ── Filtres utilisateurs ─────────────────────────────────────────────────────
  // 'tous' / 'en_attente' / 'admin' restent des filtres transverses ; toute
  // autre valeur de `filter` est une catégorie (éleveur, association,
  // particulier, ou un métier pro) comparée à entryCategory(e) — les profils
  // secondaires ET les admins ne sont plus isolés à part : un admin qui a
  // aussi un profil éleveur apparaît sous « Éleveur », juste avec son badge
  // « Admin » sur la carte (sinon un admin-éleveur comme un fondateur de
  // test disparaissait de tous les filtres par métier).
  const filtered = entries.filter(e => {
    if (filter === 'admin') return !!e.isAdmin;
    if (filter === 'signales' && !nbSignalements[e.uid]) return false;
    if (filter === 'en_attente' && e.statutPro !== 'en_attente') return false;
    if (filter !== 'tous' && filter !== 'en_attente' && filter !== 'signales' && entryCategory(e) !== filter) return false;
    if (search) {
      const q = search.toLowerCase();
      const name = `${e.firstName} ${e.lastName}`.toLowerCase();
      if (!name.includes(q) && !e.email.toLowerCase().includes(q) && !e.nameElevage.toLowerCase().includes(q)) return false;
    }
    return true;
  });

  // ── Comptes : un compte = un uid, dédupliqué depuis `entries` (qui liste
  // un item par PROFIL — principal + secondaires). Le profil principal sert
  // de représentant pour l'affichage/les filtres ; `profileCount` retrace
  // combien de profils sont rattachés à ce compte.
  const accounts: (ProfileEntry & { profileCount: number })[] = (() => {
    const byUid = new Map<string, ProfileEntry & { profileCount: number }>();
    for (const e of entries) {
      const existing = byUid.get(e.uid);
      if (!existing) {
        byUid.set(e.uid, { ...e, profileCount: 1 });
      } else {
        existing.profileCount += 1;
        if (existing.isSecondary && !e.isSecondary) {
          byUid.set(e.uid, { ...e, profileCount: existing.profileCount });
        }
      }
    }
    return Array.from(byUid.values());
  })();
  const filteredAccounts = accounts.filter(e => {
    if (filter === 'admin') return !!e.isAdmin;
    if (filter === 'signales' && !nbSignalements[e.uid]) return false;
    if (filter === 'en_attente' && e.statutPro !== 'en_attente') return false;
    if (filter !== 'tous' && filter !== 'en_attente' && filter !== 'signales' && entryCategory(e) !== filter) return false;
    if (search) {
      const q = search.toLowerCase();
      const name = `${e.firstName} ${e.lastName}`.toLowerCase();
      if (!name.includes(q) && !e.email.toLowerCase().includes(q) && !e.nameElevage.toLowerCase().includes(q)) return false;
    }
    return true;
  });

  // ── Auth guard ───────────────────────────────────────────────────────────────
  if (authLoading || isAdmin === null)
    return <div className="flex items-center justify-center h-screen text-gray-500">Chargement…</div>;
  if (!user || isAdmin === false)
    return (
      <div className="flex flex-col items-center justify-center h-screen gap-4">
        <span className="text-4xl">🔒</span>
        <p className="text-gray-600 font-medium">Accès réservé aux administrateurs.</p>
      </div>
    );

  // ── Render ───────────────────────────────────────────────────────────────────
  return (
    <div className="min-h-screen bg-[#F4F6F8] flex flex-col">

      {/* Header */}
      <header className="bg-[#0C5C6C] text-white px-6 py-3 flex items-center gap-4 shadow-md flex-shrink-0">
        <span className="text-lg font-bold" style={{ fontFamily: 'Galey, sans-serif' }}>
          🛡️ Administration PetsMatch
        </span>
        <span className="ml-auto text-sm opacity-70">{user.email}</span>
      </header>

      {/* Menu — groupé en catégories (trop d'onglets à plat pour s'y retrouver) */}
      {(() => {
        const TAB_META: Record<AdminTab, { label: string; icon: string; badge?: number }> = {
          dashboard:          { label: 'Dashboard',        icon: '📊' },
          signalements:       { label: 'Signalements',     icon: '🚨', badge: stats?.signalementsEnAttente },
          signalements_conv:  { label: 'Conv. signalées',  icon: '💬' },
          avis_contestes:     { label: 'Avis contestés',   icon: '🚩', badge: avisContestesEnAttente || undefined },
          dossiers:           { label: 'Dossiers',         icon: '📂', badge: stats?.profilsEnAttente },
          comptes:            { label: 'Comptes',          icon: '👥' },
          utilisateurs:       { label: 'Profils',          icon: '🪪' },
          animaux:            { label: 'Animaux',          icon: '🐾' },
          aliments:           { label: 'Aliments',         icon: '🥣' },
          annonces:           { label: 'Annonces',         icon: '📋', badge: annoncesEnAttente.length || undefined },
          lieux_naturels:     { label: 'Lieux naturels',   icon: '🌲', badge: (naturalPlacesEnAttente.length + amenitySuggestions.length + photoSuggestions.length) || undefined },
          consommation:       { label: 'Consommation',     icon: '📈' },
          stockage:           { label: 'Stockage',         icon: '💾' },
          tarification:       { label: 'Tarification',     icon: '💰' },
          story_music:        { label: 'Musique Stories',  icon: '🎵' },
          influenceurs:       { label: 'Influenceurs',     icon: '⭐' },
          pubs_stories:       { label: 'Pubs stories',     icon: '📣' },
          lieux_petfriendly:  { label: 'Lieux pet-friendly', icon: '🏨' },
        };
        const GROUPS: { key: string; label: string; icon: string; tabs: AdminTab[] }[] = [
          { key: 'dashboard',    label: 'Dashboard',      icon: '📊', tabs: ['dashboard'] },
          { key: 'moderation',   label: 'Modération',     icon: '🚨', tabs: ['signalements', 'signalements_conv', 'avis_contestes'] },
          { key: 'comptes',      label: 'Comptes',        icon: '👥', tabs: ['comptes', 'dossiers', 'utilisateurs'] },
          { key: 'contenu',      label: 'Contenu',        icon: '🐾', tabs: ['animaux', 'aliments', 'annonces', 'lieux_naturels', 'lieux_petfriendly', 'influenceurs'] },
          { key: 'config',       label: 'Configuration',  icon: '⚙️', tabs: ['consommation', 'stockage', 'tarification', 'story_music', 'pubs_stories'] },
        ];
        const activeGroup = GROUPS.find(g => g.tabs.includes(tab)) ?? GROUPS[0];
        const groupBadge = (g: typeof GROUPS[number]) => g.tabs.reduce((s, k) => s + (TAB_META[k].badge ?? 0), 0);
        return (
          <div className="bg-white border-b border-gray-200 flex-shrink-0">
            {/* Groupes */}
            <div className="px-6 flex gap-1 border-b border-gray-100">
              {GROUPS.map(g => (
                <button
                  key={g.key}
                  onClick={() => setTab(g.tabs[0])}
                  className={`relative px-5 py-3 text-sm font-semibold border-b-2 transition-colors flex items-center gap-2 ${
                    activeGroup.key === g.key
                      ? 'border-[#0C5C6C] text-[#0C5C6C]'
                      : 'border-transparent text-gray-500 hover:text-[#0C5C6C]'
                  }`}
                  style={{ fontFamily: 'Galey, sans-serif' }}
                >
                  <span>{g.icon}</span>
                  <span>{g.label}</span>
                  {groupBadge(g) > 0 && (
                    <span className="bg-red-500 text-white text-[10px] font-bold px-1.5 py-0.5 rounded-full leading-none">
                      {groupBadge(g)}
                    </span>
                  )}
                </button>
              ))}
            </div>
            {/* Sous-onglets du groupe actif */}
            {activeGroup.tabs.length > 1 && (
              <div className="px-6 flex gap-1">
                {activeGroup.tabs.map(k => {
                  const t = TAB_META[k];
                  return (
                    <button
                      key={k}
                      onClick={() => setTab(k)}
                      className={`relative px-4 py-2 text-xs font-semibold rounded-lg transition-colors flex items-center gap-1.5 my-1.5 ${
                        tab === k ? 'bg-[#0C5C6C10] text-[#0C5C6C]' : 'text-gray-500 hover:bg-gray-50'
                      }`}
                      style={{ fontFamily: 'Galey, sans-serif' }}
                    >
                      <span>{t.icon}</span>
                      <span>{t.label}</span>
                      {!!t.badge && (
                        <span className="bg-red-500 text-white text-[10px] font-bold px-1.5 py-0.5 rounded-full leading-none">
                          {t.badge}
                        </span>
                      )}
                    </button>
                  );
                })}
              </div>
            )}
          </div>
        );
      })()}

      {/* Contenu */}
      <main className="flex-1 overflow-auto p-6">

        {/* ─── Dashboard ─────────────────────────────────────────────────── */}
        {tab === 'dashboard' && (
          <div className="max-w-5xl mx-auto space-y-6">

            {/* Stats cards */}
            <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-5 gap-4">
              {[
                { label: 'Utilisateurs',       value: stats?.utilisateurs,          icon: '👥', color: '#0C5C6C' },
                { label: 'Annonces actives',    value: stats?.annoncesActives,       icon: '📋', color: '#A7C79A' },
                { label: 'Signalements',        value: stats?.signalementsEnAttente, icon: '🚨', color: stats?.signalementsEnAttente ? '#dc2626' : '#6E9E57', alert: !!(stats?.signalementsEnAttente) },
                { label: 'Profils en attente',  value: stats?.profilsEnAttente,      icon: '⏳', color: stats?.profilsEnAttente ? '#ea580c' : '#6E9E57', alert: !!(stats?.profilsEnAttente) },
              ].map(s => (
                <div key={s.label}
                  className={`bg-white rounded-2xl p-4 shadow-sm border ${(s as {alert?:boolean}).alert ? 'border-red-200' : 'border-gray-100'}`}>
                  <div className="text-2xl mb-1">{s.icon}</div>
                  <div className="text-2xl font-bold" style={{ color: s.color, fontFamily: 'Galey, sans-serif' }}>
                    {stats === null ? '…' : (s.value ?? 0)}
                  </div>
                  <div className="text-xs text-gray-500 mt-0.5">{s.label}</div>
                </div>
              ))}
            </div>

            {/* Bloc animaux — total + particuliers/éleveurs + par espèce */}
            <div className="bg-white rounded-2xl shadow-sm border border-gray-100 p-5">
              <div className="flex items-center gap-2 mb-4">
                <span className="text-lg">🐾</span>
                <h2 className="font-bold text-[#0C5C6C]" style={{ fontFamily: 'Galey, sans-serif' }}>
                  Animaux enregistrés
                </h2>
                <button onClick={loadStats} className="ml-auto text-xs text-gray-400 hover:text-[#0C5C6C]">↺ Rafraîchir</button>
              </div>
              <div className="grid grid-cols-3 gap-3 mb-4">
                {[
                  { label: 'Total',        value: stats?.animaux,      color: '#0C5C6C' },
                  { label: 'Particuliers', value: stats?.particuliers,  color: '#2563eb' },
                  { label: 'Éleveurs',     value: stats?.eleveurs,      color: '#ea580c' },
                ].map(s => (
                  <div key={s.label} className="text-center p-3 bg-gray-50 rounded-xl">
                    <div className="text-xl font-bold" style={{ color: s.color, fontFamily: 'Galey, sans-serif' }}>
                      {stats === null ? '…' : (s.value ?? 0)}
                    </div>
                    <div className="text-xs text-gray-500">{s.label}</div>
                  </div>
                ))}
              </div>
              {stats && Object.keys(stats.parEspece).length > 0 && (
                <div className="flex flex-wrap gap-2">
                  {[
                    { key: 'chien',  label: '🐕 Chiens',  color: '#1E88E5' },
                    { key: 'chat',   label: '🐈 Chats',   color: '#8E24AA' },
                    { key: 'equide', label: '🐴 Équidés', color: '#795548' },
                    { key: 'autre',  label: '🐾 Autres',  color: '#6B7280' },
                  ].map(e => (
                    <div key={e.key}
                      className="flex items-center gap-1.5 px-3 py-1.5 rounded-full text-xs font-semibold"
                      style={{ background: `${e.color}18`, color: e.color }}>
                      {e.label} : {stats.parEspece[e.key] ?? 0}
                    </div>
                  ))}
                </div>
              )}
            </div>

            {/* Alertes signalements */}
            {alertes.length > 0 && (
              <div className="bg-white rounded-2xl shadow-sm border border-red-100 p-5">
                <div className="flex items-center gap-2 mb-4">
                  <span className="text-lg">🚨</span>
                  <h2 className="font-bold text-red-600" style={{ fontFamily: 'Galey, sans-serif' }}>
                    Ressources signalées ≥ 3 fois
                  </h2>
                </div>
                <div className="space-y-2">
                  {alertes.map(a => (
                    <div key={`${a.target_type}-${a.target_id}`}
                      className="flex items-center justify-between bg-red-50 rounded-xl px-4 py-3">
                      <div>
                        <span className="text-sm font-semibold text-red-700">
                          {TARGET_LABELS[a.target_type] ?? a.target_type}
                        </span>
                        <span className="text-xs text-gray-500 ml-2 font-mono">{a.target_id.slice(0, 12)}…</span>
                      </div>
                      <div className="flex items-center gap-3">
                        <span className="bg-red-500 text-white text-xs font-bold px-2 py-0.5 rounded-full">
                          {a.nb_signalements} signalements
                        </span>
                        <button
                          onClick={() => { setTab('signalements'); setSigFilter('en_attente'); }}
                          className="text-xs text-[#0C5C6C] hover:underline font-semibold"
                        >
                          Voir →
                        </button>
                      </div>
                    </div>
                  ))}
                </div>
              </div>
            )}

            {/* Profils en attente */}
            {(stats?.profilsEnAttente ?? 0) > 0 && (
              <div className="bg-white rounded-2xl shadow-sm border border-orange-100 p-5">
                <div className="flex items-center justify-between">
                  <div className="flex items-center gap-2">
                    <span className="text-lg">⏳</span>
                    <div>
                      <h2 className="font-bold text-orange-600" style={{ fontFamily: 'Galey, sans-serif' }}>
                        {stats?.profilsEnAttente} profil(s) en attente de validation
                      </h2>
                      <p className="text-xs text-gray-500">Éleveurs et pros attendant vérification</p>
                    </div>
                  </div>
                  <button
                    onClick={() => { setTab('dossiers'); if (dossiers.length === 0) loadDossiers(); }}
                    className="text-sm font-semibold text-[#0C5C6C] bg-[#0C5C6C10] px-4 py-2 rounded-xl hover:bg-[#0C5C6C20] transition-colors"
                  >
                    Gérer →
                  </button>
                </div>
              </div>
            )}

            {alertes.length === 0 && (stats?.signalementsEnAttente ?? 0) === 0 && (stats?.profilsEnAttente ?? 0) === 0 && stats !== null && (
              <div className="bg-white rounded-2xl shadow-sm border border-green-100 p-6 text-center">
                <div className="text-3xl mb-2">✅</div>
                <p className="font-semibold text-[#6E9E57]" style={{ fontFamily: 'Galey, sans-serif' }}>Tout est en ordre</p>
                <p className="text-sm text-gray-400">Aucun signalement ni profil en attente.</p>
              </div>
            )}
          </div>
        )}

        {/* ─── Signalements (SIG04) ──────────────────────────────────────── */}
        {tab === 'signalements' && (
          <div className="max-w-4xl mx-auto">

            {/* Filtres */}
            <div className="flex gap-2 mb-5">
              {(['en_attente', 'traite', 'rejete'] as SigFilter[]).map(s => (
                <button key={s}
                  onClick={() => setSigFilter(s)}
                  className={`px-4 py-1.5 rounded-full text-sm font-semibold border transition-colors ${
                    sigFilter === s
                      ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]'
                      : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'
                  }`}
                  style={{ fontFamily: 'Galey, sans-serif' }}
                >
                  {s === 'en_attente' ? '⏳ En attente' : s === 'traite' ? '✅ Traités' : '❌ Rejetés'}
                  {s === 'en_attente' && stats?.signalementsEnAttente ? (
                    <span className="ml-2 bg-red-500 text-white text-[10px] px-1.5 py-0.5 rounded-full">
                      {stats.signalementsEnAttente}
                    </span>
                  ) : null}
                </button>
              ))}
              <button
                onClick={() => loadSignalements(sigFilter)}
                className="ml-auto px-3 py-1.5 text-sm text-gray-500 border border-gray-200 rounded-full hover:bg-gray-50 bg-white"
                title="Rafraîchir"
              >
                ↺
              </button>
            </div>

            {sigLoading ? (
              <div className="flex justify-center py-16">
                <div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
              </div>
            ) : signalements.length === 0 ? (
              <div className="bg-white rounded-2xl p-12 text-center shadow-sm border border-gray-100">
                <div className="text-3xl mb-2">
                  {sigFilter === 'en_attente' ? '🎉' : '📭'}
                </div>
                <p className="text-gray-500">
                  {sigFilter === 'en_attente' ? 'Aucun signalement en attente.' : 'Aucun signalement dans cette catégorie.'}
                </p>
              </div>
            ) : (
              <div className="space-y-3">
                {signalements.map(sig => (
                  <div key={sig.id}
                    onClick={() => { setSelectedSig(sig); setAdminNote(sig.admin_note ?? ''); }}
                    className="bg-white rounded-2xl p-4 shadow-sm border border-gray-100 cursor-pointer hover:shadow-md transition-shadow flex items-start gap-4"
                  >
                    <div className="flex-shrink-0 w-10 h-10 rounded-full flex items-center justify-center text-lg"
                      style={{ background: '#fee2e2' }}>
                      {sig.target_type === 'annonce' ? '📋' : sig.target_type === 'user' ? '👤' : sig.target_type === 'balade_ludique' ? '🧭' : '💼'}
                    </div>
                    <div className="flex-1 min-w-0">
                      <div className="flex items-center gap-2 flex-wrap">
                        <span className="text-sm font-bold text-[#1F2A2E]">
                          {TARGET_LABELS[sig.target_type] ?? sig.target_type}
                        </span>
                        <span className="text-xs px-2 py-0.5 rounded-full font-semibold"
                          style={{ background: '#fee2e2', color: '#dc2626' }}>
                          {RAISON_LABELS[sig.raison] ?? sig.raison}
                        </span>
                        {sig.target_type === 'annonce' && (
                          <Link href={`/annonces/${sig.target_id}`} target="_blank"
                            onClick={e => e.stopPropagation()}
                            className="text-xs text-[#0C5C6C] hover:underline">
                            Voir l'annonce ↗
                          </Link>
                        )}
                        {sig.target_type === 'collecte' && (
                          <Link href={`/annonces/collectes/${sig.target_id}`} target="_blank"
                            onClick={e => e.stopPropagation()}
                            className="text-xs text-[#0C5C6C] hover:underline">
                            Voir la collecte ↗
                          </Link>
                        )}
                        {sig.target_type === 'balade_ludique' && (
                          <Link href={`/balades-ludiques/${sig.target_id}`} target="_blank"
                            onClick={e => e.stopPropagation()}
                            className="text-xs text-[#0C5C6C] hover:underline">
                            Voir le parcours ↗
                          </Link>
                        )}
                      </div>
                      {sig.description && (
                        <p className="text-xs text-gray-500 mt-1 line-clamp-2">{sig.description}</p>
                      )}
                      <SigLiens sig={sig} ctx={sigContexte[sig.id]} />
                      <p className="text-xs text-gray-400 mt-1">
                        {new Date(sig.created_at).toLocaleDateString('fr-FR', { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })}
                      </p>
                    </div>
                    {sig.statut === 'en_attente' && (
                      <div className="flex gap-2 flex-shrink-0" onClick={e => e.stopPropagation()}>
                        <button
                          onClick={() => { setSelectedSig(sig); setAdminNote(''); }}
                          className="text-xs font-semibold px-3 py-1.5 rounded-xl border border-[#6E9E57] text-[#6E9E57] hover:bg-[#6E9E5710] transition-colors"
                        >
                          Traiter
                        </button>
                      </div>
                    )}
                  </div>
                ))}
              </div>
            )}
          </div>
        )}

        {/* ─── Dossiers (VALID04) ────────────────────────────────────────── */}
        {tab === 'dossiers' && (
          <div className="max-w-4xl mx-auto">
            <div className="flex items-center justify-between mb-4">
              <h2 className="font-bold text-[#1F2A2E] text-lg" style={{ fontFamily: 'Galey, sans-serif' }}>
                Dossiers professionnels
              </h2>
              <button onClick={loadDossiers}
                className="text-sm text-gray-400 hover:text-[#0C5C6C] border border-gray-200 bg-white rounded-xl px-3 py-1.5">
                ↺ Rafraîchir
              </button>
            </div>

            {/* Sous-onglets */}
            <div className="flex gap-2 mb-5">
              <button
                onClick={() => setDossierTab('en_attente')}
                className={`px-4 py-1.5 rounded-full text-sm font-semibold border transition-colors ${
                  dossierTab === 'en_attente'
                    ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]'
                    : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'
                }`}
                style={{ fontFamily: 'Galey, sans-serif' }}
              >
                ⏳ En attente
                {dossiers.length > 0 && (
                  <span className="ml-2 bg-orange-400 text-white text-[10px] px-1.5 py-0.5 rounded-full">{dossiers.length}</span>
                )}
              </button>
              <button
                onClick={() => setDossierTab('refuse')}
                className={`px-4 py-1.5 rounded-full text-sm font-semibold border transition-colors ${
                  dossierTab === 'refuse'
                    ? 'bg-red-600 text-white border-red-600'
                    : 'bg-white text-gray-600 border-gray-200 hover:border-red-400'
                }`}
                style={{ fontFamily: 'Galey, sans-serif' }}
              >
                ❌ Rejetés
                {refusedDossiers.length > 0 && (
                  <span className="ml-2 bg-red-500 text-white text-[10px] px-1.5 py-0.5 rounded-full">{refusedDossiers.length}</span>
                )}
              </button>
            </div>

            {/* Filtre par catégorie pro — mêmes chips que Tarification, générées
                depuis les métiers présents dans le sous-onglet actif. */}
            {(() => {
              const pool = dossierTab === 'en_attente' ? dossiers : refusedDossiers;
              const cats = Array.from(new Set(pool.map(d => d.catPro).filter(Boolean))) as string[];
              if (cats.length === 0) return null;
              return (
                <div className="flex flex-wrap gap-2 mb-5">
                  <button onClick={() => setDossierCatFilter('tous')}
                    className={`text-xs font-semibold px-3 py-1.5 rounded-full border transition-colors ${
                      dossierCatFilter === 'tous'
                        ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]'
                        : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'
                    }`}>
                    Tous ({pool.length})
                  </button>
                  {cats.map(cat => {
                    const count = pool.filter(d => d.catPro === cat).length;
                    return (
                      <button key={cat} onClick={() => setDossierCatFilter(cat)}
                        className={`text-xs font-semibold px-3 py-1.5 rounded-full border capitalize transition-colors ${
                          dossierCatFilter === cat
                            ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]'
                            : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'
                        }`}>
                        {CAT_LABELS[cat] ?? cat} ({count})
                      </button>
                    );
                  })}
                </div>
              );
            })()}

            {dossiersLoading ? (
              <div className="flex justify-center py-16">
                <div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
              </div>
            ) : dossierTab === 'en_attente' ? (
              (dossierCatFilter === 'tous' ? dossiers : dossiers.filter(d => d.catPro === dossierCatFilter)).length === 0 ? (
                <div className="bg-white rounded-2xl p-12 text-center shadow-sm border border-gray-100">
                  <div className="text-3xl mb-2">🎉</div>
                  <p className="font-semibold text-[#6E9E57]" style={{ fontFamily: 'Galey, sans-serif' }}>Aucun dossier en attente</p>
                  <p className="text-sm text-gray-400 mt-1">Tous les dossiers ont été traités.</p>
                </div>
              ) : (
                <div className="grid gap-4 md:grid-cols-2 lg:grid-cols-3">
                  {(dossierCatFilter === 'tous' ? dossiers : dossiers.filter(d => d.catPro === dossierCatFilter)).map(d => (
                    <div key={d.isSecondary ? d.profileTableId : d.uid}
                      onClick={() => setSelectedDossier(d)}
                      className="bg-white rounded-2xl shadow-sm border border-orange-100 p-5 cursor-pointer hover:shadow-md transition-shadow">
                      <div className="flex items-start gap-3 mb-3">
                        <div className="w-10 h-10 rounded-full bg-[#0C5C6C] flex items-center justify-center flex-shrink-0">
                          <span className="text-white text-base">{d.isElevage ? '🌿' : '💼'}</span>
                        </div>
                        <div className="flex-1 min-w-0">
                          <p className="font-semibold text-[#1F2A2E] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>
                            {[d.firstname, d.lastname].filter(Boolean).join(' ') || 'Nom inconnu'}
                          </p>
                          {d.nameElevage && <p className="text-xs text-[#0C5C6C] truncate">{d.nameElevage}</p>}
                          <ContactDossier d={d} />
                        </div>
                      </div>
                      <div className="flex gap-1.5 flex-wrap mb-3">
                        <span className="text-xs px-2 py-0.5 rounded-full font-medium" style={{ background: '#dbeafe', color: '#2563eb' }}>
                          {d.isElevage ? 'Éleveur' : 'Pro'}
                        </span>
                        {d.catPro && (
                          <span className="text-xs px-2 py-0.5 rounded-full font-medium bg-gray-100 text-gray-600">
                            {CAT_LABELS[d.catPro] ?? d.catPro}
                          </span>
                        )}
                        {d.isSecondary && (
                          <span className="text-xs px-2 py-0.5 rounded-full font-medium bg-purple-100 text-purple-600">Secondaire</span>
                        )}
                      </div>
                      {d.siret && <p className="text-xs text-gray-500 font-mono mb-2">SIRET : {d.siret}</p>}
                      {d.acaced && <p className="text-xs text-gray-500 font-mono mb-2">ACACED : {d.acaced}</p>}
                      {(() => {
                        const e = etatAcaced(d);
                        return e ? <p className={`text-xs font-semibold mb-2 ${e.couleur}`}>{e.court}</p> : null;
                      })()}
                      {d.createdAt && (
                        <p className="text-xs text-gray-400 mb-3">Déposé le {new Date(d.createdAt).toLocaleDateString('fr-FR')}</p>
                      )}
                      <div className="flex gap-1.5 mb-2">
                        <button
                          onClick={e => { e.stopPropagation(); runAutoValidate(d); }}
                          disabled={validationChecking === validationKey(d) || dossierSaving === (d.isSecondary ? d.profileTableId : d.uid)}
                          className="flex-1 bg-[#0C5C6C] hover:bg-[#094F5D] disabled:opacity-50 text-white text-xs font-semibold py-2 rounded-xl transition-colors"
                          style={{ fontFamily: 'Galey, sans-serif' }}>
                          {validationChecking === validationKey(d) ? '⏳ Vérif…' : '🔍 Vérifier auto'}
                        </button>
                      </div>
                      <div className="flex gap-2">
                        <button
                          onClick={e => { e.stopPropagation(); approveDossier(d); }}
                          disabled={dossierSaving === (d.isSecondary ? d.profileTableId : d.uid)}
                          className="flex-1 bg-[#6E9E57] hover:bg-[#5A8A45] disabled:opacity-50 text-white text-xs font-semibold py-2 rounded-xl transition-colors"
                          style={{ fontFamily: 'Galey, sans-serif' }}>
                          {dossierSaving === (d.isSecondary ? d.profileTableId : d.uid) ? '…' : '✅ Valider'}
                        </button>
                        <button
                          onClick={e => { e.stopPropagation(); setSelectedDossier(d); setShowRefusModal(true); }}
                          disabled={dossierSaving === (d.isSecondary ? d.profileTableId : d.uid)}
                          className="flex-1 border border-red-200 text-red-600 hover:bg-red-50 disabled:opacity-50 text-xs font-semibold py-2 rounded-xl transition-colors"
                          style={{ fontFamily: 'Galey, sans-serif' }}>
                          ❌ Refuser
                        </button>
                      </div>
                      {validationCache[validationKey(d)] && (() => {
                        const vr = validationCache[validationKey(d)];
                        return (
                          <div className={`mt-2 rounded-xl p-2 text-xs ${vr.autoValidated ? 'bg-green-50 border border-green-200' : 'bg-orange-50 border border-orange-200'}`}>
                            <p className="font-semibold mb-1" style={{ fontFamily: 'Galey, sans-serif' }}>
                              {vr.autoValidated ? `✅ Auto-validé (${Math.round(vr.score * 100)}/100)` : `⚠️ Revue requise (${Math.round(vr.score * 100)}/100)`}
                            </p>
                            <ul className="space-y-0.5 text-gray-600">
                              {vr.reasons.map((r, i) => <li key={i}>{r}</li>)}
                            </ul>
                          </div>
                        );
                      })()}
                    </div>
                  ))}
                </div>
              )
            ) : (
              (dossierCatFilter === 'tous' ? refusedDossiers : refusedDossiers.filter(d => d.catPro === dossierCatFilter)).length === 0 ? (
                <div className="bg-white rounded-2xl p-12 text-center shadow-sm border border-gray-100">
                  <div className="text-3xl mb-2">📭</div>
                  <p className="font-semibold text-gray-500" style={{ fontFamily: 'Galey, sans-serif' }}>Aucun dossier rejeté</p>
                </div>
              ) : (
                <div className="grid gap-4 md:grid-cols-2 lg:grid-cols-3">
                  {(dossierCatFilter === 'tous' ? refusedDossiers : refusedDossiers.filter(d => d.catPro === dossierCatFilter)).map(d => (
                    <div key={d.uid}
                      onClick={() => setSelectedDossier(d)}
                      className="bg-white rounded-2xl shadow-sm border border-red-100 p-5 cursor-pointer hover:shadow-md transition-shadow">
                      <div className="flex items-start gap-3 mb-3">
                        <div className="w-10 h-10 rounded-full bg-red-400 flex items-center justify-center flex-shrink-0">
                          <span className="text-white text-base">{d.isElevage ? '🌿' : '💼'}</span>
                        </div>
                        <div className="flex-1 min-w-0">
                          <p className="font-semibold text-[#1F2A2E] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>
                            {[d.firstname, d.lastname].filter(Boolean).join(' ') || 'Nom inconnu'}
                          </p>
                          {d.nameElevage && <p className="text-xs text-red-400 truncate">{d.nameElevage}</p>}
                          <p className="text-xs text-gray-400 truncate">{d.email}</p>
                        </div>
                      </div>
                      {d.rejectionReason && (
                        <div className="bg-red-50 rounded-xl px-3 py-2 mb-3">
                          <p className="text-xs text-red-500 font-medium mb-0.5">Motif de refus :</p>
                          <p className="text-xs text-red-600 line-clamp-2">{d.rejectionReason}</p>
                        </div>
                      )}
                      {d.createdAt && (
                        <p className="text-xs text-gray-400 mb-3">Déposé le {new Date(d.createdAt).toLocaleDateString('fr-FR')}</p>
                      )}
                      <button
                        onClick={e => { e.stopPropagation(); reconsiderDossier(d); }}
                        disabled={dossierSaving === d.uid}
                        className="w-full border border-[#0C5C6C] text-[#0C5C6C] hover:bg-[#0C5C6C10] disabled:opacity-50 text-xs font-semibold py-2 rounded-xl transition-colors"
                        style={{ fontFamily: 'Galey, sans-serif' }}>
                        {dossierSaving === d.uid ? '…' : '↩ Reconsidérer'}
                      </button>
                    </div>
                  ))}
                </div>
              )
            )}
          </div>
        )}

        {/* ─── Utilisateurs ──────────────────────────────────────────────── */}
        {/* ─── Comptes — un uid = une ligne, tous ses profils dédupliqués ── */}
        {tab === 'comptes' && (
          <div className="max-w-4xl mx-auto">
            {entries.length === 0 && !usersLoading && (
              <div className="flex justify-center mb-4">
                <button onClick={loadUsers}
                  className="px-5 py-2 bg-[#0C5C6C] text-white rounded-xl text-sm font-semibold hover:bg-[#094F5D]"
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  Charger les comptes
                </button>
              </div>
            )}
            <input
              type="text" placeholder="Rechercher par nom, structure ou email…"
              value={search} onChange={e => setSearch(e.target.value)}
              className="w-full px-4 py-2.5 rounded-2xl border border-gray-200 bg-white shadow-sm mb-4 outline-none focus:border-[#A7C79A] text-sm"
              style={{ fontFamily: 'Galey, sans-serif' }}
            />
            <div className="flex gap-2 flex-wrap mb-4">
              {[
                { key: 'tous',       label: 'Tous' },
                { key: 'en_attente', label: '⏳ En attente' },
                { key: 'signales',   label: `Signalés (${new Set(entries.filter(e => nbSignalements[e.uid]).map(e => e.uid)).size})` },
                { key: 'admin',      label: 'Admins' },
              ].map(f => (
                <button key={f.key} onClick={() => setFilter(f.key)}
                  className={`px-4 py-1.5 rounded-full text-sm font-semibold border transition-colors ${
                    filter === f.key
                      ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]'
                      : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'
                  }`}
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  {f.label}
                </button>
              ))}
              <span className="ml-auto text-sm text-gray-400 self-center">
                {filteredAccounts.length} compte(s)
              </span>
            </div>

            {usersLoading ? (
              <div className="flex justify-center py-16">
                <div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
              </div>
            ) : filteredAccounts.length === 0 ? (
              <p className="text-center text-gray-400 py-12" style={{ fontFamily: 'Galey, sans-serif' }}>
                Aucun résultat.
              </p>
            ) : (
              <div className="flex flex-col gap-3">
                {filteredAccounts.map(e => (
                  <ProfileCard key={e.uid} entry={e} profileCount={e.profileCount} onClick={() => setSelected(e)} nbSignalements={nbSignalements[e.uid]} />
                ))}
              </div>
            )}
          </div>
        )}

        {/* ─── Profils — un item par profil (principal + secondaires) ────── */}
        {tab === 'utilisateurs' && (
          <div className="max-w-4xl mx-auto">
            {entries.length === 0 && !usersLoading && (
              <div className="flex justify-center mb-4">
                <button onClick={loadUsers}
                  className="px-5 py-2 bg-[#0C5C6C] text-white rounded-xl text-sm font-semibold hover:bg-[#094F5D]"
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  Charger les utilisateurs
                </button>
              </div>
            )}
            <input
              type="text" placeholder="Rechercher par nom, structure ou email…"
              value={search} onChange={e => setSearch(e.target.value)}
              className="w-full px-4 py-2.5 rounded-2xl border border-gray-200 bg-white shadow-sm mb-4 outline-none focus:border-[#A7C79A] text-sm"
              style={{ fontFamily: 'Galey, sans-serif' }}
            />
            <div className="flex gap-2 flex-wrap mb-4">
              {[
                { key: 'tous',       label: 'Tous' },
                { key: 'en_attente', label: '⏳ En attente' },
                { key: 'signales',   label: `Signalés (${new Set(entries.filter(e => nbSignalements[e.uid]).map(e => e.uid)).size})` },
                { key: 'admin',      label: 'Admins' },
              ].map(f => (
                <button key={f.key} onClick={() => setFilter(f.key)}
                  className={`px-4 py-1.5 rounded-full text-sm font-semibold border transition-colors ${
                    filter === f.key
                      ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]'
                      : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'
                  }`}
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  {f.label}
                </button>
              ))}
              <span className="ml-auto text-sm text-gray-400 self-center">
                {filtered.length} résultat(s)
              </span>
            </div>

            {/* Filtre par catégorie de profil — un chip par métier réellement
                présent dans les données (garde, santé, taxi animalier…), plus
                Éleveur / Association / Particulier. Les profils secondaires ET
                les admins ne sont plus isolés à part : ils tombent dans leur
                propre catégorie et gardent juste leur badge « Secondaire » /
                « Admin » sur la carte (cf. entryCategory / ProfileCard) — sinon
                un fondateur qui a aussi un profil éleveur de test disparaissait
                du filtre « Éleveur ». */}
            {(() => {
              const cats = Array.from(new Set(entries.map(entryCategory)))
                .sort((a, b) => (CAT_LABELS[a] ?? a).localeCompare(CAT_LABELS[b] ?? b));
              return (
                <div className="flex flex-wrap gap-2 mb-4 -mt-2">
                  {cats.map(cat => {
                    const count = entries.filter(e => entryCategory(e) === cat).length;
                    const label = cat === 'particulier' ? 'Particuliers' : (CAT_LABELS[cat] ?? cat);
                    return (
                      <button key={cat} onClick={() => setFilter(cat)}
                        className={`text-xs font-semibold px-3 py-1.5 rounded-full border transition-colors ${
                          filter === cat
                            ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]'
                            : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'
                        }`}>
                        {label} ({count})
                      </button>
                    );
                  })}
                </div>
              );
            })()}

            {usersLoading ? (
              <div className="flex justify-center py-16">
                <div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
              </div>
            ) : filtered.length === 0 ? (
              <p className="text-center text-gray-400 py-12" style={{ fontFamily: 'Galey, sans-serif' }}>
                Aucun résultat.
              </p>
            ) : (
              <div className="flex flex-col gap-3">
                {(filter === 'signales' ? [...filtered].sort((a, b) => (nbSignalements[b.uid] ?? 0) - (nbSignalements[a.uid] ?? 0)) : filtered).map((e, i) => (
                  <ProfileCard key={`${e.uid}-${e.profileTableId ?? 'p'}-${i}`} entry={e} onClick={() => setSelected(e)} nbSignalements={nbSignalements[e.uid]} />
                ))}
              </div>
            )}
          </div>
        )}

        {/* ─── Animaux ──────────────────────────────────────────────────── */}
        {tab === 'animaux' && user && <AnimauxTab adminUid={user.uid} />}

        {/* ─── Aliments (catalogue marques_aliments) ─────────────────────── */}
        {tab === 'aliments' && user && <AlimentsTab />}

        {/* ─── Consommation ─────────────────────────────────────────────── */}
        {tab === 'consommation' && user && <ConsommationTab adminUid={user.uid} />}
        {tab === 'stockage' && user && <StockageTab />}

        {/* ─── Musique Stories ───────────────────────────────────────────── */}
        {tab === 'story_music' && <StoryMusicTab />}
        {tab === 'influenceurs' && <InfluenceursTab />}
        {tab === 'pubs_stories' && <PubsStoriesTab />}
        {tab === 'lieux_petfriendly' && <LieuxPetFriendlyTab />}

        {tab === 'avis_contestes' && user && <AvisContestesTab adminUid={user.uid} />}

        {/* ─── Annonces modération ───────────────────────────────────────── */}
        {tab === 'annonces' && (
          <div className="max-w-4xl mx-auto">
            {/* En-tête + sous-onglets */}
            <div className="flex items-center justify-between mb-4">
              <h2 className="font-bold text-[#1F2A2E] text-lg" style={{ fontFamily: 'Galey, sans-serif' }}>
                Modération des annonces
              </h2>
              <button onClick={() => {
                if (annoncesTab === 'attente') loadAnnoncesEnAttente();
                if (annoncesTab === 'suspectes') loadAnnoncesSuspectes();
                if (annoncesTab === 'suspendues') loadAnnoncesSuspendues();
              }} className="text-xs text-gray-400 hover:text-[#0C5C6C]">↺ Rafraîchir</button>
            </div>
            <div className="flex gap-2 mb-5">
              {([
                { key: 'attente',    label: '⏳ En attente', count: annoncesEnAttente.length,   color: 'amber' },
                { key: 'suspectes',  label: '🚨 Suspectes',  count: annoncesSuspectes.length,   color: 'red'   },
                { key: 'suspendues', label: '🔒 Suspendues', count: annoncesSuspendues.length,  color: 'gray'  },
                { key: 'toutes',     label: '📋 Toutes',     count: 0,                          color: 'gray'  },
              ] as const).map(t => (
                <button key={t.key} onClick={() => setAnnoncesTab(t.key)}
                  className={`flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-semibold transition-colors border ${
                    annoncesTab === t.key
                      ? t.color === 'amber' ? 'bg-amber-500 text-white border-amber-500'
                      : t.color === 'red'   ? 'bg-red-500 text-white border-red-500'
                      : 'bg-gray-600 text-white border-gray-600'
                      : 'bg-white text-gray-500 border-gray-200 hover:border-gray-300'
                  }`}>
                  {t.label}
                  {t.count > 0 && (
                    <span className={`ml-1 px-1.5 py-0.5 rounded-full text-[10px] font-bold ${annoncesTab === t.key ? 'bg-white/30' : 'bg-gray-100 text-gray-600'}`}>
                      {t.count}
                    </span>
                  )}
                </button>
              ))}
            </div>

            {annoncesTab === 'toutes' && user && <AnnoncesToutesTab adminUid={user.uid} />}

            {annoncesTab !== 'toutes' && (annoncesLoading ? (
              <div className="flex justify-center py-16">
                <div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
              </div>
            ) : (
              <>
                {/* ── En attente ── */}
                {annoncesTab === 'attente' && (
                  annoncesEnAttente.length === 0 ? (
                    <div className="bg-white rounded-2xl border border-gray-100 p-12 text-center">
                      <p className="text-4xl mb-2">✅</p>
                      <p className="text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>Aucune annonce en attente.</p>
                    </div>
                  ) : (
                    <div className="flex flex-col gap-3">
                      {annoncesEnAttente.map(a => {
                        const photo = a.photos?.[0];
                        const date = a.created_at ? new Date(a.created_at).toLocaleDateString('fr-FR') : '—';
                        return (
                          <div key={a.id} onClick={() => setSelectedAnnonceAdmin(a)}
                            className="bg-white rounded-2xl border border-amber-100 p-4 flex items-center gap-4 cursor-pointer hover:border-amber-300 transition-colors shadow-sm">
                            <div className="w-16 h-16 rounded-xl overflow-hidden bg-gray-100 flex-shrink-0">
                              {photo ? <img src={photo} alt="" className="w-full h-full object-cover" /> : <div className="w-full h-full flex items-center justify-center text-2xl">🐾</div>}
                            </div>
                            <div className="flex-1 min-w-0">
                              <p className="font-semibold text-[#1F2A2E] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>{a.titre ?? 'Sans titre'}</p>
                              <p className="text-sm text-gray-500">{[a.espece, a.race].filter(Boolean).join(' · ') || '—'}</p>
                              <p className="text-xs text-gray-400">Par {a.nom_eleveur ?? a.uid_eleveur ?? '—'} · {date}</p>
                            </div>
                            <div className="flex gap-2 flex-shrink-0" onClick={e => e.stopPropagation()}>
                              <button onClick={() => approveAnnonce(a.id)} disabled={annonceSaving === a.id}
                                className="px-3 py-1.5 bg-[#6E9E57] hover:bg-[#5A8A45] disabled:opacity-50 text-white text-xs font-semibold rounded-xl transition-colors">
                                {annonceSaving === a.id ? '…' : '✅ Valider'}
                              </button>
                              <button onClick={() => rejectAnnonce(a.id)} disabled={annonceSaving === a.id}
                                className="px-3 py-1.5 border border-red-200 text-red-600 hover:bg-red-50 disabled:opacity-50 text-xs font-semibold rounded-xl transition-colors">
                                ❌ Refuser
                              </button>
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  )
                )}

                {/* ── Suspectes ── */}
                {annoncesTab === 'suspectes' && (
                  annoncesSuspectes.length === 0 ? (
                    <div className="bg-white rounded-2xl border border-gray-100 p-12 text-center">
                      <p className="text-4xl mb-2">🎉</p>
                      <p className="text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>Aucune annonce suspecte détectée.</p>
                    </div>
                  ) : (
                    <div className="flex flex-col gap-3">
                      {annoncesSuspectes.map(a => {
                        const photo = a.photos?.[0];
                        const date = a.created_at ? new Date(a.created_at).toLocaleDateString('fr-FR') : '—';
                        return (
                          <div key={a.id} className="bg-white rounded-2xl border border-red-100 p-4 shadow-sm">
                            <div className="flex items-start gap-4">
                              <div className="w-16 h-16 rounded-xl overflow-hidden bg-gray-100 flex-shrink-0">
                                {photo ? <img src={photo} alt="" className="w-full h-full object-cover" /> : <div className="w-full h-full flex items-center justify-center text-2xl">🐾</div>}
                              </div>
                              <div className="flex-1 min-w-0">
                                <div className="flex items-start justify-between gap-2">
                                  <div>
                                    <p className="font-semibold text-[#1F2A2E] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>{a.titre ?? 'Sans titre'}</p>
                                    <p className="text-sm text-gray-500">{[a.espece, a.race].filter(Boolean).join(' · ') || '—'}</p>
                                    <p className="text-xs text-gray-400">Par {a.nom_eleveur ?? a.uid_eleveur ?? '—'} · {date} · 👁 {a.vues ?? 0} vues</p>
                                  </div>
                                  <div className="flex gap-2 flex-shrink-0">
                                    <button onClick={() => approveAnnonce(a.id)} disabled={annonceSaving === a.id}
                                      className="px-3 py-1.5 bg-[#6E9E57] hover:bg-[#5A8A45] disabled:opacity-50 text-white text-xs font-semibold rounded-xl transition-colors whitespace-nowrap">
                                      {annonceSaving === a.id ? '…' : '✅ OK'}
                                    </button>
                                    <button onClick={() => suspendAnnonce(a.id)} disabled={annonceSaving === a.id}
                                      className="px-3 py-1.5 bg-red-500 hover:bg-red-600 disabled:opacity-50 text-white text-xs font-semibold rounded-xl transition-colors whitespace-nowrap">
                                      🔒 Suspendre
                                    </button>
                                  </div>
                                </div>
                                {/* Raisons */}
                                {a.suspect_reasons && a.suspect_reasons.length > 0 && (
                                  <div className="flex flex-wrap gap-1.5 mt-2">
                                    {a.suspect_reasons.map((r, i) => (
                                      <span key={i} className="text-[11px] bg-red-50 text-red-600 border border-red-100 px-2 py-0.5 rounded-full">⚠️ {r}</span>
                                    ))}
                                  </div>
                                )}
                              </div>
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  )
                )}

                {/* ── Suspendues ── */}
                {annoncesTab === 'suspendues' && (
                  annoncesSuspendues.length === 0 ? (
                    <div className="bg-white rounded-2xl border border-gray-100 p-12 text-center">
                      <p className="text-4xl mb-2">📋</p>
                      <p className="text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>Aucune annonce suspendue.</p>
                    </div>
                  ) : (
                    <div className="flex flex-col gap-3">
                      {annoncesSuspendues.map(a => {
                        const photo = a.photos?.[0];
                        const date = a.created_at ? new Date(a.created_at).toLocaleDateString('fr-FR') : '—';
                        return (
                          <div key={a.id} className="bg-white rounded-2xl border border-gray-200 p-4 shadow-sm opacity-80">
                            <div className="flex items-center gap-4">
                              <div className="w-16 h-16 rounded-xl overflow-hidden bg-gray-100 flex-shrink-0 grayscale">
                                {photo ? <img src={photo} alt="" className="w-full h-full object-cover" /> : <div className="w-full h-full flex items-center justify-center text-2xl">🐾</div>}
                              </div>
                              <div className="flex-1 min-w-0">
                                <p className="font-semibold text-[#1F2A2E] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>{a.titre ?? 'Sans titre'}</p>
                                <p className="text-sm text-gray-500">{[a.espece, a.race].filter(Boolean).join(' · ') || '—'}</p>
                                <p className="text-xs text-gray-400">Par {a.nom_eleveur ?? a.uid_eleveur ?? '—'} · {date}</p>
                                <span className={`inline-block mt-1 text-[11px] px-2 py-0.5 rounded-full font-medium ${a.statut === 'refuse' ? 'bg-red-50 text-red-600' : 'bg-gray-100 text-gray-500'}`}>
                                  {a.statut === 'refuse' ? 'Refusée' : 'Suspendue'}
                                </span>
                              </div>
                              <button onClick={() => restoreAnnonce(a.id)} disabled={annonceSaving === a.id}
                                className="px-3 py-1.5 border border-[#6E9E57] text-[#6E9E57] hover:bg-[#EEF5EA] disabled:opacity-50 text-xs font-semibold rounded-xl transition-colors whitespace-nowrap flex-shrink-0">
                                {annonceSaving === a.id ? '…' : '♻️ Restaurer'}
                              </button>
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  )
                )}
              </>
            ))}
          </div>
        )}

        {/* ─── Lieux naturels ─────────────────────────────────────────────────── */}
        {tab === 'lieux_naturels' && (
          <div className="max-w-4xl mx-auto">
            <div className="flex items-center justify-between mb-4">
              <h2 className="font-bold text-[#1F2A2E] text-lg" style={{ fontFamily: 'Galey, sans-serif' }}>
                Lieux naturels
              </h2>
              <button
                onClick={() => {
                  if (naturalPlacesSubTab === 'lieux') loadNaturalPlacesEnAttente();
                  else if (naturalPlacesSubTab === 'equipements') loadAmenitySuggestions();
                  else if (naturalPlacesSubTab === 'photos') loadPhotoSuggestions();
                }}
                className="text-xs text-gray-400 hover:text-[#0C5C6C]"
              >↺ Rafraîchir</button>
            </div>

            <div className="flex gap-2 mb-5">
              {([
                { key: 'lieux',       label: '📍 Nouveaux lieux',       count: naturalPlacesEnAttente.length },
                { key: 'equipements', label: '🧰 Équipements signalés', count: amenitySuggestions.length },
                { key: 'photos',      label: '🖼️ Photos signalées',    count: photoSuggestions.length },
                { key: 'cyano',       label: 'Alertes cyano',          count: cyanoAVerifier },
                { key: 'retraits',    label: 'Demandes de retrait',    count: retraitsNaturels },
                { key: 'tous',        label: '🗺️ Tous les lieux',      count: 0 },
              ] as const).map(t => (
                <button key={t.key} onClick={() => setNaturalPlacesSubTab(t.key)}
                  className={`flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-semibold transition-colors border ${
                    naturalPlacesSubTab === t.key
                      ? 'bg-amber-500 text-white border-amber-500'
                      : 'bg-white text-gray-500 border-gray-200 hover:border-gray-300'
                  }`}>
                  {t.label}
                  {t.count > 0 && (
                    <span className={`ml-1 px-1.5 py-0.5 rounded-full text-[10px] font-bold ${naturalPlacesSubTab === t.key ? 'bg-white/30' : 'bg-gray-100 text-gray-600'}`}>
                      {t.count}
                    </span>
                  )}
                </button>
              ))}
            </div>

            {naturalPlacesSubTab === 'cyano' && <NaturalPlacesCyanoTab onAVerifier={setCyanoAVerifier} />}
            {naturalPlacesSubTab === 'retraits' && <DemandesRetraitLieuxTab nature="naturel" onCount={setRetraitsNaturels} />}
            {naturalPlacesSubTab === 'cyano' || naturalPlacesSubTab === 'retraits' ? null : naturalPlacesSubTab === 'tous' ? (
              <NaturalPlacesTousTab />
            ) : naturalPlacesSubTab === 'photos' ? (
              photoSuggestionsLoading ? (
                <div className="flex justify-center py-16">
                  <div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
                </div>
              ) : photoSuggestions.length === 0 ? (
                <div className="bg-white rounded-2xl border border-gray-100 p-12 text-center">
                  <p className="text-4xl mb-2">✅</p>
                  <p className="text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>Aucune photo en attente.</p>
                </div>
              ) : (
                <div className="grid grid-cols-2 sm:grid-cols-3 gap-3">
                  {photoSuggestions.map(s => {
                    const date = s.created_at ? new Date(s.created_at).toLocaleDateString('fr-FR') : '—';
                    return (
                      <div key={s.id} className="bg-white rounded-2xl border border-amber-100 overflow-hidden shadow-sm">
                        <a href={s.photo_url} target="_blank" rel="noopener noreferrer" className="block h-32 bg-gray-100">
                          <img src={s.photo_url} alt="" className="w-full h-full object-cover" />
                        </a>
                        <div className="p-3">
                          <p className="font-semibold text-sm text-[#1F2A2E] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>{s.nom_lieu}</p>
                          <p className="text-xs text-gray-400 mb-2">Par {s.nom_soumetteur} · {date}</p>
                          <div className="flex gap-2">
                            <button onClick={() => approvePhotoSuggestion(s)} disabled={photoSaving === s.id}
                              className="flex-1 px-2 py-1.5 bg-[#6E9E57] hover:bg-[#5A8A45] disabled:opacity-50 text-white text-xs font-semibold rounded-lg transition-colors">
                              {photoSaving === s.id ? '…' : '✅'}
                            </button>
                            <button onClick={() => rejectPhotoSuggestion(s)} disabled={photoSaving === s.id}
                              className="flex-1 px-2 py-1.5 border border-red-200 text-red-600 hover:bg-red-50 disabled:opacity-50 text-xs font-semibold rounded-lg transition-colors">
                              ❌
                            </button>
                          </div>
                        </div>
                      </div>
                    );
                  })}
                </div>
              )
            ) : naturalPlacesSubTab === 'equipements' ? (
              amenitySuggestionsLoading ? (
                <div className="flex justify-center py-16">
                  <div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
                </div>
              ) : amenitySuggestions.length === 0 ? (
                <div className="bg-white rounded-2xl border border-gray-100 p-12 text-center">
                  <p className="text-4xl mb-2">✅</p>
                  <p className="text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>Aucun signalement en attente.</p>
                </div>
              ) : (
                <div className="flex flex-col gap-3">
                  {amenitySuggestions.map(s => {
                    const date = s.created_at ? new Date(s.created_at).toLocaleDateString('fr-FR') : '—';
                    return (
                      <div key={s.id} className="bg-white rounded-2xl border border-amber-100 p-4 flex items-start gap-4 shadow-sm">
                        <a href={s.photo_url} target="_blank" rel="noopener noreferrer" className="w-16 h-16 rounded-xl overflow-hidden bg-gray-100 flex-shrink-0">
                          <img src={s.photo_url} alt="" className="w-full h-full object-cover" />
                        </a>
                        <div className="flex-1 min-w-0">
                          <p className="font-semibold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>
                            {AMENITY_LABELS[s.field] ?? s.field} {s.value ? '→ présent' : '→ absent'}
                          </p>
                          <p className="text-sm text-gray-500">{s.nom_lieu}</p>
                          <p className="text-xs text-gray-400 mt-1">Signalé par {s.nom_soumetteur} · {date}</p>
                        </div>
                        <div className="flex gap-2 flex-shrink-0">
                          <button onClick={() => approveAmenitySuggestion(s)} disabled={amenitySaving === s.id}
                            className="px-3 py-1.5 bg-[#6E9E57] hover:bg-[#5A8A45] disabled:opacity-50 text-white text-xs font-semibold rounded-xl transition-colors">
                            {amenitySaving === s.id ? '…' : '✅ Valider'}
                          </button>
                          <button onClick={() => rejectAmenitySuggestion(s)} disabled={amenitySaving === s.id}
                            className="px-3 py-1.5 border border-red-200 text-red-600 hover:bg-red-50 disabled:opacity-50 text-xs font-semibold rounded-xl transition-colors">
                            ❌ Refuser
                          </button>
                        </div>
                      </div>
                    );
                  })}
                </div>
              )
            ) : naturalPlacesLoading ? (
              <div className="flex justify-center py-16">
                <div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
              </div>
            ) : naturalPlacesEnAttente.length === 0 ? (
              <div className="bg-white rounded-2xl border border-gray-100 p-12 text-center">
                <p className="text-4xl mb-2">✅</p>
                <p className="text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>Aucun lieu en attente de validation.</p>
              </div>
            ) : (
              <div className="flex flex-col gap-3">
                {naturalPlacesEnAttente.map(p => {
                  const catEmoji: Record<string, string> = { foret: '🌲', plage: '🏖️', parc: '🌿', lac: '💧', riviere: '🏞️' };
                  const date = p.created_at ? new Date(p.created_at).toLocaleDateString('fr-FR') : '—';
                  const mapsUrl = p.lat != null && p.lng != null ? `https://www.google.com/maps?q=${p.lat},${p.lng}` : null;
                  return (
                    <div key={p.id} className="bg-white rounded-2xl border border-amber-100 p-4 flex items-start gap-4 shadow-sm">
                      <div className="w-16 h-16 rounded-xl overflow-hidden bg-gray-100 flex-shrink-0">
                        {p.photo_url
                          ? <img src={p.photo_url} alt="" className="w-full h-full object-cover" />
                          : <div className="w-full h-full flex items-center justify-center text-2xl">{catEmoji[p.categorie] ?? '🌿'}</div>}
                      </div>
                      <div className="flex-1 min-w-0">
                        <p className="font-semibold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>
                          {catEmoji[p.categorie] ?? '🌿'} {p.nom}
                        </p>
                        <p className="text-sm text-gray-500">{p.adresse || '—'}</p>
                        {p.description && (
                          <p className="text-xs text-gray-500 mt-1 line-clamp-2">{p.description}</p>
                        )}
                        <p className="text-xs text-gray-400 mt-1">
                          Proposé par {p.nom_soumetteur} · {date}
                          {mapsUrl && <> · <a href={mapsUrl} target="_blank" rel="noopener noreferrer" className="text-[#0C5C6C] hover:underline">voir sur la carte</a></>}
                        </p>
                      </div>
                      <div className="flex gap-2 flex-shrink-0">
                        <button onClick={() => approveNaturalPlace(p)} disabled={naturalPlaceSaving === p.id}
                          className="px-3 py-1.5 bg-[#6E9E57] hover:bg-[#5A8A45] disabled:opacity-50 text-white text-xs font-semibold rounded-xl transition-colors">
                          {naturalPlaceSaving === p.id ? '…' : '✅ Valider'}
                        </button>
                        <button onClick={() => rejectNaturalPlace(p)} disabled={naturalPlaceSaving === p.id}
                          className="px-3 py-1.5 border border-red-200 text-red-600 hover:bg-red-50 disabled:opacity-50 text-xs font-semibold rounded-xl transition-colors">
                          ❌ Refuser
                        </button>
                      </div>
                    </div>
                  );
                })}
              </div>
            )}
          </div>
        )}

        {/* ─── Tarification ──────────────────────────────────────────────────── */}
        {tab === 'tarification' && (
          <div className="max-w-4xl mx-auto space-y-8">
            {tarifLoading ? (
              <div className="flex justify-center py-16">
                <div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
              </div>
            ) : (
              <>
                {/* Plans */}
                <section>
                  <div className="flex items-center justify-between mb-4">
                    <h2 className="font-bold text-[#1F2A2E] text-lg" style={{ fontFamily: 'Galey, sans-serif' }}>
                      Plans d&apos;abonnement (tous profils)
                    </h2>
                    <button onClick={loadTarification} className="text-xs text-gray-400 hover:text-[#0C5C6C]">↺ Rafraîchir</button>
                  </div>

                  {/* Filtre par catégorie — évite de faire défiler toutes les
                      lignes quand on ne veut voir qu'un seul profil. */}
                  {(() => {
                    const cats = Array.from(new Set(plans.map(p => p.profil_type)));
                    return (
                      <div className="flex flex-wrap gap-2 mb-5">
                        <button onClick={() => setTarifCatFilter('tous')}
                          className={`text-xs font-semibold px-3 py-1.5 rounded-full border transition-colors ${
                            tarifCatFilter === 'tous'
                              ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]'
                              : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'
                          }`}>
                          Toutes ({plans.length})
                        </button>
                        {cats.map(cat => {
                          const count = plans.filter(p => p.profil_type === cat).length;
                          return (
                            <button key={cat} onClick={() => setTarifCatFilter(cat)}
                              className={`text-xs font-semibold px-3 py-1.5 rounded-full border capitalize transition-colors ${
                                tarifCatFilter === cat
                                  ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]'
                                  : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'
                              }`}>
                              {CAT_LABELS[cat] ?? cat} ({count})
                            </button>
                          );
                        })}
                      </div>
                    );
                  })()}

                  {(() => {
                    const filtered = tarifCatFilter === 'tous' ? plans : plans.filter(p => p.profil_type === tarifCatFilter);
                    const groups: { cat: string; items: PlanAdmin[] }[] = [];
                    for (const plan of filtered) {
                      const g = groups.find(x => x.cat === plan.profil_type);
                      if (g) g.items.push(plan); else groups.push({ cat: plan.profil_type, items: [plan] });
                    }
                    if (groups.length === 0) {
                      return <p className="text-center text-gray-400 py-6">Aucun plan trouvé — vérifiez que la table plans_tarifaires existe et contient des données.</p>;
                    }
                    return (
                      <div className="flex flex-col gap-6">
                        {groups.map(({ cat, items }) => (
                          <div key={cat}>
                            {tarifCatFilter === 'tous' && (
                              <h3 className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2 pl-1">
                                {CAT_LABELS[cat] ?? cat} · {items.length} formule{items.length > 1 ? 's' : ''}
                              </h3>
                            )}
                            <div className="flex flex-col gap-3">
                              {items.map(plan => editingPlan?.id === plan.id ? (
                      <div key={plan.id} className="bg-white rounded-2xl border-2 border-[#0C5C6C] p-5 space-y-3">
                        <p className="font-bold text-[#0C5C6C]" style={{ fontFamily: 'Galey, sans-serif' }}>Éditer — {plan.plan_code}</p>
                        <div className="grid grid-cols-2 gap-3">
                          <label className="block">
                            <span className="text-xs text-gray-400">Label</span>
                            <input className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5"
                              value={editingPlan.label}
                              onChange={e => setEditingPlan({ ...editingPlan, label: e.target.value })} />
                          </label>
                          <label className="block">
                            <span className="text-xs text-gray-400">Prix mensuel (€)</span>
                            <input type="number" min="0" step="0.01" className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5"
                              value={editingPlan.prix_mensuel}
                              onChange={e => setEditingPlan({ ...editingPlan, prix_mensuel: parseFloat(e.target.value) || 0 })} />
                          </label>
                          <label className="block">
                            <span className="text-xs text-gray-400">Prix annuel (€/an)</span>
                            <input type="number" min="0" step="0.01" className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5"
                              value={editingPlan.prix_annuel}
                              onChange={e => setEditingPlan({ ...editingPlan, prix_annuel: parseFloat(e.target.value) || 0 })} />
                          </label>
                          <label className="block">
                            <span className="text-xs text-gray-400">Max annonces (-1 = illimité)</span>
                            <input type="number" className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5"
                              value={editingPlan.max_annonces}
                              onChange={e => setEditingPlan({ ...editingPlan, max_annonces: parseInt(e.target.value) || -1 })} />
                          </label>
                          <label className="block">
                            <span className="text-xs text-gray-400">Durée annonce (jours)</span>
                            <input type="number" min="1" className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5"
                              value={editingPlan.duree_annonce_jours}
                              onChange={e => setEditingPlan({ ...editingPlan, duree_annonce_jours: parseInt(e.target.value) || 30 })} />
                          </label>
                          <label className="flex items-center gap-2 mt-4">
                            <input type="checkbox" checked={editingPlan.auto_publish}
                              onChange={e => setEditingPlan({ ...editingPlan, auto_publish: e.target.checked })}
                              className="w-4 h-4 accent-[#0C5C6C]" />
                            <span className="text-sm text-gray-700">Publication automatique</span>
                          </label>
                        </div>
                        <label className="block">
                          <span className="text-xs text-gray-400">Stripe Price ID mensuel</span>
                          <input className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5 font-mono"
                            placeholder="Laissez vide — créé automatiquement à l'enregistrement du prix"
                            value={editingPlan.stripe_price_id_mensuel ?? ''}
                            onChange={e => setEditingPlan({ ...editingPlan, stripe_price_id_mensuel: e.target.value })} />
                        </label>
                        <label className="block">
                          <span className="text-xs text-gray-400">Stripe Price ID annuel</span>
                          <input className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5 font-mono"
                            placeholder="Laissez vide — créé automatiquement à l'enregistrement du prix"
                            value={editingPlan.stripe_price_id_annuel ?? ''}
                            onChange={e => setEditingPlan({ ...editingPlan, stripe_price_id_annuel: e.target.value })} />
                        </label>
                        <div className="flex gap-3 pt-1">
                          <button onClick={() => setEditingPlan(null)}
                            className="flex-1 border border-gray-200 text-gray-600 text-sm font-semibold py-2 rounded-xl hover:bg-gray-50"
                            style={{ fontFamily: 'Galey, sans-serif' }}>
                            Annuler
                          </button>
                          <button onClick={() => savePlan(editingPlan)} disabled={tarifSaving}
                            className="flex-1 bg-[#0C5C6C] hover:bg-[#094F5D] disabled:opacity-50 text-white text-sm font-semibold py-2 rounded-xl transition-colors"
                            style={{ fontFamily: 'Galey, sans-serif' }}>
                            {tarifSaving ? '…' : '💾 Enregistrer'}
                          </button>
                        </div>
                      </div>
                    ) : (
                      <div key={plan.id} className={`bg-white rounded-2xl border p-5 flex items-start gap-4 ${plan.actif ? 'border-gray-100' : 'border-dashed border-gray-300 opacity-60'}`}>
                        <div className="flex-1 space-y-1">
                          <div className="flex items-center gap-2">
                            <span className="text-xs bg-[#0C5C6C]/10 text-[#0C5C6C] px-2 py-0.5 rounded-full font-semibold capitalize">{plan.profil_type}</span>
                            <p className="font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>{plan.label}</p>
                            <span className="text-xs bg-gray-100 text-gray-500 px-2 py-0.5 rounded-full font-mono">{plan.plan_code}</span>
                            {!plan.actif && <span className="text-xs bg-red-100 text-red-500 px-2 py-0.5 rounded-full">Inactif</span>}
                          </div>
                          <p className="text-sm text-gray-600">
                            {plan.prix_mensuel === 0 ? 'Gratuit' : `${plan.prix_mensuel} €/mois`}
                            {plan.prix_annuel > 0 && ` · ${plan.prix_annuel} €/an`}
                          </p>
                          {plan.profil_type === 'eleveur' && (
                            <p className="text-xs text-gray-400">
                              {plan.max_annonces === -1 ? 'Illimité' : `${plan.max_annonces} annonces`} · {plan.duree_annonce_jours}j · {plan.auto_publish ? 'Auto-publish' : 'Validation admin'}
                            </p>
                          )}
                          {plan.stripe_price_id_mensuel && (
                            <p className="text-xs font-mono text-gray-300 truncate">Stripe: {plan.stripe_price_id_mensuel}</p>
                          )}
                        </div>
                        <button onClick={() => setEditingPlan(plan)}
                          className="px-4 py-1.5 border border-gray-200 text-gray-600 text-xs font-semibold rounded-xl hover:border-[#0C5C6C] hover:text-[#0C5C6C] transition-colors"
                          style={{ fontFamily: 'Galey, sans-serif' }}>
                          ✏️ Modifier
                        </button>
                      </div>
                              ))}
                            </div>
                          </div>
                        ))}
                      </div>
                    );
                  })()}
                </section>

                {/* Produits ponctuels */}
                <section>
                  <h2 className="font-bold text-[#1F2A2E] text-lg mb-4" style={{ fontFamily: 'Galey, sans-serif' }}>
                    Produits ponctuels (boosts)
                  </h2>
                  <div className="flex flex-col gap-4">
                    {produits.map(produit => editingProduit?.id === produit.id ? (
                      <div key={produit.id} className="bg-white rounded-2xl border-2 border-[#D97706] p-5 space-y-3">
                        <p className="font-bold text-[#D97706]" style={{ fontFamily: 'Galey, sans-serif' }}>Éditer — {produit.code}</p>
                        <div className="grid grid-cols-2 gap-3">
                          <label className="block">
                            <span className="text-xs text-gray-400">Label</span>
                            <input className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5"
                              value={editingProduit.label}
                              onChange={e => setEditingProduit({ ...editingProduit, label: e.target.value })} />
                          </label>
                          <label className="block">
                            <span className="text-xs text-gray-400">Prix (€)</span>
                            <input type="number" min="0" step="0.01" className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5"
                              value={editingProduit.prix}
                              onChange={e => setEditingProduit({ ...editingProduit, prix: parseFloat(e.target.value) || 0 })} />
                          </label>
                          <label className="block">
                            <span className="text-xs text-gray-400">Durée (heures, vide = permanent)</span>
                            <input type="number" min="1" className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5"
                              value={editingProduit.duree_heures ?? ''}
                              onChange={e => setEditingProduit({ ...editingProduit, duree_heures: e.target.value ? parseInt(e.target.value) : undefined })} />
                          </label>
                          <label className="flex items-center gap-2 mt-4">
                            <input type="checkbox" checked={editingProduit.actif}
                              onChange={e => setEditingProduit({ ...editingProduit, actif: e.target.checked })}
                              className="w-4 h-4 accent-[#D97706]" />
                            <span className="text-sm text-gray-700">Actif</span>
                          </label>
                        </div>
                        <label className="block">
                          <span className="text-xs text-gray-400">Description</span>
                          <input className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5"
                            value={editingProduit.description ?? ''}
                            onChange={e => setEditingProduit({ ...editingProduit, description: e.target.value })} />
                        </label>
                        <label className="block">
                          <span className="text-xs text-gray-400">Stripe Price ID (vide = créé automatiquement à l&apos;enregistrement)</span>
                          <input className="w-full border border-gray-200 rounded-xl px-3 py-1.5 text-sm mt-0.5 font-mono"
                            value={editingProduit.stripe_price_id ?? ''}
                            onChange={e => setEditingProduit({ ...editingProduit, stripe_price_id: e.target.value })} />
                        </label>
                        <div className="flex gap-3 pt-1">
                          <button onClick={() => setEditingProduit(null)}
                            className="flex-1 border border-gray-200 text-gray-600 text-sm font-semibold py-2 rounded-xl hover:bg-gray-50"
                            style={{ fontFamily: 'Galey, sans-serif' }}>
                            Annuler
                          </button>
                          <button onClick={() => saveProduit(editingProduit)} disabled={tarifSaving}
                            className="flex-1 bg-[#D97706] hover:bg-[#B45309] disabled:opacity-50 text-white text-sm font-semibold py-2 rounded-xl transition-colors"
                            style={{ fontFamily: 'Galey, sans-serif' }}>
                            {tarifSaving ? '…' : '💾 Enregistrer'}
                          </button>
                        </div>
                      </div>
                    ) : (
                      <div key={produit.id} className={`bg-white rounded-2xl border p-5 flex items-start gap-4 ${produit.actif ? 'border-gray-100' : 'border-dashed border-gray-300 opacity-60'}`}>
                        <div className="flex-1 space-y-1">
                          <div className="flex items-center gap-2">
                            <p className="font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>{produit.label}</p>
                            <span className="text-xs bg-gray-100 text-gray-500 px-2 py-0.5 rounded-full font-mono">{produit.code}</span>
                            {!produit.actif && <span className="text-xs bg-red-100 text-red-500 px-2 py-0.5 rounded-full">Inactif</span>}
                          </div>
                          <p className="text-sm text-gray-600">{produit.prix} € · {produit.duree_heures ? `${produit.duree_heures}h` : 'Permanent'}</p>
                          {produit.description && <p className="text-xs text-gray-400">{produit.description}</p>}
                          {produit.stripe_price_id && (
                            <p className="text-xs font-mono text-gray-300 truncate">Stripe: {produit.stripe_price_id}</p>
                          )}
                        </div>
                        <button onClick={() => setEditingProduit(produit)}
                          className="px-4 py-1.5 border border-gray-200 text-gray-600 text-xs font-semibold rounded-xl hover:border-[#D97706] hover:text-[#D97706] transition-colors"
                          style={{ fontFamily: 'Galey, sans-serif' }}>
                          ✏️ Modifier
                        </button>
                      </div>
                    ))}
                    {produits.length === 0 && <p className="text-center text-gray-400 py-6">Aucun produit trouvé — vérifiez la table produits_ponctuels.</p>}
                  </div>
                </section>
              </>
            )}
          </div>
        )}

        {/* ─── Signalements conversations ─────────────────────────────────── */}
        {tab === 'signalements_conv' && (
          <div className="max-w-5xl mx-auto">
            {/* Filtres */}
            <div className="flex gap-2 mb-5 flex-wrap">
              {(['pending', 'reviewed', 'dismissed'] as const).map(s => (
                <button key={s}
                  onClick={() => { setConvFilter(s); loadConvReports(s); }}
                  className={`px-4 py-1.5 rounded-full text-sm font-semibold border transition-colors ${
                    convFilter === s
                      ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]'
                      : 'bg-white text-gray-600 border-gray-200 hover:border-[#0C5C6C]'
                  }`}
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  {s === 'pending' ? '⏳ En attente' : s === 'reviewed' ? '✅ Traités' : '❌ Rejetés'}
                </button>
              ))}
              <button onClick={() => loadConvReports(convFilter)}
                className="ml-auto px-3 py-1.5 text-sm text-gray-500 border border-gray-200 rounded-full hover:bg-gray-50 bg-white"
                title="Rafraîchir">↺</button>
            </div>

            <div className="flex gap-4">
              {/* Liste */}
              <div className="flex-1 min-w-0 space-y-3">
                {convLoading ? (
                  <div className="flex justify-center py-16">
                    <div className="w-8 h-8 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
                  </div>
                ) : convReports.length === 0 ? (
                  <div className="bg-white rounded-2xl p-12 text-center shadow-sm border border-gray-100">
                    <div className="text-3xl mb-2">{convFilter === 'pending' ? '🎉' : '📭'}</div>
                    <p className="text-gray-500">
                      {convFilter === 'pending' ? 'Aucune conversation signalée en attente.' : 'Aucun signalement dans cette catégorie.'}
                    </p>
                  </div>
                ) : (
                  convReports.map(report => (
                    <div key={report.id}
                      onClick={() => { setSelectedConvReport(report); loadConvMessages(report.conversation_id); }}
                      className={`bg-white rounded-2xl p-4 shadow-sm border cursor-pointer hover:shadow-md transition-all ${
                        selectedConvReport?.id === report.id ? 'border-[#0C5C6C] ring-1 ring-[#0C5C6C]' : 'border-gray-100'
                      }`}>
                      <div className="flex items-start gap-3">
                        <div className="w-10 h-10 rounded-full bg-red-100 flex items-center justify-center text-lg flex-shrink-0">💬</div>
                        <div className="flex-1 min-w-0">
                          <div className="flex items-center gap-2 flex-wrap">
                            <span className="text-xs px-2 py-0.5 rounded-full font-semibold bg-red-100 text-red-600">{report.reason}</span>
                            <span className={`text-xs px-2 py-0.5 rounded-full font-semibold ${
                              report.status === 'pending' ? 'bg-amber-100 text-amber-700' :
                              report.status === 'reviewed' ? 'bg-green-100 text-green-700' : 'bg-gray-100 text-gray-500'
                            }`}>
                              {report.status === 'pending' ? '⏳ En attente' : report.status === 'reviewed' ? '✅ Traité' : '❌ Rejeté'}
                            </span>
                          </div>
                          {report.details && (
                            <p className="text-xs text-gray-500 mt-1 line-clamp-1">{report.details}</p>
                          )}
                          {convCtx[report.id] ? (
                            <p className="text-xs text-gray-600 mt-1">
                              Signalé par <span className="font-semibold">{convCtx[report.id].reporter.nom}</span>
                              {convCtx[report.id].signale && <> · concerne <span className="font-semibold text-red-700">{convCtx[report.id].signale!.nom}</span>
                                {convCtx[report.id].signale!.nb_valides > 0 && <span className="ml-1 text-[11px] px-1.5 py-0.5 rounded-full bg-red-100 text-red-700 font-semibold">
                                  {convCtx[report.id].signale!.nb_valides} signalement{convCtx[report.id].signale!.nb_valides > 1 ? 's' : ''} validé{convCtx[report.id].signale!.nb_valides > 1 ? 's' : ''}</span>}</>}
                            </p>
                          ) : (
                            <p className="text-xs text-gray-400 mt-1 font-mono truncate">Conv: {report.conversation_id.slice(0, 16)}…</p>
                          )}
                          <p className="text-xs text-gray-400 mt-0.5">
                            {new Date(report.created_at).toLocaleDateString('fr-FR', { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })}
                          </p>
                        </div>
                        {report.status === 'pending' && (
                          <div className="flex flex-col gap-1.5 flex-shrink-0" onClick={e => e.stopPropagation()}>
                            <button
                              onClick={() => handleConvReportAction(report, 'reviewed')}
                              disabled={convSaving === report.id}
                              className="px-3 py-1 bg-green-100 text-green-700 text-xs font-semibold rounded-lg hover:bg-green-200 disabled:opacity-50"
                              style={{ fontFamily: 'Galey, sans-serif' }}>
                              {convSaving === report.id ? '…' : '✅ Traité'}
                            </button>
                            <button
                              onClick={() => handleConvReportAction(report, 'dismissed')}
                              disabled={convSaving === report.id}
                              className="px-3 py-1 bg-gray-100 text-gray-500 text-xs font-semibold rounded-lg hover:bg-gray-200 disabled:opacity-50"
                              style={{ fontFamily: 'Galey, sans-serif' }}>
                              ❌ Rejeter
                            </button>
                          </div>
                        )}
                      </div>
                    </div>
                  ))
                )}
              </div>

              {/* Fenêtre conversation : messages à gauche (toute la hauteur), personnes et décision à droite */}
              {selectedConvReport && (
                <div className="fixed inset-0 z-50 bg-black/50 flex items-center justify-center p-3 sm:p-6"
                  onClick={() => { setSelectedConvReport(null); setConvMessages([]); }}>
                <div className="bg-white rounded-2xl shadow-2xl w-full max-w-6xl h-[92vh] flex flex-col overflow-hidden"
                  onClick={e => e.stopPropagation()}>
                  <div className="flex items-center gap-2 px-5 py-3 border-b border-gray-100">
                    <span className="text-base font-bold text-[#0C5C6C]" style={{ fontFamily: 'Galey, sans-serif' }}>
                      Conversation signalée
                    </span>
                    <span className="text-xs text-gray-400">
                      le {new Date(selectedConvReport.created_at).toLocaleDateString('fr-FR', { day: '2-digit', month: 'long', year: 'numeric', hour: '2-digit', minute: '2-digit' })}
                    </span>
                    <button onClick={() => { setSelectedConvReport(null); setConvMessages([]); }}
                      className="ml-auto text-gray-400 hover:text-gray-600 text-xl" aria-label="Fermer">✕</button>
                  </div>
                  <div className="flex-1 min-h-0 flex flex-col md:flex-row">
                  {/* Messages */}
                  <div className="flex-1 min-h-0 flex flex-col md:border-r border-gray-100">
                  <p className="px-5 pt-3 text-xs font-bold text-gray-500">
                    {convMessages.length} message{convMessages.length > 1 ? 's' : ''} — en rouge, ceux de la personne signalée
                  </p>
                  <div className="flex-1 min-h-[30vh] p-5 pt-2 space-y-3 overflow-y-auto bg-[#FAFAFA]">
                    {convMessagesLoading ? (
                      <div className="flex justify-center py-8">
                        <div className="w-6 h-6 border-4 border-[#A7C79A] border-t-transparent rounded-full animate-spin" />
                      </div>
                    ) : convMessages.length === 0 ? (
                      <p className="text-center text-gray-400 text-sm py-8">Aucun message trouvé.</p>
                    ) : (
                      convMessages.map(msg => {
                        const isReport = msg.sender_id === selectedConvReport.reported_by_uid;
                        const auteurNom = isReport ? convCtx[selectedConvReport.id]?.reporter.nom : convCtx[selectedConvReport.id]?.signale?.nom;
                        const time = new Date(msg.created_at).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' });
                        const date = new Date(msg.created_at).toLocaleDateString('fr-FR', { day: '2-digit', month: 'short', year: 'numeric' });
                        return (
                          <div key={msg.id} className={`flex ${isReport ? 'justify-end' : 'justify-start'}`}>
                            <div className={`max-w-[80%] rounded-2xl px-4 py-2.5 text-[15px] leading-relaxed ${
                              isReport ? 'bg-[#0C5C6C] text-white' : 'bg-red-50 text-gray-900 border border-red-200'
                            }`}>
                              {auteurNom && <p className={`text-[11px] font-semibold mb-0.5 ${isReport ? 'text-white/70' : 'text-red-700'}`}>{auteurNom}</p>}
                              {msg.msg_type === 'image' ? (
                                msg.image_url
                                  // eslint-disable-next-line @next/next/no-img-element
                                  ? <a href={msg.image_url} target="_blank" rel="noopener"><img src={msg.image_url} alt="" className="max-h-72 rounded-lg object-contain" /></a>
                                  : <span className="text-xs opacity-75">Image</span>
                              ) : msg.msg_type === 'location' ? (
                                <span className="text-xs opacity-75">Position partagée</span>
                              ) : msg.msg_type === 'animal_card' ? (
                                <span className="text-xs opacity-75">Fiche animal partagée</span>
                              ) : (
                                <p className="break-words whitespace-pre-wrap" style={{ fontFamily: 'Galey, sans-serif' }}>{msg.text}</p>
                              )}
                              <p className={`text-[10px] mt-1 ${isReport ? 'text-white/60' : 'text-gray-400'}`}>{date} {time}</p>
                            </div>
                          </div>
                        );
                      })
                    )}
                  </div>
                  </div>

                  {/* Personnes, motif, décision */}
                  <div className="w-full md:w-[420px] flex-shrink-0 overflow-y-auto p-4 space-y-3 border-t md:border-t-0 border-gray-100">
                    {(() => {
                      const ctx = convCtx[selectedConvReport.id];
                      const carte = (titre: string, p: PersonneSignalement, rouge?: boolean) => (
                        <div className={`rounded-xl border px-3 py-2 ${rouge ? 'border-red-200 bg-red-50' : 'border-gray-100 bg-gray-50'}`}>
                          <p className="text-[11px] text-gray-500">{titre}</p>
                          <p className="text-sm font-semibold text-[#1F2A2E]">
                            {p.nom}{p.profil ? <span className="text-xs font-normal text-gray-500"> · {CAT_LABELS[p.profil] ?? p.profil}</span> : null}
                          </p>
                          <div className="flex flex-wrap items-center gap-x-3 gap-y-1 mt-0.5">
                            <Link href={`/profil/${p.uid}`} target="_blank" className="text-xs text-[#0C5C6C] hover:underline font-semibold">Voir le profil ↗</Link>
                            <span className={`text-xs font-semibold ${p.nb_valides ? 'text-red-700' : 'text-gray-400'}`}>
                              {p.nb_valides ? `Signalé ${p.nb_valides} fois (validé)` : 'Jamais signalé (validé)'}
                            </span>
                          </div>
                          <CompteursSignalements faits={p.faits} />
                        </div>
                      );
                      return ctx ? (
                        <div className="space-y-2">
                          {carte('Signalé par', ctx.reporter)}
                          {ctx.signale ? carte('Personne signalée', ctx.signale, true) : <p className="text-xs text-gray-400">Personne signalée introuvable.</p>}
                        </div>
                      ) : <p className="text-xs text-gray-400 font-mono break-all">{selectedConvReport.conversation_id}</p>;
                    })()}
                    <div className="rounded-xl bg-amber-50 border border-amber-100 px-3 py-2">
                      <p className="text-xs font-semibold text-amber-800">Motif : {selectedConvReport.reason}</p>
                      {selectedConvReport.details && <p className="text-xs text-amber-900 mt-0.5 whitespace-pre-wrap">{selectedConvReport.details}</p>}
                    </div>
                    {selectedConvReport.status === 'pending' && (<>
                      <DecisionConversation key={selectedConvReport.id} report={selectedConvReport}
                        signale={convCtx[selectedConvReport.id]?.signale ?? null}
                        reporter={convCtx[selectedConvReport.id]?.reporter ?? null}
                        onSupprimerCompte={supprimerCompteUid}
                        onFait={resume => {
                          const id = selectedConvReport.id;
                          setConvReports(prev => prev.filter(r => r.id !== id));
                          setSelectedConvReport(null); setConvMessages([]);
                          alert(`Signalement traité : ${resume}.`);
                        }} />
                      <div className="flex gap-2">
                        <button
                          onClick={() => handleConvReportAction(selectedConvReport, 'reviewed')}
                          disabled={convSaving === selectedConvReport.id}
                          className="flex-1 py-2 bg-green-100 text-green-700 text-xs font-semibold rounded-lg hover:bg-green-200 disabled:opacity-40 transition-colors"
                          style={{ fontFamily: 'Galey, sans-serif' }}>
                          Traité sans action
                        </button>
                        <button
                          onClick={() => handleConvReportAction(selectedConvReport, 'dismissed')}
                          disabled={convSaving === selectedConvReport.id}
                          className="flex-1 py-2 bg-gray-100 text-gray-600 text-xs font-semibold rounded-lg hover:bg-gray-200 disabled:opacity-40 transition-colors"
                          style={{ fontFamily: 'Galey, sans-serif' }}>
                          Rejeter sans action
                        </button>
                      </div>
                    </>)}
                  </div>
                  </div>
                </div>
                </div>
              )}
            </div>
          </div>
        )}

      </main>

      {/* ── Modal annonce détail ──────────────────────────────────────────── */}
      {selectedAnnonceAdmin && (
        <div className="fixed inset-0 bg-black/50 z-50 flex items-center justify-center p-4"
          onClick={() => setSelectedAnnonceAdmin(null)}>
          <div className="bg-white rounded-2xl w-full max-w-md shadow-2xl overflow-hidden"
            onClick={e => e.stopPropagation()}>
            {selectedAnnonceAdmin.photos?.[0] && (
              <img src={selectedAnnonceAdmin.photos[0]} alt="" className="w-full h-48 object-cover" />
            )}
            <div className="px-6 py-4">
              <div className="flex items-start justify-between gap-2 mb-3">
                <div>
                  <p className="font-bold text-[#1F2A2E] text-lg" style={{ fontFamily: 'Galey, sans-serif' }}>
                    {selectedAnnonceAdmin.titre ?? 'Sans titre'}
                  </p>
                  <p className="text-sm text-gray-500">
                    {[selectedAnnonceAdmin.espece, selectedAnnonceAdmin.race].filter(Boolean).join(' · ') || '—'}
                  </p>
                </div>
                <button onClick={() => setSelectedAnnonceAdmin(null)} className="text-gray-400 hover:text-gray-700 text-xl flex-shrink-0">✕</button>
              </div>
              <div className="space-y-1 mb-5">
                <p className="text-xs text-gray-400">
                  <strong>Type :</strong> {selectedAnnonceAdmin.type_vente ?? '—'}
                </p>
                <p className="text-xs text-gray-400">
                  <strong>Éleveur :</strong> {selectedAnnonceAdmin.nom_eleveur ?? selectedAnnonceAdmin.uid_eleveur ?? '—'}
                </p>
                <p className="text-xs text-gray-400">
                  <strong>Déposée le :</strong> {selectedAnnonceAdmin.created_at ? new Date(selectedAnnonceAdmin.created_at).toLocaleString('fr-FR') : '—'}
                </p>
                {selectedAnnonceAdmin.uid_eleveur && (
                  <Link href={`/elevages/${selectedAnnonceAdmin.uid_eleveur}`} target="_blank"
                    className="inline-block text-xs text-[#0C5C6C] hover:underline font-semibold mt-1">
                    Voir le profil éleveur ↗
                  </Link>
                )}
              </div>
              <div className="flex gap-3">
                <button
                  onClick={() => rejectAnnonce(selectedAnnonceAdmin.id)}
                  disabled={annonceSaving === selectedAnnonceAdmin.id}
                  className="flex-1 border border-red-200 text-red-600 hover:bg-red-50 disabled:opacity-50 text-sm font-semibold py-2.5 rounded-xl transition-colors"
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  ❌ Refuser
                </button>
                <button
                  onClick={() => approveAnnonce(selectedAnnonceAdmin.id)}
                  disabled={annonceSaving === selectedAnnonceAdmin.id}
                  className="flex-1 bg-[#6E9E57] hover:bg-[#5A8A45] disabled:opacity-50 text-white text-sm font-semibold py-2.5 rounded-xl transition-colors"
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  {annonceSaving === selectedAnnonceAdmin.id ? '…' : '✅ Valider'}
                </button>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* ── Modal signalement ─────────────────────────────────────────────── */}
      {selectedSig && (
        <div className="fixed inset-0 bg-black/50 z-50 flex items-center justify-center p-4"
          onClick={() => setSelectedSig(null)}>
          <div className="bg-white rounded-2xl w-full max-w-2xl shadow-2xl max-h-[92vh] overflow-y-auto"
            onClick={e => e.stopPropagation()}>
            <div className="bg-[#fee2e2] rounded-t-2xl px-6 py-4 flex items-center justify-between">
              <div>
                <p className="font-bold text-red-700" style={{ fontFamily: 'Galey, sans-serif' }}>
                  Signalement — {TARGET_LABELS[selectedSig.target_type]}
                </p>
                <p className="text-xs text-red-500 font-mono mt-0.5">{selectedSig.target_id}</p>
              </div>
              <button onClick={() => setSelectedSig(null)} className="text-gray-500 hover:text-gray-800 text-xl">✕</button>
            </div>
            <div className="p-6 space-y-4">
              <InfoRow label="Raison" value={RAISON_LABELS[selectedSig.raison] ?? selectedSig.raison} />
              {selectedSig.description && <InfoRow label="Description" value={selectedSig.description} />}
              <SigLiens sig={selectedSig} ctx={sigContexte[selectedSig.id]} detail />
              {sigContexte[selectedSig.id] && (() => {
                const c = sigContexte[selectedSig.id];
                return (
                  <div className="space-y-2">
                    {c.auteur_nb_valides != null && (
                      <p className={`text-xs font-semibold ${c.auteur_nb_valides ? 'text-red-700' : 'text-gray-400'}`}>
                        {selectedSig.target_type === 'user' ? 'Profil signalé' : 'Auteur'} : {c.auteur_nb_valides ? `signalé ${c.auteur_nb_valides} fois (validé)` : 'jamais signalé (validé)'}
                      </p>
                    )}
                    <div className="rounded-xl border border-gray-100 bg-gray-50 px-3 py-2">
                      <p className="text-[11px] text-gray-500">Signalé par</p>
                      <p className="text-sm font-semibold text-[#1F2A2E]">{c.reporter.nom}</p>
                      <div className="flex flex-wrap items-center gap-x-3 mt-0.5">
                        <Link href={`/profil/${c.reporter.uid}`} target="_blank" className="text-xs text-[#0C5C6C] hover:underline font-semibold">Voir le profil ↗</Link>
                        {c.reporter.nb_valides != null && (
                          <span className={`text-xs font-semibold ${c.reporter.nb_valides ? 'text-red-700' : 'text-gray-400'}`}>
                            {c.reporter.nb_valides ? `Signalé ${c.reporter.nb_valides} fois (validé)` : 'Jamais signalé (validé)'}
                          </span>
                        )}
                      </div>
                      <CompteursSignalements faits={c.reporter.faits} />
                    </div>
                  </div>
                );
              })()}
              <InfoRow label="Date" value={new Date(selectedSig.created_at).toLocaleString('fr-FR')} />
              {selectedSig.target_type === 'annonce' && (
                <Link href={`/annonces/${selectedSig.target_id}`} target="_blank"
                  className="inline-block text-sm text-[#0C5C6C] hover:underline font-semibold">
                  Voir l'annonce ↗
                </Link>
              )}
              {selectedSig.statut === 'en_attente' && (
                <PanneauSanction key={selectedSig.id} sig={selectedSig} ctx={sigContexte[selectedSig.id]} onFait={(resume) => {
                  setSignalements(prev => prev.filter(s => s.id !== selectedSig.id));
                  if (stats) setStats(prev => prev ? { ...prev, signalementsEnAttente: Math.max(0, prev.signalementsEnAttente - 1) } : prev);
                  setSelectedSig(null);
                  alert(`Décision appliquée : ${resume || 'signalement traité'}. La personne a été prévenue.`);
                }} />
              )}
              {selectedSig.statut === 'en_attente' && (
                <>
                  <div>
                    <label className="text-xs text-gray-400 block mb-1">Note admin (sans suite / rejet)</label>
                    <textarea
                      value={adminNote}
                      onChange={e => setAdminNote(e.target.value)}
                      rows={2}
                      placeholder="Raison de la décision…"
                      className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#6E9E57] resize-none"
                    />
                  </div>
                  <div className="flex gap-3 pt-2">
                    <button
                      onClick={() => handleSigAction(selectedSig, 'rejete')}
                      disabled={sigSaving}
                      className="flex-1 border border-gray-200 text-gray-600 text-sm font-semibold py-2.5 rounded-xl hover:bg-gray-50 disabled:opacity-50 transition-colors"
                      style={{ fontFamily: 'Galey, sans-serif' }}>
                      ❌ Rejeter
                    </button>
                    <button
                      onClick={() => handleSigAction(selectedSig, 'traite')}
                      disabled={sigSaving}
                      className="flex-1 bg-[#6E9E57] hover:bg-[#5A8A45] disabled:opacity-50 text-white text-sm font-semibold py-2.5 rounded-xl transition-colors"
                      style={{ fontFamily: 'Galey, sans-serif' }}>
                      {sigSaving ? '…' : '✅ Marquer traité'}
                    </button>
                  </div>
                </>
              )}
              {selectedSig.statut !== 'en_attente' && (
                <div className="bg-gray-50 rounded-xl p-3 text-sm text-gray-600">
                  <p>Traité le {selectedSig.handled_at ? new Date(selectedSig.handled_at).toLocaleDateString('fr-FR') : '—'}</p>
                  {selectedSig.admin_note && <p className="mt-1 italic">"{selectedSig.admin_note}"</p>}
                </div>
              )}
            </div>
          </div>
        </div>
      )}

      {/* ── Modal dossier détail ─────────────────────────────────────────── */}
      {selectedDossier && !showRefusModal && (
        <div className="fixed inset-0 bg-black/50 z-50 flex items-center justify-center p-4"
          onClick={() => setSelectedDossier(null)}>
          <div className="bg-white rounded-2xl w-full max-w-lg shadow-2xl max-h-[90vh] overflow-y-auto"
            onClick={e => e.stopPropagation()}>
            <div className="bg-[#A7C79A] rounded-t-2xl px-6 py-4 flex items-center gap-4">
              <div className="w-12 h-12 rounded-full bg-[#0C5C6C] flex items-center justify-center flex-shrink-0">
                <span className="text-white text-xl">{selectedDossier.isElevage ? '🌿' : '💼'}</span>
              </div>
              <div className="flex-1 min-w-0">
                <p className="font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>
                  {[selectedDossier.firstname, selectedDossier.lastname].filter(Boolean).join(' ') || 'Nom inconnu'}
                </p>
                {selectedDossier.nameElevage && <p className="text-sm text-[#0C5C6C]">{selectedDossier.nameElevage}</p>}
                <p className="text-xs text-gray-600">{selectedDossier.email}</p>
              </div>
              <button onClick={() => setSelectedDossier(null)} className="text-gray-600 hover:text-gray-900 text-xl">✕</button>
            </div>
            <div className="p-6 space-y-4">
              <Section title="Contacter le professionnel">
                <ContactDossier d={selectedDossier} complet />
              </Section>
              <Section title="Informations">
                <InfoRow label="Rôle" value={selectedDossier.isElevage ? 'Éleveur' : 'Professionnel'} />
                {selectedDossier.siret && <InfoRow label="SIRET/SIREN" value={selectedDossier.siret} mono />}
                {selectedDossier.acaced && <InfoRow label="ACACED" value={selectedDossier.acaced} mono />}
                {selectedDossier.acacedDateObtention && (
                  <InfoRow label="ACACED obtenu le" value={new Date(selectedDossier.acacedDateObtention).toLocaleDateString('fr-FR')} />
                )}
                {selectedDossier.acacedDateRenewal && (
                  <InfoRow label="Formation d'actualisation le" value={new Date(selectedDossier.acacedDateRenewal).toLocaleDateString('fr-FR')} />
                )}
                {(() => {
                  const e = etatAcaced(selectedDossier);
                  return e ? (
                    <div className={`rounded-xl px-3 py-2 text-sm font-medium ${e.fond}`}>{e.long}</div>
                  ) : null;
                })()}
                {selectedDossier.catPro && <InfoRow label="Catégorie" value={CAT_LABELS[selectedDossier.catPro] ?? selectedDossier.catPro} />}
                {selectedDossier.professionPro && <InfoRow label="Profession" value={selectedDossier.professionPro} />}
                {selectedDossier.createdAt && (
                  <InfoRow label="Dossier déposé" value={new Date(selectedDossier.createdAt).toLocaleString('fr-FR')} />
                )}
                {selectedDossier.rejectionReason && (
                  <div className="bg-red-50 border border-red-200 rounded-xl px-3 py-2">
                    <p className="text-xs text-red-500 font-medium mb-1">Motif de refus</p>
                    <p className="text-sm text-red-700">{selectedDossier.rejectionReason}</p>
                  </div>
                )}
              </Section>

              <Section title="Documents">
                {selectedDossier.kbisUrl ? (
                  <LienDocument href={selectedDossier.kbisUrl} target="_blank" rel="noopener noreferrer"
                    className="flex items-center gap-2 text-sm text-[#0C5C6C] hover:underline font-semibold">
                    📄 Kbis / Justificatif SIRET ↗
                  </LienDocument>
                ) : (
                  <p className="text-sm text-gray-400 italic">Aucun Kbis fourni</p>
                )}
                {selectedDossier.acacedDocUrl ? (
                  <LienDocument href={selectedDossier.acacedDocUrl} target="_blank" rel="noopener noreferrer"
                    className="flex items-center gap-2 text-sm text-[#0C5C6C] hover:underline font-semibold mt-2">
                    📄 Certificat ACACED ↗
                  </LienDocument>
                ) : selectedDossier.acaced ? (
                  <p className="text-sm text-gray-400 italic mt-2">Aucun certificat ACACED fourni</p>
                ) : null}
                {selectedDossier.acacedActuUrl ? (
                  <LienDocument href={selectedDossier.acacedActuUrl} target="_blank" rel="noopener noreferrer"
                    className="flex items-center gap-2 text-sm text-[#0C5C6C] hover:underline font-semibold mt-2">
                    📄 Attestation d&apos;actualisation ACACED ↗
                  </LienDocument>
                ) : selectedDossier.acacedDateRenewal ? (
                  <p className="text-sm text-gray-400 italic mt-2">Attestation d&apos;actualisation non fournie</p>
                ) : null}
                {selectedDossier.diplomeUrl && (
                  <LienDocument href={selectedDossier.diplomeUrl} target="_blank" rel="noopener noreferrer"
                    className="flex items-center gap-2 text-sm text-[#0C5C6C] hover:underline font-semibold mt-2">
                    📄 Diplôme / certificat professionnel ↗
                  </LienDocument>
                )}
                {selectedDossier.statutsUrl && (
                  <LienDocument href={selectedDossier.statutsUrl} target="_blank" rel="noopener noreferrer"
                    className="flex items-center gap-2 text-sm text-[#0C5C6C] hover:underline font-semibold mt-2">
                    📄 Statuts de l&apos;association ↗
                  </LienDocument>
                )}
                {selectedDossier.arretePrefUrl && (
                  <LienDocument href={selectedDossier.arretePrefUrl} target="_blank" rel="noopener noreferrer"
                    className="flex items-center gap-2 text-sm text-[#0C5C6C] hover:underline font-semibold mt-2">
                    📄 Arrêté préfectoral ↗
                  </LienDocument>
                )}
                {selectedDossier.certifications && selectedDossier.certifications.length > 0 && (
                  <div className="mt-3">
                    <p className="text-xs text-gray-400 mb-1">Certifications déclarées</p>
                    {selectedDossier.certifications.map((c, i) => (
                      <p key={i} className="text-sm text-gray-700">
                        • {[c.nom, c.organisme, c.numero].filter(Boolean).join(' — ')}
                      </p>
                    ))}
                  </div>
                )}
              </Section>

              {/* ── Résultat vérification automatique ── */}
              {validationCache[validationKey(selectedDossier)] && (() => {
                const vr = validationCache[validationKey(selectedDossier)];
                return (
                  <div className={`rounded-xl p-3 text-xs ${vr.autoValidated ? 'bg-green-50 border border-green-200' : 'bg-orange-50 border border-orange-200'}`}>
                    <p className="font-bold mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>
                      {vr.autoValidated ? `✅ Vérification réussie (${Math.round(vr.score * 100)}/100)` : `⚠️ Vérification échouée — revue manuelle (${Math.round(vr.score * 100)}/100)`}
                    </p>
                    <ul className="space-y-1 text-gray-700">
                      {vr.reasons.map((r, i) => <li key={i}>{r}</li>)}
                    </ul>
                  </div>
                );
              })()}

              {selectedDossier.rejectionReason ? (
                <button
                  onClick={() => reconsiderDossier(selectedDossier)}
                  disabled={dossierSaving === selectedDossier.uid}
                  className="w-full border border-[#0C5C6C] text-[#0C5C6C] hover:bg-[#0C5C6C10] disabled:opacity-50 text-sm font-semibold py-2.5 rounded-xl transition-colors"
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  {dossierSaving === selectedDossier.uid ? '…' : '↩ Reconsidérer le dossier'}
                </button>
              ) : (
                <>
                  <button
                    onClick={() => runAutoValidate(selectedDossier)}
                    disabled={validationChecking === validationKey(selectedDossier) || dossierSaving === (selectedDossier.isSecondary ? selectedDossier.profileTableId : selectedDossier.uid)}
                    className="w-full bg-[#0C5C6C] hover:bg-[#094F5D] disabled:opacity-50 text-white text-sm font-semibold py-2.5 rounded-xl transition-colors mb-2"
                    style={{ fontFamily: 'Galey, sans-serif' }}>
                    {validationChecking === validationKey(selectedDossier) ? '⏳ Vérification SIRET/RNA en cours…' : '🔍 Vérifier automatiquement (SIRET/RNA)'}
                  </button>
                  <div className="flex gap-3">
                    <button
                      onClick={() => approveDossier(selectedDossier)}
                      disabled={dossierSaving === (selectedDossier.isSecondary ? selectedDossier.profileTableId : selectedDossier.uid)}
                      className="flex-1 bg-[#6E9E57] hover:bg-[#5A8A45] disabled:opacity-50 text-white text-sm font-semibold py-2.5 rounded-xl transition-colors"
                      style={{ fontFamily: 'Galey, sans-serif' }}>
                      {dossierSaving === (selectedDossier.isSecondary ? selectedDossier.profileTableId : selectedDossier.uid) ? '…' : '✅ Forcer la validation'}
                    </button>
                    <button
                      onClick={() => setShowRefusModal(true)}
                      disabled={dossierSaving === (selectedDossier.isSecondary ? selectedDossier.profileTableId : selectedDossier.uid)}
                      className="flex-1 border border-red-200 text-red-600 hover:bg-red-50 disabled:opacity-50 text-sm font-semibold py-2.5 rounded-xl transition-colors"
                      style={{ fontFamily: 'Galey, sans-serif' }}>
                      ❌ Refuser
                    </button>
                  </div>
                </>
              )}
            </div>
          </div>
        </div>
      )}

      {/* ── Modal refus dossier ───────────────────────────────────────────── */}
      {selectedDossier && showRefusModal && (
        <div className="fixed inset-0 bg-black/50 z-50 flex items-center justify-center p-4"
          onClick={() => { setShowRefusModal(false); setRefusMotif(''); }}>
          <div className="bg-white rounded-2xl w-full max-w-md shadow-2xl"
            onClick={e => e.stopPropagation()}>
            <div className="bg-red-50 rounded-t-2xl px-6 py-4 flex items-center justify-between">
              <p className="font-bold text-red-700" style={{ fontFamily: 'Galey, sans-serif' }}>
                Refuser le dossier
              </p>
              <button onClick={() => { setShowRefusModal(false); setRefusMotif(''); }}
                className="text-gray-500 hover:text-gray-800 text-xl">✕</button>
            </div>
            <div className="p-6 space-y-4">
              <p className="text-sm text-gray-600">
                Dossier de <strong>{[selectedDossier.firstname, selectedDossier.lastname].filter(Boolean).join(' ')}</strong>
              </p>
              <div>
                <label className="text-xs text-gray-400 block mb-1">Motif de refus *</label>
                <textarea
                  value={refusMotif}
                  onChange={e => setRefusMotif(e.target.value)}
                  rows={3}
                  placeholder="Ex : Documents manquants, SIRET invalide, activité non conforme…"
                  className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-red-300 resize-none"
                />
              </div>
              <div className="flex gap-3 pt-1">
                <button
                  onClick={() => { setShowRefusModal(false); setRefusMotif(''); }}
                  className="flex-1 border border-gray-200 text-gray-600 text-sm font-semibold py-2.5 rounded-xl hover:bg-gray-50 transition-colors"
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  Annuler
                </button>
                <button
                  onClick={() => refuseDossier(selectedDossier, refusMotif)}
                  disabled={!refusMotif.trim() || dossierSaving === (selectedDossier.isSecondary ? selectedDossier.profileTableId : selectedDossier.uid)}
                  className="flex-1 bg-red-600 hover:bg-red-700 disabled:opacity-50 text-white text-sm font-semibold py-2.5 rounded-xl transition-colors"
                  style={{ fontFamily: 'Galey, sans-serif' }}>
                  {dossierSaving === (selectedDossier.isSecondary ? selectedDossier.profileTableId : selectedDossier.uid) ? '…' : 'Confirmer le refus'}
                </button>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* ── Modal utilisateur ────────────────────────────────────────────── */}
      {selected && user && (
        <ProfileModal
          key={`${selected.uid}-${selected.profileTableId ?? ''}`}
          entry={selected}
          adminUid={user.uid}
          onClose={() => setSelected(null)}
          onSetStatut={s => setStatut(selected, s)}
          onDelete={() => deleteEntry(selected)}
        />
      )}
    </div>
  );
}

// ─── ProfileCard ──────────────────────────────────────────────────────────────

function ProfileCard({ entry, onClick, profileCount, nbSignalements }: { entry: ProfileEntry; onClick: () => void; profileCount?: number; nbSignalements?: number }) {
  const name = [entry.firstName, entry.lastName].filter(Boolean).join(' ') || 'Nom inconnu';
  const statutStyle = STATUT_STYLE[entry.statutPro] ?? STATUT_STYLE.actif;
  const isPro = !!entry.catPro;
  return (
    <div onClick={onClick}
      className="bg-white rounded-2xl shadow-sm p-4 flex items-center gap-4 cursor-pointer hover:shadow-md transition-shadow border border-gray-100">
      <div className="relative flex-shrink-0">
        <div className="w-12 h-12 rounded-full bg-[#0C5C6C] flex items-center justify-center overflow-hidden">
          {entry.photoUrl
            ? <img src={entry.photoUrl} alt={name} className="w-full h-full object-cover" />
            : <span className="text-white text-lg">{entry.isAdmin ? '🛡️' : isPro ? '💼' : entry.isElevage ? '🌿' : '👤'}</span>
          }
        </div>
        {entry.isSecondary && (
          <div className="absolute -bottom-0.5 -right-0.5 w-5 h-5 rounded-full bg-purple-500 border-2 border-white flex items-center justify-center">
            <span className="text-white text-[8px] font-bold">S</span>
          </div>
        )}
      </div>
      <div className="flex-1 min-w-0">
        <p className="font-semibold text-gray-800 truncate" style={{ fontFamily: 'Galey, sans-serif' }}>{name}</p>
        {entry.nameElevage && <p className="text-xs text-[#0C5C6C] truncate">{entry.nameElevage}</p>}
        <p className="text-xs text-gray-400 truncate">{entry.email}</p>
        <div className="flex gap-1.5 flex-wrap mt-1">
          {!!nbSignalements && <Badge label={`${nbSignalements} signalement${nbSignalements > 1 ? 's' : ''} validé${nbSignalements > 1 ? 's' : ''}`} color="#dc2626" />}
          {entry.emailNonValide && <Badge label="E-mail non validé" color="#b45309" />}
          {entry.isSecondary && <Badge label="Secondaire" color="#7c3aed" />}
          {entry.isAdmin && <Badge label="Admin" color="#7c3aed" />}
          {!entry.isSecondary && entry.isElevage && <Badge label="Éleveur" color="#0C5C6C" />}
          {entry.catPro && <Badge label={CAT_LABELS[entry.catPro] ?? entry.catPro} color="#0C5C6C" />}
          {!!profileCount && profileCount > 1 && <Badge label={`${profileCount} profils`} color="#d97706" />}
          {(isPro || entry.isSecondary) && (
            <span className="text-xs px-2 py-0.5 rounded-full font-medium"
              style={{ background: statutStyle.bg, color: statutStyle.color }}>
              {statutStyle.label}
            </span>
          )}
        </div>
      </div>
      <span className="text-gray-300 text-lg flex-shrink-0">›</span>
    </div>
  );
}

// ─── ProfileModal ─────────────────────────────────────────────────────────────

interface Achat {
  id: string; annonce_id: string | null; statut: string;
  date_achat: string; date_expiration: string | null;
  stripe_payment_intent_id: string | null;
  produits_ponctuels: { label: string; prix: number; description: string | null } | null;
}

interface ProfileDetail {
  uid: string;
  user: Record<string, unknown> | null;
  profiles: Record<string, unknown>[];
  abonnements: Record<string, unknown>[];
  plans: { profil_type: string; plan_code: string; label: string; prix_mensuel: number; actif: boolean }[];
  achats: Achat[];
}

function ProfileModal({ entry, adminUid, onClose, onSetStatut, onDelete }: {
  entry: ProfileEntry; adminUid: string; onClose: () => void;
  onSetStatut: (s: string) => Promise<void>; onDelete: () => Promise<void>;
}) {
  const [saving, setSaving] = useState(false);
  const [detail, setDetail] = useState<ProfileDetail | null>(null);
  const [detailErr, setDetailErr] = useState('');
  const statut = entry.statutPro ?? 'actif';
  const name = [entry.firstName, entry.lastName].filter(Boolean).join(' ') || 'Nom inconnu';
  const certifs = (entry.certifications ?? []).map(c => [c.nom, c.organisme].filter(Boolean).join(' — ')).filter(Boolean);
  const isPro = !!entry.catPro;
  async function doStatut(s: string) { setSaving(true); try { await onSetStatut(s); } finally { setSaving(false); } }

  useEffect(() => {
    let alive = true;
    apiFetch(`/api/admin/profil?uid=${adminUid}&targetUid=${entry.uid}`)
      .then(r => r.json())
      .then(j => { if (!alive) return; if (j.error) setDetailErr(j.error); else setDetail(j); })
      .catch(() => { if (alive) setDetailErr('Chargement impossible'); });
    return () => { alive = false; };
  }, [adminUid, entry.uid]);

  const row = detail?.profiles.find(p =>
    (entry.profileTableId && p.id === entry.profileTableId) || (!entry.profileTableId && p.is_main),
  ) ?? detail?.profiles[0];
  const profilType = (row?.profile_type as string) ?? entry.catPro ?? (entry.isElevage ? 'eleveur' : 'particulier');
  const canSubscribe = profilType !== 'particulier';

  return (
    <div className="fixed inset-0 bg-black/40 flex items-center justify-center z-50 p-4" onClick={onClose}>
      <div className="bg-white rounded-2xl shadow-2xl w-full max-w-lg max-h-[90vh] overflow-y-auto"
        onClick={e => e.stopPropagation()}>
        <div className="bg-[#A7C79A] rounded-t-2xl px-6 py-4 flex items-center gap-4">
          <div className="relative">
            <div className="w-14 h-14 rounded-full bg-[#0C5C6C] flex items-center justify-center overflow-hidden">
              {entry.photoUrl
                ? <img src={entry.photoUrl} alt={name} className="w-full h-full object-cover" />
                : <span className="text-white text-2xl">{isPro ? '💼' : entry.isElevage ? '🌿' : '👤'}</span>
              }
            </div>
            {entry.isSecondary && (
              <div className="absolute -bottom-1 -right-1 w-6 h-6 rounded-full bg-purple-500 border-2 border-white flex items-center justify-center">
                <span className="text-white text-[9px] font-bold">S</span>
              </div>
            )}
          </div>
          <div className="flex-1 min-w-0">
            <p className="text-lg font-bold text-gray-800" style={{ fontFamily: 'Galey, sans-serif' }}>{name}</p>
            {entry.nameElevage && <p className="text-sm text-[#0C5C6C]">{entry.nameElevage}</p>}
            <p className="text-xs text-gray-600">{entry.email}</p>
          </div>
          <button onClick={onClose} className="text-gray-600 hover:text-gray-900 text-xl">✕</button>
        </div>
        <div className="p-6 space-y-5">
          {(() => {
            // Statut de compte (actif/suspendu) : disponible pour TOUT type de
            // profil, y compris particulier — un admin doit pouvoir bloquer
            // n'importe quel utilisateur, pas seulement les pros. Refus/En
            // attente restent des notions de validation pro, donc réservées
            // aux profils qui passent par ce workflow.
            const isValidationWorkflow = isPro || entry.isSecondary || entry.isElevage;
            return (
              <Section title="Statut du compte">
                <div className="mb-3 flex items-center gap-2 flex-wrap">
                  {(() => { const s = STATUT_STYLE[statut] ?? STATUT_STYLE.actif; return (
                    <span className="text-sm font-bold px-3 py-1 rounded-full" style={{ background: s.bg, color: s.color }}>{s.label}</span>
                  ); })()}
                  {entry.isPremium && (
                    <span className="text-sm font-bold px-3 py-1 rounded-full" style={{ background: '#fef3c7', color: '#d97706' }}>★ Premium</span>
                  )}
                  {!entry.isPremium && statut === 'actif' && entry.siret && (
                    <span className="text-sm font-bold px-3 py-1 rounded-full" style={{ background: '#dbeafe', color: '#2563eb' }}>✓ Vérifié</span>
                  )}
                </div>
                <div className="flex gap-2 flex-wrap">
                  {statut !== 'actif'      && <ActionBtn label="✅ Activer"     color="#16a34a" onClick={() => doStatut('actif')}      disabled={saving} />}
                  {statut !== 'suspendu'   && <ActionBtn label="⏸ Suspendre"   color="#ea580c" onClick={() => doStatut('suspendu')}   disabled={saving} />}
                  {isValidationWorkflow && statut !== 'refuse'     && <ActionBtn label="❌ Refuser"     color="#dc2626" onClick={() => doStatut('refuse')}     disabled={saving} />}
                  {isValidationWorkflow && statut !== 'en_attente' && <ActionBtn label="⏳ En attente" color="#2563eb" onClick={() => doStatut('en_attente')} disabled={saving} />}
                </div>
              </Section>
            );
          })()}

          {/* ── Abonnement / plan ── */}
          {canSubscribe && (
            <Section title="Abonnement">
              {!detail && !detailErr && <p className="text-xs text-gray-400">Chargement…</p>}
              {detailErr && <p className="text-xs text-red-500">{detailErr}</p>}
              {detail && (() => {
                const actifs = detail.abonnements.filter(a => a.statut === 'actif');
                return (
                  <>
                    {actifs.length > 0 && (
                      <div className="mb-3 space-y-1.5">
                        {actifs.map(a => {
                          const fin = a.date_fin as string | null;
                          const expire = fin && new Date(fin) < new Date();
                          return (
                            <div key={a.id as string} className="flex items-center gap-2 text-sm bg-gray-50 rounded-lg px-3 py-1.5 flex-wrap">
                              <Badge label={CAT_LABELS[a.profil_type as string] ?? (a.profil_type as string)} color="#0C5C6C" />
                              <span className="font-medium text-[#d97706]">{a.plan_code as string}</span>
                              <span className="text-xs text-gray-400">{(a.periodicite as string) ?? '—'}</span>
                              <span className="text-xs text-gray-400">{a.stripe_subscription_id ? 'Stripe' : 'manuel'}</span>
                              <span className={`ml-auto text-xs ${expire ? 'text-red-500 font-semibold' : 'text-gray-500'}`}>
                                {fin ? `${expire ? '⚠ expiré le' : 'fin'} ${new Date(fin).toLocaleDateString('fr-FR')}` : 'sans échéance'}
                              </span>
                            </div>
                          );
                        })}
                      </div>
                    )}
                    <PlanEditor
                      adminUid={adminUid}
                      targetUid={entry.uid}
                      profilType={profilType}
                      profileId={(row?.id as string) ?? entry.profileTableId ?? null}
                      plans={detail.plans}
                      abonnements={detail.abonnements as never}
                      onChanged={abos => setDetail(d => d ? { ...d, abonnements: abos as never } : d)}
                    />
                  </>
                );
              })()}
            </Section>
          )}

          {/* ── Paiements (achats ponctuels — boosts, annonces supplémentaires…) ── */}
          {detail && detail.achats.length > 0 && (
            <Section title={`Paiements (${detail.achats.length})`}>
              <div className="space-y-1.5">
                {detail.achats.map(a => {
                  const s = ACHAT_STATUT_STYLE[a.statut] ?? ACHAT_STATUT_STYLE.paye;
                  return (
                    <div key={a.id} className="flex items-center gap-2 text-sm bg-gray-50 rounded-lg px-3 py-1.5 flex-wrap">
                      <span className="font-medium text-gray-700">{a.produits_ponctuels?.label ?? 'Achat'}</span>
                      <span className="text-xs text-gray-400">
                        {a.produits_ponctuels?.prix != null ? `${a.produits_ponctuels.prix} €` : ''}
                      </span>
                      <span className="text-xs px-2 py-0.5 rounded-full font-medium" style={{ background: s.bg, color: s.color }}>{s.label}</span>
                      <span className="ml-auto text-xs text-gray-500">
                        {new Date(a.date_achat).toLocaleDateString('fr-FR')}
                      </span>
                    </div>
                  );
                })}
              </div>
            </Section>
          )}

          {/* ── Identité & facturation ── */}
          {detail && row && (isPro || entry.isElevage || entry.isSecondary) && (
            <Section title="Identité & facturation">
              <InfoRow label="SIRET" value={(row.siret as string) || '—'} mono />
              <div className="grid grid-cols-2 gap-2">
                <InfoRow label="Forme juridique" value={(row.forme_juridique_pro as string) || '—'} />
                <InfoRow label="N° TVA" value={(row.numero_tva as string) || '—'} />
                <InfoRow label="RCS" value={(row.rcs_pro as string) || '—'} />
                <InfoRow label="Capital" value={(row.capital_social_pro as string) || '—'} />
                <InfoRow label="RNA" value={(row.rna as string) || '—'} />
                <InfoRow label="Régime TVA" value={(row.regime_tva_pro as string) || '—'} />
              </div>
              <InfoRow label="ACACED"
                value={[(row.acaced_numero as string) || (row.acaced as string), row.acaced_date_obtention as string]
                  .filter(Boolean).join(' · ') || '—'} />
              <InfoRow label="Adresse"
                value={(row.adresse as string)
                  || [row.rue, row.code_postal, row.ville].filter(Boolean).join(', ') || '—'} />
              <div className="grid grid-cols-2 gap-2">
                <InfoRow label="IBAN" value={(row.iban_pro as string) || '—'} mono />
                <InfoRow label="BIC" value={(row.bic_pro as string) || '—'} mono />
              </div>
              <InfoRow label="Inscrit le"
                value={row.created_at ? new Date(row.created_at as string).toLocaleDateString('fr-FR') : '—'} />
            </Section>
          )}

          {/* ── Profils du compte ── */}
          {detail && detail.profiles.length > 1 && (
            <Section title={`Profils du compte (${detail.profiles.length})`}>
              <div className="flex flex-col gap-1.5">
                {detail.profiles.map(p => (
                  <div key={p.id as string}
                    className="flex items-center gap-2 text-sm bg-gray-50 rounded-lg px-3 py-1.5">
                    <Badge label={CAT_LABELS[p.profile_type as string] ?? (p.profile_type as string)} color="#0C5C6C" />
                    <span className="text-gray-700 truncate">
                      {(p.nom as string) || `${p.firstname ?? ''} ${p.lastname ?? ''}`.trim() || '—'}
                    </span>
                    {p.is_main === true && <span className="text-xs text-gray-400">principal</span>}
                    <span className="ml-auto text-xs text-gray-400">{(p.statut_pro as string) ?? ''}</span>
                    {(p.plan_code as string) && (p.plan_code as string) !== 'free' && (
                      <Badge label={p.plan_code as string} color="#d97706" />
                    )}
                  </div>
                ))}
              </div>
            </Section>
          )}
          {isPro && (
            <Section title="Profil professionnel">
              {entry.catPro && <InfoRow label="Catégorie" value={CAT_LABELS[entry.catPro] ?? entry.catPro} />}
              {entry.professionPro && <InfoRow label="Profession" value={entry.professionPro} />}
              {entry.rayonIntervention != null && <InfoRow label="Rayon" value={`${entry.rayonIntervention} km`} />}
              {entry.especesAcceptees.length > 0 && (
                <div>
                  <p className="text-xs text-gray-400 mb-1">Espèces</p>
                  <div className="flex flex-wrap gap-1">{entry.especesAcceptees.map(e => <Badge key={e} label={e} color="#0C5C6C" />)}</div>
                </div>
              )}
              {certifs.length > 0 && (
                <div>
                  <p className="text-xs text-gray-400 mb-1">Certifications</p>
                  {certifs.map((c, i) => <p key={i} className="text-sm text-gray-700">• {c}</p>)}
                </div>
              )}
            </Section>
          )}
          <Section title="Informations du compte">
            <InfoRow label="Email" value={entry.email} />
            <InfoRow label="UID Firebase" value={entry.uid} mono />
            {entry.isSecondary && entry.profileTableId && <InfoRow label="ID profil secondaire" value={entry.profileTableId} mono />}
          </Section>
          {!entry.isSecondary && (
            <Section title="Rôles">
              <div className="flex flex-wrap gap-2">
                {entry.isAdmin && <Badge label="Admin" color="#7c3aed" />}
                {entry.isElevage && <Badge label="Éleveur" color="#0C5C6C" />}
                {isPro && <Badge label="Pro" color="#2563eb" />}
                {!entry.isAdmin && !entry.isElevage && !isPro && <Badge label="Particulier" color="#0891b2" />}
              </div>
            </Section>
          )}
          <button onClick={onDelete}
            className="w-full py-2 rounded-xl border border-red-300 text-red-600 text-sm font-semibold hover:bg-red-50 transition-colors"
            style={{ fontFamily: 'Galey, sans-serif' }}>
            {entry.isSecondary ? 'Supprimer ce profil secondaire' : 'Supprimer le compte'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ─── Helpers ──────────────────────────────────────────────────────────────────

function Badge({ label, color }: { label: string; color: string }) {
  return <span className="text-xs px-2 py-0.5 rounded-full font-medium" style={{ background: `${color}1a`, color }}>{label}</span>;
}
function Section({ title, children }: { title: string; children: React.ReactNode }) {
  return (
    <div>
      <p className="text-sm font-semibold text-[#6E9E57] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>{title}</p>
      <div className="space-y-2">{children}</div>
    </div>
  );
}
function InfoRow({ label, value, mono }: { label: string; value: string; mono?: boolean }) {
  return (
    <div>
      <p className="text-xs text-gray-400">{label}</p>
      <p className={`text-sm text-gray-800 ${mono ? 'font-mono text-xs break-all' : 'font-medium'}`}
        style={{ fontFamily: mono ? undefined : 'Galey, sans-serif' }}>{value}</p>
    </div>
  );
}
function ActionBtn({ label, color, onClick, disabled }: { label: string; color: string; onClick: () => void; disabled?: boolean }) {
  return (
    <button onClick={onClick} disabled={disabled}
      className="px-4 py-1.5 rounded-xl text-sm font-semibold border transition-colors disabled:opacity-50"
      style={{ borderColor: `${color}66`, color, background: `${color}18`, fontFamily: 'Galey, sans-serif' }}>
      {label}
    </button>
  );
}

/** Contact d'un pro dont le dossier est examiné (document manquant ou erroné) :
 *  e-mail du compte, e-mail de contact du profil s'il diffère, téléphone. */
function ContactDossier({ d, complet = false }: { d: DossierEntry; complet?: boolean }) {
  const emails = [...new Set([d.email, d.emailContact].filter((e): e is string => !!e && e.includes('@')))];
  const nom = [d.firstname, d.lastname].filter(Boolean).join(' ');
  const sujet = encodeURIComponent('PetsMatch — votre dossier professionnel');
  const corps = encodeURIComponent(`Bonjour${nom ? ` ${nom}` : ''},\n\nNous examinons votre dossier professionnel sur PetsMatch.\n\n`);
  const stop = (e: React.MouseEvent) => e.stopPropagation();
  if (!complet) {
    return (
      <div className="text-xs text-gray-500 space-y-0.5">
        {emails.map(e => <a key={e} href={`mailto:${e}`} onClick={stop} className="block truncate hover:underline">{e}</a>)}
        {d.tel ? <a href={`tel:${d.tel.replace(/\s/g, '')}`} onClick={stop} className="block hover:underline">{d.tel}</a>
          : <span className="block text-gray-400">Pas de téléphone</span>}
      </div>
    );
  }
  return (
    <div className="space-y-2 text-sm">
      {emails.length === 0 && <p className="text-gray-400 italic">Aucune adresse e-mail</p>}
      {emails.map(e => (
        <div key={e} className="flex items-center gap-2">
          <span className="flex-1 min-w-0 truncate text-[#1F2A2E]">{e}</span>
          <button type="button" onClick={() => navigator.clipboard?.writeText(e)} className="text-xs text-gray-500 hover:underline">Copier</button>
          <a href={`mailto:${e}?subject=${sujet}&body=${corps}`} className="text-xs font-semibold text-white bg-[#0C5C6C] rounded-lg px-3 py-1.5">Écrire</a>
        </div>
      ))}
      {d.tel ? (
        <div className="flex items-center gap-2">
          <span className="flex-1 text-[#1F2A2E]">{d.tel}</span>
          <button type="button" onClick={() => navigator.clipboard?.writeText(d.tel!)} className="text-xs text-gray-500 hover:underline">Copier</button>
          <a href={`tel:${d.tel.replace(/\s/g, '')}`} className="text-xs font-semibold text-[#0C5C6C] border border-[#0C5C6C] rounded-lg px-3 py-1.5">Appeler</a>
        </div>
      ) : <p className="text-gray-400 italic">Aucun numéro de téléphone renseigné</p>}
    </div>
  );
}
