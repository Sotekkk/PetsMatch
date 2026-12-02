'use client';

import { use, useEffect, useRef, useState } from 'react';
import { createClient } from '@supabase/supabase-js';
import {
  generateContratHTML, generateContratReservationHTML, generateCertificatCessionHTML,
  generateContratSaillieHTML,
  AnimalContrat, DataContrat, EleveurContrat,
} from '@/lib/contrat-vente';
import { generateContratAdoptionHTML } from '@/lib/contrat-adoption';
import { generateContratHebergementHTML } from '@/lib/contrat-pension';
import { generateContratGardeHTML } from '@/lib/contrat-garde';
import { generateContratPrestationPhotoHTML } from '@/lib/contrat-photographe';
import { generateContratPrestationToilettageHTML } from '@/lib/contrat-toilettage';
import { generateContratPrestationMarechalHTML } from '@/lib/contrat-marechal';
import { grilleTarifsGarde } from '@/lib/garde-tarifs-contrat';
import { generateContratEducationHTML, type LigneEducation } from '@/lib/contrat-education';
import { generateContratSanteHTML, type LigneSante } from '@/lib/contrat-sante';
import { useAuth } from '@/lib/auth-context';
import { auth } from '@/lib/firebase';
import { useActiveProfile } from '@/hooks/useActiveProfile';
import { maSignaturePro, enregistrerSignaturePro } from '@/lib/signature-pro';
import { apiFetch } from '@/lib/api-fetch';

import LienDocument from '@/components/LienDocument';
import { lienDocument } from '@/lib/document-prive';
import { TYPE_CONTRAT_PRO, contratProHtml, contratProSigne } from '@/lib/document-pro';
const supabase = createClient(
  process.env.NEXT_PUBLIC_SUPABASE_URL!,
  process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!
);

type FemelleRow = {
  id: string;
  nom?: string;
  race?: string;
  couleur?: string;
  couleur_yeux?: string;
  identification?: string;
  date_naissance?: string;
  pedigree_numero?: string;
  pedigree_lof?: string;
};

type DocStatut = 'brouillon' | 'en_attente' | 'signe' | 'archive' | 'partiellement_signe' | 'annule' | 'expire' | 'refuse';

interface DocRow {
  id: string;
  animal_id: string;
  pension_entree_id?: string;
  uid_eleveur: string;
  pro_profile_id?: string | null;
  type: string;
  titre: string;
  statut: DocStatut;
  signe_le: string | null;
  pdf_signe_url: string | null;
  /** Contrat chargé par le pro (contrat_document_pro) : son PDF. */
  pdf_original_url?: string | null;
  url?: string | null;
  rejection_reason: string | null;
  metadata: Record<string, string>;
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  animaux: any;
}

export default function SignerContratPage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = use(params);
  const { user }  = useAuth();
  const activePidSigne = useActiveProfile();
  const [doc, setDoc]       = useState<DocRow | null>(null);
  const [html, setHtml]     = useState('');
  const [status, setStatus] = useState<'loading' | 'ready' | 'not_found'>('loading');
  const [saving, setSaving]       = useState<'eleveur' | 'acquereur' | null>(null);
  // Pet-sitter : signature enregistrée (signatures_pro), comme le vétérinaire.
  const [maSig, setMaSig] = useState<string | null>(null);
  // Pet-sitter, photographe, toiletteur… (contrats de prestation).
  const signatureProAuto = !!user && !!doc && (doc.type === 'contrat_garde' || (doc.type ?? '').startsWith('contrat_prestation'))
    && user.uid === doc.uid_eleveur;
  useEffect(() => {
    if (!signatureProAuto || !user) return;
    maSignaturePro(user.uid).then(setMaSig).catch(() => {});
  }, [signatureProAuto, user]);
  const [saved, setSaved]         = useState<{ eleveur?: boolean; acquereur?: boolean }>({});
  const [refuseModal, setRefuseModal] = useState(false);
  const [refuseReason, setRefuseReason] = useState('');
  const [refusing, setRefusing]   = useState(false);
  // Données stockées pour re-générer le HTML saillie après sélection femelle
  const [eleveurStored, setEleveurStored]         = useState<EleveurContrat | null>(null);
  const [animalStored, setAnimalStored]           = useState<AnimalContrat | null>(null);
  const [dataContratStored, setDataContratStored] = useState<DataContrat | null>(null);
  // Sélecteur femelle (contrepartie connectée, contrat saillie)
  const [femelles, setFemelles]           = useState<FemelleRow[]>([]);
  const [selectedFemId, setSelectedFemId] = useState('');
  const [loadingFemelles, setLoadingFemelles] = useState(false);
  const [femelleSaved, setFemelleSaved]   = useState(false);
  const [savingFemelle, setSavingFemelle] = useState(false);
  // Correction coordonnées acquéreur
  const [editContact, setEditContact]     = useState(false);
  const [contactNom, setContactNom]       = useState('');
  const [contactPrenom, setContactPrenom] = useState('');
  const [contactAdresse, setContactAdresse] = useState('');
  const [contactTel, setContactTel]       = useState('');
  const [savingContact, setSavingContact] = useState(false);
  const canvasElvRef        = useRef<HTMLCanvasElement>(null);
  const canvasAcqRef        = useRef<HTMLCanvasElement>(null);
  const drawingElv          = useRef(false);
  const drawingAcq          = useRef(false);
  // Cogérance (elevage_cogerants) : un cogérant actif a exactement les mêmes
  // droits que le gérant principal sur ses contrats — lire, éditer, signer
  // "pour le compte de" l'élevage. Sa signature reste identifiée comme la
  // sienne (signataire_eleveur_uid/nom plus bas) : seule l'AUTORISATION de
  // signer est élargie, jamais l'identité du signataire. Miroir de
  // contrat_signature_page.dart::_isCogerantActif.
  const [isCogerantActif, setIsCogerantActif] = useState(false);
  useEffect(() => {
    const gerantUid = doc?.uid_eleveur;
    if (!user || !gerantUid || gerantUid === user.uid) { setIsCogerantActif(false); return; }
    let cancelled = false;
    supabase.from('elevage_cogerants').select('id')
      .eq('uid_gerant', gerantUid).eq('uid_cogerant', user.uid)
      .eq('statut', 'actif').is('date_fin', null).maybeSingle()
      .then(({ data }) => { if (!cancelled) setIsCogerantActif(!!data); });
    return () => { cancelled = true; };
  }, [doc?.uid_eleveur, user]);

  useEffect(() => {
    async function load() {
      // Attendre la session Firebase : sans elle, les requêtes partent en
      // anonyme (coordonnées du client masquées, RPC réservées au pro
      // refusées) — le contrat s'affichait sans adresse / téléphone / e-mail.
      try { await auth.authStateReady(); } catch { /* visiteur sans compte */ }
      const { data } = await supabase
        .from('documents_animaux')
        .select('*, animaux(nom,espece,race,sexe,identification,date_naissance,couleur,couleur_yeux,pedigree_numero,pedigree_lof,nom_pere,puce_pere,nom_mere,puce_mere)')
        .eq('token', token)
        .setHeader('x-pm-token', token)
        .maybeSingle();

      if (!data) { setStatus('not_found'); return; }

      // Le profil créateur du contrat : celui rattaché au document (pro_profile_id) si
      // renseigné, sinon le profil principal du compte (contrats créés avant ce champ).
      const profQuery = supabase.from('user_profiles_complet')
        .select('firstname,lastname,nom,adresse,siret,numero_elevage,ville_pro,ville,phone_number,email_contact,rue,code_postal,phone,telephone,rue_pro,code_postal_pro');
      const [{ data: cp }, { data: userRow }] = await Promise.all([
        data.pro_profile_id
          ? profQuery.eq('id', data.pro_profile_id).maybeSingle()
          : profQuery.eq('uid', data.uid_eleveur).eq('is_main', true).maybeSingle(),
        supabase.from('users_complet').select('email, phone_number').eq('uid', data.uid_eleveur).maybeSingle(),
      ]);
      // Adresse professionnelle (pros) si renseignée.
      const adressePro = cp ? [cp.rue_pro, [cp.code_postal_pro, cp.ville_pro].filter(Boolean).join(' ')].filter(Boolean).join(', ') : '';
      const profil = cp ? {
        adresse_pro: adressePro,
        firstname: cp.firstname, lastname: cp.lastname, name_elevage: cp.nom,
        adress_elevage: cp.adresse || [cp.rue, cp.code_postal, cp.ville].filter(Boolean).join(', '),
        adress: cp.adresse, siret: cp.siret,
        numero_elevage: cp.numero_elevage, code_iso_elevage: '+33',
        // E-mail pro du profil (email_contact) en priorité, sinon celui du compte.
        email: cp.email_contact || userRow?.email || '',
        ville_elevage: cp.ville_pro, ville: cp.ville,
        phone_number: cp.phone_number || cp.phone || cp.telephone, code_iso: '+33',
      } : null;

      const meta = (data.metadata ?? {}) as Record<string, string>;
      const elvNom  = profil?.name_elevage || `${profil?.firstname ?? ''} ${profil?.lastname ?? ''}`.trim() || 'Éleveur';
      // Numéro d'élevage, sinon téléphone du profil (pet-sitter…) ; jamais « +33 » seul.
      // Téléphone pro du profil, sinon celui du compte du prestataire.
      const elvTel  = profil?.numero_elevage?.trim()
        ? `${profil.code_iso_elevage ?? '+33'} ${profil.numero_elevage.trim()}`
        : String(profil?.phone_number ?? '').trim() || String((userRow as { phone_number?: string | null } | null)?.phone_number ?? '').trim();
      const villeElevage = profil?.ville_elevage ?? profil?.ville ?? '';

      const eleveur: EleveurContrat = {
        nom: elvNom,
        adresse: profil?.adress_elevage ?? profil?.adress ?? '',
        siret: profil?.siret ?? '',
        email: profil?.email ?? '',
        tel: elvTel,
      };
      const animal: AnimalContrat = {
        nom: meta.animal_nom || data.animaux?.nom || '',
        espece: data.animaux?.espece ?? '',
        race: meta.animal_race || data.animaux?.race || '',
        sexe: meta.animal_sexe || data.animaux?.sexe || '',
        identification: meta.animal_identification || data.animaux?.identification || '',
        date_naissance: meta.animal_date_naissance || data.animaux?.date_naissance || '',
        couleur: meta.animal_couleur || data.animaux?.couleur || '',
        couleur_yeux: meta.animal_couleur_yeux || data.animaux?.couleur_yeux || '',
        pedigree_numero: data.animaux?.pedigree_numero ?? '',
        pedigree_lof: meta.animal_pedigree || data.animaux?.pedigree_lof || '',
        nom_pere: meta.animal_nom_pere || data.animaux?.nom_pere || '',
        puce_pere: meta.animal_puce_pere || data.animaux?.puce_pere || '',
        nom_mere: meta.animal_nom_mere || data.animaux?.nom_mere || '',
        puce_mere: meta.animal_puce_mere || data.animaux?.puce_mere || '',
        ville_naissance: meta.ville_naissance || villeElevage,
      };
      const clausesOffMeta = (data.metadata as Record<string, unknown>)?.clauses_off;
      const dataContrat: DataContrat = {
        nom: meta.acquereur_nom ?? '',
        email: meta.acquereur_email ?? '',
        tel: meta.acquereur_tel ?? '',
        adresse: meta.acquereur_adresse ?? '',
        // Réservation créée dans l'appli : prix_total / mode_paiement_acompte /
        // delai_sterilisation / âges (cf. reservation_sheet.dart).
        prix: (meta as Record<string, string>).prix_total || (meta.prix ?? ''),
        dateCession: meta.date_cession ?? '',
        notes: meta.notes ?? '',
        acompte: meta.acompte ?? '',
        tranche1: meta.tranche1 ?? '',
        tva: meta.tva ?? '',
        tvaTaux: (String(meta.tva_assujetti) === 'true') ? (meta.tva_taux ?? '') : '',
        modePaiement: meta.mode_paiement || (meta as Record<string, string>).mode_paiement_acompte || '',
        montantTranche2: meta.montant_tranche2 ?? '',
        civilite: meta.acquereur_civilite ?? '',
        prenom: meta.acquereur_prenom ?? '',
        nomFamille: meta.acquereur_nom_famille ?? '',
        cp: meta.acquereur_cp ?? '',
        ville: meta.acquereur_ville ?? '',
        villeNaissance: meta.ville_naissance ?? '',
        villeSignature: meta.ville_signature ?? '',
        sterilisationClause: meta.sterilisation_clause || (meta as Record<string, string>).delai_sterilisation || '',
        ageVente: (meta as Record<string, string>).age_vente ?? '',
        delaiRecuperation: (meta as Record<string, string>).delai_recuperation ?? '',
        clausesOff: Array.isArray(clausesOffMeta) ? (clausesOffMeta as string[]) : [],
        mediateurNom: meta.mediateur_nom ?? '',
        mediateurUrl: meta.mediateur_url ?? '',
        raisonSociale: (meta as Record<string, string>).acquereur_raison_sociale ?? '',
        siret: (meta as Record<string, string>).acquereur_siret ?? '',
        rna: (meta as Record<string, string>).acquereur_rna ?? '',
      };
      const opts = {
        animalId: '',
        supabaseUrl: '',
        supabaseKey: '',
        avecSterilisation: (meta as Record<string, unknown>).avec_sterilisation !== false,
        signatureEleveur: meta.signature_eleveur,
        signatureAcquereur: meta.signature_acquereur,
      };

      let generatedHtml = '';
      if (data.type === 'contrat_hebergement') {
        const { data: entree } = await supabase
          .from('pension_entrees')
          .select('animal_nom, espece, race, proprietaire_nom, proprietaire_contact, date_entree, date_sortie_prevue')
          .eq('id', data.pension_entree_id)
          .maybeSingle();
        // Photographie du contrat (route /api/pension/contrat) : lisible par le
        // client, qui n'a pas accès au séjour (RLS) ; séjour en repli.
        const s = (k: string) => { const v = (meta as Record<string, unknown>)[k]; return v == null || v === '' ? undefined : String(v); };
        const n = (k: string) => { const v = Number((meta as Record<string, unknown>)[k]); return Number.isFinite(v) && v > 0 ? v : undefined; };
        generatedHtml = generateContratHebergementHTML(
          {
            animal_nom: s('animal_nom') ?? entree?.animal_nom ?? '',
            // Contrat groupé (plusieurs animaux) : espèces déjà dans le nom.
            espece: s('espece') ?? ((meta as Record<string, unknown>).entree_ids ? undefined : entree?.espece ?? undefined),
            race: s('race') ?? ((meta as Record<string, unknown>).entree_ids ? undefined : entree?.race ?? undefined),
            proprietaire_nom: s('client_nom') ?? entree?.proprietaire_nom ?? undefined,
            proprietaire_contact: entree?.proprietaire_contact ?? undefined,
            date_entree: s('date_entree') ?? entree?.date_entree ?? undefined,
            date_sortie_prevue: s('date_sortie_prevue') ?? entree?.date_sortie_prevue ?? undefined,
          },
          {
            nom: elvNom,
            adresse: profil?.adress_elevage ?? profil?.adress ?? '',
            email: profil?.email ?? '',
            tel: elvTel,
            siret: profil?.siret ?? '',
          },
          {
            tarifNuit: s('tarif_nuit'),
            arrhesPourcentage: n('arrhes_pourcentage'),
            logementNom: s('logement_nom'),
            notes: s('notes'),
            nbNuits: n('nb_nuits'), reductionPct: n('reduction_pct'), prixTotal: n('prix_total'),
            clientEmail: s('client_email'), clientTel: s('client_tel'), clientAdresse: s('client_adresse'), puce: s('puce'),
            arrhesMontant: n('arrhes_montant'), soldeMoment: s('solde_moment'),
          },
        );
      } else if (data.type === 'contrat_garde') {
        // Contrat « cadre » par client : rattaché à metadata.client_uid, pas à
        // un RDV / un animal précis. (Anciens contrats : repli sur rdv_id.)
        let animalInfo: { nom?: string; espece?: string; race?: string; identification?: string | null; date_naissance?: string | null } = {};
        let clientInfo: { nom?: string; contact?: string; tel?: string; adresse?: string } = {};
        // Animaux confiés : plusieurs (contrat cadre) → leurs noms ; un seul →
        // sa fiche, chargée AVEC le contrat (lecture directe refusée par la RLS).
        const nomsGarde = Array.isArray((meta as unknown as Record<string, unknown>).animal_noms)
          ? ((meta as unknown as Record<string, unknown>).animal_noms as unknown[]).map(x => String(x ?? '').trim()).filter(Boolean) : [];
        const ficheGarde = (data as { animaux?: { nom?: string | null; espece?: string | null; race?: string | null; identification?: string | null; date_naissance?: string | null } | null }).animaux;
        if (nomsGarde.length > 1) animalInfo = { nom: nomsGarde.join(', ') };
        else if (ficheGarde?.nom) animalInfo = {
          nom: ficheGarde.nom, espece: ficheGarde.espece ?? undefined, race: ficheGarde.race ?? undefined,
          identification: ficheGarde.identification, date_naissance: ficheGarde.date_naissance,
        };
        else if (nomsGarde.length === 1) animalInfo = { nom: nomsGarde[0] };
        const clientUid = (meta.client_uid as string | undefined)
          ?? (data.rdv_id
            ? (await supabase.from('rdv').select('client_uid').eq('id', data.rdv_id).maybeSingle()).data?.client_uid
            : null);
        if (data.rdv_id && !animalInfo.nom) {
          const { data: rdv } = await supabase.from('rdv')
            .select('animal_id, date_heure').eq('id', data.rdv_id).maybeSingle();
          if (rdv?.animal_id) {
            const { data: an } = await supabase.from('animaux').select('nom, espece, race').eq('id', rdv.animal_id).maybeSingle();
            animalInfo = an ?? {};
          }
        }
        const clientPid = meta.client_profile_id as string | undefined;
        if (clientPid) {
          const { data: cp2 } = await supabase.from('user_profiles_complet')
            .select('firstname, lastname, nom, email_contact, phone_number, phone, adresse, rue, code_postal, ville').eq('id', clientPid).maybeSingle();
          if (cp2) clientInfo = {
            nom: (`${cp2.firstname ?? ''} ${cp2.lastname ?? ''}`.trim() || cp2.nom?.trim() || ''),
            contact: cp2.email_contact ?? '',
            tel: (cp2.phone_number || cp2.phone || '') as string,
            adresse: cp2.rue
              ? [cp2.rue, [cp2.code_postal, cp2.ville].filter(Boolean).join(' ')].filter(Boolean).join(', ')
              : (cp2.adresse as string | null)?.trim() || [cp2.code_postal, cp2.ville].filter(Boolean).join(' '),
          };
        }
        // E-mail / téléphone du compte du client : RPC réservée au pro du RDV,
        // ou mon propre compte (même compte, profil client).
        // Contrat cadre sans RDV : un RDV de ce client avec ce pet-sitter.
        let rdvContact = (meta.rdv_id as string | undefined) || data.rdv_id || null;
        if ((!clientInfo.contact || !clientInfo.tel || !/\d/.test(clientInfo.adresse ?? '')) && !rdvContact && (clientUid || clientPid)) {
          // RDV de ce client (compte, sinon profil) avec ce pet-sitter, hors annulés.
          let q = supabase.from('rdv').select('id').eq('pro_uid', data.uid_eleveur).not('statut', 'in', '(annule,refuse)');
          q = clientUid ? q.eq('client_uid', clientUid) : q.eq('client_profile_id', clientPid as string);
          const { data: r1 } = await q.order('date_heure', { ascending: false }).limit(1).maybeSingle();
          rdvContact = (r1 as { id?: string } | null)?.id ?? null;
        }
        if ((!clientInfo.contact || !clientInfo.tel || !/\d/.test(clientInfo.adresse ?? '')) && rdvContact) {
          const { data: cc } = await supabase.rpc('pm_contact_client_rdv', { p_rdv_id: rdvContact });
          const c = cc as { email?: string; telephone?: string; rue?: string; code_postal?: string; ville?: string } | null;
          const adrRpc = [c?.rue, [c?.code_postal, c?.ville].filter(Boolean).join(' ')].filter(Boolean).join(', ');
          clientInfo = { ...clientInfo, contact: clientInfo.contact || c?.email || '', tel: clientInfo.tel || c?.telephone || '',
            adresse: adrRpc.length > (clientInfo.adresse ?? '').length ? adrRpc : clientInfo.adresse };
        }
        if (!clientInfo.contact && clientUid && user && user.uid === clientUid && user.email) clientInfo = { ...clientInfo, contact: user.email };
        // Encore incomplet : coordonnées lues côté serveur (fiche du client
        // masquée au navigateur), réservé au prestataire et au client.
        if ((!clientInfo.contact || !clientInfo.tel || !/[0-9]/.test(clientInfo.adresse ?? '')) && auth.currentUser) {
          try {
            const r = await apiFetch(`/api/contracts/${data.id}/coordonnees-client`, { cache: 'no-store' });
            if (r.ok) {
              const k = await r.json() as { nom?: string; email?: string; tel?: string; adresse?: string };
              clientInfo = {
                ...clientInfo,
                nom: clientInfo.nom || k.nom || '',
                contact: clientInfo.contact || k.email || '',
                tel: clientInfo.tel || k.tel || '',
                adresse: (k.adresse ?? '').length > (clientInfo.adresse ?? '').length ? k.adresse : clientInfo.adresse,
              };
            }
          } catch { /* coordonnées déjà connues */ }
        }
        if (!clientInfo.nom && clientUid) {
          const { data: cp2 } = await supabase.from('user_profiles_complet')
            .select('firstname, lastname, nom, email_contact').eq('uid', clientUid).eq('is_main', true).maybeSingle();
          // Complète sans écraser le téléphone / l'adresse déjà retrouvés.
          clientInfo = {
            ...clientInfo,
            nom: (cp2?.nom?.trim() || `${cp2?.firstname ?? ''} ${cp2?.lastname ?? ''}`.trim()),
            contact: clientInfo.contact || cp2?.email_contact || '',
          };
        }
        generatedHtml = generateContratGardeHTML(
          {
            animal_nom: animalInfo.nom ?? '',
            espece: animalInfo.espece,
            race: animalInfo.race,
            puce: animalInfo.identification ?? undefined,
            date_naissance: animalInfo.date_naissance ?? undefined,
            client_nom: (meta.client_nom as string) || clientInfo.nom,
            client_contact: (meta.client_contact as string) || (meta.client_email as string) || clientInfo.contact,
            client_email: (meta.client_email as string) || clientInfo.contact,
            client_tel: (meta.client_tel as string) || clientInfo.tel,
            // Adresse la plus complète connue (un ancien contrat n'a parfois gardé que la ville).
            client_adresse: [String(meta.client_adresse ?? '').trim(), String(clientInfo.adresse ?? '').trim()]
              .sort((x, y) => y.length - x.length)[0] || undefined,
            date_visite: meta.date_visite,
            type_prestation: meta.type_prestation,
          },
          {
            nom: elvNom,
            adresse: profil?.adress_elevage ?? profil?.adress ?? '',
            email: profil?.email ?? '',
            tel: elvTel,
            siret: profil?.siret ?? '',
          },
          {
            tarif: meta.tarif,
            grilleTarifs: meta.tarif ? undefined : await grilleTarifsGarde(data.pro_profile_id, meta.client_profile_id as string | undefined),
            notes: meta.notes,
          },
          {
            signatureEleveur: meta.signature_eleveur,
            signatureAcquereur: meta.signature_acquereur,
          },
        );
      } else if (data.type === 'contrat_prestation_photo') {
        const { data: rdv } = await supabase
          .from('rdv')
          .select('animal_id, client_uid, date_heure, adresse_depart, prestation_id')
          .eq('id', data.rdv_id)
          .maybeSingle();
        let animalInfo: { nom?: string; espece?: string } = {};
        let clientInfo: { nom?: string; contact?: string } = {};
        let prestationInfo: { nom?: string; prix?: number; delai_livraison_jours?: number; acompte_pourcentage?: number } = {};
        if (rdv?.animal_id) {
          const { data: an } = await supabase.from('animaux').select('nom, espece').eq('id', rdv.animal_id).maybeSingle();
          animalInfo = an ?? {};
        }
        if (rdv?.client_uid) {
          const { data: cp2 } = await supabase.from('user_profiles_complet')
            .select('firstname, lastname, email_contact').eq('uid', rdv.client_uid).eq('is_main', true).maybeSingle();
          clientInfo = {
            nom: `${cp2?.firstname ?? ''} ${cp2?.lastname ?? ''}`.trim(),
            contact: cp2?.email_contact ?? '',
          };
        }
        if (rdv?.prestation_id) {
          const { data: pr } = await supabase.from('prestations_photographe')
            .select('nom, prix, delai_livraison_jours, acompte_pourcentage').eq('id', rdv.prestation_id).maybeSingle();
          prestationInfo = pr ?? {};
        }
        generatedHtml = generateContratPrestationPhotoHTML(
          {
            client_nom: meta.client_nom || clientInfo.nom,
            client_contact: meta.client_contact || clientInfo.contact,
            animal_nom: animalInfo.nom ?? meta.acquereur_nom ?? '',
            espece: animalInfo.espece,
            date_shooting: rdv?.date_heure ?? meta.date_shooting,
            lieu: rdv?.adresse_depart ?? meta.lieu,
          },
          {
            nom: elvNom,
            adresse: profil?.adress_elevage ?? profil?.adress ?? '',
            email: profil?.email ?? '',
            tel: elvTel,
            siret: profil?.siret ?? '',
          },
          {
            prestationNom: prestationInfo.nom ?? meta.prestation_nom,
            prixTotal: prestationInfo.prix ?? (meta.prix_total ? Number(meta.prix_total) : undefined),
            acomptePourcentage: prestationInfo.acompte_pourcentage ?? (meta.acompte_pourcentage ? Number(meta.acompte_pourcentage) : undefined),
            delaiLivraisonJours: prestationInfo.delai_livraison_jours,
            notes: meta.notes,
            autorisationImages: meta.autorisation_images,
          },
        );
      } else if (data.type === 'contrat_prestation_toilettage') {
        // Séance, animaux et coordonnées complètes lus côté serveur (fiche du
        // client et RDV masqués au navigateur) — même contenu que l'appli.
        type Animal = { nom: string; espece?: string; race?: string; identification?: string; date_naissance?: string | null };
        let k: {
          nom?: string; email?: string; tel?: string; adresse?: string; pro?: { email?: string; tel?: string };
          rdv?: { date_heure?: string | null; lieu?: string; motif?: string; animal_nom?: string; prix?: number | null; prestation_nom?: string } | null;
          animaux?: Animal[];
        } = {};
        if (auth.currentUser) {
          try {
            const r = await apiFetch(`/api/contracts/${data.id}/coordonnees-client`, { cache: 'no-store' });
            if (r.ok) k = await r.json();
          } catch { /* repli sur le contrat */ }
        }
        const fiche = (data as { animaux?: Animal | null }).animaux;
        const animaux: Animal[] = k.animaux?.length ? k.animaux : fiche?.nom ? [fiche] : [];
        const prixMeta = meta.prix_total ? Number(String(meta.prix_total).replace(',', '.')) : undefined;
        generatedHtml = generateContratPrestationToilettageHTML(
          {
            client_nom: (meta.client_nom as string) || k.nom,
            client_email: (meta.client_email as string) || k.email,
            client_tel: (meta.client_tel as string) || k.tel,
            client_adresse: [String(meta.client_adresse ?? '').trim(), String(k.adresse ?? '').trim()]
              .sort((x, y) => y.length - x.length)[0] || undefined,
            client_contact: meta.client_contact as string | undefined,
            animal_nom: (Array.isArray(meta.animaux_noms) ? (meta.animaux_noms as string[]).join(', ') : '') || k.rdv?.animal_nom || '',
            animaux,
            date_prestation: k.rdv?.date_heure ?? (meta.date_prestation as string | undefined),
            lieu: k.rdv?.lieu || (meta.lieu as string | undefined)
              || ((profil?.adress_elevage ?? '').trim() ? `Au salon — ${String(profil?.adress_elevage).trim()}` : undefined),
          },
          {
            nom: elvNom,
            adresse: profil?.adress_elevage ?? profil?.adress ?? '',
            email: profil?.email || k.pro?.email || '',
            tel: elvTel || k.pro?.tel || '',
            siret: profil?.siret ?? '',
          },
          {
            prestationNom: (meta.prestation_nom as string) || k.rdv?.prestation_nom || k.rdv?.motif,
            prixTotal: prixMeta && prixMeta > 0 ? prixMeta : (k.rdv?.prix != null ? Number(k.rdv.prix) : undefined),
            notes: meta.notes,
          },
        );
      } else if (data.type === 'contrat_prestation_marechal') {
        const { data: rdv } = await supabase
          .from('rdv')
          .select('animal_id, client_uid, date_heure, adresse_depart')
          .eq('id', data.rdv_id)
          .maybeSingle();
        let animalInfo: { nom?: string; espece?: string } = {};
        let clientInfo: { nom?: string; contact?: string } = {};
        if (rdv?.animal_id) {
          const { data: an } = await supabase.from('animaux').select('nom, espece').eq('id', rdv.animal_id).maybeSingle();
          animalInfo = an ?? {};
        }
        if (rdv?.client_uid) {
          const { data: cp2 } = await supabase.from('user_profiles_complet')
            .select('firstname, lastname, email_contact').eq('uid', rdv.client_uid).eq('is_main', true).maybeSingle();
          clientInfo = {
            nom: `${cp2?.firstname ?? ''} ${cp2?.lastname ?? ''}`.trim(),
            contact: cp2?.email_contact ?? '',
          };
        }
        generatedHtml = generateContratPrestationMarechalHTML(
          {
            client_nom: meta.client_nom || clientInfo.nom,
            client_contact: meta.client_contact || clientInfo.contact,
            animal_nom: animalInfo.nom ?? meta.acquereur_nom ?? '',
            espece: animalInfo.espece,
            date_prestation: rdv?.date_heure ?? meta.date_prestation,
            lieu: rdv?.adresse_depart ?? meta.lieu,
          },
          {
            nom: elvNom,
            adresse: profil?.adress_elevage ?? profil?.adress ?? '',
            email: profil?.email ?? '',
            tel: elvTel,
            siret: profil?.siret ?? '',
          },
          {
            prestationNom: meta.prestation_nom,
            prixTotal: meta.prix_total ? Number(meta.prix_total) : undefined,
            notes: meta.notes,
          },
        );
      } else if (data.type === 'contrat_education') {
        const metaLoose = meta as unknown as Record<string, unknown>;
        let animalInfo: { nom?: string; espece?: string; race?: string; identification?: string | null; date_naissance?: string | null } = {};
        let clientInfo: { nom?: string; contact?: string } = {};
        let datePrestation: string | undefined;
        // Fiche de l'animal chargée AVEC le contrat (jeton du lien) : la lecture
        // directe de « animaux » est refusée au visiteur (RLS).
        const ficheJointe = (data as { animaux?: { nom?: string | null; espece?: string | null; race?: string | null; identification?: string | null; date_naissance?: string | null } | null }).animaux;
        // Animaux du contrat : ceux de la séance (plusieurs chiens possibles),
        // jamais le nom du client. Miroir appli : contrat_signature_page.dart.
        const idsAnimaux = Array.isArray(metaLoose.animaux_ids) ? (metaLoose.animaux_ids as unknown[]).map(String) : [];
        const rdvIdEdu = data.rdv_id || (typeof metaLoose.rdv_id === 'string' ? metaLoose.rdv_id : null);
        if (idsAnimaux.length > 1) {
          const { data: ans } = await supabase.from('animaux').select('nom').in('id', idsAnimaux);
          const noms = ((ans ?? []) as { nom: string | null }[]).map(a => (a.nom ?? '').trim()).filter(Boolean);
          if (noms.length > 1) animalInfo = { nom: noms.join(', ') };
        }
        if (!animalInfo.nom && ficheJointe?.nom) {
          animalInfo = {
            nom: ficheJointe.nom, espece: ficheJointe.espece ?? undefined, race: ficheJointe.race ?? undefined,
            identification: ficheJointe.identification, date_naissance: ficheJointe.date_naissance,
          };
        } else if (!animalInfo.nom && data.animal_id) {
          const { data: an } = await supabase.from('animaux').select('nom, espece, race').eq('id', data.animal_id).maybeSingle();
          animalInfo = an ?? {};
        }
        if (rdvIdEdu) {
          const { data: rdv } = await supabase
            .from('rdv')
            .select('animal_id, animal_nom_manuel, client_uid, client_profile_id, date_heure')
            .eq('id', rdvIdEdu)
            .maybeSingle();
          if (!animalInfo.nom && rdv?.animal_id) {
            const { data: an } = await supabase.from('animaux').select('nom, espece, race').eq('id', rdv.animal_id).maybeSingle();
            animalInfo = an ?? {};
          }
          if (!animalInfo.nom && rdv?.animal_nom_manuel) {
            animalInfo = { nom: String(rdv.animal_nom_manuel).split('+').map(x => x.trim()).filter(Boolean).join(', ') };
          }
          if (rdv?.client_profile_id || rdv?.client_uid) {
            // Profil client du RDV (multi-profil), sinon profil principal.
            const q = supabase.from('user_profiles_complet').select('firstname, lastname, email_contact');
            const { data: cp2 } = rdv.client_profile_id
              ? await q.eq('id', rdv.client_profile_id).maybeSingle()
              : await q.eq('uid', rdv.client_uid).eq('is_main', true).maybeSingle();
            clientInfo = {
              nom: `${cp2?.firstname ?? ''} ${cp2?.lastname ?? ''}`.trim(),
              contact: cp2?.email_contact ?? '',
            };
          }
          datePrestation = rdv?.date_heure;
        }
        generatedHtml = generateContratEducationHTML(
          {
            animal_nom: animalInfo.nom ?? '',
            puce: animalInfo.identification ?? undefined,
            date_naissance: animalInfo.date_naissance ?? undefined,
            espece: animalInfo.espece,
            race: animalInfo.race,
            client_nom: meta.acquereur_nom || clientInfo.nom,
            client_contact: meta.acquereur_email || clientInfo.contact,
            client_tel: meta.acquereur_tel,
            client_adresse: meta.acquereur_adresse,
            forfait: meta.forfait,
            date_prestation: datePrestation ?? (metaLoose.date_cession as string | undefined),
            lignes: Array.isArray(metaLoose.lignes) ? (metaLoose.lignes as LigneEducation[]) : undefined,
            total_ttc: metaLoose.total_ttc ? Number(metaLoose.total_ttc) : undefined,
            date_validite: metaLoose.date_validite as string | undefined,
          },
          {
            nom: elvNom,
            adresse: profil?.adresse_pro || profil?.adress_elevage || profil?.adress || '',
            email: profil?.email ?? '',
            tel: profil?.phone_number ?? '',
            siret: profil?.siret ?? '',
          },
          {
            notes: meta.notes,
          },
        );
      } else if (data.type === 'contrat_sante') {
        const metaLoose = meta as unknown as Record<string, unknown>;
        let animalInfo: { nom?: string; espece?: string; race?: string } = {};
        let clientInfo: { nom?: string; contact?: string } = {};
        let datePrestation: string | undefined;
        if (data.animal_id) {
          const { data: an } = await supabase.from('animaux').select('nom, espece, race').eq('id', data.animal_id).maybeSingle();
          animalInfo = an ?? {};
        }
        generatedHtml = generateContratSanteHTML(
          {
            animal_nom: animalInfo.nom ?? '',
            espece: animalInfo.espece,
            race: animalInfo.race,
            client_nom: meta.acquereur_nom || clientInfo.nom,
            client_contact: meta.acquereur_email || clientInfo.contact,
            date_prestation: datePrestation ?? (metaLoose.date_prestation as string | undefined),
            lignes: Array.isArray(metaLoose.lignes) ? (metaLoose.lignes as LigneSante[]) : undefined,
            total_ttc: metaLoose.total_ttc ? Number(metaLoose.total_ttc) : undefined,
            date_validite: metaLoose.date_validite as string | undefined,
          },
          {
            nom: elvNom,
            adresse: profil?.adress_elevage ?? profil?.adress ?? '',
            email: profil?.email ?? '',
            tel: elvTel,
            siret: profil?.siret ?? '',
          },
          {
            notes: meta.notes,
          },
        );
      } else if (data.type === TYPE_CONTRAT_PRO) {
        // Contrat chargé par le professionnel : son document, puis les signatures.
        const original = (data.pdf_original_url ?? data.url) as string | null;
        const lien = original ? await lienDocument(original, token).catch(() => null) : null;
        generatedHtml = contratProHtml({ titre: data.titre ?? 'Contrat', lien, proNom: elvNom,
          clientNom: (meta as Record<string, string>).client_nom ?? meta.acquereur_nom ?? '' });
      } else if (data.type === 'contrat_adoption') {
        const assoInfo = {
          nom: meta.asso_nom ?? elvNom,
          adresse: meta.asso_adresse ?? profil?.adress_elevage ?? '',
          tel: meta.asso_tel ?? elvTel,
          email: meta.asso_email ?? profil?.email ?? '',
          siret: meta.asso_siret ?? profil?.siret ?? '',
        };
        const adoptant = {
          nom: meta.acquereur_nom ?? '',
          prenom: meta.acquereur_prenom ?? '',
          adresse: meta.acquereur_adresse ?? '',
          tel: meta.acquereur_tel ?? '',
          email: meta.acquereur_email ?? '',
        };
        const dataAdoption = {
          participation: meta.participation ?? '',
          dateContrat: meta.dateContrat ?? meta.date_cession ?? '',
          avecSteril: meta.avecSteril === 'true',
          notes: meta.notes ?? '',
          acquereur_email: meta.acquereur_email ?? '',
        };
        generatedHtml = generateContratAdoptionHTML(assoInfo, animal, adoptant, dataAdoption, {
          signatureEleveur: meta.signature_eleveur,
          signatureAcquereur: meta.signature_acquereur,
        });
      } else if (data.type === 'contrat_reservation') {
        generatedHtml = generateContratReservationHTML(animal, dataContrat, eleveur, opts);
      } else if (data.type === 'certificat_cession') {
        generatedHtml = generateCertificatCessionHTML(animal, dataContrat, eleveur, { ...opts, eleveurUid: data.uid_eleveur });
      } else if (data.type === 'contrat_saillie') {
        generatedHtml = generateContratSaillieHTML(animal, dataContrat, eleveur, opts);
      } else {
        generatedHtml = generateContratHTML(animal, dataContrat, eleveur, opts);
      }

      // Pré-remplir les canvases depuis les signatures sauvegardées
      const sigElv = meta.signature_eleveur;
      const sigAcq = meta.signature_acquereur;
      if (sigElv || sigAcq) {
        setSaved({ eleveur: !!sigElv, acquereur: !!sigAcq });
      }
      // Charger les images après que les canvas sont montés
      if (sigElv) setTimeout(() => drawSavedSig(canvasElvRef, sigElv), 100);
      if (sigAcq) setTimeout(() => drawSavedSig(canvasAcqRef, sigAcq), 100);

      setEleveurStored(eleveur);
      setAnimalStored(animal);
      setDataContratStored(dataContrat);
      if (meta.femelle_animal_id) setFemelleSaved(true);
      // Pré-remplir les champs contact acquéreur
      setContactNom(meta.acquereur_nom ?? '');
      setContactPrenom(meta.acquereur_prenom ?? '');
      setContactAdresse(meta.acquereur_adresse ?? '');
      setContactTel(meta.acquereur_tel ?? '');
      setDoc(data as DocRow);
      setHtml(generatedHtml);
      setStatus('ready');
    }
    load();
  }, [token]);

  // Charger les femelles de la contrepartie si elle est connectée et c'est un contrat de saillie
  useEffect(() => {
    if (!doc || !user || doc.type !== 'contrat_saillie') return;
    if (user.email !== doc.metadata?.acquereur_email) return;
    if (doc.metadata?.femelle_animal_id) return;
    setLoadingFemelles(true);
    supabase
      .from('animaux')
      .select('id, nom, race, couleur, couleur_yeux, identification, date_naissance, pedigree_numero, pedigree_lof')
      .eq('uid_eleveur', user.uid)
      .eq('espece', doc.animaux?.espece ?? '')
      .then(({ data }) => {
        setFemelles((data ?? []) as FemelleRow[]);
        setLoadingFemelles(false);
      });
  }, [doc, user]);

  function drawSavedSig(ref: React.RefObject<HTMLCanvasElement | null>, dataUrl: string) {
    const canvas = ref.current;
    if (!canvas) return;
    const img = new window.Image();
    img.onload = () => canvas.getContext('2d')?.drawImage(img, 0, 0);
    img.src = dataUrl;
  }

  function makeDrawHandlers(ref: React.RefObject<HTMLCanvasElement | null>, drawing: React.MutableRefObject<boolean>) {
    function getPos(e: React.MouseEvent | React.TouchEvent) {
      const canvas = ref.current!;
      const rect = canvas.getBoundingClientRect();
      const scaleX = canvas.width / rect.width;
      const scaleY = canvas.height / rect.height;
      const src = 'touches' in e ? e.touches[0] : e;
      return { x: (src.clientX - rect.left) * scaleX, y: (src.clientY - rect.top) * scaleY };
    }
    return {
      onMouseDown: (e: React.MouseEvent) => {
        drawing.current = true;
        const ctx = ref.current!.getContext('2d')!;
        ctx.beginPath(); const p = getPos(e); ctx.moveTo(p.x, p.y);
      },
      onMouseMove: (e: React.MouseEvent) => {
        if (!drawing.current) return;
        const ctx = ref.current!.getContext('2d')!;
        ctx.lineWidth = 2; ctx.strokeStyle = '#1F2A2E'; ctx.lineCap = 'round';
        const p = getPos(e); ctx.lineTo(p.x, p.y); ctx.stroke();
      },
      onMouseUp: () => { drawing.current = false; },
      onMouseLeave: () => { drawing.current = false; },
      onTouchStart: (e: React.TouchEvent) => {
        e.preventDefault(); drawing.current = true;
        const ctx = ref.current!.getContext('2d')!;
        ctx.beginPath(); const p = getPos(e); ctx.moveTo(p.x, p.y);
      },
      onTouchMove: (e: React.TouchEvent) => {
        e.preventDefault();
        if (!drawing.current) return;
        const ctx = ref.current!.getContext('2d')!;
        ctx.lineWidth = 2; ctx.strokeStyle = '#1F2A2E'; ctx.lineCap = 'round';
        const p = getPos(e); ctx.lineTo(p.x, p.y); ctx.stroke();
      },
      onTouchEnd: () => { drawing.current = false; },
    };
  }

  async function signer(role: 'eleveur' | 'acquereur', signatureEnregistree?: string) {
    const canvas = role === 'eleveur' ? canvasElvRef.current : canvasAcqRef.current;
    if (!doc || (!canvas && !signatureEnregistree)) return;
    let dataUrl = signatureEnregistree ?? '';
    if (!signatureEnregistree && canvas) {
      dataUrl = canvas.toDataURL('image/png');
      // Vérifier qu'il y a bien une signature (non-blanc)
      const ctx = canvas.getContext('2d');
      const imgData = ctx?.getImageData(0, 0, canvas.width, canvas.height);
      // Parcours direct des pixels (Array.from copiait des millions de valeurs : lent sur mobile).
      let hasInk = false;
      if (imgData) for (let i = 3; i < imgData.data.length; i += 4) { if (imgData.data[i] > 0) { hasInk = true; break; } }
      if (!hasInk) { alert('Veuillez dessiner votre signature avant de valider.'); return; }
    }

    setSaving(role);
    try {
      const res = await fetch(`/api/contracts/${doc.id}/sign`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          role, signature: dataUrl,
          actorUid: role === 'eleveur' ? user?.uid : undefined,
          actorNom: role === 'eleveur' ? (user?.displayName ?? '') : undefined,
        }),
      });
      const json = await res.json();
      if (!res.ok) { alert(json.error ?? 'Erreur lors de la signature'); setSaving(null); return; }
      // Première signature du pet-sitter : gardée pour ses prochains contrats.
      if (role === 'eleveur' && signatureProAuto && !maSig && user) {
        if (await enregistrerSignaturePro(user.uid, dataUrl).catch(() => false)) setMaSig(dataUrl);
      }

      const mergedMeta = json.metadata as Record<string, unknown>;
      const notBlank = (v: unknown) => v != null && String(v).trim() !== '';
      setDoc(prev => prev ? { ...prev, statut: json.statut, ...(json.signe_le ? { signe_le: json.signe_le } : {}), metadata: mergedMeta as DocRow['metadata'] } : prev);
      setSaved({ eleveur: notBlank(mergedMeta.signature_eleveur), acquereur: notBlank(mergedMeta.signature_acquereur) });
      // Régénérer le contrat avec la ou les signatures incrustées (comme l'appli)
      if (animalStored && eleveurStored && dataContratStored && (doc.type === 'contrat_vente' || doc.type === 'contrat_reservation')) {
        const sigOpts = {
          signatureEleveur: mergedMeta.signature_eleveur as string | undefined,
          signatureAcquereur: mergedMeta.signature_acquereur as string | undefined,
          avecSterilisation: (doc.metadata as Record<string, unknown>)?.avec_sterilisation !== false,
        };
        setHtml(generateContratHTML(animalStored, dataContratStored, eleveurStored, sigOpts));
      }
    } catch (err) {
      alert(`Erreur lors de la signature : ${err}`);
    } finally {
      setSaving(null);
    }
  }

  function clearCanvas(ref: React.RefObject<HTMLCanvasElement | null>) {
    const c = ref.current;
    if (!c) return;
    c.getContext('2d')?.clearRect(0, 0, c.width, c.height);
  }

  async function saveFemelle() {
    if (!doc || !selectedFemId || !animalStored || !eleveurStored || !dataContratStored) return;
    const femelle = femelles.find(f => f.id === selectedFemId);
    if (!femelle) return;
    setSavingFemelle(true);
    const femelleData = {
      femelle_animal_id:      femelle.id,
      femelle_nom:            femelle.nom ?? '',
      femelle_race:           femelle.race ?? '',
      femelle_couleur:        femelle.couleur ?? '',
      femelle_couleur_yeux:   femelle.couleur_yeux ?? '',
      femelle_identification: femelle.identification ?? '',
      femelle_pedigree:       femelle.pedigree_numero ?? femelle.pedigree_lof ?? '',
      femelle_naissance:      femelle.date_naissance ?? '',
    };
    const res = await fetch(`/api/contracts/${doc.id}/femelle`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ femelleId: femelle.id, actorUid: user?.uid, actorEmail: user?.email }),
    });
    if (!res.ok) { const j = await res.json().catch(() => ({})); alert(j.error ?? 'Erreur'); setSavingFemelle(false); return; }

    const newHtml = generateContratSaillieHTML(animalStored, dataContratStored, eleveurStored, {
      animalId: doc.animal_id,
      femelleData: {
        nom:            femelle.nom,
        race:           femelle.race,
        couleur:        femelle.couleur,
        couleur_yeux:   femelle.couleur_yeux,
        identification: femelle.identification,
        pedigree:       femelle.pedigree_numero ?? femelle.pedigree_lof,
        naissance:      femelle.date_naissance,
      },
    });
    setDoc(prev => prev ? { ...prev, metadata: { ...prev.metadata, ...femelleData } } : prev);
    setHtml(newHtml);
    setFemelleSaved(true);
    setSavingFemelle(false);
  }

  async function refuser() {
    if (!doc) return;
    setRefusing(true);
    const reason = refuseReason.trim() || null;
    await fetch(`/api/contracts/${doc.id}/refuse`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ reason, actorEmail: doc.metadata?.acquereur_email ?? null }),
    });
    // Notifier l'éleveur du refus
    const acqNom = doc.metadata?.acquereur_nom || 'L\'acquéreur';
    apiFetch('/api/notifications', { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ uid: doc.uid_eleveur, type: 'contrat_refuse', title: '❌ Contrat refusé',
        body: `${acqNom} a refusé ${doc.titre ?? 'le contrat'}${reason ? ` — ${reason}` : ''}.`,
        profileType: doc.type === 'contrat_adoption' ? 'association' : 'eleveur',
        data: { token } }) });
    // Le refus du devis d'éducation lié (metadata.devis_id) est géré côté
    // route API (api/contracts/[id]/refuse), qui a accès à jour au document.
    setDoc(prev => prev ? { ...prev, statut: 'refuse', rejection_reason: reason } : prev);
    setRefusing(false);
    setRefuseModal(false);
    if (window.opener) window.opener.postMessage({ type: 'contract_refused' }, '*');
  }

  async function saveContactAcquereur() {
    if (!doc) return;
    setSavingContact(true);
    const newMeta = {
      ...doc.metadata,
      acquereur_nom:     contactNom.trim(),
      acquereur_prenom:  contactPrenom.trim(),
      acquereur_adresse: contactAdresse.trim(),
      acquereur_tel:     contactTel.trim(),
    };
    const res = await fetch(`/api/contracts/${doc.id}/contact`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ nom: contactNom, prenom: contactPrenom, adresse: contactAdresse, tel: contactTel }),
    });
    if (!res.ok) { const j = await res.json().catch(() => ({})); alert(j.error ?? 'Erreur'); setSavingContact(false); return; }
    // Régénère le HTML avec les nouvelles coordonnées
    if (eleveurStored && animalStored) {
      const updatedData = { ...dataContratStored!, nom: contactNom.trim(), prenom: contactPrenom.trim(), adresse: contactAdresse.trim(), tel: contactTel.trim() };
      const sigOpts = { signatureEleveur: doc.metadata?.signature_eleveur, signatureAcquereur: doc.metadata?.signature_acquereur };
      let newHtml = '';
      if (doc.type === 'contrat_reservation') newHtml = generateContratReservationHTML(animalStored, updatedData, eleveurStored, {});
      else if (doc.type === 'certificat_cession') newHtml = generateCertificatCessionHTML(animalStored, updatedData, eleveurStored, { eleveurUid: doc.uid_eleveur, ...sigOpts });
      else if (doc.type === 'contrat_saillie') newHtml = generateContratSaillieHTML(animalStored, updatedData, eleveurStored, {});
      else newHtml = generateContratHTML(animalStored, updatedData, eleveurStored, sigOpts);
      if (newHtml) setHtml(newHtml);
    }
    setDoc(prev => prev ? { ...prev, metadata: newMeta } : prev);
    setSavingContact(false);
    setEditContact(false);
  }

  if (status === 'loading') return (
    <div className="flex items-center justify-center min-h-screen bg-gray-50">
      <div className="text-center">
        <div className="w-10 h-10 border-4 border-[#0C5C6C] border-t-transparent rounded-full animate-spin mx-auto mb-4" />
        <p className="text-gray-500 font-medium">Chargement du contrat…</p>
      </div>
    </div>
  );

  if (status === 'not_found') return (
    <div className="flex items-center justify-center min-h-screen bg-gray-50">
      <div className="text-center text-gray-400">
        <p className="text-5xl mb-4">📄</p>
        <p className="text-xl font-bold text-gray-600">Document introuvable</p>
        <p className="text-sm mt-2">Le lien est invalide ou expiré.</p>
      </div>
    </div>
  );

  // Libellés des deux signataires selon le type de contrat (« éleveur /
  // acquéreur » ne convient pas à une garde, une adoption, une saillie…) —
  // même mapping que l'appli (contrat_signature_page.dart, _signerRoles).
  const signerLabels = (() => {
    switch (doc?.type) {
      case 'contrat_garde':
      case 'contrat_hebergement':
      case 'contrat_prestation_photo':
      case 'contrat_prestation_toilettage':
      case 'contrat_prestation_marechal':
      case 'contrat_education':
      case 'contrat_sante':
      case TYPE_CONTRAT_PRO:
        return { vendeur: 'Signature du prestataire', acquereur: 'Signature du client', vendeurNoun: 'Le prestataire', acquereurNoun: 'Le client', vendeurA: 'au prestataire', acquereurA: 'au client' };
      case 'contrat_adoption':
        return { vendeur: 'Signature de l\'association', acquereur: 'Signature de l\'adoptant(e)', vendeurNoun: 'L\'association', acquereurNoun: 'L\'adoptant(e)', vendeurA: 'à l\'association', acquereurA: 'à l\'adoptant(e)' };
      case 'contrat_saillie':
        return { vendeur: 'Signature du propriétaire de l\'étalon', acquereur: 'Signature du propriétaire de la femelle', vendeurNoun: 'Le propriétaire de l\'étalon', acquereurNoun: 'Le propriétaire de la femelle', vendeurA: 'au propriétaire de l\'étalon', acquereurA: 'au propriétaire de la femelle' };
      default:
        return { vendeur: 'Signature de l\'éleveur', acquereur: 'Signature de l\'acquéreur', vendeurNoun: 'L\'éleveur', acquereurNoun: 'L\'acquéreur', vendeurA: 'à l\'éleveur', acquereurA: 'à l\'acquéreur' };
    }
  })();

  const isSigned    = doc?.statut === 'signe';
  const isPartial   = doc?.statut === 'partiellement_signe';
  const isEnAttente = doc?.statut === 'en_attente';
  const isRefused   = doc?.statut === 'refuse';
  const isCancelled = doc?.statut === 'annule';
  const isExpired   = doc?.statut === 'expire';
  const isFinal     = isSigned || isRefused || isCancelled || isExpired;
  // Éleveur/propriétaire = peut modifier les champs du contrat. Acquéreur = lecture seule sur les champs vendeur.
  // Même compte que le pro (profils différents) : depuis le profil client, je
  // suis le client — pas le pro qui a émis le contrat.
  const clientPidDoc = (doc?.metadata as Record<string, unknown> | undefined)?.client_profile_id as string | undefined;
  const commeClient = !!user && !!doc && user.uid === doc.uid_eleveur && !!clientPidDoc && !!activePidSigne
    && activePidSigne === clientPidDoc && activePidSigne !== (doc as { pro_profile_id?: string | null }).pro_profile_id;
  const isOwner = !!user && !!doc && !commeClient && (user.uid === doc.uid_eleveur || isCogerantActif);
  // Non modifiable une fois transmis au client / signé par l'acquéreur.
  const acqHasSigned = !!doc?.metadata?.signature_acquereur;
  const ownerCanEdit = isOwner && !isFinal && !isEnAttente && !acqHasSigned;
  const iframeHtml = ownerCanEdit ? html : html.replace(/contenteditable="true"/g, 'contenteditable="false"');
  const elvHandlers  = makeDrawHandlers(canvasElvRef,  drawingElv);
  const acqHandlers  = makeDrawHandlers(canvasAcqRef,  drawingAcq);

  /** Contrat chargé par le pro : son PDF + une page de signatures à la fin. */
  async function telechargerContratPro() {
    const original = (doc?.pdf_original_url ?? doc?.url) as string | null | undefined;
    if (!doc || !original) return;
    try {
      const res = await fetch(await lienDocument(original, token));
      if (!res.ok) throw new Error('Document inaccessible');
      const m = (doc.metadata ?? {}) as Record<string, string | null | undefined>;
      const blob = await contratProSigne(await res.blob(), {
        titre: doc.titre ?? 'Contrat', proNom: m.signataire_eleveur_nom || '', clientNom: m.client_nom || m.acquereur_nom || '',
        sigPro: m.signature_eleveur, sigClient: m.signature_acquereur, signeLePro: m.signe_eleveur_le, signeLeClient: m.signe_acquereur_le,
      });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url; a.download = `${(doc.titre ?? 'Contrat').replace(/[\\/:*?"<>|]/g, '-')}.pdf`; a.click();
      setTimeout(() => URL.revokeObjectURL(url), 60000);
    } catch (e) {
      alert(`Téléchargement impossible : ${(e as Error).message}`);
    }
  }

  function handlePrint() {
    if (!html) return;
    const sigElv = doc?.metadata?.signature_eleveur as string | undefined;
    const sigAcq = doc?.metadata?.signature_acquereur as string | undefined;

    // Parse le HTML du contrat et injecte les signatures dans les zones prévues
    const parser = new DOMParser();
    const htmlDoc = parser.parseFromString(html, 'text/html');

    if (doc?.type !== 'contrat_adoption') {
      const elvRole = doc?.type === 'contrat_saillie' ? 'proprietaire_male' : 'vendeur';
      const acqRole = doc?.type === 'contrat_saillie' ? 'proprietaire_femelle' : 'acheteur';
      if (sigElv) {
        htmlDoc.querySelectorAll(`[data-signer="${elvRole}"] .sign-img`).forEach(el => {
          el.innerHTML = `<img src="${sigElv}" style="max-height:60px;max-width:100%;object-fit:contain">`;
        });
      }
      if (sigAcq) {
        htmlDoc.querySelectorAll(`[data-signer="${acqRole}"] .sign-img`).forEach(el => {
          el.innerHTML = `<img src="${sigAcq}" style="max-height:60px;max-width:100%;object-fit:contain">`;
        });
      }
    }

    // CSS d'impression — supprime les panneaux fixes, corrige la pagination
    const style = htmlDoc.createElement('style');
    style.textContent = `
      @page { size: A4; margin: 15mm 20mm; }
      *, *::before, *::after { -webkit-print-color-adjust: exact !important; print-color-adjust: exact !important; }
      .toolbar, .sig-panel { display: none !important; }
      .page { padding: 20px 30px 30px !important; }
      body { padding-bottom: 0 !important; }
      .sign-block { page-break-inside: avoid; break-inside: avoid; }
      .sign-section { page-break-inside: avoid; break-inside: avoid; }
      .sign-img { height: auto !important; min-height: 64px; overflow: visible !important; }
      .sign-img img { max-height: 60px !important; max-width: 100% !important; object-fit: contain !important; display: block; margin: 0 auto; }
      .sign-row { page-break-inside: avoid; break-inside: avoid; }
    `;
    htmlDoc.head.appendChild(style);

    const printHtml = `<!DOCTYPE html>\n${htmlDoc.documentElement.outerHTML}`;
    const win = window.open('', '_blank', 'width=900,height=1200');
    if (!win) return;
    win.document.write(printHtml);
    win.document.close();
    setTimeout(() => { win.focus(); win.print(); }, 600);
  }

  const bannerCls = isSigned    ? 'bg-green-600 text-white' :
                    isRefused   ? 'bg-red-500 text-white' :
                    isCancelled ? 'bg-gray-500 text-white' :
                    isExpired   ? 'bg-orange-500 text-white' :
                    isPartial   ? 'bg-blue-500 text-white' :
                    isEnAttente ? 'bg-amber-500 text-white' :
                                  'bg-[#0C5C6C] text-white';
  const bannerMsg  = isSigned    ? '✅ Contrat signé par les deux parties' :
                     isRefused   ? `❌ Contrat refusé${doc?.rejection_reason ? ` — ${doc.rejection_reason}` : ''}` :
                     isCancelled ? '🚫 Contrat annulé' :
                     isExpired   ? '⏰ Contrat expiré' :
                     isPartial   ? '✍️ Une signature reçue — en attente de la seconde partie' :
                     isEnAttente ? '⏳ En attente des signatures' :
                                   '📄 Contrat en cours de rédaction';

  return (
    <div className="min-h-screen bg-gray-50 flex flex-col">

      {/* Bandeau statut + confidentialité */}
      <div className={`w-full py-2.5 px-4 text-center text-sm font-medium flex flex-col sm:flex-row items-center justify-center gap-2 ${bannerCls}`}>
        <span>{bannerMsg}</span>
        {!isFinal && <span className="opacity-75 text-xs">🔒 Lien privé — partagez uniquement avec l&apos;acquéreur</span>}
      </div>

      {/* Section correction coordonnées — acquéreur uniquement */}
      {!isOwner && !isFinal && (
        <div className="bg-amber-50 border-b border-amber-100 px-4 py-3">
          {!editContact ? (
            <div className="flex items-center justify-between max-w-3xl mx-auto">
              <div className="text-sm text-amber-800">
                <span className="font-semibold">Vos coordonnées : </span>
                {[contactPrenom, contactNom].filter(Boolean).join(' ') || doc?.metadata?.acquereur_nom || '—'}
                {contactAdresse && ` · ${contactAdresse}`}
              </div>
              <button onClick={() => setEditContact(true)}
                className="text-xs text-amber-700 border border-amber-300 px-3 py-1 rounded-lg hover:bg-amber-100 transition-colors flex-shrink-0 ml-3">
                ✏️ Corriger
              </button>
            </div>
          ) : (
            <div className="max-w-3xl mx-auto space-y-3">
              <p className="text-sm font-semibold text-amber-800">Corriger vos coordonnées</p>
              <div className="grid grid-cols-2 gap-3">
                <input value={contactPrenom} onChange={e => setContactPrenom(e.target.value)} placeholder="Prénom"
                  className="border border-amber-200 rounded-lg px-3 py-1.5 text-sm bg-white focus:outline-none focus:border-amber-400" />
                <input value={contactNom} onChange={e => setContactNom(e.target.value)} placeholder="Nom"
                  className="border border-amber-200 rounded-lg px-3 py-1.5 text-sm bg-white focus:outline-none focus:border-amber-400" />
                <input value={contactAdresse} onChange={e => setContactAdresse(e.target.value)} placeholder="Adresse complète"
                  className="border border-amber-200 rounded-lg px-3 py-1.5 text-sm bg-white focus:outline-none focus:border-amber-400 col-span-2" />
                <input value={contactTel} onChange={e => setContactTel(e.target.value)} placeholder="Téléphone"
                  className="border border-amber-200 rounded-lg px-3 py-1.5 text-sm bg-white focus:outline-none focus:border-amber-400" />
              </div>
              <div className="flex gap-2">
                <button onClick={saveContactAcquereur} disabled={savingContact}
                  className="bg-amber-600 hover:bg-amber-700 text-white text-sm font-semibold px-4 py-1.5 rounded-lg transition-colors disabled:opacity-50">
                  {savingContact ? '…' : '✅ Enregistrer'}
                </button>
                <button onClick={() => setEditContact(false)}
                  className="text-sm text-gray-500 hover:text-gray-700 px-3 py-1.5">
                  Annuler
                </button>
              </div>
            </div>
          )}
        </div>
      )}

      {/* Iframe contrat */}
      <div className="flex-1 w-full" style={{ minHeight: '70vh' }}>
        <iframe
          srcDoc={iframeHtml}
          className="w-full border-0"
          style={{ height: '80vh', minHeight: 500 }}
          title={doc?.titre ?? 'Contrat'}
          sandbox="allow-scripts allow-same-origin allow-popups allow-forms allow-modals"
        />
      </div>

      {/* Sélecteur femelle — contrat de saillie, contrepartie connectée */}
      {doc?.type === 'contrat_saillie' && user && user.email === doc.metadata?.acquereur_email && !isFinal && (
        <div className="bg-purple-50 border-t border-purple-100 px-4 py-3">
          {femelleSaved ? (
            <p className="text-center text-sm text-purple-700 font-medium">
              ✅ Votre femelle a été liée au contrat — le document a été mis à jour.
            </p>
          ) : (
            <div className="max-w-xl mx-auto space-y-2">
              <p className="text-sm font-semibold text-purple-800 text-center">🐾 Liez votre femelle au contrat</p>
              <p className="text-xs text-center text-purple-600">Sélectionnez votre animal parmi ceux enregistrés dans votre compte PetsMatch.</p>
              {loadingFemelles ? (
                <p className="text-xs text-gray-500 text-center">Chargement de vos animaux…</p>
              ) : femelles.length === 0 ? (
                <p className="text-xs text-gray-500 text-center">Aucun animal de cette espèce dans votre compte — complétez le contrat manuellement.</p>
              ) : (
                <div className="flex gap-2 pt-1">
                  <select value={selectedFemId} onChange={e => setSelectedFemId(e.target.value)}
                    className="flex-1 border border-purple-200 rounded-xl px-3 py-2 text-sm bg-white focus:outline-none focus:border-purple-400">
                    <option value="">Sélectionnez votre femelle…</option>
                    {femelles.map(f => (
                      <option key={f.id} value={f.id}>{f.nom}{f.race ? ` (${f.race})` : ''}</option>
                    ))}
                  </select>
                  <button onClick={saveFemelle} disabled={!selectedFemId || savingFemelle}
                    className="bg-purple-600 hover:bg-purple-700 text-white text-sm font-semibold px-4 py-2 rounded-xl transition-colors disabled:opacity-40">
                    {savingFemelle ? '…' : 'Confirmer'}
                  </button>
                </div>
              )}
            </div>
          )}
        </div>
      )}

      {/* Zone signatures */}
      <div className="bg-white border-t border-gray-200 p-4 sm:p-6">
        <h2 className="text-base font-bold text-[#1F2A2E] mb-4 text-center">Signatures</h2>
        <div className="grid grid-cols-1 sm:grid-cols-2 gap-6 max-w-3xl mx-auto">

          {/* Signature vendeur / association */}
          <div>
          {signatureProAuto && maSig && !saved.eleveur && !isFinal && (
            <button onClick={() => signer('eleveur', maSig)} disabled={saving === 'eleveur'}
              className="w-full mb-2 py-2.5 rounded-xl text-sm font-semibold text-white disabled:opacity-50"
              style={{ backgroundColor: '#6E9E57' }}>
              {saving === 'eleveur' ? 'Signature…' : 'Signer avec ma signature enregistrée'}
            </button>
          )}
          <SignatureZone
            label={signerLabels.vendeur}
            sublabel={saved.eleveur && doc?.metadata?.signataire_eleveur_uid && doc.metadata.signataire_eleveur_uid !== doc?.uid_eleveur
              ? `Signé par ${doc?.metadata?.signataire_eleveur_nom || 'un cogérant'} pour le compte de l'élevage`
              : undefined}
            canvasRef={canvasElvRef}
            handlers={elvHandlers}
            isSigned={!!saved.eleveur}
            saving={saving === 'eleveur'}
            onSign={() => signer('eleveur')}
            onClear={() => { clearCanvas(canvasElvRef); setSaved(p => ({ ...p, eleveur: false })); }}
            signedAt={doc?.metadata?.signe_eleveur_le}
            disabled={!isOwner}
            reservedFor={signerLabels.vendeurA}
          />
          </div>

          {/* Signature acquéreur / adoptant — grisée pour l'autre partie */}
          <SignatureZone
            label={signerLabels.acquereur}
            sublabel={doc?.metadata?.acquereur_nom || undefined}
            canvasRef={canvasAcqRef}
            handlers={acqHandlers}
            isSigned={!!saved.acquereur}
            saving={saving === 'acquereur'}
            onSign={() => signer('acquereur')}
            onClear={() => { clearCanvas(canvasAcqRef); setSaved(p => ({ ...p, acquereur: false })); }}
            signedAt={doc?.metadata?.signe_acquereur_le}
            disabled={isOwner}
            reservedFor={signerLabels.acquereurA}
          />

        </div>

        {isSigned && (
          <p className="text-center text-green-700 font-semibold mt-4 text-sm">
            ✅ Contrat signé{doc?.signe_le && new Date(doc.signe_le).getFullYear() > 1970
              ? ` le ${new Date(doc.signe_le).toLocaleDateString('fr-FR', { dateStyle: 'long' })}`
              : ''} — les deux parties ont apposé leur signature.
          </p>
        )}

        {/* PREP07 — Actions disponibles dès que l'éleveur a signé */}
        {(isSigned || (isOwner && saved.eleveur)) && (
          <div className="flex justify-center mt-4 gap-3 flex-wrap">
            {/* Valider et fermer — revient à la page précédente sans imprimer */}
            <button
              onClick={() => {
                // Notifier l'ouvreur si présent (popup depuis contrat page)
                if (window.opener && !window.opener.closed) {
                  try { window.opener.postMessage({ type: 'contract_signed', token }, '*'); } catch { /* cross-origin */ }
                }
                // Fermer si popup ; sinon rediriger (timeout laisse le temps au close)
                window.close();
                // Retour selon la partie : le client → ses contrats ; le pro → la
                // page de son métier (plus jamais l'espace élevage d'office).
                const retourPro: Record<string, string> = {
                  contrat_hebergement: '/pension/registre', contrat_garde: '/mes-rdv', contrat_prestation_photo: '/mes-rdv',
                  contrat_prestation_toilettage: '/mes-rdv', contrat_prestation_marechal: '/mes-rdv', contrat_education: '/mes-rdv',
                  contrat_sante: '/mes-rdv',
                };
                const retour = !isOwner ? '/mes-contrats' : (retourPro[doc?.type ?? ''] ?? '/elevage/contrat');
                setTimeout(() => { window.location.href = retour; }, 300);
              }}
              className="flex items-center gap-2 bg-[#6E9E57] hover:bg-[#5a8a45] text-white text-sm font-semibold px-5 py-2.5 rounded-xl transition-colors">
              ✅ Valider et fermer
            </button>
            {doc?.pdf_signe_url ? (
              <LienDocument  lienSecret={token} href={doc.pdf_signe_url} download
                className="flex items-center gap-2 border border-green-600 text-green-700 hover:bg-green-50 text-sm font-semibold px-5 py-2.5 rounded-xl transition-colors">
                📥 Télécharger le PDF signé
              </LienDocument>
            ) : doc?.type === TYPE_CONTRAT_PRO ? (
              <button onClick={telechargerContratPro}
                className="flex items-center gap-2 border border-gray-300 text-gray-600 hover:bg-gray-50 text-sm font-semibold px-5 py-2.5 rounded-xl transition-colors">
                Télécharger le PDF signé
              </button>
            ) : (
              <button onClick={handlePrint}
                className="flex items-center gap-2 border border-gray-300 text-gray-600 hover:bg-gray-50 text-sm font-semibold px-5 py-2.5 rounded-xl transition-colors">
                🖨️ Imprimer / PDF
              </button>
            )}
          </div>
        )}

        {/* PREP08 — Refuser */}
        {!isFinal && (
          <div className="flex justify-center mt-4">
            <button onClick={() => setRefuseModal(true)}
              className="text-xs text-red-400 hover:text-red-600 underline underline-offset-2">
              ❌ Refuser ce contrat
            </button>
          </div>
        )}

        <p className="text-center text-xs text-gray-400 mt-4">
          Ce document est accessible uniquement via ce lien privé.
          {isSigned ? ' Imprimez-le ou téléchargez-le pour le conserver.' : ' Conservez-le en lieu sûr ou imprimez-le une fois signé.'}
        </p>
      </div>

      {/* Modal refus */}
      {refuseModal && (
        <div className="fixed inset-0 z-[200] flex items-center justify-center bg-black/50 px-4"
          onClick={e => { if (e.target === e.currentTarget) setRefuseModal(false); }}>
          <div className="bg-white rounded-2xl p-6 w-full max-w-sm shadow-xl space-y-4">
            <h3 className="font-bold text-[#1F2A2E] text-base font-galey">❌ Refuser ce contrat</h3>
            <p className="text-sm text-gray-500">Indiquez optionnellement la raison du refus. {signerLabels.vendeurNoun} en sera informé(e).</p>
            <textarea
              value={refuseReason}
              onChange={e => setRefuseReason(e.target.value)}
              placeholder="Motif du refus (facultatif)…"
              rows={3}
              className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:border-red-400 resize-none"
            />
            <div className="flex gap-2">
              <button onClick={() => setRefuseModal(false)} disabled={refusing}
                className="flex-1 border border-gray-200 text-gray-600 text-sm font-medium py-2.5 rounded-xl hover:bg-gray-50 disabled:opacity-40">
                Annuler
              </button>
              <button onClick={refuser} disabled={refusing}
                className="flex-1 bg-red-500 hover:bg-red-600 text-white text-sm font-semibold py-2.5 rounded-xl transition-colors disabled:opacity-60">
                {refusing ? '…' : 'Confirmer le refus'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

// ── Composant zone de signature ──────────────────────────────────────────────
function SignatureZone({
  label, sublabel, canvasRef, handlers, isSigned, saving, onSign, onClear, signedAt, disabled, reservedFor,
}: {
  label: string;
  sublabel?: string;
  canvasRef: React.RefObject<HTMLCanvasElement | null>;
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  handlers: any;
  isSigned: boolean;
  saving: boolean;
  onSign: () => void;
  onClear: () => void;
  signedAt?: string;
  disabled?: boolean;
  reservedFor?: string;
}) {
  return (
    <div className={`border-2 rounded-xl p-4 ${isSigned ? 'border-green-400 bg-green-50' : disabled ? 'border-gray-200 bg-gray-100 opacity-60' : 'border-gray-200 bg-gray-50'}`}>
      <p className="text-sm font-semibold text-[#1F2A2E] mb-0.5">{label}</p>
      {sublabel && <p className="text-xs text-gray-400 mb-2">{sublabel}</p>}
      <canvas
        ref={canvasRef}
        width={400}
        height={120}
        className={`w-full rounded-lg border border-gray-200 bg-white touch-none ${(disabled || isSigned) ? 'cursor-not-allowed' : 'cursor-crosshair'}`}
        style={{ height: 100 }}
        {...((disabled || isSigned) ? {} : handlers)}
      />
      {disabled && !isSigned && (
        <p className="text-xs text-gray-400 mt-2 text-center italic">Réservé{reservedFor ? ` ${reservedFor}` : ' à l\'acquéreur'}</p>
      )}
      {!disabled && (
        <div className="flex gap-2 mt-3">
          <button onClick={onClear} disabled={isSigned || disabled}
            className="flex-1 text-xs py-2 rounded-lg border border-gray-300 text-gray-500 hover:border-gray-400 disabled:opacity-40">
            Effacer
          </button>
          <button onClick={onSign} disabled={isSigned || saving || disabled}
            className={`flex-1 text-xs py-2 rounded-lg font-semibold transition-colors ${
              isSigned
                ? 'bg-green-500 text-white cursor-default'
                : 'bg-[#0C5C6C] text-white hover:bg-[#0a4f5e]'
            } disabled:opacity-60`}>
            {saving ? '…' : isSigned ? '✓ Signé' : 'Signer'}
          </button>
        </div>
      )}
      {isSigned && signedAt && (
        <p className="text-xs text-green-600 mt-2 text-center">
          Signé le {new Date(signedAt).toLocaleDateString('fr-FR', { dateStyle: 'medium' })}
        </p>
      )}
    </div>
  );
}
