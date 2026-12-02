'use client';

import { contratSupprimable } from '@/components/contrats/SupprimerContrat';
import { useEffect, useRef, useState, useCallback } from 'react';
import { useRouter } from 'next/navigation';
import { supabase } from '@/lib/supabase';
import { auth } from '@/lib/firebase';
import { useAuth } from '@/lib/auth-context';
import { useActiveProfile } from '@/hooks/useActiveProfile';
import { usePlan } from '@/lib/use-plan';
import { generateContratHTML, generateContratVente, generateContratReservationHTML, generateCertificatCessionHTML } from '@/lib/contrat-vente';
import { sendNotification } from '@/lib/notifications';
import { resolveAcquereurProfileId } from '@/lib/acquereur-profile';
import AddressAutocomplete from '@/components/AddressAutocomplete';
import { trouverUtilisateurParEmail } from '@/lib/user-lookup';
import { rechercherUtilisateurs } from '@/lib/user-lookup';

import LienDocument from '@/components/LienDocument';
interface DocAnimal {
  id: string;
  animal_id: string;
  type: 'contrat_vente' | 'contrat_reservation' | 'certificat_cession' | 'contrat_saillie';
  titre: string;
  url: string | null;
  token: string | null;
  statut: 'brouillon' | 'en_attente' | 'signe' | 'archive' | 'partiellement_signe' | 'annule' | 'expire' | 'refuse';
  signe_le: string | null;
  pdf_signe_url: string | null;
  rejection_reason: string | null;
  metadata: Record<string, string | number | null>;
  created_at: string;
}

interface AuditEntry {
  id: string;
  action: string;
  actor_email: string | null;
  actor_role: string | null;
  details: Record<string, unknown>;
  created_at: string;
}

interface Animal { id: string; nom: string; espece: string; race: string; identification: string; date_naissance: string; sexe: string; couleur?: string; couleur_yeux?: string; pedigree_numero?: string; pedigree_lof?: string; nom_pere?: string; puce_pere?: string; nom_mere?: string; puce_mere?: string; }
interface UserProfile { firstname: string; lastname: string; name_elevage: string; is_elevage: boolean; adress_elevage: string; adress: string; rue: string; ville: string; ville_elevage: string; code_postal: string; siret: string; email: string; numero_elevage: string; code_iso_elevage: string; phone_number: string; code_iso: string; }

const TYPE_META: Record<string, { label: string }> = {
  contrat_reservation: { label: 'Contrat de réservation' },
  contrat_vente:       { label: 'Contrat de vente' },
  certificat_cession:  { label: 'Certificat de cession' },
  contrat_saillie:     { label: 'Contrat de saillie' },
};

/** Icône document (trait 1.5, même bibliothèque que le reste de l'interface). */
function IconeDocument({ className = 'w-7 h-7' }: { className?: string }) {
  return (
    <svg className={className} fill="none" stroke="currentColor" strokeWidth={1.5} viewBox="0 0 24 24" aria-hidden>
      <path strokeLinecap="round" strokeLinejoin="round" d="M19.5 14.25v-2.625a3.375 3.375 0 00-3.375-3.375h-1.5A1.125 1.125 0 0113.5 7.125v-1.5a3.375 3.375 0 00-3.375-3.375H8.25m0 12.75h7.5m-7.5 3H12M10.5 2.25H5.625c-.621 0-1.125.504-1.125 1.125v17.25c0 .621.504 1.125 1.125 1.125h12.75c.621 0 1.125-.504 1.125-1.125V11.25a9 9 0 00-9-9z" />
    </svg>
  );
}

const DOCUMENTS_CREABLES = [
  { type: 'contrat_reservation', title: 'Contrat de réservation', desc: 'Préparer la réservation d’un animal.' },
  { type: 'contrat_vente',       title: 'Contrat de vente',       desc: 'Formaliser la vente d’un animal.' },
  { type: 'certificat_cession',  title: 'Certificat de cession',  desc: 'Établir le document de cession.' },
  { type: 'contrat_saillie',     title: 'Contrat de saillie',     desc: 'Définir les conditions d’une saillie.' },
] as const;

const ACTION_LABEL: Record<string, string> = {
  created:           'Créé',
  opened:            'Ouvert',
  signed:            'Signé',
  partially_signed:  'Signature partielle',
  cancelled:         'Annulé',
  refused:           'Refusé',
  expired:           'Expiré',
  sent:              'Envoyé (YouSign)',
};

const STATUT_META: Record<string, { label: string; cls: string }> = {
  brouillon:          { label: 'Brouillon',             cls: 'bg-gray-100 text-gray-500' },
  en_attente:         { label: 'Attente acquéreur',  cls: 'bg-amber-100 text-amber-700' },
  partiellement_signe:{ label: 'Signature partielle',            cls: 'bg-blue-100 text-blue-700' },
  signe:              { label: 'Signé',              cls: 'bg-green-100 text-green-700' },
  archive:            { label: 'Archivé',               cls: 'bg-gray-100 text-gray-400' },
  annule:             { label: 'Annulé',             cls: 'bg-red-100 text-red-500' },
  expire:             { label: 'Expiré',             cls: 'bg-orange-100 text-orange-600' },
  refuse:             { label: 'Refusé',             cls: 'bg-red-100 text-red-700' },
};

export default function ContratsPage() {
  const { user, loading } = useAuth();
  const activeProfileId = useActiveProfile();
  // uid Firebase RÉEL du propriétaire de l'élevage actif — jamais forcément
  // user.uid : un cogérant (elevage_cogerants) a un uid différent du gérant,
  // mais la ligne user_profiles du profil emprunté (activeProfileId) reste
  // celle du gérant. Sans ça, cette page (contrats/animaux/en-tête PDF)
  // resterait scopée sur le compte du cogérant, jamais sur l'élevage cogéré.
  const [ownerUid, setOwnerUid] = useState<string | null>(null);
  useEffect(() => {
    if (!user) return;
    if (!activeProfileId) { setOwnerUid(user.uid); return; }
    let cancelled = false;
    supabase.from('user_profiles_complet').select('uid').eq('id', activeProfileId).maybeSingle()
      .then(({ data }) => { if (!cancelled) setOwnerUid((data?.uid as string | undefined) ?? user.uid); });
    return () => { cancelled = true; };
  }, [user, activeProfileId]);
  const { config: planConfig, loading: planLoading } = usePlan();
  const router = useRouter();

  const [docs, setDocs]           = useState<DocAnimal[]>([]);
  const [animaux, setAnimaux]     = useState<Animal[]>([]);
  const [profile, setProfile]     = useState<UserProfile | null>(null);
  const [fetching, setFetching]   = useState(true);
  const [showForm, setShowForm]   = useState(false);
  const [formType, setFormType]   = useState<DocAnimal['type']>('contrat_vente');
  const [saving, setSaving]       = useState(false);
  const [deleting, setDeleting]       = useState<string | null>(null);
  const [cancelling, setCancelling]   = useState<string | null>(null);
  const [transmitting, setTransmitting] = useState<string | null>(null);
  const [highlightToken, setHighlightToken] = useState<string | null>(null);
  const [recherche, setRecherche] = useState('');
  const [filtreType, setFiltreType] = useState('tous');
  const [auditOpen, setAuditOpen] = useState<Record<string, boolean>>({});
  const [auditCache, setAuditCache] = useState<Record<string, AuditEntry[]>>({});

  // Form
  const [animalId, setAnimalId]       = useState('');
  const [selectedAnimal, setSelectedAnimal] = useState<Animal | null>(null);
  const [acqRaisonSociale, setAcqRaisonSociale] = useState('');
  const [acqSiret, setAcqSiret]       = useState('');
  const [acqRna, setAcqRna]           = useState('');
  // Qualité transmise par la cession (particulier / eleveur / refuge / autre).
  const [acqQualite, setAcqQualite]   = useState('');
  const [acqNom, setAcqNom]           = useState('');
  const [acqPrenom, setAcqPrenom]     = useState('');
  const [acqEmail, setAcqEmail]       = useState('');
  const [acqTel, setAcqTel]           = useState('');
  const [acqAdresse, setAcqAdresse]   = useState('');
  const [prix, setPrix]               = useState('');
  const [dateDoc, setDateDoc]         = useState(new Date().toISOString().split('T')[0]);
  const [notes, setNotes]             = useState('');
  const [avecSteril, setAvecSteril]   = useState(true);
  // Certificat d'engagement (loi 2021-1539) : proposé en option à la
  // réservation, jamais obligatoire — toujours possible de passer l'étape
  // ou d'apporter son propre document déjà signé.
  const [certMode, setCertMode] = useState<'skip' | 'generate' | 'upload'>('skip');
  const [certFile, setCertFile] = useState<File | null>(null);
  // Animal — modifiable (surcharge la fiche animale dans le contrat)
  const [animalNom, setAnimalNom]         = useState('');
  const [animalRace, setAnimalRace]       = useState('');
  const [animalCouleur, setAnimalCouleur] = useState('');
  const [animalCouleurYeux, setAnimalCouleurYeux] = useState('');
  const [animalSexe, setAnimalSexe]       = useState('');
  const [animalDN, setAnimalDN]           = useState('');
  const [tvaAssujetti, setTvaAssujetti] = useState(false);
  const [tvaTaux, setTvaTaux]         = useState('20');
  // Recherche acquéreur PetsMatch
  const [userSearch, setUserSearch]   = useState('');
  type UserResult = { uid:string; firstname:string; lastname:string; name_elevage?:string; is_elevage?:boolean; email:string; phone_number?:string; numero_elevage?:string; code_iso_elevage?:string; rue?:string; ville?:string; code_postal?:string; adress_elevage?:string; siret?:string; };
  const [userResults, setUserResults] = useState<UserResult[]>([]);

  const popupRef = useRef<Window | null>(null);

  useEffect(() => { if (!loading && !user) router.push('/connexion'); }, [loading, user, router]);

  // La fenêtre de signature (contrat-vente.ts → _pmJeton) demande ici le
  // jeton Firebase au moment d'enregistrer : le dépôt dans `contrats` et la
  // mise à jour de l'animal se font sous l'identité de l'éleveur, sans que le
  // jeton soit écrit dans le HTML sauvegardé.
  useEffect(() => {
    const w = window as unknown as { __pmIdToken?: () => Promise<string | null> };
    w.__pmIdToken = async () => (await auth.currentUser?.getIdToken()) ?? null;
    return () => { delete w.__pmIdToken; };
  }, []);

  useEffect(() => {
    if (!user || !ownerUid) return;
    load();
  }, [user, ownerUid]);

  // Préremplissage depuis la modale de cession (via localStorage)
  useEffect(() => {
    if (fetching) return;
    const raw = localStorage.getItem('cession_prefill');
    if (!raw) return;
    try {
      const p = JSON.parse(raw) as {
        animal_id: string; animal_nom: string;
        form_type?: string;
        acq_is_eleveur?: boolean;
        acq_raison_sociale?: string; acq_siret?: string; acq_rna?: string; acq_qualite?: string;
        acq_prenom?: string; acq_nom_famille?: string;
        // legacy fallback
        acq_nom?: string;
        acq_email: string; acq_tel: string; acq_adresse: string;
        prix: string; date: string;
      };
      localStorage.removeItem('cession_prefill');
      // Sélectionner l'animal
      const found = animaux.find(a => a.id === p.animal_id) ?? null;
      if (found) {
        setAnimalId(found.id); setSelectedAnimal(found);
        setAnimalNom(found.nom ?? ''); setAnimalRace(found.race ?? '');
        setAnimalCouleur(found.couleur ?? ''); setAnimalCouleurYeux(found.couleur_yeux ?? ''); setAnimalSexe((found.sexe ?? '').toLowerCase());
        setAnimalDN(found.date_naissance ? found.date_naissance.split('T')[0] : '');
      }
      // Remplir les champs acquéreur
      if (p.acq_is_eleveur) {
        setAcqRaisonSociale(p.acq_raison_sociale ?? '');
        setAcqSiret(p.acq_siret ?? '');
        setAcqRna(p.acq_rna ?? '');
      }
      if (p.acq_qualite) setAcqQualite(p.acq_qualite);
      if (p.acq_prenom !== undefined) {
        setAcqPrenom(p.acq_prenom);
        setAcqNom(p.acq_nom_famille ?? '');
      } else if (p.acq_nom) {
        // legacy: split par espace
        const parts = p.acq_nom.trim().split(' ');
        setAcqPrenom(parts[0] ?? '');
        setAcqNom(parts.slice(1).join(' '));
      }
      setAcqEmail(p.acq_email);
      setAcqTel(p.acq_tel);
      setAcqAdresse(p.acq_adresse);
      if (p.prix) setPrix(p.prix);
      if (p.date) setDateDoc(p.date);
      // Ouvrir directement le formulaire avec le bon type
      setFormType((p.form_type as DocAnimal['type']) ?? 'contrat_vente');
      setShowForm(true);
    } catch { /* ignore */ }
  }, [fetching, animaux]);

  // Notif « l'acquéreur a signé » → ?doc=<token> : surligner + ouvrir le contrat.
  useEffect(() => {
    const tok = new URLSearchParams(window.location.search).get('doc');
    if (!tok) return;
    setHighlightToken(tok);
    if (docs.some(d => d.token === tok)) {
      window.open(`/signer-contrat/${tok}`, '_blank', 'noopener');
      const el = document.getElementById(`doc-${tok}`);
      el?.scrollIntoView({ behavior: 'smooth', block: 'center' });
      // Ne rouvre pas à chaque render
      const url = new URL(window.location.href);
      url.searchParams.delete('doc');
      window.history.replaceState({}, '', url.toString());
    }
  }, [docs]);

  useEffect(() => {
    const handler = (e: MessageEvent) => {
      if (e.data?.type === 'contract_signed') {
        load();
        // Si ouvert depuis la modale de cession, se ferme automatiquement après 1,5 s
        const params = new URLSearchParams(window.location.search);
        if (params.get('from') === 'cession') {
          setTimeout(() => window.close(), 1500);
        }
      }
    };
    window.addEventListener('message', handler);
    return () => window.removeEventListener('message', handler);
  }, []);

  async function load() {
    if (!user || !ownerUid) return;
    setFetching(true);
    const [docsRes, animauxRes, profileRes, userRowRes] = await Promise.all([
      // Uniquement les documents « éleveur » (vente/réservation/cession/
      // saillie) — sinon les devis/contrats émis en tant qu'éducateur, garde,
      // etc. sur ce même compte se mélangent ici (même bug que côté appli).
      supabase.from('documents_animaux').select('*').eq('uid_eleveur', ownerUid).in('type', ['contrat_vente', 'contrat_reservation', 'certificat_cession', 'contrat_saillie']).order('created_at', { ascending: false }),
      supabase.from('animaux').select('id, nom, espece, race, identification, date_naissance, sexe, couleur, couleur_yeux, pedigree_numero, pedigree_lof, nom_pere, puce_pere, nom_mere, puce_mere').eq('uid_eleveur', ownerUid).or('is_association.is.null,is_association.eq.false').not('statut', 'in', '(sorti,decede)').order('nom'),
      supabase.from('user_profiles_complet').select('firstname,lastname,nom,profile_type,adresse,rue,ville,ville_pro,code_postal,siret,numero_elevage,phone_number,email_contact').eq('uid', ownerUid).eq('is_main', true).maybeSingle(),
      supabase.from('users_complet').select('email').eq('uid', ownerUid).maybeSingle(),
    ]);
    setDocs((docsRes.data ?? []) as DocAnimal[]);
    setAnimaux((animauxRes.data ?? []) as Animal[]);
    const cp = profileRes.data;
    setProfile(cp ? {
      firstname: cp.firstname, lastname: cp.lastname, name_elevage: cp.nom,
      is_elevage: cp.profile_type === 'eleveur',
      adress_elevage: cp.adresse, adress: cp.adresse,
      rue: cp.rue, ville: cp.ville, ville_elevage: cp.ville_pro, code_postal: cp.code_postal,
      siret: cp.siret, email: userRowRes.data?.email || cp.email_contact || '',
      numero_elevage: cp.numero_elevage, code_iso_elevage: '+33',
      phone_number: cp.phone_number, code_iso: '+33',
    } : null);
    setFetching(false);
  }

  async function searchUser(q: string) {
    setUserSearch(q);
    if (q.length < 2) { setUserResults([]); return; }
    const isEmail = q.includes('@');
    const cpFields = 'uid,firstname,lastname,nom,profile_type,email_contact,phone_number,numero_elevage,rue,ville,code_postal,adresse,siret';
    const toResult = (cp: Record<string, unknown>, email?: string): UserResult => ({
      uid: cp.uid as string, firstname: cp.firstname as string, lastname: cp.lastname as string,
      name_elevage: cp.nom as string | undefined, is_elevage: cp.profile_type === 'eleveur',
      email: email || (cp.email_contact as string | undefined) || '',
      phone_number: cp.phone_number as string | undefined, numero_elevage: cp.numero_elevage as string | undefined,
      code_iso_elevage: '+33', rue: cp.rue as string | undefined, ville: cp.ville as string | undefined,
      code_postal: cp.code_postal as string | undefined, adress_elevage: cp.adresse as string | undefined,
      siret: cp.siret as string | undefined,
    });
    if (isEmail) {
      const users = await rechercherUtilisateurs(q, { limit: 5 });
      const uids = (users ?? []).map(u => u.uid);
      if (uids.length === 0) { setUserResults([]); return; }
      const { data: cps } = await supabase.from('user_profiles_complet').select(cpFields).in('uid', uids).eq('is_main', true);
      const emailByUid = new Map((users ?? []).map(u => [u.uid, u.email as string]));
      setUserResults((cps ?? []).map(cp => toResult(cp, emailByUid.get(cp.uid as string))));
    } else {
      const { data: cps } = await supabase.from('user_profiles_complet').select(cpFields)
        .or(`firstname.ilike.%${q}%,lastname.ilike.%${q}%,nom.ilike.%${q}%`).eq('is_main', true).limit(8);
      // email_contact est souvent vide alors que le compte a bien un email
      // de connexion (table users) — sans ce complément, un utilisateur
      // pourtant déjà inscrit ressort sans email pré-rempli.
      const uids = (cps ?? []).map(c => c.uid as string);
      const { data: loginUsers } = uids.length
        ? await supabase.from('users_complet').select('uid,email').in('uid', uids)
        : { data: [] as { uid: string; email: string }[] };
      const emailByUid = new Map((loginUsers ?? []).map(u => [u.uid, u.email as string]));
      setUserResults((cps ?? []).map(cp => toResult(cp, emailByUid.get(cp.uid as string))));
    }
  }

  function selectUser(u: UserResult) {
    const isElv = u.is_elevage && u.name_elevage;
    setAcqRaisonSociale(isElv ? (u.name_elevage ?? '') : '');
    setAcqSiret(isElv ? (u.siret ?? '') : '');
    setAcqPrenom(u.firstname ?? '');
    setAcqNom(u.lastname ?? '');
    setAcqEmail(u.email ?? '');
    const tel = isElv && u.numero_elevage
      ? `${u.code_iso_elevage ?? '+33'} ${u.numero_elevage}`.trim()
      : (u.phone_number ?? '');
    setAcqTel(tel);
    // Préférer l'adresse personnelle même si c'est un éleveur (il peut acheter pour usage privé)
    const personalAddr = [u.rue, u.code_postal, u.ville].filter(Boolean).join(', ');
    setAcqAdresse(personalAddr || u.adress_elevage || '');
    setUserResults([]); setUserSearch('');
  }

  function selectAnimal(id: string) {
    setAnimalId(id);
    const a = animaux.find(x => x.id === id) ?? null;
    setSelectedAnimal(a);
    setAnimalNom(a?.nom ?? '');
    setAnimalRace(a?.race ?? '');
    setAnimalCouleur(a?.couleur ?? '');
    setAnimalCouleurYeux(a?.couleur_yeux ?? '');
    setAnimalSexe((a?.sexe ?? '').toLowerCase());
    setAnimalDN(a?.date_naissance ? a.date_naissance.split('T')[0] : '');
  }

  // TVA incluse dans le prix TTC (le prix saisi est TTC)
  const prixTtcNum = parseFloat((prix || '').replace(',', '.')) || 0;
  const tvaMontant = tvaAssujetti && prixTtcNum > 0
    ? prixTtcNum - prixTtcNum / (1 + (parseFloat(tvaTaux) || 0) / 100)
    : 0;
  const tvaFields = tvaAssujetti
    ? { tva: tvaMontant.toFixed(2), tvaTaux }
    : {};

  function resetForm() {
    setAnimalId(''); setSelectedAnimal(null); setAcqRaisonSociale(''); setAcqSiret(''); setAcqNom(''); setAcqPrenom('');
    setAcqEmail(''); setAcqTel(''); setAcqAdresse(''); setPrix('');
    setDateDoc(new Date().toISOString().split('T')[0]); setNotes('');
    setAvecSteril(true);
    setTvaAssujetti(false); setTvaTaux('20');
    setAnimalNom(''); setAnimalRace(''); setAnimalCouleur(''); setAnimalCouleurYeux(''); setAnimalSexe(''); setAnimalDN('');
    setUserSearch(''); setUserResults([]);
    setCertMode('skip'); setCertFile(null);
  }

  // Animal enrichi (fiche + champs modifiés)
  function animalEnrichiForm(): Animal & { ville_naissance: string } {
    const villeElevage = profile?.ville_elevage ?? profile?.ville ?? '';
    return {
      ...(selectedAnimal as Animal),
      nom: animalNom || selectedAnimal?.nom || '',
      race: animalRace || selectedAnimal?.race || '',
      couleur: animalCouleur || selectedAnimal?.couleur || '',
      couleur_yeux: animalCouleurYeux || selectedAnimal?.couleur_yeux || '',
      sexe: animalSexe || selectedAnimal?.sexe || '',
      date_naissance: animalDN || selectedAnimal?.date_naissance || '',
      ville_naissance: villeElevage,
    };
  }

  function eleveurInfo() {
    if (!profile) return { nom: '', adresse: '', tel: '', siret: '', email: '' };
    const nom = profile.is_elevage ? (profile.name_elevage || `${profile.firstname} ${profile.lastname}`.trim()) : `${profile.firstname} ${profile.lastname}`.trim();
    const adresse = profile.is_elevage ? (profile.adress_elevage || [profile.rue, profile.code_postal, profile.ville].filter(Boolean).join(', ')) : (profile.adress || [profile.rue, profile.code_postal, profile.ville].filter(Boolean).join(', '));
    const tel = profile.is_elevage ? `${profile.code_iso_elevage ?? '+33'} ${profile.numero_elevage ?? ''}`.trim() : `${profile.code_iso ?? '+33'} ${profile.phone_number ?? ''}`.trim();
    // Représentant (« Prénom Nom ») : contrat de réservation, modèle éleveur.
    const representant = `${profile.firstname ?? ''} ${profile.lastname ?? ''}`.trim();
    return { nom, adresse, tel, siret: profile.siret ?? '', email: profile.email ?? '', representant };
  }

  async function uploadCertificatFile(file: File, uid: string): Promise<string> {
    const ext = file.name.split('.').pop() ?? 'pdf';
    const path = `certificats_engagement/${uid}_${Date.now()}.${ext}`;
    const { error } = await supabase.storage.from('documents').upload(path, file, { upsert: true });
    if (error) throw error;
    return supabase.storage.from('documents').getPublicUrl(path).data.publicUrl;
  }

  async function createCertificatEngagement(animal: Animal): Promise<string | null> {
    if (!user || !ownerUid) return null;
    const estDelai = animal.espece === 'chien' || animal.espece === 'chat';
    const now = new Date();
    let uploadedUrl: string | null = null;
    if (certMode === 'upload' && certFile) {
      try { uploadedUrl = await uploadCertificatFile(certFile, ownerUid); } catch { return null; }
    }
    const payload = {
      cedant_uid: ownerUid,
      animal_id: animal.id,
      espece: animal.espece,
      race: animal.race || '',
      nom_animal: animal.nom,
      date_naissance_animal: animal.date_naissance || null,
      num_identification: animal.identification || '',
      acquereur_nom: acqNom, acquereur_prenom: acqPrenom, acquereur_email: acqEmail,
      acquereur_telephone: acqTel, acquereur_adresse: acqAdresse,
      modalite_cession: 'vente',
      prix: prix.trim() ? (parseFloat(prix.replace(',', '.')) || null) : null,
      date_remise: now.toISOString(),
      date_limite_signature: (!uploadedUrl && estDelai) ? new Date(now.getTime() + 7 * 86400000).toISOString() : null,
      profil_source: 'eleveur',
      ...(uploadedUrl ? { pdf_url: uploadedUrl, statut: 'signe' } : {}),
    };
    const { data, error } = await supabase.from('certificats_engagement').insert(payload).select('token_signature').single();
    if (error || !data) return null;
    return data.token_signature as string;
  }

  async function openAndSign() {
    if (!selectedAnimal || !user) return;
    const elv = eleveurInfo();
    const acqNomFull = `${acqPrenom} ${acqNom}`.trim();
    const opts = { animalId: selectedAnimal.id, supabaseUrl: process.env.NEXT_PUBLIC_SUPABASE_URL!, supabaseKey: process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY! };
    const dataContrat = { nom: acqNomFull, prenom: acqPrenom, nomFamille: acqNom, adresse: acqAdresse, email: acqEmail, tel: acqTel, prix, dateCession: dateDoc, notes, raisonSociale: acqRaisonSociale.trim(), siret: acqSiret.trim(), rna: acqRna.trim(), ...tvaFields };
    const elvInfo = { nom: elv.nom, adresse: elv.adresse, email: elv.email, siret: elv.siret, tel: elv.tel, representant: elv.representant };
    const animalEnrichi = animalEnrichiForm();

    // Sauvegarder d'abord pour obtenir le token, puis ouvrir via /signer-contrat/[token]
    const token = await saveDraft();
    if (token) {
      // Notifier la contrepartie si elle est sur PetsMatch
      if (acqEmail.trim()) {
        const targetUser = await trouverUtilisateurParEmail(acqEmail.trim());
        if (targetUser?.uid) {
          const elvNom = profile?.name_elevage || `${profile?.firstname ?? ''} ${profile?.lastname ?? ''}`.trim() || 'Un éleveur';
          const animalNom = selectedAnimal?.nom || 'un animal';
          const notifMap: Record<string, { title: string; body: string }> = {
            contrat_vente:       { title: '🤝 Contrat de vente',        body: `${elvNom} vous envoie un contrat de vente pour ${animalNom} — vérifiez et signez` },
            contrat_reservation: { title: '🐾 Contrat de réservation',   body: `${elvNom} vous envoie un contrat de réservation pour ${animalNom} — vérifiez et signez` },
            contrat_saillie:     { title: '💞 Contrat de saillie',        body: `${elvNom} vous propose un contrat de saillie pour ${animalNom} — complétez votre côté et signez` },
            certificat_cession:  { title: '📋 Certificat de cession',    body: `${elvNom} vous envoie un certificat de cession pour ${animalNom}` },
          };
          const cfg = notifMap[formType];
          if (cfg) {
            await sendNotification({ uid: targetUser.uid, type: 'contrat_invite', ...cfg, data: { token, url: `${window.location.origin}/signer-contrat/${token}` } });
          }
        }
      }
      let certToken: string | null = null;
      if ((formType === 'contrat_vente' || formType === 'certificat_cession' || formType === 'contrat_reservation') && certMode !== 'skip') {
        certToken = await createCertificatEngagement(selectedAnimal);
      }
      const win = window.open(`/signer-contrat/${token}`, '_blank', 'width=900,height=700');
      popupRef.current = win;
      if (certToken) {
        alert(`Certificat d'engagement également créé :\n${window.location.origin}/certificat/${certToken}`);
      }
    } else {
      // Fallback : HTML en mémoire si l'insert a échoué
      const html = formType === 'contrat_reservation'
        ? generateContratReservationHTML(animalEnrichi, dataContrat, elvInfo, opts)
        : generateContratHTML(animalEnrichi, dataContrat, elvInfo, opts);
      const win = window.open('', '_blank', 'width=900,height=700');
      if (!win) { alert('Autorisez les popups'); return; }
      popupRef.current = win;
      win.document.write(html); win.document.close();
    }
  }

  async function openBlankVente() {
    const elv = eleveurInfo();
    const html = generateContratVente(elv);
    const win = window.open('', '_blank');
    if (!win) { alert('Autorisez les popups'); return; }
    win.document.write(html); win.document.close();
  }

  async function previsualiser() {
    if (!selectedAnimal || !profile) { alert('Sélectionnez un animal d\'abord.'); return; }
    const elv = eleveurInfo();
    const acqNomFull = `${acqPrenom} ${acqNom}`.trim();
    const dataContrat = { nom: acqNomFull, prenom: acqPrenom, nomFamille: acqNom, adresse: acqAdresse, email: acqEmail, tel: acqTel, prix, dateCession: dateDoc, notes, raisonSociale: acqRaisonSociale.trim(), siret: acqSiret.trim(), rna: acqRna.trim(), ...tvaFields };
    const elvInfo = { nom: elv.nom, adresse: elv.adresse, email: elv.email, siret: elv.siret, tel: elv.tel, representant: elv.representant };
    const animalEnrichi = animalEnrichiForm();
    const opts = { animalId: selectedAnimal.id, supabaseUrl: '', supabaseKey: '' };
    let html = '';
    if (formType === 'certificat_cession') html = generateCertificatCessionHTML(animalEnrichi, dataContrat, elvInfo, { ...opts, eleveurUid: ownerUid ?? user?.uid ?? '' });
    else if (formType === 'contrat_reservation') html = generateContratReservationHTML(animalEnrichi, dataContrat, elvInfo, opts);
    else html = generateContratHTML(animalEnrichi, dataContrat, elvInfo, opts);
    const win = window.open('', '_blank', 'width=900,height=700');
    if (!win) { alert('Autorisez les popups'); return; }
    win.document.write(html); win.document.close();
  }

  async function saveDraft(): Promise<string | null> {
    if (!user || !ownerUid || !selectedAnimal) return null;
    const titreLabel = formType === 'contrat_vente' ? 'Contrat de vente' : formType === 'contrat_reservation' ? 'Contrat de réservation' : formType === 'contrat_saillie' ? 'Contrat de saillie' : 'Certificat de cession';
    // Résoudre l'acquéreur PetsMatch (uid + profil qui recevra l'animal)
    const morale = !!(acqRaisonSociale.trim() || acqSiret.trim() || acqRna.trim());
    const qualiteAcq = acqQualite || (morale ? 'eleveur' : 'particulier');
    let acqUid: string | null = null;
    let acqProfileId: string | null = null;
    if (acqEmail.trim()) {
      const u = await trouverUtilisateurParEmail(acqEmail.trim());
      acqUid = (u?.uid as string | undefined) ?? null;
      if (acqUid) acqProfileId = await resolveAcquereurProfileId(acqUid, qualiteAcq);
    }
    const { data } = await supabase.from('documents_animaux').insert({
      animal_id:   selectedAnimal.id,
      uid_eleveur: ownerUid,
      ...(acqUid ? { uid_acquereur: acqUid } : {}),
      ...(acqProfileId ? { acquereur_profile_id: acqProfileId } : {}),
      type:        formType,
      titre:       `${titreLabel} — ${selectedAnimal.nom ?? 'Animal'}`,
      statut:      'brouillon',
      expires_at:  new Date(Date.now() + 30 * 24 * 60 * 60 * 1000).toISOString(),
      metadata: {
        acquereur_raison_sociale: acqRaisonSociale || null,
        acquereur_siret:     acqSiret || null,
        acquereur_rna:       acqRna || null,
        acquereur_personne_morale: morale,
        // Identité principale : la structure pour une personne morale.
        acquereur_nom:       acqRaisonSociale.trim() || `${acqPrenom} ${acqNom}`.trim(),
        acquereur_prenom:    acqPrenom || null,
        acquereur_nom_famille: acqNom || null,
        ...(acqUid ? { acquereur_uid: acqUid } : {}),
        ...(acqProfileId ? { acquereur_profile_id: acqProfileId } : {}),
        qualite:             qualiteAcq,
        acquereur_email:     acqEmail,
        acquereur_tel:       acqTel,
        acquereur_adresse:   acqAdresse,
        prix:                prix.trim() ? (parseFloat(prix.replace(',', '.')) || null) : null,
        date_cession:        dateDoc,
        notes,
        avec_sterilisation:  avecSteril,
        tva_assujetti:       tvaAssujetti,
        ...(tvaAssujetti ? { tva_taux: tvaTaux, tva: tvaMontant.toFixed(2) } : {}),
        animal_nom:          animalNom || null,
        animal_race:         animalRace || null,
        animal_couleur:      animalCouleur || null,
        animal_couleur_yeux: animalCouleurYeux || null,
        animal_sexe:         animalSexe || null,
        animal_date_naissance: animalDN || null,
      },
    }).select('token').single();
    await load();
    return (data as { token: string } | null)?.token ?? null;
  }

  async function transmettreDoc(doc: DocAnimal) {
    if (!user || !doc.token) return;
    setTransmitting(doc.id);
    // Passer statut en_attente
    await supabase.from('documents_animaux').update({ statut: 'en_attente' }).eq('id', doc.id);
    // Notifier l'acquéreur si sur PetsMatch
    const acqEmail = doc.metadata?.acquereur_email as string | undefined;
    const acqNomMeta = doc.metadata?.acquereur_nom as string | undefined;
    if (acqEmail?.trim()) {
      const targetUser = await trouverUtilisateurParEmail(acqEmail.trim());
      if (targetUser?.uid) {
        const elvNom = profile?.name_elevage || `${profile?.firstname ?? ''} ${profile?.lastname ?? ''}`.trim() || 'Un éleveur';
        const signingUrl = `${window.location.origin}/signer-contrat/${doc.token}`;
        await sendNotification({
          uid: targetUser.uid, type: 'contrat_invite',
          title: '📄 Contrat à signer',
          body: `${elvNom} vous envoie "${doc.titre}" — vérifiez et signez`,
          data: { token: doc.token, url: signingUrl },
        });
      }
    }
    setDocs(prev => prev.map(d => d.id === doc.id ? { ...d, statut: 'en_attente' as const } : d));
    setTransmitting(null);
    const acqLabel = acqNomMeta || acqEmail || 'l\'acquéreur';
    alert(`Contrat transmis à ${acqLabel} ! Lien : ${window.location.origin}/signer-contrat/${doc.token}`);
  }

  async function deleteDoc(id: string, titre: string) {
    if (!confirm(`Supprimer "${titre}" ?`)) return;
    setDeleting(id);
    await supabase.from('documents_animaux').delete().eq('id', id);
    setDocs(prev => prev.filter(d => d.id !== id));
    setDeleting(null);
  }

  async function cancelDoc(id: string) {
    if (!user || !confirm('Annuler ce contrat ? L\'acquéreur ne pourra plus le signer.')) return;
    setCancelling(id);
    await fetch(`/api/contracts/${id}/cancel`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ actorUid: user.uid }),
    });
    setDocs(prev => prev.map(d => d.id === id ? { ...d, statut: 'annule' as const } : d));
    setCancelling(null);
  }

  async function toggleAudit(id: string) {
    const next = !auditOpen[id];
    setAuditOpen(prev => ({ ...prev, [id]: next }));
    if (next && !auditCache[id]) {
      const res = await fetch(`/api/contracts/${id}/audit`);
      const data = await res.json();
      setAuditCache(prev => ({ ...prev, [id]: data }));
    }
  }

  if (!planLoading && !planConfig.hasPremiumFeatures) return (
    <div className="min-h-[70vh] flex flex-col items-center justify-center gap-4 px-4 text-center">
      <span className="text-5xl">🔒</span>
      <h2 className="text-xl font-bold text-[#1F2A2E] font-galey">Contrats — Plan Premium requis</h2>
      <a href="/abonnement" className="bg-[#D97706] text-white font-semibold px-6 py-3 rounded-xl text-sm">👑 Voir les plans</a>
    </div>
  );

  const iCls = 'w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:border-[#0C5C6C] bg-white';
  const q = recherche.trim().toLowerCase();
  const docsFiltres = docs.filter(d =>
    (filtreType === 'tous' || d.type === filtreType) &&
    (!q || [d.titre, (d.metadata?.acquereur_nom as string) ?? '', TYPE_META[d.type]?.label ?? '']
      .some(v => v.toLowerCase().includes(q))));

  return (
    <div className="max-w-5xl mx-auto px-4 py-8 space-y-8">

      {/* En-tête */}
      <div>
        <h1 className="text-2xl sm:text-3xl font-bold text-[#1F2A2E] font-galey">Mes contrats</h1>
        <p className="text-sm text-gray-600 mt-1">Créez et retrouvez les documents liés à vos animaux.</p>
      </div>

      {/* Créer un document */}
      <section>
        <h2 className="text-lg font-bold text-[#1F2A2E] font-galey mb-3">Créer un document</h2>
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          {DOCUMENTS_CREABLES.map(m => (
            <div key={m.type} className="flex items-center gap-4 bg-white border border-gray-200 rounded-xl p-5">
              <span className="text-[#1F2A2E] flex-shrink-0"><IconeDocument /></span>
              <div className="flex-1 min-w-0">
                <p className="text-[15px] font-semibold text-[#1F2A2E] font-galey">{m.title}</p>
                <p className="text-sm text-gray-500 mt-0.5">{m.desc}</p>
              </div>
              <button type="button" onClick={() => { resetForm(); setFormType(m.type); setShowForm(true); }}
                className="flex-shrink-0 h-10 px-5 rounded-lg border border-[#0C5C6C] text-sm font-semibold text-[#0C5C6C] hover:bg-[#0C5C6C] hover:text-white transition-colors">
                Créer
              </button>
            </div>
          ))}
        </div>
      </section>

      {/* Certificats d'engagement */}
      <div className="flex flex-col sm:flex-row sm:items-center gap-4 bg-white border border-gray-200 rounded-xl p-5">
        <div className="flex items-center gap-4 flex-1 min-w-0">
          <span className="text-[#1F2A2E] flex-shrink-0"><IconeDocument /></span>
          <div className="min-w-0">
            <p className="text-[15px] font-semibold text-[#1F2A2E] font-galey">Certificats d&apos;engagement</p>
            <p className="text-sm text-gray-500 mt-0.5">Retrouvez les documents signés par les acquéreurs.</p>
          </div>
        </div>
        <a href="/elevage/certificat-engagement"
          className="flex-shrink-0 inline-flex items-center justify-center h-10 px-5 rounded-lg border border-[#0C5C6C] text-sm font-semibold text-[#0C5C6C] hover:bg-[#0C5C6C] hover:text-white transition-colors">
          Consulter
        </a>
      </div>

      {/* Liste des contrats */}
      <div>
        <div className="flex flex-col md:flex-row md:items-center gap-3 mb-4">
          <h2 className="text-lg font-bold text-[#1F2A2E] font-galey md:flex-1">
            Contrats enregistrés <span className="text-gray-400 font-semibold">({docs.length})</span>
          </h2>
          <div className="flex flex-col sm:flex-row gap-2 md:w-auto">
            <label className="relative flex-1 sm:w-64">
              <span className="sr-only">Rechercher un contrat</span>
              <svg className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" fill="none" stroke="currentColor" strokeWidth={1.5} viewBox="0 0 24 24" aria-hidden>
                <path strokeLinecap="round" strokeLinejoin="round" d="M21 21l-5.197-5.197m0 0A7.5 7.5 0 105.196 5.196a7.5 7.5 0 0010.607 10.607z" />
              </svg>
              <input type="search" value={recherche} onChange={e => setRecherche(e.target.value)}
                placeholder="Rechercher un contrat"
                className="w-full h-11 pl-9 pr-3 rounded-lg border border-gray-200 bg-white text-sm focus:outline-none focus:border-[#0C5C6C]" />
            </label>
            <select value={filtreType} onChange={e => setFiltreType(e.target.value)} aria-label="Type de document"
              className="h-11 px-3 rounded-lg border border-gray-200 bg-white text-sm text-[#1F2A2E] focus:outline-none focus:border-[#0C5C6C] sm:w-52">
              <option value="tous">Tous les types</option>
              {DOCUMENTS_CREABLES.map(m => <option key={m.type} value={m.type}>{m.title}</option>)}
            </select>
          </div>
        </div>
        {fetching ? (
          <div className="flex justify-center py-12"><div className="animate-spin w-6 h-6 border-2 border-[#0C5C6C] border-t-transparent rounded-full" /></div>
        ) : docsFiltres.length === 0 ? (
          <div className="text-center py-12 px-4 border border-dashed border-gray-300 rounded-xl bg-white">
            <span className="inline-flex text-gray-400 mb-3"><IconeDocument className="w-10 h-10" /></span>
            {docs.length === 0 ? (
              <>
                <p className="text-[15px] font-semibold text-[#1F2A2E]">Aucun contrat enregistré</p>
                <p className="text-sm text-gray-500 mt-1">Vos documents apparaîtront ici après leur création.</p>
              </>
            ) : (
              <>
                <p className="text-[15px] font-semibold text-[#1F2A2E]">Aucun contrat ne correspond</p>
                <button type="button" onClick={() => { setRecherche(''); setFiltreType('tous'); }}
                  className="text-sm text-[#0C5C6C] font-semibold hover:underline mt-1">Réinitialiser</button>
              </>
            )}
          </div>
        ) : (
          <div className="bg-white border border-gray-200 rounded-xl divide-y divide-gray-200 overflow-hidden">
            {docsFiltres.map(d => {
              const tm = TYPE_META[d.type] ?? TYPE_META.contrat_vente;
              const sm = STATUT_META[d.statut] ?? STATUT_META.brouillon;
              const date = new Date(d.created_at).toLocaleDateString('fr-FR');
              const acqNomMeta = (d.metadata?.acquereur_nom as string) ?? '';
              return (
                <div key={d.id} id={`doc-${d.token ?? d.id}`}
                  className={`transition-colors ${highlightToken && d.token === highlightToken ? 'bg-[#0C5C6C]/5' : ''}`}>
                  <div className="flex flex-col sm:flex-row sm:items-center gap-3 p-4">
                  <div className="flex items-center gap-3 flex-1 min-w-0">
                  <span className="text-gray-500 flex-shrink-0"><IconeDocument className="w-6 h-6" /></span>
                  <div className="flex-1 min-w-0">
                    <p className="text-sm font-semibold text-[#1F2A2E] truncate">{d.titre}</p>
                    <p className="text-xs text-gray-500 mt-0.5">
                      {[tm.label, acqNomMeta, date].filter(Boolean).join(' · ')}
                      {' · '}<span className={`px-1.5 py-0.5 rounded font-medium ${sm.cls}`}>{sm.label}</span>
                    </p>
                  </div>
                  </div>
                  <div className="flex items-center gap-3 flex-wrap sm:flex-nowrap sm:flex-shrink-0">
                    {/* Transmettre — brouillon uniquement */}
                    {d.statut === 'brouillon' && d.token && (
                      <button onClick={() => transmettreDoc(d)} disabled={transmitting === d.id}
                        className="text-xs font-semibold px-2.5 py-1 rounded-lg transition-colors disabled:opacity-40"
                        style={{ backgroundColor: '#0C5C6C', color: '#fff' }}>
                        {transmitting === d.id ? '…' : 'Transmettre'}
                      </button>
                    )}
                    {d.token && d.statut !== 'brouillon' && (
                      <a href={`/signer-contrat/${d.token}`} target="_blank" rel="noopener noreferrer"
                        className="text-xs text-[#0C5C6C] hover:underline font-medium">Ouvrir</a>
                    )}
                    {d.token && d.statut === 'brouillon' && (
                      <a href={`/signer-contrat/${d.token}`} target="_blank" rel="noopener noreferrer"
                        className="text-xs text-gray-400 hover:underline font-medium">Aperçu</a>
                    )}
                    {d.token && d.statut !== 'annule' && d.statut !== 'refuse' && d.statut !== 'brouillon' && (
                      <button onClick={() => {
                        const link = `${window.location.origin}/signer-contrat/${d.token}`;
                        navigator.clipboard.writeText(link);
                        alert('Lien copié ! Envoyez-le à l\'acquéreur pour signature.');
                      }} className="text-xs text-[#6E9E57] hover:underline font-medium">
                        Partager
                      </button>
                    )}
                    {/* PREP07 — Télécharger PDF signé */}
                    {d.statut === 'signe' && d.pdf_signe_url && (
                      <LienDocument href={d.pdf_signe_url} download target="_blank" rel="noopener noreferrer"
                        className="text-xs text-green-700 hover:underline font-medium">PDF signé</LienDocument>
                    )}
                    {/* PREP08 — Annuler */}
                    {!['signe','annule','expire','refuse'].includes(d.statut) && (
                      <button onClick={() => cancelDoc(d.id)} disabled={cancelling === d.id}
                        className="text-xs text-orange-400 hover:text-orange-600 font-medium disabled:opacity-40">
                        {cancelling === d.id ? '…' : 'Annuler'}
                      </button>
                    )}
                    {/* PREP09 — Historique */}
                    <button onClick={() => toggleAudit(d.id)}
                      className="text-xs text-gray-400 hover:text-gray-600 font-medium">
                      {auditOpen[d.id] ? 'Masquer l’historique' : 'Historique'}
                    </button>
                    {d.url && !d.token && (
                      <LienDocument href={d.url} target="_blank" rel="noopener noreferrer"
                        className="text-xs text-[#0C5C6C] hover:underline font-medium">Voir</LienDocument>
                    )}
                    {(contratSupprimable(d.statut) || !d.token) && (
                      <button onClick={() => deleteDoc(d.id, d.titre)} disabled={deleting === d.id}
                        className="text-xs text-red-400 hover:text-red-600 font-medium disabled:opacity-40">
                        {deleting === d.id ? '…' : 'Supprimer'}
                      </button>
                    )}
                  </div>
                  </div>

                {/* PREP09 — Panneau audit */}
                {auditOpen[d.id] && (
                  <div className="px-4 pb-3 border-t border-gray-100">
                    {!auditCache[d.id] ? (
                      <p className="text-xs text-gray-400 mt-2">Chargement…</p>
                    ) : auditCache[d.id].length === 0 ? (
                      <p className="text-xs text-gray-400 mt-2">Aucune action enregistrée.</p>
                    ) : (
                      <div className="mt-2 border-l-2 border-gray-100 pl-3 space-y-1.5">
                        {auditCache[d.id].map(e => (
                          <div key={e.id} className="text-xs text-gray-500">
                            <span className="font-medium text-gray-700">{ACTION_LABEL[e.action] ?? e.action}</span>
                            {e.actor_email && <span className="text-gray-400 ml-1">— {e.actor_email}</span>}
                            {typeof (e.details as Record<string, unknown>)?.reason === 'string' && (
                              <span className="text-gray-400 italic ml-1">({(e.details as Record<string, string>).reason})</span>
                            )}
                            <span className="block text-gray-300 text-[10px]">
                              {new Date(e.created_at).toLocaleString('fr-FR')}
                            </span>
                          </div>
                        ))}
                      </div>
                    )}
                  </div>
                )}
                </div>
              );
            })}
          </div>
        )}
      </div>

      {/* Modal création contrat */}
      {showForm && (
        <div className="fixed inset-0 z-[100] flex items-end sm:items-center justify-center bg-black/50 px-4 pb-4 sm:pb-0"
          onClick={e => { if (e.target === e.currentTarget) setShowForm(false); }}>
          <div className="bg-white rounded-2xl p-6 w-full max-w-lg shadow-xl space-y-4 max-h-[90vh] overflow-y-auto">
            <div className="flex items-center justify-between">
              <h3 className="font-bold text-[#1F2A2E] text-base font-galey">
                {formType === 'contrat_vente' ? 'Contrat de vente' : formType === 'contrat_reservation' ? 'Contrat de réservation' : formType === 'contrat_saillie' ? 'Contrat de saillie' : 'Certificat de cession'}
              </h3>
              <button onClick={() => setShowForm(false)} className="text-gray-400 hover:text-gray-600 text-xl">×</button>
            </div>

            {/* Sélecteur animal */}
            <div>
              <label className="text-xs font-semibold text-gray-600 mb-1 block">Animal concerné *</label>
              <select value={animalId} onChange={e => selectAnimal(e.target.value)} className={iCls}>
                <option value="">— Sélectionner un animal —</option>
                {animaux.map(a => (
                  <option key={a.id} value={a.id}>{a.nom} ({a.espece}{a.race ? ` · ${a.race}` : ''})</option>
                ))}
              </select>
              {selectedAnimal && (
                <div className="mt-2 bg-[#EEF5EA] rounded-xl p-3 text-xs text-[#1F2A2E] space-y-0.5">
                  <p><span className="font-semibold">{selectedAnimal.nom}</span> · {selectedAnimal.espece} {selectedAnimal.race && `· ${selectedAnimal.race}`}</p>
                  {selectedAnimal.identification && <p>Puce : {selectedAnimal.identification}</p>}
                  {selectedAnimal.date_naissance && <p>Né le : {new Date(selectedAnimal.date_naissance).toLocaleDateString('fr-FR')}</p>}
                </div>
              )}
            </div>

            {/* Animal — champs modifiables */}
            {selectedAnimal && (
              <div className="border border-gray-100 rounded-xl p-3 space-y-2">
                <p className="text-xs font-semibold text-gray-600">Détails de l&apos;animal (modifiables)</p>
                <div className="grid grid-cols-2 gap-2">
                  <div><label className="text-[10px] text-gray-500 block">Nom</label><input value={animalNom} onChange={e => setAnimalNom(e.target.value)} className={iCls} /></div>
                  <div><label className="text-[10px] text-gray-500 block">Race</label><input value={animalRace} onChange={e => setAnimalRace(e.target.value)} className={iCls} /></div>
                  <div><label className="text-[10px] text-gray-500 block">Couleur / robe</label><input value={animalCouleur} onChange={e => setAnimalCouleur(e.target.value)} className={iCls} /></div>
                  <div><label className="text-[10px] text-gray-500 block">Couleur des yeux</label><input value={animalCouleurYeux} onChange={e => setAnimalCouleurYeux(e.target.value)} className={iCls} /></div>
                  <div>
                    <label className="text-[10px] text-gray-500 block">Sexe</label>
                    <select value={animalSexe} onChange={e => setAnimalSexe(e.target.value)} className={iCls}>
                      <option value="">—</option>
                      <option value="male">Mâle</option>
                      <option value="femelle">Femelle</option>
                    </select>
                  </div>
                  <div className="col-span-2"><label className="text-[10px] text-gray-500 block">Date de naissance</label><input type="date" value={animalDN} onChange={e => setAnimalDN(e.target.value)} className={iCls} /></div>
                </div>
              </div>
            )}

            {/* Recherche acquéreur */}
            <div>
              <label className="text-xs font-semibold text-gray-600 mb-1 block">Rechercher l&apos;acquéreur (PetsMatch)</label>
              <input value={userSearch} onChange={e => searchUser(e.target.value)}
                placeholder="Nom, prénom ou email…" className={iCls} />
              {userResults.length > 0 && (
                <div className="border border-gray-100 rounded-xl mt-1 divide-y divide-gray-50 shadow-sm">
                  {userResults.map(u => (
                    <button key={u.uid} onClick={() => selectUser(u)}
                      className="w-full text-left px-3 py-2 hover:bg-gray-50 text-sm">
                      <span className="font-medium">
                        {u.is_elevage && u.name_elevage ? u.name_elevage : `${u.firstname ?? ''} ${u.lastname ?? ''}`.trim()}
                      </span>
                      {u.is_elevage && <span className="text-[10px] text-[#0C5C6C] font-semibold ml-1.5">🏠 Élevage</span>}
                      <span className="text-gray-400 text-xs ml-2">{u.email}</span>
                    </button>
                  ))}
                </div>
              )}
            </div>

            {/* Infos acquéreur */}
            <div><label className="text-xs text-gray-500 mb-1 block">Raison sociale (entreprise / élevage)</label><input value={acqRaisonSociale} onChange={e => setAcqRaisonSociale(e.target.value)} placeholder="Nom de l'entreprise ou de l'élevage" className={iCls} /></div>
            <div className="grid grid-cols-2 gap-3">
              <div><label className="text-xs text-gray-500 mb-1 block">SIRET</label><input value={acqSiret} onChange={e => setAcqSiret(e.target.value)} placeholder="14 chiffres" className={iCls} /></div>
              <div><label className="text-xs text-gray-500 mb-1 block">RNA (association)</label><input value={acqRna} onChange={e => setAcqRna(e.target.value.toUpperCase())} placeholder="W123456789" className={iCls} /></div>
            </div>
            <div className="grid grid-cols-2 gap-3">
              <div><label className="text-xs text-gray-500 mb-1 block">Prénom</label><input value={acqPrenom} onChange={e => setAcqPrenom(e.target.value)} className={iCls} /></div>
              <div><label className="text-xs text-gray-500 mb-1 block">Nom</label><input value={acqNom} onChange={e => setAcqNom(e.target.value)} className={iCls} /></div>
            </div>
            <div><label className="text-xs text-gray-500 mb-1 block">Email</label><input type="email" value={acqEmail} onChange={e => setAcqEmail(e.target.value)} className={iCls} /></div>
            <div><label className="text-xs text-gray-500 mb-1 block">Téléphone</label><input value={acqTel} onChange={e => setAcqTel(e.target.value)} className={iCls} /></div>
            <div><label className="text-xs text-gray-500 mb-1 block">Adresse</label>
              <AddressAutocomplete value={acqAdresse} onChange={setAcqAdresse} className={iCls} placeholder="12 rue des Lilas, 75001 Paris" />
            </div>
            <div className="grid grid-cols-2 gap-3">
              <div><label className="text-xs text-gray-500 mb-1 block">Prix (€)</label><input type="number" value={prix} onChange={e => setPrix(e.target.value)} placeholder="0 = gratuit" className={iCls} /></div>
              <div><label className="text-xs text-gray-500 mb-1 block">Date</label><input type="date" value={dateDoc} onChange={e => setDateDoc(e.target.value)} className={iCls} /></div>
            </div>
            <div><label className="text-xs text-gray-500 mb-1 block">Notes</label><textarea value={notes} onChange={e => setNotes(e.target.value)} rows={2} className={iCls} /></div>

            {formType === 'contrat_vente' && (
              <label className="flex items-start gap-3 p-3 bg-amber-50 border border-amber-200 rounded-xl cursor-pointer">
                <input type="checkbox" checked={avecSteril} onChange={e => setAvecSteril(e.target.checked)}
                  className="mt-0.5 accent-[#0C5C6C]" />
                <div>
                  <p className="text-xs font-semibold text-amber-800">Clause de stérilisation (Tranche 2)</p>
                  <p className="text-xs text-amber-700 mt-0.5">Inclure la pénalité financière si l&apos;acquéreur ne stérilise pas l&apos;animal dans le délai légal.</p>
                </div>
              </label>
            )}

            {(formType === 'contrat_vente' || formType === 'certificat_cession' || formType === 'contrat_reservation') && (
              <div className="space-y-2">
                <p className="text-sm font-semibold text-[#1F2A2E]">Certificat d&apos;engagement (loi 2021-1539)</p>
                {([
                  ['skip', 'Je m’en occupe autrement', 'Passer cette étape'],
                  ['generate', 'Générer et faire signer dans l’app', 'Certificat numérique + signature tactile'],
                  ['upload', 'J’ai déjà mon document', 'Importer un PDF déjà signé'],
                ] as const).map(([mode, title, desc]) => (
                  <label key={mode}
                    className={`flex items-start gap-3 p-3 border rounded-xl cursor-pointer ${certMode === mode ? 'bg-teal-50 border-teal-300' : 'border-gray-200'}`}>
                    <input type="radio" name="certModeEleveur" checked={certMode === mode}
                      onChange={() => setCertMode(mode)} className="mt-0.5 accent-[#0C5C6C]" />
                    <div>
                      <p className="text-xs font-semibold text-[#1F2A2E]">{title}</p>
                      <p className="text-xs text-gray-500 mt-0.5">{desc}</p>
                    </div>
                  </label>
                ))}
                {certMode === 'upload' && (
                  <div className="pl-1">
                    <input type="file" accept="application/pdf,image/*"
                      onChange={e => setCertFile(e.target.files?.[0] ?? null)}
                      className="text-sm text-gray-600" />
                    {certFile && <p className="text-xs text-green-700 mt-1">{certFile.name}</p>}
                  </div>
                )}
              </div>
            )}

            {formType === 'contrat_vente' && (
              <div className="p-3 bg-gray-50 border border-gray-200 rounded-xl space-y-2">
                <label className="flex items-start gap-3 cursor-pointer">
                  <input type="checkbox" checked={tvaAssujetti} onChange={e => setTvaAssujetti(e.target.checked)}
                    className="mt-0.5 accent-[#0C5C6C]" />
                  <div>
                    <p className="text-xs font-semibold text-[#1F2A2E]">Assujetti à la TVA</p>
                    <p className="text-xs text-gray-500 mt-0.5">Le prix saisi est TTC — la TVA est calculée automatiquement et reportée dans le contrat.</p>
                  </div>
                </label>
                {tvaAssujetti && (
                  <div className="pl-6 space-y-1.5">
                    <div className="flex items-center gap-2">
                      <span className="text-xs text-gray-600">Taux</span>
                      {['20', '10', '5.5'].map(t => (
                        <button key={t} type="button" onClick={() => setTvaTaux(t)}
                          className={`px-2.5 py-1 rounded-full text-xs font-semibold border transition-colors ${tvaTaux === t ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]' : 'bg-white text-gray-600 border-gray-200'}`}>
                          {t.replace('.', ',')} %
                        </button>
                      ))}
                    </div>
                    <p className="text-xs font-semibold text-[#0C5C6C]">
                      Base TTC : {prixTtcNum.toFixed(2).replace('.', ',')} € · TVA : {tvaMontant.toFixed(2).replace('.', ',')} € · HT : {(prixTtcNum - tvaMontant).toFixed(2).replace('.', ',')} €
                    </p>
                  </div>
                )}
              </div>
            )}

            <div className="flex gap-2 pt-2 flex-wrap">
              <button onClick={() => setShowForm(false)}
                className="border border-gray-200 text-gray-600 text-sm font-medium py-2.5 px-4 rounded-xl hover:bg-gray-50">
                Annuler
              </button>
              <button onClick={previsualiser}
                disabled={!animalId}
                className="border border-[#0C5C6C] text-[#0C5C6C] text-sm font-medium py-2.5 px-4 rounded-xl hover:bg-[#EEF5FA] disabled:opacity-40 transition-colors">
                👁️ Prévisualiser
              </button>
              <button onClick={() => { setShowForm(false); openAndSign(); }}
                disabled={!animalId || saving}
                className="flex-1 bg-[#0C5C6C] hover:bg-[#0a4f5e] disabled:opacity-50 text-white text-sm font-semibold py-2.5 rounded-xl transition-colors">
                Générer et signer
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
