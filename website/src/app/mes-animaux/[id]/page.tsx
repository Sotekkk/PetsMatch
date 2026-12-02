'use client';

import { animauxProfil } from '@/lib/animaux-profil';
import { annulerPortee, apercuAnnulationPortee } from '@/lib/annuler-portee';
import { profilPourAnimal } from '@/lib/cloisonnement-profils';
import { poserRappelAgenda } from '@/lib/rappel-agenda';
import { soinRemplace } from '@/lib/soin-remplace';
import { bornesNaissanceAnimal, erreurNaissanceAnimal } from '@/lib/ages-plausibles';
import { erreurPoids, poidsKg } from '@/lib/poids';
import FormTraitementEtapes, { lignesEtapes, libelleEtape, type Etape } from '@/components/animaux/EtapesTraitement';
import { progression, libelleDuree, majValidation } from '@/lib/exercices-progression';
import { RecuperationModal, verifierPuce, type VerifPuce } from '@/components/animaux/RecuperationAnimal';
import { SterilisationCedee } from '@/components/animaux/SterilisationCedee';
import { InviterAcquereurBouton } from '@/components/animaux/RecuperationAnimal';
import { resoudreEmployeur } from '@/lib/employeur-contexte';
import { miseBasDeReference } from '@/lib/chaleurs-etat';
import VermifugeOptions, { colonnesPrises, optionsVermifugeVides, type OptionsVermifuge } from '@/components/animaux/VermifugeOptions';
import { Suspense, useEffect, useState, useCallback, useRef } from 'react';
import { useParams, useRouter, useSearchParams } from 'next/navigation';
import Link from 'next/link';
import { supabase } from '@/lib/supabase';
import { ouvrirDocument } from '@/lib/document-prive';
import { ACCEPT_DOCUMENTS, FORMATS_DOCUMENTS } from '@/lib/alleger-envoi';
import { erreursDatesSante, lireHeures, PREMIERE_DATE_ACTE, derniereDateActe, dateValide, phraseChampsARemplir } from '@/lib/controle-dates';
import ChampDate from '@/components/ChampDate';
import { messageSuppressionSante, nomEntreeSante } from '@/lib/sante-libelles';
import TestsGenetiques from '@/components/animaux/TestsGenetiques';
import { especeHasGenetics } from '@/lib/genetics';
import PartageAnimalModal from '@/components/animaux/PartageAnimalModal';
import { useAuth } from '@/lib/auth-context';
import { RichText } from '@/lib/rich-text';
import { useActiveProfile } from '@/hooks/useActiveProfile';
import { loadBreeds } from '@/lib/breeds';
import HealthSection, { HealthPanel } from '@/components/animaux/HealthSection';
import { SANTE_COULEURS } from '@/lib/sante-couleurs';
import CessionModal, { type Reservation } from '@/components/animaux/CessionModal';
import ReservationModal from '@/components/animaux/ReservationModal';
import { destinationsApresSterilisation, estAPlacer, messageRefusDestination, type AnimalStatut, type Destination } from '@/lib/statut-animal';
import { uploadBlob, uploadDocument as uploadDocToStorage } from '@/lib/upload-media';
import { resolveAcquereurProfileId } from '@/lib/acquereur-profile';
import ImageCropModal from '@/components/ImageCropModal';
import AlimentationPlanTab from '@/components/alimentation/AlimentationPlanTab';
import { AnatomieOwnerSection } from '@/components/AnatomiePoints';
import { labelTypeSuivi, titreCompteRendu, categorieConsultation, CATEGORIES_CONSULTATION } from '@/lib/morpho';
import { labelTravail } from '@/lib/toilettage';
import { triggerAutoProtocoles } from '@/lib/planning-service';
import { PensionJournal } from '@/components/PensionJournal';
import { typesVaccinPour, categorieOptions, suggestFromCategorie } from '@/lib/vaccinTypes';
import { trouverUtilisateurParEmail } from '@/lib/user-lookup';
import { fetchContactAcquereur, type ContactAcquereur } from '@/lib/contact-acquereur';
import EditCessionModal from '@/components/animaux/EditCessionModal';

import LienDocument from '@/components/LienDocument';
import { pdfCompteRendu } from '@/lib/fin-consultation';
import ReproducteurSelect from '@/components/animaux/ReproducteurSelect';
import { chargerReproducteurs, chargerReproducteursExterieurs, parentPossible, raisonNonEligible, type Reproducteur } from '@/lib/reproducteurs';
import ImagePrivee, { VideoPrivee, PhotoJournal } from '@/components/ImagePrivee';
import { COLS_FORFAIT_SOUSCRIT, libelleCompteurs } from '@/lib/forfait-education';
import { cocherTacheExercice } from '@/lib/exercice-tache';
import { cibleRegistre, moiIntervenant } from '@/lib/registre-source';
// ─── Types ───────────────────────────────────────────────────────────────────

const CHAMPS_PARENTS = ['nom_pere', 'puce_pere', 'race_pere', 'nom_pedigree_pere', 'date_naissance_pere', 'nom_mere', 'puce_mere', 'race_mere', 'nom_pedigree_mere', 'date_naissance_mere'] as const;

interface Animal {
  id: string; nom?: string; nom_pedigree?: string; espece?: string; espece_autre?: string; race?: string; sexe?: string;
  date_naissance?: string; couleur?: string; couleur_yeux?: string; identification?: string;
  num_sire?: string; carte_immatriculation?: string; livret_signaletique?: string;
  sterilise?: boolean; description?: string; notes?: string; photo_url?: string;
  statut?: string; passeport_europeen?: string; type_poil?: string; taille?: string; poids?: string | number | null;
  pedigree?: boolean; pedigree_lof?: string; pedigree_numero?: string; club_registre?: string; pedigree_url?: string;
  nom_pere?: string; puce_pere?: string; race_pere?: string;
  nom_mere?: string; puce_mere?: string; race_mere?: string; date_naissance_mere?: string;
  nom_pedigree_pere?: string; nom_pedigree_mere?: string; date_naissance_pere?: string;
  importation_ref?: string;
  contacts_urgence?: { nom: string; tel: string }[];
  /** Personnes autorisées à déposer / récupérer (pension, pet-sitter) — migration_personnes_autorisees.sql. */
  personnes_autorisees?: { nom: string; tel: string; lien?: string }[];
  documents?: { nom: string; url: string; type: string; categorie?: string }[];
  date_entree?: string; provenance_qualite?: string; provenance_nom?: string;
  provenance_adresse?: string; date_sortie?: string; destinataire_qualite?: string;
  destinataire_nom?: string; destinataire_adresse?: string; cause_mort?: string;
  circonstances_deces?: string | null;
  uid_eleveur?: string | null; uid_proprietaire?: string | null; uid_acquereur?: string | null;
  cession_contrat_url?: string | null; cession_certificat_url?: string | null;
  cession_prix?: number | null; cession_notes?: string | null;
  intervalle_chaleurs_jours?: number | null;
  chaleurs_responsable_uid?: string | null;
  chaleurs_responsable_profile_id?: string | null;
  sterilisation_requise?: boolean | null;
  sterilisation_echeance?: string | null;
  sterilisation_validee?: boolean | null;
  sterilisation_eleveur_uid?: string | null;
  sterilisation_eleveur_profile_id?: string | null;
  droits_repro_payes?: boolean | null;
  droits_repro_montant?: number | null;
  droits_repro_payes_le?: string | null;
}

interface HealthRecord { id: string; [key: string]: unknown; }

// ─── Constantes ──────────────────────────────────────────────────────────────

const ESPECES = ['chien','chat','lapin','oiseau','nac','cheval','ovin','caprin','porcin','autre'];
const ESPECE_EMOJI: Record<string,string> = { chien:'', chat:'', cheval:'', lapin:'', oiseau:'', nac:'', ovin:'', caprin:'', porcin:'', autre:'' };
const TYPES_POIL = ['Court','Mi-long','Long','Frisé','Fil de soie', 'Ras', 'Polaire', 'Fluffy', 'Woolly'];
const PROV_QUALITES = ['naissance','eleveur','particulier','refuge','importation','autre'];
const DEST_QUALITES = ['eleveur','particulier','refuge','autre'];
const CAUSES_MORT = ['maladie','accident','naturelle','inconnue'];
const PROV_FR: Record<string,string> = { naissance:"Naissance dans l'élevage", eleveur:'Éleveur', particulier:'Particulier', refuge:'Refuge / Association', importation:'Importation', autre:'Autre' };
const DEST_FR: Record<string,string> = { eleveur:'Éleveur', particulier:'Particulier', refuge:'Refuge', autre:'Autre' };
const MORT_FR: Record<string,string> = { maladie:'Maladie', accident:'Accident', naturelle:'Mort naturelle', inconnue:'Inconnue' };
const STATUT_FR: Record<string,{label:string;color:string}> = { present:{label:'Présent',color:'text-green-700 bg-green-100'}, reserve:{label:'Réservé',color:'text-amber-700 bg-amber-100'}, sorti:{label:'Sorti',color:'text-blue-700 bg-blue-100'}, decede:{label:'Décédé',color:'text-red-600 bg-red-100'} };

const PEDIGREE_CONFIG: Record<string, { label: string; types: string[] }> = {
  // « Club de race (hors LOF) » : pedigree délivré par un club de race
  // (races non reconnues FCI, ex. Pomsky). « Non-LOF » = sans pedigree.
  chien:  { label: 'Pedigree', types: ['LOF', 'Club de race (hors LOF)', 'Non-LOF'] },
  chat:   { label: 'Pedigree', types: ['LOOF', 'Club de race (hors LOOF)', 'Non-LOOF'] },
  cheval: { label: 'Registre', types: ["Stud-book", "Registre d'élevage", 'Non-inscrit'] },
  lapin:  { label: 'Livre de race', types: ['Livre de race', 'Non-inscrit'] },
  oiseau: { label: 'Baguage', types: ['Bagué fermé', 'Bagué ouvert', 'Non-bagué'] },
  ovin:   { label: 'Livre généalogique', types: ['Livre généalogique', 'Non-inscrit'] },
  caprin: { label: 'Livre généalogique', types: ['Livre généalogique', 'Non-inscrit'] },
  porcin: { label: 'Livre généalogique LG', types: ['Livre généalogique LG', 'Non-inscrit'] },
  nac:    { label: "Registre d'élevage", types: ["Registre d'élevage", 'Non-inscrit'] },
};

/** Libellé affiché : « Non-LOF » / « Non-LOOF » = sans pedigree. */
const libellePedigree = (t: string) => (/^non-lo/i.test(t) ? 'Sans pedigree' : t);

const DOC_TYPES: { value: string; label: string; icon: string }[] = [
  { value: 'adn',         label: 'Test ADN',             icon: '🧬' },
  { value: 'sante_repro', label: 'Santé reproducteur',   icon: '🏥' },
  { value: 'filiation',   label: 'Filiation',            icon: '🔗' },
  { value: 'hanches',     label: 'Test hanches',         icon: '🦴' },
  { value: 'autre',       label: 'Autre',                icon: '📁' },
];

const GESTATION_DUREE: Record<string,number> = { chien:63, chat:65, cheval:340, ovin:150, caprin:150, porcin:114, lapin:31 };
const CONFIRMATION_INFO: Record<string,string> = {
  chien:  'Confirmation recommandée par écho vers J+21 à J+28',
  chat:   'Confirmation recommandée par écho vers J+21 à J+28',
  cheval: 'Premier contrôle écho vers J+14-16, puis confirmation vers J+42',
  lapin:  'Confirmation par palpation possible vers J+10-14',
  ovin:   'Confirmation par écho ou palpation vers J+40-70',
  caprin: 'Confirmation par écho ou palpation vers J+40-70',
  porcin: 'Retour en chaleur vers J+21 si gestation non confirmée',
};

const CHALEURS_INTERVAL: Record<string, number> = {
  chien: 182, chat: 21, lapin: 14, ovin: 17, caprin: 21, porcin: 21, cheval: 21,
};
const CHALEURS_INFO: Record<string, string> = {
  chien:  'Intervalle moyen : 6 mois',
  chat:   'Intervalle moyen : 21 jours (si non stérilisée)',
  cheval: 'Saisonnière printemps-été · cycle ~21j',
  ovin:   'Saisonnière automne-hiver · cycle ~17j',
  caprin: 'Saisonnière automne-hiver · cycle ~21j',
  porcin: 'Intervalle moyen : 21 jours',
  lapin:  'Réceptive quasi-permanente',
};

function nextHeatDate(
  chaleurs: HealthRecord[], espece: string, customInterval?: number | null,
  raceInterval?: number | null, lastMiseBas?: Date | null,
): Date | null {
  const interval = customInterval || raceInterval || CHALEURS_INTERVAL[espece];
  if (!interval) return null;
  let last: Date | null = null;
  if (chaleurs.length > 0) {
    const sorted = [...chaleurs].sort((a, b) =>
      new Date(String(b.date ?? 0)).getTime() - new Date(String(a.date ?? 0)).getTime()
    );
    const d = new Date(String(sorted[0].date ?? ''));
    if (!isNaN(d.getTime())) last = d;
  }
  const effectiveLast = (lastMiseBas && (!last || lastMiseBas.getTime() > last.getTime())) ? lastMiseBas : last;
  if (!effectiveLast) return null;
  return new Date(effectiveLast.getTime() + interval * 86400000);
}

function NextHeatBanner({ nextHeat, espece, race, raceInterval, animalOverride }: {
  nextHeat: Date; espece: string; race?: string | null; raceInterval?: number | null; animalOverride?: number | null;
}) {
  const now = new Date();
  const diff = Math.round((nextHeat.getTime() - now.getTime()) / 86400000);
  const info = animalOverride
    ? `Intervalle personnalisé (cet animal) : ${animalOverride} j`
    : raceInterval
      ? `Protocole ${race ?? ''} : ${raceInterval} j`
      : (CHALEURS_INFO[espece] ?? '');

  let bg: string, text: string, border: string, icon: string, label: string;
  if (diff < 0) {
    bg = 'bg-red-50'; text = 'text-red-700'; border = 'border-red-300'; icon = '⚠️';
    label = `Chaleurs probables (${-diff}j de retard)`;
  } else if (diff === 0) {
    bg = 'bg-red-50'; text = 'text-red-700'; border = 'border-red-300'; icon = '🔴';
    label = "Chaleurs attendues aujourd'hui !";
  } else if (diff === 1) {
    bg = 'bg-red-50'; text = 'text-red-700'; border = 'border-red-300'; icon = '🔴';
    label = 'Chaleurs attendues demain !';
  } else if (diff <= 7) {
    bg = 'bg-amber-50'; text = 'text-amber-700'; border = 'border-amber-300'; icon = '🟠';
    label = `Chaleurs prochaines dans ${diff} jours`;
  } else {
    bg = 'bg-green-50'; text = 'text-green-700'; border = 'border-green-300'; icon = '🌸';
    label = `Prochaines chaleurs : ${nextHeat.toLocaleDateString('fr-FR')}`;
  }

  return (
    <div className={`${bg} border ${border} rounded-xl p-3 flex items-start gap-2 mb-3`}>
      <span className="text-lg">{icon}</span>
      <div>
        <p className={`text-sm font-bold ${text}`} style={{ fontFamily: 'Galey,sans-serif' }}>{label}</p>
        {info && <p className={`text-xs ${text} opacity-80`}>{info}</p>}
      </div>
    </div>
  );
}

// Axe de graphe : compact, g sous 1 kg.
function fmtPoids(v: number): string {
  if (v < 1) return `${Math.round(v * 1000)}g`;
  if (v < 10) return v.toFixed(1);
  return v.toFixed(0);
}
// Libellé complet : grammes sous 1 kg (bébés de petites espèces), kg au-delà.
// Le stockage reste toujours en kg.
function poidsLabel(kg: number): string {
  if (kg < 1) return `${Math.round(kg * 1000)} g`;
  if (kg < 10) return `${kg.toFixed(2).replace(/0+$/, '').replace(/\.$/, '').replace('.', ',')} kg`;
  return `${kg.toFixed(1).replace('.', ',')} kg`;
}
function fmtDate(d?: string | null) {
  if (!d) return '';
  // JJ/MM/AAAA (année sur 4 chiffres : dates de rappel lisibles sans ambiguïté).
  try { return new Date(d).toLocaleDateString('fr-FR', { day:'2-digit', month:'2-digit', year:'numeric' }); } catch { return d; }
}
function age(dob?: string | null) {
  if (!dob) return '';
  const diff = Date.now() - new Date(dob).getTime();
  const days = Math.floor(diff / 86400000);
  if (days < 30) return `${days} j`;
  if (days < 365) return `${Math.floor(days/30)} mois`;
  const y = Math.floor(days/365); const m = Math.floor((days % 365)/30);
  return m > 0 ? `${y} an${y>1?'s':''} ${m} mois` : `${y} an${y>1?'s':''}`;
}

// ─── Champ texte générique ────────────────────────────────────────────────────

function Field({ label, value, onChange, type='text', rows, required, digitsOnly, min, max }:
  { label:string; value:string; onChange:(v:string)=>void; type?:string; rows?:number; required?:boolean; digitsOnly?:boolean; min?:string; max?:string }) {
  const cls = 'w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30';
  if (type === 'checkbox') {
    return (
      <label className="flex items-center gap-2 text-sm text-gray-700 cursor-pointer select-none">
        <input type="checkbox" checked={value === 'true'}
          onChange={e => onChange(e.target.checked ? 'true' : 'false')}
          className="w-4 h-4 rounded border-gray-300 text-[#0C5C6C] focus:ring-[#0C5C6C]/30" />
        {label}
      </label>
    );
  }
  return (
    <div>
      <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">
        {label}{required && <span className="text-red-400 ml-0.5">*</span>}
      </label>
      {rows ? (
        <textarea value={value} onChange={e=>onChange(e.target.value)} rows={rows} className={cls} />
      ) : (
        <input type={type} value={value} inputMode={digitsOnly ? 'numeric' : undefined} min={min} max={max}
          onChange={e=>onChange(digitsOnly ? e.target.value.replace(/\D/g, '') : e.target.value)}
          className={cls} />
      )}
    </div>
  );
}

/** Champ du carnet : date (JJ/MM/AAAA + calendrier) ou champ classique. */
function ChampOuDate(p: { label:string; value:string; onChange:(v:string)=>void; type?:string; required?:boolean; min?:string; max?:string }) {
  return p.type === 'date' ? <ChampDate label={p.label} value={p.value} onChange={p.onChange} required={p.required} min={p.min} max={p.max} /> : <Field {...p} />;
}

function SelectField({ label, value, onChange, options }:
  { label:string; value:string; onChange:(v:string)=>void; options:{value:string;label:string}[] }) {
  return (
    <div>
      <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">{label}</label>
      <select value={value} onChange={e=>onChange(e.target.value)}
        className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30 bg-white">
        {options.map(o => <option key={o.value} value={o.value}>{o.label}</option>)}
      </select>
    </div>
  );
}

// Heures de rappel d'un traitement : choisies à l'horloge (format HH:MM
// imposé), stockées « 08:00, 20:00 » comme avant (relu par lireHeures).
function ChampHeures({ label, value, onChange }: { label: string; value: string; onChange: (v: string) => void }) {
  const [heure, setHeure] = useState('08:00');
  const heures = lireHeures(value).heures;
  const maj = (liste: string[]) => onChange([...new Set(liste)].sort().join(', '));
  return (
    <div>
      <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">{label}</label>
      <div className="flex gap-2">
        <input type="time" value={heure} onChange={e => setHeure(e.target.value)} step={300}
          className="border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30" />
        <button type="button" onClick={() => heure && maj([...heures, heure])}
          className="px-3 py-2 rounded-xl border border-[#0C5C6C] text-[#0C5C6C] text-sm font-semibold hover:bg-[#E6F4F7]">Ajouter</button>
      </div>
      {heures.length > 0 && (
        <div className="flex flex-wrap gap-1.5 mt-2">
          {heures.map(h => (
            <span key={h} className="inline-flex items-center gap-1 text-xs font-semibold text-[#0C5C6C] bg-[#0C5C6C]/10 rounded-full pl-2.5 pr-1 py-1">
              {h}
              <button type="button" onClick={() => maj(heures.filter(x => x !== h))} aria-label={`Retirer ${h}`}
                className="w-4 h-4 rounded-full hover:bg-[#0C5C6C]/20 leading-none">×</button>
            </span>
          ))}
        </div>
      )}
    </div>
  );
}

// Prises d'un traitement : heure + quantité (« 08:00 · 1 cp », « 20:00 · ½ cp »).
// Écrit rappel_heures (« 08:00, 20:00 ») et rappel_quantites (« 1 cp|1/2 cp »,
// même ordre) dans le formulaire. Miroir appli : PrisesTraitementEditor.
function ChampPrises({ label, heures: heuresTexte, quantites: quantitesTexte, onChange }: {
  label: string; heures: string; quantites: string; onChange: (heures: string, quantites: string) => void;
}) {
  const [heure, setHeure] = useState('08:00');
  const [quantite, setQuantite] = useState('');
  const heures = lireHeures(heuresTexte).heures;
  const quantites = quantitesTexte ? quantitesTexte.split('|') : [];
  const prises = heures.map((h, i) => ({ h, q: (quantites[i] ?? '').trim() }));
  const maj = (liste: { h: string; q: string }[]) => {
    const triees = [...new Map(liste.map(p => [p.h, p])).values()].sort((a, b) => a.h.localeCompare(b.h));
    onChange(triees.map(p => p.h).join(', '), triees.some(p => p.q) ? triees.map(p => p.q).join('|') : '');
  };
  return (
    <div>
      <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">{label}</label>
      <div className="flex gap-2 flex-wrap">
        <input type="time" value={heure} onChange={e => setHeure(e.target.value)} step={300}
          className="border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30" />
        <input value={quantite} onChange={e => setQuantite(e.target.value)} placeholder="Quantité (ex. 1 cp, 1/2 cp, 5 ml)"
          className="flex-1 min-w-[140px] border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30" />
        <button type="button" onClick={() => { if (heure) { maj([...prises, { h: heure, q: quantite.trim() }]); setQuantite(''); } }}
          className="px-3 py-2 rounded-xl border border-[#0C5C6C] text-[#0C5C6C] text-sm font-semibold hover:bg-[#E6F4F7]">Ajouter</button>
      </div>
      {prises.length > 0 && (
        <div className="flex flex-wrap gap-1.5 mt-2">
          {prises.map(p => (
            <span key={p.h} className="inline-flex items-center gap-1 text-xs font-semibold text-[#0C5C6C] bg-[#0C5C6C]/10 rounded-full pl-2.5 pr-1 py-1">
              {p.h}{p.q ? ` · ${p.q}` : ''}
              <button type="button" onClick={() => maj(prises.filter(x => x.h !== p.h))} aria-label={`Retirer ${p.h}`}
                className="w-4 h-4 rounded-full hover:bg-[#0C5C6C]/20 leading-none">×</button>
            </span>
          ))}
        </div>
      )}
      <p className="text-[11px] text-gray-400 mt-1">Une prise par heure, avec sa quantité si elle change (1 cp le matin, ½ cp le soir…).</p>
    </div>
  );
}

/** Formulaire de l'étape suivante : même produit et mêmes prises, à partir du
 *  lendemain de la fin de l'étape précédente. */
function initialEtape(r: HealthRecord): { nom: string; type: string; description_maladie: string; date: string; etape: Etape; rappels: boolean } {
  const debut = String(r.date ?? '').slice(0, 10);
  let fin = String(r.date_fin ?? '').slice(0, 10);
  const duree = Number(r.rappel_duree_jours) || 0;
  if (!fin && debut && duree) {
    const d = new Date(`${debut}T12:00:00`); d.setDate(d.getDate() + duree - 1); fin = d.toISOString().slice(0, 10);
  }
  let suivant = '';
  if (fin) { const d = new Date(`${fin}T12:00:00`); d.setDate(d.getDate() + 1); suivant = d.toISOString().slice(0, 10); }
  const heures = Array.isArray(r.rappel_heures) ? (r.rappel_heures as string[]) : [];
  const q = Array.isArray(r.rappel_quantites) ? (r.rappel_quantites as string[]) : [];
  return {
    nom: String(r.nom ?? ''), type: String(r.type ?? ''), description_maladie: String(r.description_maladie ?? ''),
    date: suivant, rappels: r.rappel_actif === true,
    etape: { duree: 3, frequence: Number(r.rappel_frequence_jours) || 1, prises: heures.map((h, k) => ({ h, q: q[k] ?? '' })) },
  };
}

/** Modification d'un vermifuge : mêmes champs et mêmes options de prise qu'à la création. */
function EditionVermifuge({ record, champs, saving, onCancel, onSave }: {
  record: HealthRecord; champs: { key: string; label: string; type?: string; required?: boolean; options?: { value: string; label: string }[] }[];
  saving: boolean; onCancel: () => void; onSave: (d: Record<string, string>, o: OptionsVermifuge) => Promise<void>;
}) {
  const [opts, setOpts] = useState<OptionsVermifuge>({
    dureeJours: Number(record.duree_jours) || Number(record.rappel_duree_jours) || 1,
    rappel: record.rappel_actif === true,
    heures: Array.isArray(record.rappel_heures) ? (record.rappel_heures as string[]) : [],
    autres: [],
  });
  const initial: Record<string, string> = {};
  champs.forEach(f => { initial[f.key] = f.type === 'date' ? String(record[f.key] ?? '').slice(0, 10) : String(record[f.key] ?? ''); });
  return (
    <AddHealthForm saving={saving} onCancel={onCancel} initial={initial} fields={champs}
      extra={<VermifugeOptions animalId={String(record.animal_id ?? '')} value={opts} onChange={setOpts} groupe={false} />}
      onSave={d => onSave(d, opts)} />
  );
}

/** Formulaire de modification d'un traitement : toutes ses étapes. */
function initialGroupe(phases: HealthRecord[]): { nom: string; type: string; description_maladie: string; date: string; etapes: Etape[]; rappels: boolean; notes: string; posologie: string } {
  const p0 = phases[0];
  const jours = (r: HealthRecord) => {
    const d = String(r.date ?? '').slice(0, 10), f = String(r.date_fin ?? '').slice(0, 10);
    if (d && f) return Math.max(1, Math.round((new Date(`${f}T12:00:00`).getTime() - new Date(`${d}T12:00:00`).getTime()) / 86400000) + 1);
    return Number(r.rappel_duree_jours) || 7;
  };
  return {
    nom: String(p0.nom ?? ''), type: String(p0.type ?? ''), description_maladie: String(p0.description_maladie ?? ''),
    date: String(p0.date ?? '').slice(0, 10), rappels: phases.some(r => r.rappel_actif === true),
    notes: String(p0.notes ?? '').replace(/^Phase \d+\/\d+( — )?/, '').trim(),
    posologie: phases.length === 1 ? String(p0.posologie ?? '') : '',
    etapes: phases.map(r => {
      const heures = Array.isArray(r.rappel_heures) ? (r.rappel_heures as string[]) : [];
      const q = Array.isArray(r.rappel_quantites) ? (r.rappel_quantites as string[]) : [];
      return { duree: jours(r), frequence: Number(r.rappel_frequence_jours) || 1, prises: heures.map((h, k) => ({ h, q: q[k] ?? '' })) };
    }),
  };
}

/** « 08:00 (1 cp), 20:00 (1/2 cp) » — ou les heures seules. */
function prisesTexte(r: HealthRecord): string {
  const heures = Array.isArray(r.rappel_heures) ? (r.rappel_heures as string[]).filter(Boolean) : [];
  const q = Array.isArray(r.rappel_quantites) ? (r.rappel_quantites as string[]) : [];
  return heures.map((h, i) => (q[i] ? `${h} (${q[i]})` : h)).join(', ');
}

// ─── Section santé générique ──────────────────────────────────────────────────
// Types de vaccins par espèce : voir @/lib/vaccinTypes (partagé avec
// association/animaux/[id]/page.tsx pour ne jamais diverger entre profils).

// Résumé d'un traitement / d'une phase : posologie, période, fréquence, heures.
function resumeTraitement(r: HealthRecord): string[] {
  const jour = (v: unknown) => (v ? fmtDate(String(v).slice(0, 10)) : '');
  const debut = jour(r.date), fin = jour(r.date_fin);
  const freq = Number(r.rappel_frequence_jours) || 0;
  const heures = Array.isArray(r.rappel_heures) ? (r.rappel_heures as string[]).filter(Boolean) : [];
  const lignes: string[] = [];
  if (r.posologie) lignes.push(String(r.posologie));
  lignes.push(debut && fin ? `Du ${debut} au ${fin}` : debut ? `Depuis le ${debut}` : '');
  if (r.rappel_actif === true) {
    const rythme = freq > 1 ? `Tous les ${freq} jours` : 'Tous les jours';
    lignes.push(`${rythme}${heures.length ? ` à ${prisesTexte(r)}` : ''}${r.rappel_duree_jours ? ` · ${r.rappel_duree_jours} jours` : ''}`);
  }
  return lignes.filter(Boolean);
}

// Phases d'une même prescription (« Phase 1/3 » dans les notes, même produit
// et même prescripteur) : affichées ensemble, dans l'ordre des dates.
function grouperTraitements(rows: HealthRecord[]): { cle: string; phases: HealthRecord[] }[] {
  const groupes: { cle: string; phases: HealthRecord[] }[] = [];
  const index = new Map<string, { cle: string; phases: HealthRecord[] }>();
  for (const r of rows) {
    const enPhases = /^Phase \d+\/\d+/.test(String(r.notes ?? ''));
    const cle = r.groupe_id ? `g:${String(r.groupe_id)}`
      : enPhases ? `${r.nom}|${r.vet_id ?? r.source ?? ''}|${String(r.created_at ?? '').slice(0, 16)}` : String(r.id);
    let g = index.get(cle);
    if (!g) { g = { cle, phases: [] }; index.set(cle, g); groupes.push(g); }
    g.phases.push(r);
  }
  for (const g of groupes) g.phases.sort((a, b) => String(a.date ?? '').localeCompare(String(b.date ?? '')));
  return groupes;
}

// Champs d'un traitement — ajout, modification et affichage (rappel visible).
const CHAMPS_TRAITEMENT = [
  { key: 'nom', label: 'Nom', required: true }, { key: 'type', label: 'Type' },
  { key: 'description_maladie', label: 'Description de la maladie' }, { key: 'posologie', label: 'Posologie' },
  { key: 'date', label: 'Date de début', type: 'date', required: true }, { key: 'date_fin', label: 'Date de fin', type: 'date' },
  { key: 'rappel_actif', label: 'Rappels récurrents', type: 'checkbox' },
  { key: 'rappel_frequence_jours', label: 'Répéter tous les X jours', type: 'number' },
  { key: 'rappel_duree_jours', label: 'Durée du traitement (jours)', type: 'number' },
  { key: 'rappel_heures', label: 'Prises (heure et quantité)', type: 'prises' },
  { key: 'notes', label: 'Commentaires (ex : tolérance au traitement)' },
];

/** Modification d'une ligne sans rappel : calculé dès l'ouverture d'après la date et
 *  la fréquence affichées (1 mois par défaut), toujours modifiable. */
function avecRappelCalcule(initial: Record<string, string> | undefined, fields: { key: string; type?: string }[]): Record<string, string> {
  const f = initial ?? {};
  const jour = (f.date ?? '').slice(0, 10);
  if (!fields.some(c => c.type === 'frequence') || f.date_rappel || !dateValide(jour)) return f;
  const m = /^(\d+)\s*(jour|semaine|mois)/i.exec(f.frequence ?? '');
  const n = m ? parseInt(m[1], 10) : 1;
  if (!(n > 0)) return f;
  const unite = (m?.[2] ?? 'mois').toLowerCase();
  const d = new Date(`${jour}T12:00:00`);
  d.setDate(d.getDate() + (unite === 'jour' ? n : unite === 'semaine' ? n * 7 : n * 30));
  return { ...f, date_rappel: d.toISOString().slice(0, 10), frequence: f.frequence || '1 mois' };
}

function AddHealthForm({ fields, onSave, onCancel, saving, initial, espece, existingCategories, extra }:
  { /** passee : date qui ne peut pas être dans le futur (ex. allergie constatée). */
    fields: { key:string; label:string; type?:string; required?:boolean; passee?:boolean; options?:{value:string;label:string}[] }[];
    onSave:(data:Record<string,string>)=>Promise<void>;
    onCancel:()=>void; saving:boolean; initial?: Record<string,string>; espece?: string; existingCategories?: string[];
    /** Contenu ajouté avant les boutons (ex. options du vermifuge). */
    extra?: React.ReactNode }) {
  const [form, setForm] = useState<Record<string,string>>(() => avecRappelCalcule(initial, fields));
  // Erreurs du dernier « Enregistrer », rattachées à leur champ : un message
  // disparaît dès que ce champ est modifié (et revient au prochain essai).
  const [erreurs, setErreurs] = useState<{ cle: string; msg: string }[]>([]);
  const [saisieEnvoyee, setSaisieEnvoyee] = useState<Record<string, string>>({});
  // Champs obligatoires vides au dernier essai : une seule phrase (« Date et
  // motif sont à remplir. »), qui se réduit au fur et à mesure qu'on les remplit.
  const [manquants, setManquants] = useState<string[]>([]);
  const encoreVides = fields.filter(f => manquants.includes(f.key) && !(form[f.key] ?? '').trim()).map(f => f.label);
  const erreursVisibles = [
    ...(encoreVides.length ? [phraseChampsARemplir(encoreVides)] : []),
    ...erreurs.filter(e => !e.cle || (form[e.cle] ?? '') === (saisieEnvoyee[e.cle] ?? '')).map(e => e.msg),
  ];
  function enregistrer() {
    const avecStatut = fields.some(f => f.key === 'statut') ? { ...form, statut: form.statut || 'prevu' } : form;
    const e = erreursDatesSante(avecStatut, fields.filter(f => f.type === 'date'));
    const aujourdhui = new Date().toLocaleDateString('sv-SE'); // AAAA-MM-JJ local
    fields.filter(f => f.passee && dateValide(form[f.key] ?? '') && form[f.key] > aujourdhui)
      .forEach(f => e.push(`${f.label} : ne peut pas être dans le futur.`));
    // Champs obligatoires (produit, vaccin, motif…) : avant, on pouvait enregistrer vide.
    const vides = fields.filter(f => (f.required || (f.type === 'date' && f.key === 'date')) && !(form[f.key] ?? '').trim()).map(f => f.key);
    const requis: { cle: string; msg: string }[] = [];
    const cleDe = (msg: string) => fields.find(f => msg.startsWith(`${f.label} :`))?.key
      ?? (msg.startsWith('Date de rappel') ? 'date_rappel' : msg.startsWith('Date de validité') ? 'date_validite_debut'
        : msg.startsWith('Date de fin') ? 'date_fin' : msg.startsWith('Date') ? 'date' : msg.includes('heure') ? 'rappel_heures' : '');
    // Traitement : une prise « tous les 100 jours » ne tient pas dans 17 jours.
    const freq = parseInt(form.rappel_frequence_jours ?? '', 10), duree = parseInt(form.rappel_duree_jours ?? '', 10);
    if (form.rappel_actif === 'true' && freq > 0 && duree > 0 && freq > duree) {
      requis.push({ cle: 'rappel_frequence_jours', msg: `Une prise tous les ${freq} jours ne tient pas dans ${duree} jours de traitement — le rythme doit être inférieur ou égal à la durée.` });
    }
    const toutes = [...requis, ...e.filter(msg => !msg.endsWith(': obligatoire.')).map(msg => ({ cle: cleDe(msg), msg }))];
    setErreurs(toutes);
    setManquants(vides);
    setSaisieEnvoyee(form);
    if (!toutes.length && !vides.length) void onSave(form);
  }
  const hasRappelField = fields.some(f => f.key === 'date_rappel');
  // Date en cours de saisie (vidée, incomplète) : pas de calcul — new Date('')
  // faisait planter la page (« page couldn't load »).
  const plusJours = (d0: string | undefined, jours: number) => {
    if (!d0 || !dateValide(d0)) return '';
    const d = new Date(`${d0}T12:00:00`); d.setDate(d.getDate() + jours);
    return d.toISOString().slice(0, 10);
  };
  const hasValiditeField = fields.some(f => f.key === 'date_validite_debut');
  // Fréquence (ex: antiparasitaires) : valeur + unité au lieu d'un texte
  // libre, pour calculer automatiquement la date de rappel. Best-effort pour
  // relire une fréquence texte existante en édition (ex: "1 mois").
  const parsedFreq = /^(\d+)\s*(jour|semaine|mois)/i.exec(initial?.frequence ?? '');
  const [freqValeur, setFreqValeur] = useState(parsedFreq?.[1] ?? '1');
  const [freqUnite, setFreqUnite] = useState<'jour'|'semaine'|'mois'>(
    (parsedFreq?.[2]?.toLowerCase() as 'jour'|'semaine'|'mois') ?? 'mois');
  function applyFrequence(valeur: string, unite: 'jour'|'semaine'|'mois', dateStr?: string) {
    const n = parseInt(valeur, 10);
    setForm(p => {
      if (!(n > 0)) return p;
      const next = {...p};
      const uniteLabel = unite === 'jour' ? `jour${n>1?'s':''}` : unite === 'semaine' ? `semaine${n>1?'s':''}` : 'mois';
      next.frequence = `${n} ${uniteLabel}`;
      const d0 = dateStr ?? p.date;
      const rappel = plusJours(d0, unite === 'jour' ? n : unite === 'semaine' ? n*7 : n*30);
      if (rappel) next.date_rappel = rappel;
      return next;
    });
  }
  return (
    <div className="space-y-3">
      {fields.map(f => f.type === 'frequence' ? (
        <div key={f.key}>
          <label className="block text-xs font-semibold text-gray-500 mb-1">{f.label}</label>
          <div className="flex gap-2">
            <input type="number" min={1} value={freqValeur}
              onChange={e => { setFreqValeur(e.target.value); applyFrequence(e.target.value, freqUnite); }}
              className="w-20 border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30" />
            <select value={freqUnite}
              onChange={e => { const u = e.target.value as 'jour'|'semaine'|'mois'; setFreqUnite(u); applyFrequence(freqValeur, u); }}
              className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30">
              <option value="jour">Jour(s)</option>
              <option value="semaine">Semaine(s)</option>
              <option value="mois">Mois</option>
            </select>
          </div>
        </div>
      ) : f.key === 'date_rappel' && fields.some(ff => ff.type === 'frequence') ? (
        // Rappel calculé à partir de la date et de la fréquence, corrigeable à la main.
        <ChampDate key={f.key} label={f.label} value={form.date_rappel ?? ''}
          min={form.date && dateValide(form.date) ? form.date : PREMIERE_DATE_ACTE}
          aide="Calculée d'après la date et la fréquence, modifiable."
          onChange={v => setForm(p => ({ ...p, date_rappel: v }))} />
      ) : f.type === 'heures' ? (
        <ChampHeures key={f.key} label={f.label} value={form[f.key] ?? ''}
          onChange={v => setForm(p => ({ ...p, [f.key]: v }))} />
      ) : f.type === 'prises' ? (
        <ChampPrises key={f.key} label={f.label} heures={form[f.key] ?? ''} quantites={form.rappel_quantites ?? ''}
          onChange={(h, q) => setForm(p => ({ ...p, [f.key]: h, rappel_quantites: q }))} />
      ) : f.type === 'select' ? (
        <SelectField key={f.key} label={f.label} value={form[f.key]??''} options={f.options ?? []}
          onChange={v => setForm(p=>{
            const next = {...p,[f.key]:v};
            // Sélectionner un type pré-remplit le nom du vaccin s'il est
            // encore vide, et déclenche la suggestion des dates.
            if (f.key === 'categorie') {
              if (!next.vaccin) next.vaccin = v;
              if ((hasRappelField || hasValiditeField) && next.date) {
                const dejaVaccine = (existingCategories ?? []).includes(v);
                const sug = suggestFromCategorie(espece, v, next.date, dejaVaccine);
                if (sug) { next.date_rappel = sug.rappel; next.date_validite_debut = sug.validite; }
              }
            }
            return next;
          })} />
      ) : (
        // Dates : saisie JJ/MM/AAAA ou calendrier (bornes contrôlées à l'enregistrement).
        <ChampOuDate key={f.key} label={f.label} value={form[f.key]??''} required={f.required || (f.type === 'date' && f.key === 'date')}
          min={f.type === 'date' ? (f.key !== 'date' && form.date && dateValide(form.date) ? form.date : PREMIERE_DATE_ACTE) : undefined}
          max={f.type === 'date' && f.passee ? new Date().toLocaleDateString('sv-SE') : f.type === 'date' && f.key === 'date' ? derniereDateActe() : undefined}
          type={f.type??'text'} onChange={v => setForm(p=>{
            const next = {...p,[f.key]:v};
            // Date d'injection changée (y compris une correction après un
            // premier choix) : on recalcule toujours les deux dates tant
            // qu'un type est sélectionné, pour éviter qu'une suggestion
            // figée sur une date precedente ne reste affichee par erreur.
            if (f.key === 'date' && p.categorie && (hasRappelField || hasValiditeField)) {
              const dejaVaccine = (existingCategories ?? []).includes(p.categorie);
              const sug = suggestFromCategorie(espece, p.categorie, v, dejaVaccine);
              if (sug) { next.date_rappel = sug.rappel; next.date_validite_debut = sug.validite; }
            }
            // Date changée alors qu'une fréquence est déjà saisie (ex:
            // antiparasitaires) : recalcule le rappel sur la nouvelle date.
            if (f.key === 'date' && fields.some(ff => ff.type === 'frequence')) {
              const n = parseInt(freqValeur, 10);
              const rappel = n > 0 ? plusJours(v, freqUnite === 'jour' ? n : freqUnite === 'semaine' ? n*7 : n*30) : '';
              if (rappel) next.date_rappel = rappel;
            }
            return next;
          })} />
      ))}
      {extra}
      {erreursVisibles.length > 0 && (
        <ul className="text-xs text-red-600 bg-red-50 rounded-xl px-3 py-2 space-y-0.5">
          {erreursVisibles.map(e => <li key={e}>{e}</li>)}
        </ul>
      )}
      <div className="flex gap-2 pt-1">
        <button onClick={onCancel} className="flex-1 py-2 rounded-xl border border-gray-200 text-sm text-gray-600 hover:bg-gray-50">Annuler</button>
        <button onClick={enregistrer} disabled={saving}
          className="flex-1 py-2 rounded-xl bg-[#0C5C6C] text-white text-sm font-semibold hover:bg-[#094F5D] disabled:opacity-50">
          {saving ? '…' : 'Enregistrer'}
        </button>
      </div>
    </div>
  );
}

function HealthRecord({ fields, record, onDelete, onSave, saving, canWrite, espece, existingCategories, onRappel, resume, titre, onEtape, champsEdition, formulaireEdition }:
  { fields:{key:string;label:string;type?:string;required?:boolean;passee?:boolean;options?:{value:string;label:string}[]}[]; record:HealthRecord; onDelete:()=>void;
    onSave?:(data:Record<string,string>)=>Promise<void>; saving?:boolean; canWrite?:boolean; espece?: string; existingCategories?: string[];
    onRappel?:()=>void;
    /** Lignes de résumé affichées sous le titre, repliées (ex. traitement). */
    resume?: string[];
    /** Titre affiché à la place du premier champ (ex. « Étape 2 »). */
    titre?: string;
    /** Traitement : ajouter l'étape suivante d'une posologie progressive. */
    onEtape?: () => void;
    /** Champs du formulaire de modification (= ceux de la création) ; à défaut [fields]. */
    champsEdition?: {key:string;label:string;type?:string;required?:boolean;passee?:boolean;options?:{value:string;label:string}[]}[];
    /** Formulaire de modification sur mesure (mêmes éléments qu'à la création). */
    formulaireEdition?: (fermer: () => void) => React.ReactNode }) {
  const [open, setOpen] = useState(false);
  const [editing, setEditing] = useState(false);
  const mainField = fields[0];
  // Un acte saisi par un vétérinaire est certifié : le propriétaire ne peut
  // pas le supprimer ni le modifier, seul le vétérinaire qui l'a rédigé le
  // peut (depuis son propre espace pro).
  const isVetEntry = record.source === 'veterinaire';

  if (editing && formulaireEdition) {
    return <div className="px-4 py-3">{formulaireEdition(() => setEditing(false))}</div>;
  }
  if (editing && onSave) {
    const champs = champsEdition ?? fields;
    const initial: Record<string,string> = {};
    // Dates enregistrées par l'appli avec l'heure (…T00:00:00) : jour seul pour le champ date.
    champs.forEach(f => { initial[f.key] = f.type === 'date' ? String(record[f.key] ?? '').slice(0, 10) : String(record[f.key] ?? ''); });
    if (fields.some(f => f.type === 'prises') && Array.isArray(record.rappel_quantites)) {
      initial.rappel_quantites = (record.rappel_quantites as string[]).join('|');
    }
    return (
      <div className="px-4 py-3">
        <AddHealthForm saving={!!saving} onCancel={()=>setEditing(false)}
          onSave={async d => { await onSave(d); setEditing(false); }}
          initial={initial} fields={champs} espece={espece} existingCategories={existingCategories} />
      </div>
    );
  }

  return (
    <div className="px-4 py-3">
      <div className="flex items-center gap-2 cursor-pointer" onClick={() => setOpen(!open)}>
        <div className="flex-1">
          <p className="text-sm font-medium text-[#1F2A2E] flex items-center gap-1.5">
            {titre ?? String(record[mainField.key] ?? '—')}
            {isVetEntry && <span title="Certifié par un vétérinaire" className="text-xs">🔒</span>}
          </p>
          {resume?.length ? resume.map((l, i) => (
            <p key={i} className={`text-xs ${i === 0 ? 'text-gray-600' : 'text-gray-400'}`}>{l}</p>
          )) : (() => {
            const dateField = fields.find(f => f.type === 'date');
            return dateField && record[dateField.key]
              ? <p className="text-xs text-gray-400">{fmtDate(record[dateField.key] as string)}</p>
              : null;
          })()}
        </div>
        <svg className={`w-4 h-4 text-gray-400 transition-transform ${open?'rotate-180':''}`} fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M19 9l-7 7-7-7"/>
        </svg>
      </div>
      {open && (
        <div className="mt-2 space-y-1">
          {fields.map(f => record[f.key] ? (
            <div key={f.key} className="flex gap-2 text-xs">
              <span className="text-gray-400 w-24 flex-shrink-0">{f.label}</span>
              <span className="text-gray-700">{f.type === 'date' ? fmtDate(record[f.key] as string)
                : f.type === 'checkbox' ? 'Oui'
                : f.type === 'select' ? (f.options?.find(o => o.value === record[f.key])?.label ?? String(record[f.key]))
                : f.type === 'heures' && Array.isArray(record[f.key]) ? (record[f.key] as string[]).join(', ')
                : f.type === 'prises' ? prisesTexte(record)
                : String(record[f.key])}</span>
            </div>
          ) : null)}
          {isVetEntry && (
            <p className="mt-2 text-xs text-gray-400">
              🔒 Certifié{record.veterinaire ? ` par ${String(record.veterinaire)}` : ' par un vétérinaire'} — non modifiable
            </p>
          )}
          <div className="flex gap-3 mt-2">
            {canWrite && onRappel && (
              <button onClick={onRappel} className="text-xs text-[#0C5C6C] hover:text-[#094F5D] font-medium">+ Rappel</button>
            )}
            {canWrite && onEtape && !isVetEntry && (
              <button onClick={onEtape} className="text-xs text-[#0C5C6C] hover:text-[#094F5D] font-medium">+ Étape suivante</button>
            )}
            {!isVetEntry && canWrite && (onSave || formulaireEdition) && (
              <button onClick={()=>setEditing(true)} className="text-xs text-[#0C5C6C] hover:text-[#094F5D] font-medium">Modifier</button>
            )}
            {!isVetEntry && (
              <button onClick={onDelete} className="text-xs text-red-400 hover:text-red-600 font-medium">Supprimer</button>
            )}
          </div>
        </div>
      )}
    </div>
  );
}

// ─── Onglet Consultations vétérinaires (lecture seule) ───────────────────────

function ConsultationsVetTab({ crs, ordonnances, vetNames, autres = 0, crCible }:
  { crs: HealthRecord[]; ordonnances: HealthRecord[]; vetNames: Record<string,string>;
    /** Autres éléments affichés dans l'onglet (radios, séances) : pas de message « vide ». */
    autres?: number;
    /** Compte rendu de la notification : déplié et mis en avant. */
    crCible?: string | null }) {

  const isEmpty = crs.length === 0 && ordonnances.length === 0 && autres === 0;

  if (isEmpty) return (
    <div className="flex flex-col items-center justify-center py-20 px-8 text-center">
      <span className="text-6xl mb-4 opacity-20">🩺</span>
      <p className="font-semibold text-[#1F2A2E] text-base mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>
        Aucune consultation enregistrée
      </p>
      <p className="text-sm text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>
        Les comptes rendus et ordonnances rédigés par votre vétérinaire apparaîtront ici.
      </p>
    </div>
  );

  if (crs.length === 0 && ordonnances.length === 0) return null;
  return (
    <HealthPanel>
      {crs.length > 0 && (
        <HealthSection title="Comptes rendus" icon="📋" color="#0C5C6C" count={crs.length}>
          {crs.map(cr => <VetDocCard key={cr.id as string} record={cr} vetNames={vetNames} cible={!!crCible && cr.id === crCible} />)}
        </HealthSection>
      )}
      {ordonnances.length > 0 && (
        <HealthSection title="Ordonnances" icon="💊" color="#0C5C6C" count={ordonnances.length}>
          {ordonnances.map(o => <VetDocCard key={o.id as string} record={o} vetNames={vetNames} />)}
        </HealthSection>
      )}
    </HealthPanel>
  );
}

function VetDocCard({ record, vetNames, cible = false }:
  { record: HealthRecord; vetNames: Record<string,string>; cible?: boolean }) {
  const [open, setOpen] = useState(cible);
  const docUrl  = record.doc_url  as string | undefined;
  const date    = (record.date ?? record.date_emit ?? record.created_at) as string | undefined;
  const notes   = record.notes    as string | undefined;
  const contenu = record.contenu  as string | undefined;
  const proUid  = record.pro_uid  as string | undefined;
  const vetName = proUid ? (vetNames[proUid] ?? 'Vétérinaire') : 'Vétérinaire';
  // Compte rendu (pas une ordonnance) : PDF téléchargeable, si l'e-mail est perdu.
  const estCr = typeof record.contenu === 'string' && !record.date_emit;
  const [pdfEnCours, setPdfEnCours] = useState(false);
  async function telechargerPdf() {
    setPdfEnCours(true);
    try {
      // Signature du vétérinaire, renvoyée au seul propriétaire de l'animal
      // (migration_signature_documents_proprietaire.sql).
      const { data: signature } = await supabase.rpc('pm_signature_compte_rendu', { p_cr_id: String(record.id) });
      const blob = await pdfCompteRendu(
        { id: String(record.id), animal_id: String(record.animal_id), contenu: contenu ?? null, created_at: String(record.created_at) },
        { proProfileId: (record.pro_profile_id as string | null) ?? null, praticien: vetName === 'Vétérinaire' ? '' : vetName,
          signature: (signature as string | null) ?? null });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `Compte-rendu-${String(record.created_at ?? '').slice(0, 10)}.pdf`;
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 60000);
    } catch (e) {
      alert(`Téléchargement impossible : ${(e as Error).message}`);
    } finally { setPdfEnCours(false); }
  }

  return (
    <div className={`px-4 py-3 ${cible ? 'ring-2 ring-[#0C5C6C] rounded-xl scroll-mt-24' : ''}`}
      ref={el => { if (el && cible && !el.dataset.vu) { el.dataset.vu = '1'; setTimeout(() => el.scrollIntoView({ behavior: 'smooth', block: 'center' }), 300); } }}>
      <div className="flex items-center gap-2 cursor-pointer" onClick={() => setOpen(!open)}>
        <div className="flex-1">
          <div className="flex items-center gap-2 flex-wrap">
            {date && <span className="text-sm font-medium text-[#1F2A2E]">{fmtDate(date)}</span>}
            <span className="text-xs px-2 py-0.5 rounded-full font-semibold"
              style={{ backgroundColor: '#0C5C6C20', color: '#0C5C6C' }}>
              🩺 {vetName}
            </span>
          </div>
          {(notes || contenu) && (
            <p className="text-xs text-gray-400 truncate mt-0.5">{notes ?? contenu}</p>
          )}
        </div>
        <svg className={`w-4 h-4 text-gray-400 transition-transform ${open ? 'rotate-180' : ''}`}
          fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M19 9l-7 7-7-7" />
        </svg>
      </div>
      {open && (
        <div className="mt-2 space-y-1.5">
          {(contenu || notes) && (
            <p className="text-sm text-gray-600 leading-relaxed">{contenu ?? notes}</p>
          )}
          {docUrl && (
            <LienDocument href={docUrl} target="_blank" rel="noopener noreferrer"
              className="inline-flex items-center gap-1 text-xs text-[#0C5C6C] font-semibold hover:underline">
              Voir le document
            </LienDocument>
          )}
          {estCr && (
            <button type="button" disabled={pdfEnCours} onClick={telechargerPdf}
              className="block text-xs text-[#0C5C6C] font-semibold hover:underline disabled:opacity-50">
              {pdfEnCours ? 'Préparation du PDF…' : 'Télécharger le PDF'}
            </button>
          )}
        </div>
      )}
    </div>
  );
}

// ─── Radios / imagerie (onglet Consultations) ───────────────────────────────
// Même table et mêmes colonnes que l'appli (titre, date, notes, image_url) :
// les radios du vétérinaire et celles déposées par le propriétaire.

function RadioUploadForm({ onSave, onCancel, saving }:
  { onSave:(file:File,titre:string,notes:string,date:string)=>void; onCancel:()=>void; saving:boolean }) {
  const [file, setFile] = useState<File|null>(null);
  const [titre, setTitre] = useState('');
  const [notes, setNotes] = useState('');
  const [date, setDate] = useState('');
  const [erreur, setErreur] = useState('');
  const cls = 'w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30';
  const valider = () => {
    if (!file) { setErreur('Sélectionnez un fichier.'); return; }
    if (!date) { setErreur('Date : obligatoire.'); return; }
    if (!dateValide(date)) { setErreur('Date : date invalide (JJ/MM/AAAA).'); return; }
    if (date > new Date().toLocaleDateString('sv-SE')) { setErreur('Date : ne peut pas être dans le futur.'); return; }
    setErreur('');
    onSave(file, titre, notes, date);
  };
  return (
    <div className="space-y-3">
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Titre</label>
        <input value={titre} onChange={e=>setTitre(e.target.value)} placeholder="Ex : Radio thorax" className={cls}/>
      </div>
      <ChampDate label="Date" value={date} onChange={setDate} required max={new Date().toLocaleDateString('sv-SE')} />
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Fichier (PDF / image) <span className="text-red-400">*</span></label>
        <label className="flex items-center gap-2 px-3 py-2 border border-gray-200 rounded-xl cursor-pointer hover:bg-gray-50 text-sm">
          <span className="flex-1 text-gray-600 truncate">{file ? file.name : 'Sélectionner un fichier…'}</span>
          <input type="file" accept=".pdf,image/*" className="hidden" onChange={e=>setFile(e.target.files?.[0]??null)}/>
        </label>
      </div>
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Observations</label>
        <textarea value={notes} onChange={e=>setNotes(e.target.value)} rows={2} className={cls}/>
      </div>
      {erreur && <p className="text-xs text-red-600 bg-red-50 rounded-xl px-3 py-2">{erreur}</p>}
      <div className="flex gap-2 pt-1">
        <button onClick={onCancel} className="flex-1 py-2 rounded-xl border border-gray-200 text-sm text-gray-600 hover:bg-gray-50">Annuler</button>
        <button onClick={valider} disabled={saving}
          className="flex-1 py-2 rounded-xl bg-[#0C5C6C] text-white text-sm font-semibold hover:bg-[#094F5D] disabled:opacity-50">
          {saving ? '…' : 'Enregistrer'}
        </button>
      </div>
    </div>
  );
}

function RadioCard({ record, onDelete }: { record:HealthRecord; onDelete?:()=>void }) {
  const [open, setOpen] = useState(false);
  const url = record.image_url as string | undefined;
  const notes = (record.notes as string | undefined)?.trim();
  const veto = (record.veterinaire as string | undefined)?.trim();
  const auteur = record.source === 'veterinaire' ? (veto || 'Vétérinaire') : 'Ajoutée par le propriétaire';
  return (
    <div className="px-4 py-3">
      <button type="button" onClick={()=>setOpen(!open)} className="w-full flex items-center gap-2 text-left">
        <span className="flex-1 min-w-0">
          <span className="block text-sm font-medium text-[#1F2A2E] truncate">{(record.titre as string) || 'Radio / Examen'}</span>
          <span className="block text-xs text-gray-500">{[fmtDate(record.date as string), auteur].filter(Boolean).join(' · ')}</span>
        </span>
        <svg className={`w-4 h-4 text-gray-400 transition-transform ${open ? 'rotate-180' : ''}`} fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M19 9l-7 7-7-7" />
        </svg>
      </button>
      {open && (
        <div className="mt-2 space-y-1.5">
          {notes && <p className="text-sm text-gray-600">{notes}</p>}
          <div className="flex items-center gap-3">
            {url && <LienDocument href={url} target="_blank" rel="noopener noreferrer" className="text-xs text-[#0C5C6C] font-semibold hover:underline">Voir l&apos;image / le fichier</LienDocument>}
            {onDelete && <button onClick={onDelete} className="ml-auto text-xs text-red-400 hover:text-red-600 font-medium">Supprimer</button>}
          </div>
        </div>
      )}
    </div>
  );
}

// ─── Formulaire saillie (avec sélecteur de partenaire) ───────────────────────

// Parse une valeur `dates` (jsonb array, ou chaîne "d1,d2", ou date simple)
// en liste de dates ISO (yyyy-mm-dd) triée.
function parseSaillieDates(raw?: string, fallback?: string): string[] {
  const out: string[] = [];
  if (raw) {
    let arr: unknown = raw;
    try { arr = JSON.parse(raw); } catch { arr = raw.split(','); }
    if (Array.isArray(arr)) {
      for (const v of arr) {
        const s = String(v).trim().substring(0, 10);
        if (/^\d{4}-\d{2}-\d{2}$/.test(s)) out.push(s);
      }
    }
  }
  if (out.length === 0 && fallback) {
    const s = fallback.substring(0, 10);
    if (/^\d{4}-\d{2}-\d{2}$/.test(s)) out.push(s);
  }
  return [...new Set(out)].sort();
}

// Fenêtre de mise-bas : [1re saillie + N, dernière saillie + N] + date probable (milieu).
function fenetreMiseBas(dates: string[], espece: string): { debut: string; fin: string; probable: string } | null {
  const n = GESTATION_DUREE[espece] ?? 0;
  if (n <= 0 || dates.length === 0) return null;
  const sorted = [...dates].sort();
  const add = (d: string) => { const x = new Date(d); x.setDate(x.getDate() + n); return x; };
  const debut = add(sorted[0]);
  const fin = add(sorted[sorted.length - 1]);
  const probable = new Date((debut.getTime() + fin.getTime()) / 2);
  const iso = (x: Date) => x.toISOString().substring(0, 10);
  return { debut: iso(debut), fin: iso(fin), probable: iso(probable) };
}

function SaillieForm({ partners, exterieurs = [], raisonAnimal, isMale, initial, saving, espece, onSave, onCancel }: {
  partners: Reproducteur[];
  exterieurs?: Reproducteur[];
  /** Nouvelle saillie impossible si l'animal de la fiche n'est pas éligible. */
  raisonAnimal?: string | null;
  isMale: boolean;
  initial?: Record<string, string>;
  saving: boolean;
  espece?: string;
  onSave: (data: Record<string, string>) => Promise<void>;
  onCancel: () => void;
}) {
  const [form, setForm] = useState<Record<string, string>>(initial ?? {});
  const [provenance, setProvenance] = useState<'elevage' | 'exterieur'>(
    initial && !initial.partenaire_animal_id && initial.nom_partenaire ? 'exterieur' : 'elevage');
  const nouvelle = !initial;
  const libelle = isMale ? 'une reproductrice' : 'un étalon';
  const choisi = partners.find(p => p.id === form.partenaire_animal_id);
  const bloqueAnimal = nouvelle && !!raisonAnimal;
  const partenaireInvalide = nouvelle && provenance === 'elevage' && !choisi;
  const [dates, setDates] = useState<string[]>(
    parseSaillieDates(initial?.dates, initial?.date));
  const cls = 'w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30';
  const setF = (k: string, v: string) => setForm(p => ({ ...p, [k]: v }));
  const setDateAt = (i: number, v: string) => setDates(p => { const c = [...p]; c[i] = v; return c.filter(Boolean).sort(); });
  const fen = !isMale && espece ? fenetreMiseBas(dates.filter(Boolean), espece) : null;
  return (
    <div className="space-y-3">
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Dates de saillie <span className="text-red-400 ml-0.5">*</span></label>
        <div className="space-y-2">
          {(dates.length ? dates : ['']).map((d, i) => (
            <div key={i} className="flex items-center gap-2">
              <input type="date" value={d ?? ''} onChange={e => setDateAt(i, e.target.value)} className={cls} />
              <span className="text-xs text-gray-400 whitespace-nowrap">Saillie {i + 1}</span>
              {dates.length > 1 && (
                <button type="button" onClick={() => setDates(p => p.filter((_, j) => j !== i))}
                  className="text-red-300 hover:text-red-500 text-lg leading-none">×</button>
              )}
            </div>
          ))}
        </div>
        <button type="button" onClick={() => setDates(p => [...p, ''])}
          className="mt-1.5 text-xs font-semibold text-[#6E9E57] hover:underline">+ Ajouter une date de saillie</button>
        {fen && (
          <div className="mt-2 bg-green-50 border border-green-200 rounded-xl p-2.5 text-xs text-green-800 leading-relaxed">
            {fen.debut === fen.fin
              ? <>Mise-bas estimée : <b>{fmtDate(fen.probable)}</b></>
              : <>Fenêtre mise-bas : <b>{fmtDate(fen.debut)} → {fmtDate(fen.fin)}</b><br />Date la plus probable : <b>{fmtDate(fen.probable)}</b></>}
          </div>
        )}
      </div>
      {bloqueAnimal && (
        <p className="text-xs text-red-700 border border-red-200 rounded-lg px-3 py-2">Nouvelle saillie impossible : {raisonAnimal}.</p>
      )}
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1.5 block">
          {isMale ? 'Reproductrice' : 'Étalon'} <span className="text-red-400 ml-0.5">*</span>
        </label>
        <div className="grid grid-cols-2 border border-gray-300 rounded-lg overflow-hidden text-sm font-semibold mb-2" role="group">
          {(['elevage', 'exterieur'] as const).map((v, i) => (
            <button key={v} type="button" aria-pressed={provenance === v}
              onClick={() => { if (provenance === v) return; setProvenance(v); setForm(p => ({ ...p, partenaire_animal_id: '', nom_partenaire: '', ident_partenaire: '' })); }}
              className={`h-10 ${i > 0 ? 'border-l border-gray-300' : ''} ${provenance === v ? 'bg-[#0C5C6C] text-white' : 'bg-white text-gray-700 hover:bg-gray-50'}`}>
              {v === 'elevage' ? 'Mon élevage' : isMale ? 'Femelle extérieure' : 'Étalon extérieur'}
            </button>
          ))}
        </div>
        {provenance === 'elevage' ? (
          <ReproducteurSelect
            label={`Sélectionner ${libelle}`}
            options={partners}
            valeur={form.partenaire_animal_id ? form.nom_partenaire : null}
            detail={form.partenaire_animal_id
              ? (choisi ? [choisi.race, choisi.identification].filter(Boolean).join(' · ') : 'N’est plus proposé pour une nouvelle saillie (saillie existante conservée)')
              : null}
            vide={isMale
              ? 'Aucune femelle reproductrice active. Cochez « Reproducteur » sur la fiche de vos femelles (ni retraitées, ni stérilisées, ni cédées).'
              : 'Aucun mâle reproducteur actif. Cochez « Reproducteur » sur la fiche de vos mâles (ni retraités, ni stérilisés, ni cédés).'}
            onSelect={r => setForm(prev => ({ ...prev, nom_partenaire: r.nom, ident_partenaire: r.identification ?? '', partenaire_animal_id: r.id ?? '' }))}
          />
        ) : (
          <div className="space-y-2">
            <ReproducteurSelect
              label="Choisir un reproducteur extérieur enregistré"
              options={exterieurs}
              valeur={null}
              vide="Aucun reproducteur extérieur enregistré. Saisissez-le ci-dessous."
              onSelect={r => setForm(prev => ({ ...prev, nom_partenaire: r.nom, ident_partenaire: r.identification ?? '', partenaire_animal_id: '' }))}
            />
            <p className="text-xs text-gray-500">Ou saisissez-le : il est enregistré dans le dossier de reproduction, sans être ajouté à votre cheptel.</p>
            <input type="text" value={form.nom_partenaire ?? ''} onChange={e => setF('nom_partenaire', e.target.value)}
              placeholder={isMale ? 'Nom de la reproductrice' : 'Nom de l’étalon'} className={cls} />
            <input type="text" value={form.ident_partenaire ?? ''} onChange={e => setF('ident_partenaire', e.target.value)}
              placeholder="N° d’identification" className={cls} />
          </div>
        )}
      </div>
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Méthode</label>
        <select value={form.methode ?? 'naturelle'} onChange={e => setF('methode', e.target.value)}
          className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30 bg-white">
          <option value="naturelle">Naturelle</option>
          <option value="ia">IA (insémination artificielle)</option>
          <option value="iaf">IAF (semence fraîche)</option>
        </select>
      </div>
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Notes</label>
        <textarea value={form.notes ?? ''} onChange={e => setF('notes', e.target.value)} rows={2} className={cls} />
      </div>
      <div className="flex gap-2 pt-1">
        <button type="button" onClick={onCancel}
          className="flex-1 py-2 rounded-xl border border-gray-200 text-sm text-gray-600 hover:bg-gray-50">Annuler</button>
        <button type="button"
          onClick={() => {
            const clean = [...new Set(dates.filter(Boolean))].sort();
            onSave({ ...form, date: clean[0], dates: JSON.stringify(clean) });
          }}
          disabled={saving || dates.filter(Boolean).length === 0 || !form.nom_partenaire || bloqueAnimal || partenaireInvalide}
          className="flex-1 py-2 rounded-xl bg-[#0C5C6C] text-white text-sm font-semibold hover:bg-[#094F5D] disabled:opacity-50">
          {saving ? '…' : 'Enregistrer'}
        </button>
      </div>
    </div>
  );
}

// ─── Formulaire Gestation ─────────────────────────────────────────────────────

function GestationForm({ espece, initial, saving, onSave, onCancel }: {
  espece: string;
  initial?: Record<string, string>;
  saving: boolean;
  onSave: (data: Record<string, string>) => Promise<void>;
  onCancel: () => void;
}) {
  const [date, setDate] = useState(initial?.date ?? '');
  const [datePrevue, setDatePrevue] = useState(initial?.date_prevue?.substring(0, 10) ?? '');
  const [datePrevueFin, setDatePrevueFin] = useState(initial?.date_prevue_fin?.substring(0, 10) ?? '');
  const [dateOverride, setDateOverride] = useState(!!initial?.date_prevue);
  const [dateNaissance, setDateNaissance] = useState(initial?.date_naissance ?? '');
  const [nbAttendu, setNbAttendu] = useState(initial?.nb_attendu ?? '');
  const [nbNes, setNbNes] = useState(initial?.nb_nes ?? '');
  const [notes, setNotes] = useState(initial?.notes ?? '');
  const [confirmed, setConfirmed] = useState(initial?.gestation_confirmee === 'true');
  const cls = 'w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30';
  const jours = GESTATION_DUREE[espece] ?? 0;

  function handleDateChange(d: string) {
    setDate(d);
    if (d && jours > 0 && !dateOverride) {
      const prevue = new Date(d);
      prevue.setDate(prevue.getDate() + jours);
      setDatePrevue(prevue.toISOString().substring(0, 10));
      setDatePrevueFin('');
    }
  }

  const probable = datePrevue && datePrevueFin
    ? new Date((new Date(datePrevue).getTime() + new Date(datePrevueFin).getTime()) / 2).toISOString().substring(0, 10)
    : datePrevue;

  return (
    <div className="space-y-3">
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Date de conception <span className="text-red-400">*</span></label>
        <input type="date" value={date} onChange={e => handleDateChange(e.target.value)} className={cls} />
      </div>
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">
          {datePrevueFin ? 'Mise-bas — début de fenêtre' : 'Mise-bas estimée'}{jours > 0 ? ` (auto: ${jours} j)` : ''}
        </label>
        <input type="date" value={datePrevue}
          onChange={e => { setDatePrevue(e.target.value); setDateOverride(true); }}
          className={`${cls} ${!dateOverride && datePrevue ? 'bg-green-50 border-green-200' : ''}`} />
      </div>
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">
          Mise-bas — fin de fenêtre <span className="text-gray-300 normal-case">(si plusieurs saillies)</span>
        </label>
        <input type="date" value={datePrevueFin}
          onChange={e => setDatePrevueFin(e.target.value)} className={cls} />
      </div>
      {datePrevue && datePrevueFin && (
        <div className="bg-green-50 border border-green-200 rounded-xl p-2.5 text-xs text-green-800 leading-relaxed">
          Fenêtre : <b>{fmtDate(datePrevue)} → {fmtDate(datePrevueFin)}</b><br />
          Date la plus probable : <b>{fmtDate(probable)}</b>
        </div>
      )}
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Nb attendus</label>
        <input type="number" value={nbAttendu} onChange={e => setNbAttendu(e.target.value)} className={cls} />
      </div>
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Date de mise-bas réelle</label>
        <input type="date" value={dateNaissance} onChange={e => setDateNaissance(e.target.value)} className={cls} />
      </div>
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Nb nés</label>
        <input type="number" value={nbNes} onChange={e => setNbNes(e.target.value)} className={cls} />
      </div>
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Notes</label>
        <textarea value={notes} onChange={e => setNotes(e.target.value)} rows={2} className={cls} />
      </div>
      <div className="flex items-center gap-3 py-1">
        <button type="button" onClick={() => setConfirmed(!confirmed)}
          className={`w-10 h-6 rounded-full transition-colors flex items-center ${confirmed ? 'bg-[#6E9E57] justify-end' : 'bg-gray-200 justify-start'}`}>
          <span className="w-5 h-5 bg-white rounded-full shadow mx-0.5 block" />
        </button>
        <span className="text-sm font-medium text-[#1F2A2E]" style={{ fontFamily: 'Galey,sans-serif' }}>
          {confirmed ? 'Gestation confirmée' : 'Gestation confirmée ?'}
        </span>
      </div>
      {!confirmed && CONFIRMATION_INFO[espece] && (
        <div className="bg-amber-50 border border-amber-200 rounded-xl p-3 flex gap-2">
          <span className="text-amber-500 text-sm">ℹ</span>
          <p className="text-xs text-amber-700">{CONFIRMATION_INFO[espece]}</p>
        </div>
      )}
      <div className="flex gap-2 pt-1">
        <button type="button" onClick={onCancel}
          className="flex-1 py-2 rounded-xl border border-gray-200 text-sm text-gray-600 hover:bg-gray-50">Annuler</button>
        <button type="button" disabled={saving || !date}
          onClick={() => onSave({ date, date_prevue: datePrevue, date_prevue_fin: datePrevueFin, date_naissance: dateNaissance, nb_attendu: nbAttendu, nb_nes: nbNes, notes, gestation_confirmee: confirmed ? 'true' : 'false' })}
          className="flex-1 py-2 rounded-xl bg-[#0C5C6C] text-white text-sm font-semibold hover:bg-[#094F5D] disabled:opacity-50">
          {saving ? '…' : 'Enregistrer'}
        </button>
      </div>
    </div>
  );
}

// ─── Formulaire Pesée (choix g / kg) ─────────────────────────────────────────

function fmtWeightInput(v: number): string {
  if (Number.isInteger(v)) return String(v);
  return v.toFixed(2).replace(/0+$/, '').replace(/\.$/, '');
}

function WeightForm({ initial, lastKg, saving, onSave, onCancel, espece, dateNaissance }: {
  initial?: { valeur?: string; date?: string; notes?: string };
  lastKg?: number | null;
  espece?: string | null;
  dateNaissance?: string | null;
  saving: boolean;
  onSave: (data: Record<string, string>) => void | Promise<void>;
  onCancel: () => void;
}) {
  const initKg = initial?.valeur ? parseFloat(String(initial.valeur).replace(',', '.')) : NaN;
  const initUnite: 'g' | 'kg' = Number.isFinite(initKg)
    ? (initKg < 1 ? 'g' : 'kg')
    : (lastKg != null && lastKg < 1 ? 'g' : 'kg');
  const [unite, setUnite] = useState<'g' | 'kg'>(initUnite);
  const [value, setValue] = useState(
    Number.isFinite(initKg) ? fmtWeightInput(initUnite === 'g' ? initKg * 1000 : initKg) : '');
  const [date, setDate] = useState(initial?.date?.slice(0, 10) ?? new Date().toISOString().slice(0, 10));
  const [notes, setNotes] = useState(initial?.notes ?? '');
  const [erreur, setErreur] = useState('');
  const cls = 'w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30';

  function switchUnite(u: 'g' | 'kg') {
    if (u === unite) return;
    const v = parseFloat(value.replace(',', '.'));
    setUnite(u);
    if (Number.isFinite(v)) setValue(fmtWeightInput(u === 'g' ? v * 1000 : v / 1000));
  }

  function submit() {
    const e = erreurPoids(value, espece, unite);
    if (e) { setErreur(e); return; }
    if (!date) { setErreur('Indiquez la date de la pesée.'); return; }
    const aujourdhui = new Date().toISOString().slice(0, 10);
    if (date > aujourdhui) { setErreur('La date de la pesée ne peut pas être dans le futur.'); return; }
    if (dateNaissance && date < dateNaissance.slice(0, 10)) { setErreur('La date de la pesée est antérieure à la naissance de l’animal.'); return; }
    setErreur('');
    const v = parseFloat(value.replace(',', '.'));
    const kg = unite === 'g' ? v / 1000 : v;
    onSave({ valeur: String(kg), date, notes: notes.trim() });
  }

  return (
    <div className="space-y-3">
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Poids <span className="text-red-400 ml-0.5">*</span></label>
        <div className="flex gap-2">
          <input type="text" inputMode="decimal" value={value} placeholder="ex. 8,5"
            onChange={e => { setValue(e.target.value); setErreur(''); }} className={cls} />
          <div className="flex rounded-xl border border-gray-200 overflow-hidden shrink-0">
            {(['g', 'kg'] as const).map(u => (
              <button key={u} type="button" onClick={() => switchUnite(u)}
                className={`px-3.5 text-sm font-bold ${unite === u ? 'bg-[#6E9E57] text-white' : 'bg-white text-gray-500'}`}>
                {u}
              </button>
            ))}
          </div>
        </div>
      </div>
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Date</label>
        {/* Pesée : ni avant la naissance, ni après aujourd'hui. */}
        <input type="date" value={date} onChange={e => { setDate(e.target.value); setErreur(''); }} className={cls}
          min={dateNaissance ? dateNaissance.slice(0, 10) : undefined} max={new Date().toISOString().slice(0, 10)} />
      </div>
      <div>
        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Notes</label>
        <textarea value={notes} onChange={e => setNotes(e.target.value)} rows={2} className={cls} />
      </div>
      {erreur && <p className="text-sm text-red-600">{erreur}</p>}
      <div className="flex gap-2 pt-1">
        <button type="button" onClick={onCancel}
          className="flex-1 py-2 rounded-xl border border-gray-200 text-sm text-gray-600 hover:bg-gray-50">Annuler</button>
        <button type="button" onClick={submit} disabled={saving || !value || !date}
          className="flex-1 py-2 rounded-xl bg-[#0C5C6C] text-white text-sm font-semibold hover:bg-[#094F5D] disabled:opacity-50">
          {saving ? '…' : 'Enregistrer'}
        </button>
      </div>
    </div>
  );
}

// ─── Documents Animal Tab ─────────────────────────────────────────────────────

const DOC_LIBRE_CATS: { value: string; label: string; icon: string }[] = [
  { value: 'contrat',        label: 'Contrat d\'achat / adoption',  icon: '📄' },
  { value: 'pedigree',       label: 'Pédigrée numérique',           icon: '🏅' },
  { value: 'identification', label: 'Carte d\'identification (I-CAD)', icon: '🪪' },
  { value: 'passeport',      label: 'Passeport européen',           icon: '📘' },
  { value: 'assurance',      label: 'Attestation d\'assurance',     icon: '🛡️' },
  { value: 'vaccination',    label: 'Carnet de vaccination',        icon: '💉' },
  { value: 'facture',        label: 'Facture vétérinaire',          icon: '🧾' },
  { value: 'autre',          label: 'Autre document administratif', icon: '📎' },
];

interface DocLibre { nom: string; url: string; categorie?: string; type?: string; ajoute_le?: string; date_expiration?: string }

function DocumentsAnimalTab({ animalId, ownerUid: ownerUidProp }: { animalId: string; ownerUid?: string | null }) {
  const { user } = useAuth();
  const activeProfileId = useActiveProfile();
  const [docs, setDocs] = useState<Record<string,unknown>[]>([]);
  const [certs, setCerts] = useState<Record<string,unknown>[]>([]);
  const [libres, setLibres] = useState<DocLibre[]>([]);
  const [loading, setLoading] = useState(true);
  const [uploading, setUploading] = useState(false);
  const [cat, setCat] = useState('contrat');
  const [expiration, setExpiration] = useState('');

  useEffect(() => {
    async function load() {
      const [docsRes, certsRes, animRes] = await Promise.all([
        supabase.from('documents_animaux').select('*').eq('animal_id', animalId).order('created_at', { ascending: false }),
        supabase.from('certificats_engagement').select('id, nom_animal, acquereur_prenom, acquereur_nom, statut, date_remise, date_signature_acquereur, token_signature').eq('animal_id', animalId).order('date_remise', { ascending: false }),
        supabase.from('animaux').select('documents').eq('id', animalId).maybeSingle(),
      ]);
      setDocs(docsRes.data ?? []);
      setCerts(certsRes.data ?? []);
      setLibres(((animRes.data?.documents as DocLibre[]) ?? []));
      setLoading(false);
    }
    load();
    // Recharge quand l'onglet reprend le focus (ex. retour de la page de signature)
    const onFocus = () => load();
    window.addEventListener('focus', onFocus);
    return () => window.removeEventListener('focus', onFocus);
  }, [animalId]);

  // Document retiré : son rappel d'agenda aussi (titre actuel, ou ancien
  // titre par catégorie pour les documents ajoutés avant).
  async function retirerLibre(i: number) {
    const d = libres[i];
    await saveLibres(libres.filter((_, j) => j !== i));
    if (d?.date_expiration) {
      const titres = [`Document à renouveler : ${d.nom}`];
      const cat = DOC_LIBRE_CATS.find(c => c.value === d.categorie)?.label;
      if (cat) titres.push(`Document à renouveler : ${cat}`);
      await supabase.from('agenda_events').delete().eq('animal_id', animalId).in('titre', titres);
    }
  }

  async function saveLibres(next: DocLibre[]) {
    setLibres(next);
    await supabase.from('animaux').update({ documents: next }).eq('id', animalId);
  }

  async function handleUpload(file: File) {
    if (!user) return;
    setUploading(true);
    try {
      const path = `documents/${user.uid}/${animalId}/${Date.now()}_${file.name.replace(/\s/g, '_')}`;
      const { error } = await supabase.storage.from('media').upload(path, file);
      if (error) throw error;
      const { data: { publicUrl } } = supabase.storage.from('media').getPublicUrl(path);
      const entry: DocLibre = {
        nom: file.name, url: publicUrl, categorie: cat, type: file.type,
        ajoute_le: new Date().toISOString().slice(0, 10),
        ...(expiration ? { date_expiration: expiration } : {}),
      };
      await saveLibres([...libres, entry]);
      if (expiration) {
        const exp = new Date(expiration);
        let rappel = new Date(exp); rappel.setDate(rappel.getDate() - 30);
        if (rappel < new Date()) rappel = exp;
        rappel.setHours(8, 0, 0, 0);
        const proProfileDoc = await profilPourAnimal(animalId, user.uid, activeProfileId);
        await supabase.from('agenda_events').insert({
          uid: ownerUidProp ?? user.uid,
          titre: `Document à renouveler : ${entry.nom}`,
          type: 'autre',
          date_debut: rappel.toISOString(),
          // animal_id est un texte : les identifiants non numériques étaient perdus.
          animal_id: animalId,
          // Profil propriétaire de l'animal (un rappel de l'élevage reste dans
          // l'agenda de l'élevage, même créé depuis un autre profil).
          ...(proProfileDoc ? { profile_id: proProfileDoc, pro_profile_id: proProfileDoc } : {}),
        });
      }
      setExpiration('');
    } catch (e) {
      alert(`Envoi impossible : ${e instanceof Error ? e.message : String(e)}\nFormats acceptés : ${FORMATS_DOCUMENTS}.`);
    }
    finally { setUploading(false); }
  }

  const typeLabel: Record<string,string> = {
    contrat_vente: 'Contrat de vente',
    contrat_reservation: 'Contrat de réservation',
    contrat_saillie: 'Contrat de saillie',
    contrat_adoption: 'Contrat d\'adoption',
    certificat_cession: 'Certificat de cession',
    devis: 'Devis (éducateur)',
  };
  const typeIcon: Record<string,string> = {
    contrat_vente: '🤝',
    contrat_reservation: '🔖',
    contrat_saillie: '💞',
    contrat_adoption: '🏡',
    certificat_cession: '📋',
    devis: '🧾',
  };
  const statutBadge = (statut: string) => {
    const cfg: Record<string,[string,string]> = {
      signe: ['bg-green-100 text-green-800', 'Signé'],
      archive: ['bg-gray-100 text-gray-600', 'Archivé'],
      en_attente: ['bg-blue-100 text-blue-700', 'En attente de réponse'],
      refuse: ['bg-red-100 text-red-600', 'Refusé'],
    };
    const [cls, label] = cfg[statut] ?? ['bg-yellow-100 text-yellow-800', 'Brouillon'];
    return <span className={`text-[10px] font-bold px-2 py-0.5 rounded-full ${cls}`}>{label}</span>;
  };

  if (loading) return <div className="flex justify-center py-12"><div className="w-6 h-6 border-2 border-[#0C5C6C] border-t-transparent rounded-full animate-spin" /></div>;

  const uploadCard = (
    <div className="rounded-2xl border border-gray-100 bg-white p-4 shadow-sm">
      <p className="text-xs font-bold text-[#0C5C6C] uppercase tracking-wide mb-2">Mes documents</p>
      <div className="flex flex-wrap items-center gap-2">
        <select value={cat} onChange={e => setCat(e.target.value)}
          className="text-xs border border-gray-200 rounded-lg px-2 py-1.5 bg-white focus:outline-none focus:border-[#0C5C6C]">
          {DOC_LIBRE_CATS.map(c => <option key={c.value} value={c.value}>{c.icon} {c.label}</option>)}
        </select>
        <label className="text-xs text-gray-500 flex items-center gap-1">
          Expire le
          <input type="date" value={expiration} onChange={e => setExpiration(e.target.value)}
            className="border border-gray-200 rounded-lg px-2 py-1 focus:outline-none focus:border-[#0C5C6C]" />
        </label>
        <label className={`text-xs font-semibold px-3 py-1.5 rounded-full cursor-pointer transition-colors ${uploading ? 'bg-gray-200 text-gray-400' : 'bg-[#0C5C6C] text-white hover:bg-[#094F5D]'}`}>
          {uploading ? 'Envoi…' : '+ Ajouter'}
          <input type="file" className="hidden" disabled={uploading}
            accept={ACCEPT_DOCUMENTS}
            onChange={e => { const f = e.target.files?.[0]; if (f) handleUpload(f); e.target.value = ''; }} />
        </label>
      </div>
      <p className="text-[11px] text-gray-400 mt-1.5">Formats acceptés : {FORMATS_DOCUMENTS}.</p>
      {expiration && <p className="text-[11px] text-gray-400 mt-1.5">Le document sera retiré automatiquement de la fiche à cette date. Vous serez prévenu(e) 30 jours, 7 jours et la veille (rappel aussi dans l&apos;agenda).</p>}
      <div className="mt-3 divide-y divide-gray-50">
        {libres.length === 0 && <p className="text-sm text-gray-400 py-2">Aucun document ajouté.</p>}
        {libres.map((d, i) => {
          const exp = d.date_expiration ? new Date(d.date_expiration) : null;
          const expired = exp && exp < new Date();
          const soon = exp && !expired && (exp.getTime() - Date.now()) / 86400000 <= 30;
          return (
            <div key={i} className="flex items-center gap-3 py-2.5">
              <span className="text-xl">{DOC_LIBRE_CATS.find(c => c.value === d.categorie)?.icon ?? '📎'}</span>
              <div className="flex-1 min-w-0">
                <p className="text-sm font-medium text-gray-800 truncate">{d.nom}</p>
                <p className="text-xs text-gray-400">
                  {DOC_LIBRE_CATS.find(c => c.value === d.categorie)?.label ?? 'Document'}
                  {exp && (
                    <span className={`ml-2 font-semibold ${expired ? 'text-red-600' : soon ? 'text-orange-600' : 'text-gray-400'}`}>
                      {expired ? 'Expiré' : 'Expire'} le {exp.toLocaleDateString('fr-FR')}
                    </span>
                  )}
                </p>
              </div>
              <LienDocument href={d.url} target="_blank" rel="noreferrer" className="text-xs text-[#0C5C6C] hover:underline">Voir</LienDocument>
              <button onClick={() => retirerLibre(i)}
                className="text-red-300 hover:text-red-500 text-lg leading-none">×</button>
            </div>
          );
        })}
      </div>
    </div>
  );

  const empty = docs.length === 0 && certs.length === 0 && libres.length === 0;
  if (empty) return (
    <div className="space-y-3 mt-4">
      {uploadCard}
      <div className="flex flex-col items-center py-10 text-gray-400 gap-2">
        <span className="text-5xl">📂</span>
        <p className="font-semibold">Aucun contrat officiel pour l&apos;instant</p>
        <p className="text-sm">Les contrats signés avec un éleveur / éducateur apparaîtront ici.</p>
      </div>
    </div>
  );

  return (
    <div className="space-y-3 mt-4">
      {uploadCard}
      {docs.length > 0 && (
        <>
          <h3 className="text-xs font-bold text-[#0C5C6C] uppercase tracking-wide">Contrats &amp; Documents</h3>
          {docs.map((doc) => {
            const meta = (doc.metadata as Record<string,string>) ?? {};
            const acq = [meta.acquereur_prenom, meta.acquereur_nom].filter(Boolean).join(' ');
            const date = doc.created_at ? new Date(doc.created_at as string).toLocaleDateString('fr-FR') : '';
            const type = doc.type as string ?? '';
            return (
              <div key={doc.id as string} className="flex items-center gap-3 bg-gray-50 rounded-xl px-4 py-3 border border-gray-100">
                <span className="text-2xl">{typeIcon[type] ?? '📄'}</span>
                <div className="flex-1 min-w-0">
                  <div className="font-semibold text-sm text-gray-800">{typeLabel[type] ?? 'Document'}</div>
                  {acq && <div className="text-xs text-gray-500">{acq}</div>}
                  <div className="flex items-center gap-2 mt-0.5">
                    <span className="text-xs text-gray-400">{date}</span>
                    {statutBadge(doc.statut as string)}
                  </div>
                </div>
                {(!!doc.url || !!doc.token) && (
                  <LienDocument href={doc.pdf_signe_url ? String(doc.pdf_signe_url) : doc.url ? String(doc.url) : `/signer-contrat/${doc.token}`}
                    target="_blank" rel="noreferrer"
                    className="text-[#0C5C6C] hover:text-[#0a4a58] flex-shrink-0"
                    title={!doc.url ? 'Ouvrir / Signer' : 'Ouvrir le document'}>
                    <svg className="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M10 6H6a2 2 0 00-2 2v10a2 2 0 002 2h10a2 2 0 002-2v-4M14 4h6m0 0v6m0-6L10 14" /></svg>
                  </LienDocument>
                )}
              </div>
            );
          })}
        </>
      )}

      {certs.length > 0 && (
        <>
          <h3 className="text-xs font-bold text-[#0C5C6C] uppercase tracking-wide mt-4">Certificats d&apos;engagement</h3>
          {certs.map((cert) => {
            const acq = [cert.acquereur_prenom, cert.acquereur_nom].filter(Boolean).join(' ');
            const date = cert.date_remise ? new Date(cert.date_remise as string).toLocaleDateString('fr-FR') : '';
            const statut = cert.statut as string;
            const token = cert.token_signature as string | null;
            const sigLink = token ? `/certificat/${token}` : null;
            const dateSig = cert.date_signature_acquereur
              ? new Date(cert.date_signature_acquereur as string).toLocaleDateString('fr-FR') : null;
            return (
              <div key={cert.id as string} className="flex items-center gap-3 bg-gray-50 rounded-xl px-4 py-3 border border-gray-100">
                <span className="text-2xl">✅</span>
                <div className="flex-1 min-w-0">
                  <div className="font-semibold text-sm text-gray-800">Certificat d&apos;engagement</div>
                  {acq && <div className="text-xs text-gray-500">{acq}</div>}
                  <div className="flex items-center gap-2 mt-0.5">
                    <span className="text-xs text-gray-400">{date}</span>
                    {statut === 'signe'
                      ? <span className="text-[10px] font-bold px-2 py-0.5 rounded-full bg-green-100 text-green-800">Signé{dateSig ? ` ${dateSig}` : ''}</span>
                      : <span className="text-[10px] font-bold px-2 py-0.5 rounded-full bg-yellow-100 text-yellow-800">En attente</span>}
                  </div>
                </div>
                {sigLink && statut !== 'signe' && (
                  <button onClick={() => { navigator.clipboard.writeText(window.location.origin + sigLink); }}
                    title="Copier le lien de signature"
                    className="text-[#0C5C6C] hover:text-[#0a4a58] flex-shrink-0">
                    <svg className="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M13.828 10.172a4 4 0 00-5.656 0l-4 4a4 4 0 105.656 5.656l1.102-1.101m-.758-4.899a4 4 0 005.656 0l4-4a4 4 0 00-5.656-5.656l-1.1 1.1" /></svg>
                  </button>
                )}
              </div>
            );
          })}
        </>
      )}
    </div>
  );
}

// ─── Onglet Éducation (comptes rendus + exercices cochables) ─────────────────

interface RapportEdu {
  id: string;
  date_seance: string | null;
  contenu: string | null;
  exercices_conseilles: string | null;
  exercices_coches: boolean[] | null;
  type?: string;
  bilan_motif?: string | null;
  bilan_recommandation?: string | null;
  bilan_nb_seances_estime?: number | null;
}

const EDU_CATEGORIES: Record<string, string> = {
  rappel: 'Rappel', laisse: 'Marche en laisse', proprete: 'Propreté', aboiements: 'Aboiements',
  destruction: 'Destruction', socialisation_chien: 'Socialisation chiens', socialisation_humain: 'Socialisation humains',
  manipulation: 'Manipulation / soins', solitude: 'Solitude', agressivite: 'Agressivité', peurs: 'Peurs', autre: 'Autre',
};
const EDU_STATUT_LABEL: Record<string, string> = {
  a_travailler: 'À travailler', en_cours: 'En cours', en_progression: 'En progression',
  acquis: 'Acquis selon évaluation', a_reevaluer: 'À réévaluer',
};
const eduStatutColor = (s: string) => ({ acquis: '#6E9E57', en_progression: '#2E7D8C', en_cours: '#EFA100', a_reevaluer: '#7B5EA7' } as Record<string, string>)[s] ?? '#D5573B';
interface EduObjectif { id: string; libelle: string; categorie: string | null; statut: string; note: string | null; acquis_le?: string | null; }
interface EduExercice {
  id: string; titre_snapshot: string; description_snapshot: string | null;
  media_snapshot: { type: string; url: string }[] | null;
  cadence: string | null; echeance: string | null; statut: string;
  rappels_actifs?: boolean; rappels_mutes?: boolean;
  etapes_snapshot?: { titre: string }[] | null; nb_validations?: number | null; validations?: string[] | null;
}
interface EduRetour {
  id: string; attribution_id: string; note: string | null;
  media: { type: string; url: string }[] | null; ressenti: string | null; from_pro: boolean;
}
const RESSENTI: Record<string, string> = { facile: '😊 Facile', moyen: '😐 Moyen', difficile: '😓 Difficile', bloque: '🚫 Bloqué' };

interface EduForfait { id: string; nom_snapshot: string; nb_seances_total: number; nb_seances_utilisees: number; statut: string;
  nb_indiv_total?: number | null; nb_coll_total?: number | null; nb_indiv_utilisees?: number | null; nb_coll_utilisees?: number | null; }
interface EduAttestation { id: string; pdf_url: string; emise_le: string; }

function EducationRapportsTab({ animalId }: { animalId: string }) {
  const { user } = useAuth();
  const [rapports, setRapports] = useState<RapportEdu[]>([]);
  const [objectifs, setObjectifs] = useState<EduObjectif[]>([]);
  const [exercices, setExercices] = useState<EduExercice[]>([]);
  const [forfaits, setForfaits] = useState<EduForfait[]>([]);
  const [attestations, setAttestations] = useState<EduAttestation[]>([]);
  const [retours, setRetours] = useState<Record<string, EduRetour[]>>({});
  const [loading, setLoading] = useState(true);
  const [retourFor, setRetourFor] = useState<EduExercice | null>(null);
  const [retourNote, setRetourNote] = useState('');
  const [retourRessenti, setRetourRessenti] = useState('');
  const [retourImgs, setRetourImgs] = useState<string[]>([]);
  const [sendingRetour, setSendingRetour] = useState(false);

  const reload = useCallback(() => {
    Promise.all([
      supabase.from('education_progression')
        .select('*')
        .eq('animal_id', animalId).order('date_seance', { ascending: false }),
      supabase.from('education_objectifs')
        .select('id, libelle, categorie, statut, note, acquis_le')
        .eq('animal_id', animalId).order('ordre').order('created_at'),
      supabase.from('exercices_attribues')
        .select('id, pro_uid, pro_profile_id, titre_snapshot, description_snapshot, media_snapshot, cadence, echeance, statut, rappels_actifs, rappels_mutes, etapes_snapshot, nb_validations, validations')
        .eq('animal_id', animalId).order('assigned_at', { ascending: false }),
      supabase.from('forfaits_souscrits')
        .select(COLS_FORFAIT_SOUSCRIT)
        .eq('animal_id', animalId).order('souscrit_le', { ascending: false }),
      supabase.from('education_attestations')
        .select('id, pdf_url, emise_le').eq('animal_id', animalId).order('emise_le', { ascending: false }),
    ]).then(async ([r, o, e, fo, at]) => {
      setForfaits(((fo.data ?? []) as EduForfait[]).filter(f => f.statut !== 'annule'));
      setAttestations((at.data ?? []) as EduAttestation[]);
      const exos = (e.data ?? []) as (EduExercice & { pro_uid?: string; pro_profile_id?: string })[];
      // Brouillons de l'éducateur jamais visibles par la famille.
      setRapports(((r.data ?? []) as (RapportEdu & { statut?: string | null })[]).filter(x => x.statut !== 'brouillon'));
      setObjectifs((o.data ?? []) as EduObjectif[]);
      setExercices(exos);
      const ids = exos.map(x => x.id);
      if (ids.length) {
        const { data: rt } = await supabase.from('exercices_retours')
          .select('id, attribution_id, note, media, ressenti, from_pro')
          .in('attribution_id', ids).order('created_at');
        const grouped: Record<string, EduRetour[]> = {};
        for (const row of (rt ?? []) as EduRetour[]) (grouped[row.attribution_id] ??= []).push(row);
        setRetours(grouped);
      }
      setLoading(false);
    });
  }, [animalId]);

  useEffect(() => { reload(); }, [reload]);

  /** Valide l'étape suivante / la réussite du jour, ou annule la dernière. */
  async function validerExercice(ex: EduExercice, action: 'valider' | 'annuler') {
    const maj = majValidation(ex, action);
    setExercices(prev => prev.map(x => x.id === ex.id ? { ...x, ...maj } : x));
    const { error } = await supabase.from('exercices_attribues').update(maj).eq('id', ex.id);
    if (error) {
      setExercices(prev => prev.map(x => x.id === ex.id ? ex : x));
      alert('La validation n’a pas pu être enregistrée. Réessayez dans un instant.');
      return;
    }
    // Tâche du jour dans l'agenda : cochée avec la validation.
    await cocherTacheExercice(ex.id, action === 'valider').catch(() => {});
  }

  async function uploadRetourImg(file: File) {
    const ext = file.name.split('.').pop() ?? 'jpg';
    const path = `exercices_retours/${user?.uid ?? 'x'}/${Date.now()}.${ext}`;
    const { error } = await supabase.storage.from('petsmatch').upload(path, file, { upsert: true });
    if (!error) {
      const { data: pub } = supabase.storage.from('petsmatch').getPublicUrl(path);
      setRetourImgs(prev => [...prev, pub.publicUrl]);
    }
  }

  async function sendRetour() {
    if (!retourFor || (!retourNote.trim() && !retourRessenti && retourImgs.length === 0)) return;
    setSendingRetour(true);
    try {
      const ex = retourFor as EduExercice & { pro_uid?: string; pro_profile_id?: string };
      await supabase.from('exercices_retours').insert({
        attribution_id: ex.id, author_uid: user?.uid,
        note: retourNote.trim() || null,
        media: retourImgs.map(u => ({ type: 'image', url: u })),
        ressenti: retourRessenti || null, from_pro: false,
      });
      if (ex.pro_uid) {
        await supabase.from('notifications').insert({
          uid: ex.pro_uid, type: 'education_retour_exercice',
          title: 'Retour famille', body: `La famille a répondu sur « ${ex.titre_snapshot} ».`,
          ...(ex.pro_profile_id ? { profile_id: ex.pro_profile_id } : {}),
          data: { animalId, url: `/mes-patients/${animalId}` },
        });
      }
      setRetourFor(null); setRetourNote(''); setRetourRessenti(''); setRetourImgs([]);
      reload();
    } finally {
      setSendingRetour(false);
    }
  }

  const lignes = (raw: string | null) => (raw ?? '')
    .split(/[\n;]/).map(s => s.trim()).filter(Boolean);

  async function toggle(rapport: RapportEdu, index: number, total: number) {
    const cur = [...(rapport.exercices_coches ?? [])];
    while (cur.length < total) cur.push(false);
    cur[index] = !cur[index];
    setRapports(rs => rs.map(r => r.id === rapport.id ? { ...r, exercices_coches: cur } : r));
    await supabase.from('education_progression').update({ exercices_coches: cur }).eq('id', rapport.id);
  }

  if (loading) return <div className="flex justify-center py-12"><div className="w-6 h-6 border-2 border-[#7B5EA7] border-t-transparent rounded-full animate-spin" /></div>;
  if (rapports.length === 0 && objectifs.length === 0 && exercices.length === 0 && forfaits.length === 0 && attestations.length === 0) return (
    <div className="flex flex-col items-center py-16 text-gray-400 gap-2">
      <span className="text-5xl">🎓</span>
      <p className="font-semibold">Aucun suivi éducatif pour l&apos;instant</p>
      <p className="text-sm">Le plan de travail et les comptes rendus de votre éducateur apparaîtront ici.</p>
    </div>
  );

  return (
    <div className="space-y-3 mt-4">
      {attestations.map(a => (
        <LienDocument key={a.id} href={a.pdf_url} target="_blank" rel="noopener noreferrer"
          className="flex items-center justify-between rounded-2xl border border-[#6E9E57]/30 bg-[#EEF5EA] p-3">
          <div>
            <p className="text-sm font-bold text-gray-800">🎓 Attestation de fin de programme</p>
            <p className="text-xs text-gray-500">Émise le {new Date(a.emise_le).toLocaleDateString('fr-FR')}</p>
          </div>
          <span className="text-xs font-semibold text-[#4A7A32]">Ouvrir →</span>
        </LienDocument>
      ))}
      {forfaits.map(f => {
        const actif = f.statut === 'actif';
        const pct = f.nb_seances_total === 0 ? 0 : Math.min(100, (f.nb_seances_utilisees / f.nb_seances_total) * 100);
        return (
          <div key={f.id} className="rounded-2xl border border-[#EF6C00]/30 bg-[#FFF3E9] p-3">
            <div className="flex items-center justify-between">
              <p className="text-sm font-bold text-gray-800">🎫 {f.nom_snapshot}</p>
              <p className="text-xs font-bold text-[#EF6C00]">{actif ? libelleCompteurs(f) : 'Terminé'}</p>
            </div>
            <div className="mt-1.5 h-1.5 rounded-full bg-[#EF6C00]/15 overflow-hidden">
              <div className="h-full bg-[#EF6C00]" style={{ width: `${pct}%` }} />
            </div>
          </div>
        );
      })}
      {(objectifs.length > 0 || rapports.length > 0) && (() => {
        type Ev = { date: string; label: string; emoji: string };
        const events: Ev[] = [];
        for (const r of rapports) {
          if (!r.date_seance) continue;
          events.push({ date: r.date_seance, label: r.type === 'bilan' ? 'Bilan comportemental' : 'Séance', emoji: r.type === 'bilan' ? '📋' : '🎓' });
        }
        for (const o of objectifs) {
          if (o.statut === 'acquis' && o.acquis_le) events.push({ date: o.acquis_le, label: `Objectif atteint : ${o.libelle}`, emoji: '✅' });
        }
        events.sort((a, b) => b.date.localeCompare(a.date));
        return (
          <div className="rounded-2xl border border-gray-100 bg-white p-4 shadow-sm">
            <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2">Progression</p>
            {objectifs.length > 0 && (
              <div className="flex flex-wrap gap-1.5 mb-3">
                {objectifs.map(o => (
                  <span key={o.id} className="text-[11px] px-2 py-0.5 rounded-full" style={{ background: `${eduStatutColor(o.statut)}18`, color: eduStatutColor(o.statut) }}>
                    {o.statut === 'acquis' ? '✅' : (o.statut === 'en_cours' || o.statut === 'en_progression') ? '🟡' : o.statut === 'a_reevaluer' ? '🔁' : '🔴'} {o.libelle}
                  </span>
                ))}
              </div>
            )}
            {events.length > 0 && (
              <div className="space-y-2">
                {events.map((e, i) => (
                  <div key={i} className="flex items-center gap-2 text-xs">
                    <span>{e.emoji}</span>
                    <span className="font-medium text-gray-800">{e.label}</span>
                    <span className="text-gray-400">· {new Date(e.date).toLocaleDateString('fr-FR')}</span>
                  </div>
                ))}
              </div>
            )}
          </div>
        );
      })()}
      {objectifs.length > 0 && (
        <div className="rounded-2xl border border-gray-100 bg-white p-4 shadow-sm">
          <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2">Plan de travail</p>
          <div className="space-y-2">
            {objectifs.map(o => (
              <div key={o.id} className="flex items-start gap-2">
                <span className="w-2.5 h-2.5 rounded-full mt-1 shrink-0" style={{ background: eduStatutColor(o.statut) }} />
                <div className="flex-1 min-w-0">
                  <p className="text-sm font-semibold text-gray-800">{o.libelle}</p>
                  <p className="text-xs" style={{ color: eduStatutColor(o.statut) }}>
                    {EDU_STATUT_LABEL[o.statut] ?? o.statut}
                    {o.categorie && EDU_CATEGORIES[o.categorie] ? ` · ${EDU_CATEGORIES[o.categorie]}` : ''}
                  </p>
                  {o.note && <div className="text-xs text-gray-500 mt-0.5"><RichText value={o.note} /></div>}
                </div>
              </div>
            ))}
          </div>
        </div>
      )}
      {exercices.length > 0 && (
        <div className="rounded-2xl border border-gray-100 bg-white p-4 shadow-sm">
          <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2">Exercices à faire</p>
          <div className="space-y-3">
            {exercices.map(ex => {
              const done = ex.statut === 'fait';
              const media = ex.media_snapshot ?? [];
              const pr = progression(ex);
              const duree = libelleDuree(ex);
              return (
                <div key={ex.id} className={`rounded-xl border p-3 ${done ? 'border-[#6E9E57]' : 'border-gray-100'}`}>
                  <div className="flex items-start justify-between gap-2">
                    <p className={`text-sm font-semibold ${done ? 'line-through text-gray-400' : 'text-gray-800'}`}>{ex.titre_snapshot}</p>
                    <div className="flex items-center gap-2 shrink-0">
                      {ex.rappels_actifs && (
                        <button title={ex.rappels_mutes ? 'Réactiver les rappels' : 'Mettre les rappels en pause'}
                          onClick={async () => {
                            const next = !ex.rappels_mutes;
                            setExercices(prev => prev.map(x => x.id === ex.id ? { ...x, rappels_mutes: next } : x));
                            await supabase.from('exercices_attribues').update({ rappels_mutes: next }).eq('id', ex.id);
                          }}
                          className="text-sm">{ex.rappels_mutes ? '🔕' : '🔔'}</button>
                      )}
                      {done ? (
                        <button onClick={() => validerExercice(ex, 'annuler')} title="Annuler la dernière validation" className="text-xs font-semibold text-[#6E9E57]">✓ Terminé</button>
                      ) : pr.total === 1 && (
                        <button onClick={() => validerExercice(ex, 'valider')} className="text-xs font-semibold text-[#7B5EA7]">Marquer fait</button>
                      )}
                    </div>
                  </div>
                  <div className="flex flex-wrap gap-1.5 mt-1">
                    {ex.cadence && <span className="text-[10px] px-1.5 py-0.5 rounded-full bg-gray-100 text-gray-500">{ex.cadence}</span>}
                    {pr.total > 1 && <span className="text-[10px] px-1.5 py-0.5 rounded-full bg-[#7B5EA7]/10 text-[#7B5EA7] font-semibold">{pr.etapes.length ? `Étape ${pr.faites}/${pr.total}` : `${pr.faites}/${pr.total} réussites`}</span>}
                    {duree && <span className={`text-[10px] px-1.5 py-0.5 rounded-full ${pr.echue ? 'bg-gray-100 text-gray-500' : 'bg-[#D5573B]/10 text-[#D5573B]'}`}>{duree}</span>}
                  </div>
                  {pr.etapes.length > 0 && (
                    <ol className="mt-2 space-y-1">
                      {pr.etapes.map((e, i) => (
                        <li key={i} className="flex items-center gap-2 text-xs">
                          <span className="w-4 h-4 rounded-full flex items-center justify-center text-[10px] text-white shrink-0"
                            style={{ background: i < pr.faites ? '#6E9E57' : i === pr.faites ? '#7B5EA7' : '#D1D5DB' }}>{i < pr.faites ? '✓' : i + 1}</span>
                          <span className={i < pr.faites ? 'text-gray-400' : i === pr.faites ? 'font-semibold text-gray-800' : 'text-gray-600'}>{e.titre}</span>
                        </li>
                      ))}
                    </ol>
                  )}
                  {!done && pr.total > 1 && (
                    <div className="flex items-center gap-3 mt-2">
                      <button onClick={() => validerExercice(ex, 'valider')} disabled={!pr.peutValider}
                        className="px-3 py-1.5 rounded-lg text-xs font-semibold text-white disabled:opacity-50" style={{ background: '#7B5EA7' }}>
                        {pr.etapes.length ? `Valider l'étape ${pr.faites + 1}` : pr.dejaAujourdhui ? "Réussite notée aujourd'hui" : "Réussi aujourd'hui"}
                      </button>
                      {pr.faites > 0 && <button onClick={() => validerExercice(ex, 'annuler')} className="text-xs text-gray-500">Annuler la dernière</button>}
                    </div>
                  )}
                  {ex.description_snapshot && <div className="text-xs text-gray-600 mt-1.5"><RichText value={ex.description_snapshot} /></div>}
                  {media.length > 0 && (
                    <div className="flex gap-2 mt-2 overflow-x-auto">
                      {media.map((m, i) => m.type === 'video' ? (
                        <a key={i} href={m.url} target="_blank" rel="noopener noreferrer"
                          className="w-16 h-16 shrink-0 rounded-lg bg-gray-100 flex items-center justify-center text-gray-400">▶</a>
                      ) : (
                        /* eslint-disable-next-line @next/next/no-img-element */
                        <a key={i} href={m.url} target="_blank" rel="noopener noreferrer" className="shrink-0">
                          <img src={m.url} alt="" className="w-16 h-16 rounded-lg object-cover" />
                        </a>
                      ))}
                    </div>
                  )}
                  {(retours[ex.id] ?? []).map(rt => (
                    <div key={rt.id} className={`mt-2 rounded-lg p-2 ${rt.from_pro ? 'bg-[#F3EEFA]' : 'bg-gray-100'}`}>
                      <p className="text-[10px] font-bold text-gray-500">
                        {rt.from_pro ? '🎓 Éducateur' : '👪 Famille'}
                        {rt.ressenti && RESSENTI[rt.ressenti] ? ` · ${RESSENTI[rt.ressenti]}` : ''}
                      </p>
                      {rt.note && <p className="text-xs text-gray-800 mt-0.5">{rt.note}</p>}
                      {(rt.media ?? []).length > 0 && (
                        <div className="flex gap-1.5 mt-1 overflow-x-auto">
                          {(rt.media ?? []).map((m, i) => (
                            /* eslint-disable-next-line @next/next/no-img-element */
                            <a key={i} href={m.url} target="_blank" rel="noopener noreferrer">
                              <img src={m.url} alt="" className="w-12 h-12 rounded object-cover" />
                            </a>
                          ))}
                        </div>
                      )}
                    </div>
                  ))}
                  <button onClick={() => { setRetourFor(ex); setRetourNote(''); setRetourRessenti(''); setRetourImgs([]); }}
                    className="text-xs text-[#7B5EA7] font-semibold mt-2">+ Donner un retour</button>
                </div>
              );
            })}
          </div>
        </div>
      )}
      {retourFor && (
        <div className="fixed inset-0 z-50 bg-black/40 flex items-end sm:items-center justify-center p-4" onClick={() => setRetourFor(null)}>
          <div className="bg-white rounded-2xl p-4 w-full max-w-md space-y-3" onClick={e => e.stopPropagation()}>
            <p className="font-bold text-[#1F2A2E]">Retour — {retourFor.titre_snapshot}</p>
            <div className="flex flex-wrap gap-1.5">
              {Object.entries(RESSENTI).map(([k, v]) => (
                <button key={k} onClick={() => setRetourRessenti(retourRessenti === k ? '' : k)}
                  className={`text-xs px-2.5 py-1 rounded-full border ${retourRessenti === k ? 'bg-[#7B5EA7]/15 border-[#7B5EA7] text-[#7B5EA7]' : 'border-gray-200 text-gray-500'}`}>{v}</button>
              ))}
            </div>
            <textarea value={retourNote} onChange={e => setRetourNote(e.target.value)} rows={3}
              placeholder="Comment ça s'est passé ? Ce qui bloque…"
              className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm resize-none" />
            <div className="flex flex-wrap gap-2">
              {retourImgs.map((u, i) => (
                /* eslint-disable-next-line @next/next/no-img-element */
                <img key={i} src={u} alt="" className="w-14 h-14 rounded-lg object-cover" />
              ))}
              <label className="w-14 h-14 rounded-lg border-2 border-dashed border-gray-200 flex items-center justify-center text-gray-400 cursor-pointer text-xl">
                +
                <input type="file" accept="image/*" className="hidden"
                  onChange={e => { const f = e.target.files?.[0]; if (f) uploadRetourImg(f); e.target.value = ''; }} />
              </label>
            </div>
            <div className="flex gap-2">
              <button onClick={() => setRetourFor(null)} className="flex-1 border border-gray-200 rounded-xl py-2 text-sm text-gray-500">Annuler</button>
              <button onClick={sendRetour} disabled={sendingRetour}
                className="flex-1 bg-[#7B5EA7] text-white rounded-xl py-2 text-sm font-semibold disabled:opacity-50">Envoyer</button>
            </div>
          </div>
        </div>
      )}
      {rapports.map(r => {
        const exos = lignes(r.exercices_conseilles);
        const coches = r.exercices_coches ?? [];
        const isBilan = r.type === 'bilan';
        return (
          <div key={r.id} className={`rounded-2xl border bg-white p-4 shadow-sm ${isBilan ? 'border-[#EF6C00]' : 'border-gray-100'}`}>
            <p className="text-sm font-bold text-[#7B5EA7] flex items-center gap-2">
              {isBilan && <span className="text-[10px] bg-[#EF6C00] text-white px-1.5 py-0.5 rounded font-bold">BILAN</span>}
              {r.date_seance ? new Date(r.date_seance).toLocaleDateString('fr-FR') : ''}
            </p>
            {isBilan && r.bilan_motif && <p className="text-xs font-semibold text-gray-700 mt-1">Motif : {r.bilan_motif}</p>}
            {r.contenu && <div className="text-sm text-gray-800 mt-1"><RichText value={r.contenu} /></div>}
            {isBilan && r.bilan_recommandation && (
              <div className="mt-2 rounded-xl bg-[#FFF3E9] p-3">
                <p className="text-xs font-bold text-[#EF6C00]">📋 Recommandation</p>
                <div className="text-xs text-gray-800 mt-0.5"><RichText value={r.bilan_recommandation} /></div>
                {r.bilan_nb_seances_estime != null && <p className="text-[11px] text-gray-500 mt-0.5">Estimation : {r.bilan_nb_seances_estime} séances</p>}
              </div>
            )}
            {exos.length > 0 && (
              <div className="mt-3 rounded-xl bg-[#F3EEFA] p-3">
                <p className="text-xs font-bold text-[#7B5EA7]">🏋️ Exercices à faire à la maison</p>
                <div className="mt-1 space-y-1">
                  {exos.map((ex, i) => {
                    const done = !!coches[i];
                    return (
                      <button key={i} onClick={() => toggle(r, i, exos.length)}
                        className="flex items-start gap-2 text-left w-full">
                        <span className={`mt-0.5 text-base ${done ? 'text-[#6E9E57]' : 'text-gray-300'}`}>
                          {done ? '☑' : '☐'}
                        </span>
                        <span className={`text-[13px] ${done ? 'line-through text-gray-400' : 'text-gray-800'}`}>{ex}</span>
                      </button>
                    );
                  })}
                </div>
              </div>
            )}
          </div>
        );
      })}
    </div>
  );
}

// ─── Onglet Pension & Garde (journal photos / vidéos / notes) ────────────────

interface PensionUpdate {
  id: string;
  created_at: string | null;
  photo_url: string | null;
  video_url: string | null;
  note: string | null;
}

function PensionJournalTab({ animalId, animalNom }: { animalId: string; animalNom: string }) {
  const [updates, setUpdates] = useState<PensionUpdate[]>([]);
  const [loading, setLoading] = useState(true);
  const [showFull, setShowFull] = useState(false);

  useEffect(() => {
    supabase.from('pension_updates')
      .select('id, created_at, photo_url, video_url, note')
      .eq('animal_id', animalId).order('created_at', { ascending: false })
      .then(({ data }) => { setUpdates((data ?? []) as PensionUpdate[]); setLoading(false); });
  }, [animalId]);

  if (loading) return <div className="flex justify-center py-12"><div className="w-6 h-6 border-2 border-[#6E9E57] border-t-transparent rounded-full animate-spin" /></div>;
  if (updates.length === 0) return (
    <div className="flex flex-col items-center py-16 text-gray-400 gap-2">
      <span className="text-5xl">📸</span>
      <p className="font-semibold">Aucune nouvelle pour l&apos;instant</p>
      <p className="text-sm">Les photos et messages de la pension ou du pet-sitter apparaîtront ici.</p>
    </div>
  );

  return (
    <div className="space-y-3 mt-4">
      <button onClick={() => setShowFull(true)}
        className="w-full text-sm font-semibold text-[#6E9E57] border border-[#6E9E57]/40 rounded-xl py-2 hover:bg-[#6E9E57]/5 transition-colors">
        Ouvrir le journal complet (réactions, commentaires…)
      </button>
      {updates.map(u => (
        <div key={u.id} className="rounded-2xl border border-gray-100 bg-white overflow-hidden shadow-sm">
          {u.photo_url
            ? <PhotoJournal src={u.photo_url} hauteur="h-72" />
            : u.video_url
            ? <VideoPrivee src={u.video_url} controls className="w-full max-h-72 bg-black" />
            : null}
          <div className="p-3">
            {u.note && <p className="text-sm text-gray-800 whitespace-pre-line">{u.note}</p>}
            <p className="text-xs text-gray-400 mt-1">
              {u.created_at ? new Date(u.created_at).toLocaleString('fr-FR', { dateStyle: 'medium', timeStyle: 'short' }) : ''}
            </p>
          </div>
        </div>
      ))}
      {showFull && (
        <PensionJournal animalId={animalId} animalNom={animalNom} readOnly onClose={() => setShowFull(false)} />
      )}
    </div>
  );
}

// ─── Suivi Repro Tab (composant séparé pour respecter les règles des hooks) ───

interface SuiviReproTabProps {
  isMale: boolean;
  espece: string;
  race?: string | null;
  uidEleveur?: string;
  animalId: string;
  userId: string;
  animalNom: string;
  animalIdent: string;
  chaleurs: HealthRecord[];
  saillies: HealthRecord[];
  gestations: HealthRecord[];
  reproAdd: string | null;
  setReproAdd: (v: string | null) => void;
  savingRepro: boolean;
  saveRepro: (table: string, data: Record<string, string>) => Promise<void>;
  saveSaillie: (data: Record<string, string>) => Promise<void>;
  updateRepro: (table: string, id: string, data: Record<string, string>) => Promise<void>;
  deleteRepro: (table: string, id: string) => Promise<void>;
  intervalleCustom: number | null;
  onSaveIntervalleCustom: (val: number | null) => Promise<void>;
  readOnly?: boolean;
}

function SuiviReproTab({ isMale, espece, race, uidEleveur, animalId, userId, animalNom, animalIdent, chaleurs, saillies, gestations, reproAdd, setReproAdd, savingRepro, saveRepro, saveSaillie, updateRepro, deleteRepro, intervalleCustom, onSaveIntervalleCustom, readOnly = false }: SuiviReproTabProps) {
  const subtabs = isMale
    ? [{ key: 'saillies', label: 'Saillies' }]
    : [{ key: 'chaleurs', label: 'Chaleurs' }, { key: 'saillies', label: 'Saillies' }, { key: 'gestations', label: 'Gestations' }];
  const [subTab, setSubTab] = useState(subtabs[0].key);

  // Protocole chaleur par race (configuré par l'éleveur) — prime sur le
  // défaut par espèce, mais reste en dessous d'un override par animal.
  const [raceInterval, setRaceInterval] = useState<number | null>(null);
  useEffect(() => {
    if (!uidEleveur || !race || !race.trim()) { setRaceInterval(null); return; }
    let cancelled = false;
    // Correspondance souple (sous-chaîne dans les deux sens) : la race
    // stockée sur l'animal vient souvent du sélecteur officiel (ex. "Spitz
    // Allemand") alors que l'éleveur tape un raccourci dans le protocole
    // (ex. "Spitz") — une correspondance exacte les manquerait.
    supabase.from('protocoles_chaleur_race').select('race, intervalle_jours')
      .eq('uid_eleveur', uidEleveur).eq('espece', espece)
      .then(({ data }) => {
        if (cancelled) return;
        const r = race.trim().toLowerCase();
        const match = (data ?? []).find((p) => {
          const pr = (p.race || '').trim().toLowerCase();
          return pr && (pr.includes(r) || r.includes(pr));
        });
        setRaceInterval(match?.intervalle_jours ?? null);
      });
    return () => { cancelled = true; };
  }, [uidEleveur, espece, race]);

  // Dernière mise-bas (gestations.date_naissance) : une mise-bas postérieure
  // à la dernière chaleur enregistrée redémarre le cycle — sans ça, une
  // femelle qui vient de mettre bas retombe sur sa dernière chaleur d'AVANT
  // la gestation, largement dépassée.
  const lastMiseBas = (() => {
    let latest: Date | null = null;
    // Gestation confirmée sans mise bas saisie : date estimée (miseBasDeReference).
    for (const g of gestations) {
      const d = miseBasDeReference(g as Parameters<typeof miseBasDeReference>[0]);
      if (d && (!latest || d.getTime() > latest.getTime())) latest = d;
    }
    return latest;
  })();
  const [editId, setEditId] = useState<string | null>(null);
  const [editData, setEditData] = useState<Record<string, string>>({});
  const [partners, setPartners] = useState<Reproducteur[]>([]);
  const [exterieurs, setExterieurs] = useState<Reproducteur[]>([]);
  const [raisonAnimal, setRaisonAnimal] = useState<string | null>(null);
  const [showIntervalModal, setShowIntervalModal] = useState(false);
  const [intervalInput, setIntervalInput] = useState('');
  const [savingInterval, setSavingInterval] = useState(false);

  // Reproducteurs proposés pour une NOUVELLE saillie (lib/reproducteurs) :
  // actifs de l'élevage + extérieurs déjà enregistrés. Les saillies passées
  // gardent leur partenaire, même retraité ou cédé depuis.
  useEffect(() => {
    if (!animalId) return;
    let annule = false;
    (async () => {
      const { data: a } = await supabase.from('animaux')
        .select('uid_eleveur, reproducteur, is_retraite, destination, sterilise, statut').eq('id', animalId).maybeSingle();
      const uid = (a?.uid_eleveur as string | undefined) ?? uidEleveur ?? userId;
      if (!uid) return;
      const sexePartenaire = isMale ? 'femelle' : 'male';
      const [internes, ext] = await Promise.all([
        chargerReproducteurs({ uidEleveur: uid, sexe: sexePartenaire, espece, exclureId: animalId }),
        chargerReproducteursExterieurs({ uidEleveur: uid, sexe: sexePartenaire, espece }),
      ]);
      if (annule) return;
      setPartners(internes); setExterieurs(ext);
      setRaisonAnimal(a ? raisonNonEligible(a) : null);
    })();
    return () => { annule = true; };
  }, [userId, uidEleveur, espece, isMale, animalId]);

  function startEdit(record: HealthRecord) {
    const data: Record<string, string> = {};
    for (const [k, v] of Object.entries(record)) {
      if (k === 'id' || k === 'animal_id' || k === 'created_at' || v == null) continue;
      data[k] = Array.isArray(v) ? JSON.stringify(v) : String(v);
    }
    setEditId(record.id);
    setEditData(data);
  }

  const chaleurFields = [
    { key: 'date', label: 'Date de début', type: 'date', required: true },
    { key: 'date_fin', label: 'Date de fin', type: 'date' },
    { key: 'duree', label: 'Durée (jours)' },
    { key: 'notes', label: 'Notes' },
  ];
  const gestationFields = [
    { key: 'date', label: 'Date de conception', type: 'date', required: true },
    { key: 'date_prevue', label: `Mise-bas estimée (auto: ${GESTATION_DUREE[espece] ?? '?'} j)`, type: 'date' },
    { key: 'nb_attendu', label: 'Nb attendus', type: 'number' },
    { key: 'date_naissance', label: 'Date naissance réelle', type: 'date' },
    { key: 'nb_nes', label: 'Nb nés', type: 'number' },
    { key: 'notes', label: 'Notes' },
  ];

  return (
    <div className="space-y-4">
      <div className="flex gap-1 bg-gray-100 rounded-xl p-1">
        {subtabs.map(t => (
          <button key={t.key} onClick={() => setSubTab(t.key)}
            className={`flex-1 py-2 text-sm font-semibold rounded-lg transition-all ${subTab === t.key ? 'bg-white text-[#0C5C6C] shadow-sm' : 'text-gray-500 hover:text-gray-700'}`}>
            {t.label}
          </button>
        ))}
      </div>

      {subTab === 'chaleurs' && !isMale && (
        <div className="space-y-3">
          <div className="flex justify-between items-center">
            <h3 className="font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey,sans-serif' }}>Chaleurs</h3>
            <div className="flex gap-2">
              {!readOnly && <button onClick={() => { setIntervalInput(String(intervalleCustom ?? CHALEURS_INTERVAL[espece] ?? '')); setShowIntervalModal(true); }}
                className="text-sm border border-[#0C5C6C] text-[#0C5C6C] font-semibold px-3 py-1.5 rounded-full hover:bg-[#0C5C6C]/10">
                ⏱ Intervalle
              </button>}
              {!readOnly && <button onClick={() => { setReproAdd(reproAdd === 'chaleurs' ? null : 'chaleurs'); setEditId(null); }}
                className="text-sm bg-[#0C5C6C] text-white font-semibold px-3 py-1.5 rounded-full hover:bg-[#094F5D]">+ Ajouter</button>}
            </div>
          </div>
          {intervalleCustom != null && (
            <p className="text-xs text-[#0C5C6C] bg-[#0C5C6C]/10 rounded-lg px-3 py-1.5">
              Intervalle personnalisé : <strong>{intervalleCustom} jours</strong>
              <span className="text-gray-400"> (défaut espèce : {CHALEURS_INTERVAL[espece] ?? '?'} j)</span>
            </p>
          )}
          {showIntervalModal && (
            <div className="bg-white rounded-2xl p-4 shadow-sm border border-gray-100 space-y-3">
              <p className="font-semibold text-sm text-[#1F2A2E]">Espacement des chaleurs (jours)</p>
              <input
                type="number" min="1" value={intervalInput}
                onChange={e => setIntervalInput(e.target.value)}
                placeholder={String(CHALEURS_INTERVAL[espece] ?? '')}
                className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30"
              />
              <div className="flex gap-2">
                <button
                  disabled={savingInterval}
                  onClick={async () => {
                    const val = parseInt(intervalInput, 10);
                    if (!val || val < 1) return;
                    setSavingInterval(true);
                    await onSaveIntervalleCustom(val);
                    setSavingInterval(false);
                    setShowIntervalModal(false);
                  }}
                  className="flex-1 bg-[#0C5C6C] text-white text-sm font-semibold py-2 rounded-xl hover:bg-[#094F5D] disabled:opacity-50">
                  {savingInterval ? 'Enregistrement…' : 'Enregistrer'}
                </button>
                <button
                  disabled={savingInterval}
                  onClick={async () => {
                    setSavingInterval(true);
                    await onSaveIntervalleCustom(null);
                    setSavingInterval(false);
                    setShowIntervalModal(false);
                  }}
                  className="flex-1 border border-gray-300 text-gray-600 text-sm font-semibold py-2 rounded-xl hover:bg-gray-50 disabled:opacity-50">
                  Réinitialiser
                </button>
                <button onClick={() => setShowIntervalModal(false)}
                  className="px-3 text-gray-400 hover:text-gray-600 text-xl">×</button>
              </div>
            </div>
          )}
          {(() => { const next = nextHeatDate(chaleurs, espece, intervalleCustom, raceInterval, lastMiseBas); return next ? <NextHeatBanner nextHeat={next} espece={espece} race={race} raceInterval={raceInterval} animalOverride={intervalleCustom} /> : null; })()}
          {reproAdd === 'chaleurs' && (
            <div className="bg-white rounded-2xl p-4 shadow-sm">
              <AddHealthForm saving={savingRepro} onCancel={() => setReproAdd(null)}
                onSave={d => saveRepro('chaleurs', d)} fields={chaleurFields} />
            </div>
          )}
          {chaleurs.length === 0 && !reproAdd && <p className="text-sm text-gray-400 text-center py-8">Aucune chaleur enregistrée</p>}
          {chaleurs.map(r => (
            <div key={r.id} className="bg-white rounded-2xl p-4 shadow-sm">
              {editId === r.id ? (
                <AddHealthForm saving={savingRepro} initial={editData} fields={chaleurFields}
                  onCancel={() => setEditId(null)}
                  onSave={async d => { await updateRepro('chaleurs', r.id, d); setEditId(null); }} />
              ) : (
                <div className="flex items-start gap-3">
                  <div className="flex-1 cursor-pointer" onClick={() => startEdit(r)}>
                    <p className="font-semibold text-sm">
                      {fmtDate(String(r.date ?? ''))}{r.date_fin ? ` → ${fmtDate(String(r.date_fin))}` : ''}
                    </p>
                    {!!r.duree && <p className="text-xs text-gray-500">Durée : {String(r.duree)} jours</p>}
                    {!!r.notes && <p className="text-xs text-gray-400">{String(r.notes)}</p>}
                    <p className="text-xs text-[#0C5C6C] mt-1">Modifier →</p>
                  </div>
                  {!readOnly && <button onClick={() => deleteRepro('chaleurs', r.id)} className="text-red-300 hover:text-red-500 text-lg">×</button>}
                </div>
              )}
            </div>
          ))}
        </div>
      )}

      {subTab === 'saillies' && (
        <div className="space-y-3">
          <div className="flex justify-between items-center">
            <h3 className="font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey,sans-serif' }}>Saillies</h3>
            {!readOnly && <button onClick={() => { setReproAdd(reproAdd === 'saillies' ? null : 'saillies'); setEditId(null); }}
              className="text-sm bg-[#0C5C6C] text-white font-semibold px-3 py-1.5 rounded-full hover:bg-[#094F5D]">+ Ajouter</button>}
          </div>
          {reproAdd === 'saillies' && (
            <div className="bg-white rounded-2xl p-4 shadow-sm">
              <SaillieForm partners={partners} exterieurs={exterieurs} raisonAnimal={raisonAnimal} isMale={isMale} saving={savingRepro} espece={espece}
                onSave={saveSaillie} onCancel={() => setReproAdd(null)} />
            </div>
          )}
          {saillies.length === 0 && !reproAdd && <p className="text-sm text-gray-400 text-center py-8">Aucune saillie enregistrée</p>}
          {saillies.map(r => {
            const sd = parseSaillieDates(r.dates != null ? JSON.stringify(r.dates) : undefined, String(r.date ?? ''));
            const fen = !isMale ? fenetreMiseBas(sd, espece) : null;
            return (
            <div key={r.id} className="bg-white rounded-2xl p-4 shadow-sm">
              {editId === r.id ? (
                <SaillieForm partners={partners} exterieurs={exterieurs} isMale={isMale} saving={savingRepro} initial={editData} espece={espece}
                  onSave={async d => { await updateRepro('saillies', r.id, d); setEditId(null); }}
                  onCancel={() => setEditId(null)} />
              ) : (
                <div className="flex items-start gap-3">
                  <div className="flex-1 cursor-pointer" onClick={() => startEdit(r)}>
                    {sd.length > 1 ? (
                      <div className="text-sm font-semibold leading-snug">
                        {sd.map((d, i) => <div key={i}>Saillie {i + 1} : {fmtDate(d)}</div>)}
                      </div>
                    ) : (
                      <p className="font-semibold text-sm">{fmtDate(String(r.date ?? ''))}</p>
                    )}
                    {fen && (
                      <p className="text-xs text-green-700 mt-0.5">
                        {fen.debut === fen.fin
                          ? `Mise-bas estimée : ${fmtDate(fen.probable)}`
                          : `Fenêtre mise-bas : ${fmtDate(fen.debut)} → ${fmtDate(fen.fin)} · probable ${fmtDate(fen.probable)}`}
                      </p>
                    )}
                    {!!r.nom_partenaire && <p className="text-xs text-gray-600">Partenaire : {String(r.nom_partenaire)}</p>}
                    {!!r.methode && <p className="text-xs text-gray-400">{String(r.methode)}</p>}
                    {!!r.notes && <p className="text-xs text-gray-400">{String(r.notes)}</p>}
                    <p className="text-xs text-[#0C5C6C] mt-1">Modifier →</p>
                  </div>
                  {!readOnly && <button onClick={() => deleteRepro('saillies', r.id)} className="text-red-300 hover:text-red-500 text-lg">×</button>}
                </div>
              )}
            </div>
          ); })}
        </div>
      )}

      {subTab === 'gestations' && !isMale && (
        <div className="space-y-3">
          <div className="flex justify-between items-center">
            <h3 className="font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey,sans-serif' }}>Gestations</h3>
            {!readOnly && <button onClick={() => { setReproAdd(reproAdd === 'gestations' ? null : 'gestations'); setEditId(null); }}
              className="text-sm bg-[#0C5C6C] text-white font-semibold px-3 py-1.5 rounded-full hover:bg-[#094F5D]">+ Ajouter</button>}
          </div>
          {reproAdd === 'gestations' && (
            <div className="bg-white rounded-2xl p-4 shadow-sm">
              <GestationForm espece={espece} saving={savingRepro} onCancel={() => setReproAdd(null)}
                onSave={async d => { await saveRepro('gestations', d); }} />
            </div>
          )}
          {gestations.length === 0 && !reproAdd && <p className="text-sm text-gray-400 text-center py-8">Aucune gestation enregistrée</p>}
          {gestations.map(r => (
            <div key={r.id} className="bg-white rounded-2xl p-4 shadow-sm">
              {editId === r.id ? (
                <GestationForm espece={espece} initial={editData} saving={savingRepro}
                  onCancel={() => setEditId(null)}
                  onSave={async d => {
                    await updateRepro('gestations', r.id, d); setEditId(null);
                    // Mise bas réelle et nés saisis : proposer la portée (miroir appli).
                    const nb = Number((d as Record<string, unknown>).nb_nes ?? 0);
                    if (!readOnly && (d as Record<string, unknown>).date_naissance && nb > 0 && !r.portee_id
                      && window.confirm(`La mise bas est enregistrée avec ${nb} petit${nb > 1 ? 's' : ''}. Créer maintenant la portée (fiches des petits, mère, père, race et date de naissance préremplis) ?`)) {
                      window.location.href = `/mes-animaux/portee?gestation=${encodeURIComponent(r.id)}`;
                    }
                  }} />
              ) : (
                <div className="flex items-start gap-3">
                  <div className="flex-1 cursor-pointer" onClick={() => startEdit(r)}>
                    <div className="flex items-center gap-2 mb-0.5 flex-wrap">
                      <p className="font-semibold text-sm">Conception : {fmtDate(String(r.date ?? ''))}</p>
                      {r.gestation_confirmee != null && (
                        <span className={`text-xs font-semibold px-2 py-0.5 rounded-full ${r.gestation_confirmee ? 'bg-green-100 text-green-700' : 'bg-amber-100 text-amber-700'}`}>
                          {r.gestation_confirmee ? 'Confirmée' : 'À confirmer'}
                        </span>
                      )}
                    </div>
                    {/* Mise bas réelle (rose) : remplace la date prévue, grisée. */}
                    {!!r.date_naissance && <p className="text-sm font-bold" style={{ color: '#D63384' }}>Mise-bas : {fmtDate(String(r.date_naissance))}</p>}
                    {!!r.date_prevue && (() => {
                      const d0 = String(r.date_prevue).substring(0, 10);
                      const d1 = r.date_prevue_fin ? String(r.date_prevue_fin).substring(0, 10) : '';
                      const reelle = !!r.date_naissance;
                      if (!d1 || d1 === d0) return <p className={`text-xs ${reelle ? 'text-gray-300 line-through' : 'text-gray-600'}`}>{reelle ? 'Prévue' : 'Mise-bas prévue'} : {fmtDate(d0)}</p>;
                      const prob = new Date((new Date(d0).getTime() + new Date(d1).getTime()) / 2).toISOString().substring(0, 10);
                      return (
                        <p className={`text-xs ${reelle ? 'text-gray-300 line-through' : 'text-green-700'}`}>
                          Fenêtre mise-bas : {fmtDate(d0)} → {fmtDate(d1)}<br />
                          Date la plus probable : {fmtDate(prob)}
                        </p>
                      );
                    })()}
                    {!!r.nb_attendu && <p className="text-xs text-gray-400">{String(r.nb_attendu)} attendu(s){r.nb_nes ? ` · ${String(r.nb_nes)} né(s)` : ''}</p>}
                    {!!r.notes && <p className="text-xs text-gray-400">{String(r.notes)}</p>}
                    {!!r.portee_id && (
                      <div className="flex flex-wrap items-center gap-3 mt-1" onClick={ev => ev.stopPropagation()}>
                        <span className="text-xs font-semibold text-gray-500">Portée créée</span>
                        <a href={`/mes-animaux/portee/${encodeURIComponent(String(r.portee_id))}`}
                          className="text-xs font-bold text-[#0C5C6C] hover:underline">Voir la portée →</a>
                        {!readOnly && (
                          <button type="button" className="text-xs text-red-600 hover:underline"
                            onClick={async () => {
                              const ap = await apercuAnnulationPortee(r.id);
                              if (!ap) return;
                              if (ap.blocage) { window.alert(`Annulation impossible : ${ap.blocage}\nLes fiches des petits sont à modifier une par une.`); return; }
                              if (!window.confirm(`Annuler la portée ? ${ap.ids.length} fiche${ap.ids.length > 1 ? 's seront supprimées' : ' sera supprimée'} avec tout ce qui y a été saisi (poids, soins…) : ${ap.noms.join(', ')}.\nLa gestation reste, avec la mise bas ; vous pourrez recréer la portée.`)) return;
                              const erreur = await annulerPortee(r.id);
                              if (erreur) { window.alert(erreur); return; }
                              window.location.reload();
                            }}>Annuler la portée</button>
                        )}
                      </div>
                    )}
                    <p className="text-xs text-[#0C5C6C] mt-1">Modifier →</p>
                  </div>
                  {!readOnly && <button onClick={() => deleteRepro('gestations', r.id)} className="text-red-300 hover:text-red-500 text-lg">×</button>}
                </div>
              )}
              {/* Mise bas et nés saisis, portée pas encore créée. */}
              {editId !== r.id && !readOnly && !!r.date_naissance && Number(r.nb_nes ?? 0) > 0 && !r.portee_id && (
                <a href={`/mes-animaux/portee?gestation=${encodeURIComponent(r.id)}`}
                  className="mt-2 inline-block text-sm font-bold px-3 py-1.5 rounded-xl border" style={{ color: '#D63384', borderColor: '#D63384' }}>
                  Créer la portée ({String(r.nb_nes)} né{Number(r.nb_nes) > 1 ? 's' : ''})
                </a>
              )}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

// ─── Weight chart (SVG) ───────────────────────────────────────────────────────

function WeightChartSVG({ data, isJuvenile, dateNaissance }: {
  data: { date?: unknown; valeur?: unknown }[];
  isJuvenile: boolean;
  dateNaissance?: string;
}) {
  const [hovered, setHovered] = useState<number | null>(null);
  const W = 400, H = 160, L = 44, T = 20, R = 12, B = 30;
  const w = W - L - R, h = H - T - B;

  const vals = data.map(d => parseFloat(String(d.valeur ?? '0')) || 0);
  const minY = Math.min(...vals), maxY = Math.max(...vals);
  const rangeY = maxY - minY < 0.01 ? 1 : (maxY - minY) * 1.2;
  const baseY = minY - rangeY * 0.1;

  const pts = vals.map((v, i) => ({
    x: L + (vals.length < 2 ? w / 2 : i * w / (vals.length - 1)),
    y: T + h - ((v - baseY) / rangeY) * h,
    val: v, i,
  }));

  const xLabel = (i: number) => {
    const raw = String(data[i].date ?? '');
    if (!raw) return '';
    const dt = new Date(raw);
    if (isNaN(dt.getTime())) return '';
    if (isJuvenile && dateNaissance) {
      const days = Math.floor((dt.getTime() - new Date(dateNaissance).getTime()) / 86400000);
      if (days < 14) return `${days}j`;
      if (days < 90) return `${Math.round(days / 7)}sem`;
      return `${Math.round(days / 30)}m`;
    }
    return dt.toLocaleDateString('fr-FR', { day: '2-digit', month: '2-digit' });
  };

  const linePath = pts.map((p, i) => `${i === 0 ? 'M' : 'L'}${p.x.toFixed(1)},${p.y.toFixed(1)}`).join(' ');
  const areaPath = `M${pts[0].x.toFixed(1)},${T + h} ${pts.map(p => `L${p.x.toFixed(1)},${p.y.toFixed(1)}`).join(' ')} L${pts[pts.length - 1].x.toFixed(1)},${T + h} Z`;

  const gridLines = Array.from({ length: 5 }, (_, g) => ({
    yVal: baseY + g * rangeY / 4, yPx: T + h - g * h / 4,
  }));

  const step = Math.ceil((vals.length - 1) / 4) || 1;
  const labelIdxs = new Set([0, vals.length - 1]);
  for (let i = step; i < vals.length - 1; i += step) labelIdxs.add(i);

  const tip = hovered !== null ? pts[hovered] : null;

  return (
    <div className="px-4 pt-3 pb-1">
      <p className="text-xs font-semibold text-[#5F9EAA] mb-1">
        {isJuvenile ? 'Courbe de croissance' : 'Évolution du poids'}
      </p>
      <svg viewBox={`0 0 ${W} ${H}`} className="w-full" style={{ height: 160 }}>
        <defs>
          <linearGradient id="wg" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="#5F9EAA" stopOpacity="0.18" />
            <stop offset="100%" stopColor="#5F9EAA" stopOpacity="0" />
          </linearGradient>
        </defs>
        {gridLines.map(({ yVal, yPx }, g) => (
          <g key={g}>
            <line x1={L} y1={yPx} x2={W - R} y2={yPx} stroke="#F0F0F0" strokeWidth="1" />
            <text x={L - 4} y={yPx + 3} textAnchor="end" fontSize="9" fill="#BBBBBB" fontFamily="system-ui">
              {fmtPoids(yVal < 0 ? 0 : yVal)}
            </text>
          </g>
        ))}
        <path d={areaPath} fill="url(#wg)" />
        <path d={linePath} fill="none" stroke="#5F9EAA" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round" />
        {pts.map(p => (
          <g key={p.i} onMouseEnter={() => setHovered(p.i)} onMouseLeave={() => setHovered(null)} style={{ cursor: 'pointer' }}>
            <circle cx={p.x} cy={p.y} r={hovered === p.i ? 5.5 : 3.5} fill="#5F9EAA" />
            <circle cx={p.x} cy={p.y} r={hovered === p.i ? 3.5 : 2} fill="white" />
          </g>
        ))}
        {pts.filter(p => labelIdxs.has(p.i)).map(p => (
          <text key={p.i} x={p.x} y={T + h + 16} textAnchor="middle" fontSize="9" fill="#BBBBBB" fontFamily="system-ui">
            {xLabel(p.i)}
          </text>
        ))}
        {tip && (() => {
          const l1 = poidsLabel(tip.val), l2 = xLabel(tip.i);
          const tw = Math.max(l1.length, l2.length) * 6.5 + 14;
          const th2 = 36;
          let tx = tip.x - tw / 2, ty = tip.y - th2 - 10;
          if (tx < L) tx = L;
          if (tx + tw > W - R) tx = W - R - tw;
          if (ty < T) ty = tip.y + 10;
          return (
            <g>
              <rect x={tx} y={ty} width={tw} height={th2} rx="6" fill="#5F9EAA" />
              <text x={tx + tw / 2} y={ty + 13} textAnchor="middle" fontSize="11" fill="white" fontWeight="700" fontFamily="system-ui">{l1}</text>
              <text x={tx + tw / 2} y={ty + 27} textAnchor="middle" fontSize="9" fill="rgba(255,255,255,0.8)" fontFamily="system-ui">{l2}</text>
            </g>
          );
        })()}
      </svg>
    </div>
  );
}

// ─── Co-propriétaires (profils particuliers) ──────────────────────────────────

interface CoproRow {
  id: string; uid_proprio: string; profile_id_proprio: string | null;
  role_proprio: string; statut: string; transfert_principal_propose: boolean;
  invite_par_profile_id: string | null; _name?: string;
}

function CoproprietairesSection({ animalId, animalNom, userUid }: {
  animalId: string; animalNom: string; userUid?: string;
}) {
  const [myProfileId, setMyProfileId] = useState<string | null>(null);
  const [myName, setMyName] = useState('Un propriétaire');
  const [rows, setRows] = useState<CoproRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [showSearch, setShowSearch] = useState(false);
  const [q, setQ] = useState('');
  const [searching, setSearching] = useState(false);
  const [searchDone, setSearchDone] = useState(false);
  const [results, setResults] = useState<{ uid: string; profileId: string; name: string; email: string }[]>([]);

  const load = useCallback(async () => {
    if (!userUid) return;
    setLoading(true);
    let pid = myProfileId;
    if (!pid) {
      const { data: me } = await supabase.from('user_profiles_complet')
        .select('id, firstname, lastname, nom').eq('uid', userUid).eq('profile_type', 'particulier').maybeSingle();
      pid = (me?.id as string) ?? null;
      setMyProfileId(pid);
      const n = `${me?.firstname ?? ''} ${me?.lastname ?? ''}`.trim() || (me?.nom as string) || '';
      if (n) setMyName(n);
    }
    const { data } = await supabase.from('animaux_proprietes')
      .select('id, uid_proprio, profile_id_proprio, role_proprio, statut, transfert_principal_propose, invite_par_profile_id')
      .eq('animal_id', animalId).is('date_fin', null).in('statut', ['actif', 'invite']);
    const list = (data ?? []) as CoproRow[];
    const ids = [...new Set(list.filter(r => r.statut === 'actif' && r.profile_id_proprio).map(r => r.profile_id_proprio as string))];
    if (ids.length) {
      const { data: profs } = await supabase.from('user_profiles_complet').select('id, firstname, lastname, nom').in('id', ids);
      const byId = new Map((profs ?? []).map(p => [p.id as string, `${p.firstname ?? ''} ${p.lastname ?? ''}`.trim() || (p.nom as string) || 'Propriétaire']));
      list.forEach(r => { r._name = byId.get(r.profile_id_proprio ?? '') ?? 'Propriétaire'; });
    }
    list.sort((a, b) => (a.role_proprio === 'principal' ? 0 : a.statut === 'actif' ? 1 : 2) - (b.role_proprio === 'principal' ? 0 : b.statut === 'actif' ? 1 : 2));
    setRows(list);
    setLoading(false);
  }, [animalId, userUid, myProfileId]);

  useEffect(() => { load(); }, [load]);

  const myRow = rows.find(r => r.profile_id_proprio === myProfileId);
  const amPrincipal = myRow?.role_proprio === 'principal' && myRow?.statut === 'actif';
  const myInvite = rows.find(r => r.uid_proprio === userUid && r.statut === 'invite');
  const transfertPourMoi = myRow?.transfert_principal_propose === true && myRow?.statut === 'actif';

  async function notify(uid: string, profileId: string | null, type: string, title: string, body: string) {
    try {
      await supabase.from('notifications').insert({
        uid, type, title, body,
        ...(profileId ? { profile_id: profileId, recipient_profile_id: profileId } : {}),
        data: { animal_id: animalId, animal_nom: animalNom }, read: false, created_at: new Date().toISOString(),
      });
    } catch { /* noop */ }
  }

  async function run(fn: () => Promise<void>) {
    if (busy) return;
    setBusy(true);
    try { await fn(); await load(); } catch (e) { alert(`Erreur : ${e instanceof Error ? e.message : e}`); }
    finally { setBusy(false); }
  }

  async function search() {
    const term = q.trim();
    if (term.length < 3) return;
    setSearching(true); setSearchDone(true);
    let users: { uid: string; firstname: string; lastname: string; email: string }[] = [];
    if (term.includes('@')) {
      const found = await trouverUtilisateurParEmail(term);
      users = (found ? [found] : []) as typeof users;
    } else {
      const { data } = await supabase.from('users_complet').select('uid, firstname, lastname, email').or(`firstname.ilike.%${term}%,lastname.ilike.%${term}%`).limit(15);
      users = (data ?? []) as typeof users;
    }
    users = users.filter(u => u.uid !== userUid);
    const uids = users.map(u => u.uid);
    const profByUid = new Map<string, string>();
    if (uids.length) {
      const { data: profs } = await supabase.from('user_profiles_complet').select('uid, id').in('uid', uids).eq('profile_type', 'particulier');
      (profs ?? []).forEach(p => profByUid.set(p.uid as string, p.id as string));
    }
    setResults(users.filter(u => profByUid.has(u.uid)).map(u => ({
      uid: u.uid, profileId: profByUid.get(u.uid)!, email: u.email,
      name: `${u.firstname ?? ''} ${u.lastname ?? ''}`.trim() || 'Utilisateur PetsMatch',
    })));
    setSearching(false);
  }

  function invite(picked: { uid: string; profileId: string; name: string }) {
    if (rows.some(r => r.uid_proprio === picked.uid)) {
      alert('Cette personne est déjà propriétaire ou invitée.');
      return;
    }
    return run(async () => {
      await supabase.from('animaux_proprietes').upsert({
        animal_id: animalId, uid_proprio: picked.uid, profile_id_proprio: picked.profileId,
        role_proprio: 'secondaire', statut: 'invite', transfert_principal_propose: false,
        date_debut: new Date().toISOString().slice(0, 10), date_fin: null,
        invite_par_profile_id: myProfileId, invite_le: new Date().toISOString(), accepte_le: null,
      }, { onConflict: 'animal_id,uid_proprio' });
      await notify(picked.uid, picked.profileId, 'coproprio_invitation', 'Invitation de co-propriété',
        `${myName} vous invite à co-gérer la fiche de ${animalNom}.`);
      setShowSearch(false); setQ(''); setResults([]); setSearchDone(false);
    });
  }

  const repondreInvite = (accepte: boolean) => run(async () => {
    if (!myInvite) return;
    await supabase.from('animaux_proprietes').update({
      statut: accepte ? 'actif' : 'refuse', ...(accepte ? { accepte_le: new Date().toISOString() } : {}),
    }).eq('id', myInvite.id);
    if (myInvite.invite_par_profile_id) {
      const { data: inv } = await supabase.from('user_profiles_complet').select('uid').eq('id', myInvite.invite_par_profile_id).maybeSingle();
      if (inv?.uid) await notify(inv.uid as string, myInvite.invite_par_profile_id,
        accepte ? 'coproprio_invitation_acceptee' : 'coproprio_invitation_refusee',
        accepte ? 'Invitation acceptée' : 'Invitation refusée',
        accepte ? `${myName} co-gère désormais ${animalNom}.` : `${myName} a refusé de co-gérer ${animalNom}.`);
    }
  });

  const principalRow = rows.find(r => r.role_proprio === 'principal');

  return (
    <div className="rounded-2xl border border-[#6E9E57]/20 bg-[#6E9E57]/5 p-4">
      <div className="flex items-center gap-2 mb-1">
        <span className="text-base">👥</span>
        <p className="font-bold text-sm text-[#4a7a37]" style={{ fontFamily: 'Galey, sans-serif' }}>Propriétaires</p>
      </div>
      <p className="text-xs text-gray-500 mb-3">
        Les co-propriétaires ont accès à toute la fiche, en lecture et écriture. Le principal est le référent I-CAD.
      </p>

      {myInvite && (
        <div className="rounded-xl bg-[#EAF2F4] border border-[#0C5C6C]/25 p-3 mb-3">
          <p className="text-sm font-bold text-[#1F2A2E]">Vous êtes invité·e à co-gérer cette fiche</p>
          <p className="text-xs text-gray-600 mb-2">En acceptant, vous aurez un accès complet en lecture et écriture.</p>
          <div className="flex gap-2">
            <button disabled={busy} onClick={() => repondreInvite(true)} className="text-xs font-semibold px-3 py-1.5 rounded-xl bg-[#0C5C6C] text-white disabled:opacity-50">Accepter</button>
            <button disabled={busy} onClick={() => repondreInvite(false)} className="text-xs font-semibold px-3 py-1.5 rounded-xl border border-gray-300 text-gray-600 disabled:opacity-50">Refuser</button>
          </div>
        </div>
      )}

      {transfertPourMoi && (
        <div className="rounded-xl bg-[#EAF2F4] border border-[#0C5C6C]/25 p-3 mb-3">
          <p className="text-sm font-bold text-[#1F2A2E]">On vous propose de devenir propriétaire principal</p>
          <p className="text-xs text-gray-600 mb-2">Vous deviendrez le référent I-CAD de cet animal.</p>
          <div className="flex gap-2">
            <button disabled={busy} onClick={() => run(async () => {
              await supabase.rpc('transferer_proprietaire_principal', { p_animal_id: animalId, p_nouveau_profile_id: myProfileId });
              if (principalRow?.uid_proprio) await notify(principalRow.uid_proprio, principalRow.profile_id_proprio, 'coproprio_transfert_accepte', 'Transfert de propriété accepté', `${myName} est maintenant le propriétaire principal de ${animalNom}.`);
              alert('Vous êtes propriétaire principal. Pensez à mettre à jour la déclaration I-CAD : PetsMatch ne modifie pas le fichier national automatiquement.');
            })} className="text-xs font-semibold px-3 py-1.5 rounded-xl bg-[#0C5C6C] text-white disabled:opacity-50">Accepter</button>
            <button disabled={busy} onClick={() => run(async () => {
              await supabase.from('animaux_proprietes').update({ transfert_principal_propose: false }).eq('id', myRow!.id);
              if (principalRow?.uid_proprio) await notify(principalRow.uid_proprio, principalRow.profile_id_proprio, 'coproprio_transfert_accepte', 'Transfert de propriété refusé', `${myName} préfère rester co-propriétaire de ${animalNom}.`);
            })} className="text-xs font-semibold px-3 py-1.5 rounded-xl border border-gray-300 text-gray-600 disabled:opacity-50">Refuser</button>
          </div>
        </div>
      )}

      {loading ? (
        <p className="text-xs text-gray-400 py-3">Chargement…</p>
      ) : (
        <div className="space-y-2">
          {rows.map(r => {
            const isPrincipal = r.role_proprio === 'principal';
            const isInvite = r.statut === 'invite';
            const isMe = r.profile_id_proprio === myProfileId;
            return (
              <div key={r.id} className="flex items-center justify-between bg-white rounded-xl px-3 py-2 shadow-sm">
                <div>
                  <p className="text-sm font-semibold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>
                    {isInvite ? 'Invitation envoyée' : r._name}{isMe ? ' (vous)' : ''}
                  </p>
                  <span className={`text-[10px] font-bold px-2 py-0.5 rounded-full ${
                    isInvite ? 'bg-amber-100 text-amber-700' : isPrincipal ? 'bg-[#EAF2F4] text-[#0C5C6C]' : 'bg-[#EFF4EA] text-[#4a7a37]'
                  }`}>
                    {isInvite ? 'En attente' : isPrincipal ? 'Principal · I-CAD' : 'Co-propriétaire'}
                  </span>
                </div>
                {amPrincipal && !isPrincipal && (
                  <div className="flex gap-2">
                    {isInvite ? (
                      <button disabled={busy} onClick={() => run(async () => { await supabase.from('animaux_proprietes').delete().eq('id', r.id); })}
                        className="text-xs font-semibold px-3 py-1.5 rounded-xl border border-red-200 text-red-500 disabled:opacity-50">Annuler</button>
                    ) : (
                      <>
                        {!r.transfert_principal_propose && (
                          <button disabled={busy} onClick={() => run(async () => {
                            await supabase.from('animaux_proprietes').update({ transfert_principal_propose: true }).eq('id', r.id);
                            await notify(r.uid_proprio, r.profile_id_proprio, 'coproprio_transfert_propose', 'Proposition : devenir propriétaire principal', `${myName} vous propose de devenir le propriétaire principal de ${animalNom}.`);
                          })} className="text-xs font-semibold px-3 py-1.5 rounded-xl border border-[#0C5C6C]/30 text-[#0C5C6C] disabled:opacity-50">Rendre principal</button>
                        )}
                        <button disabled={busy} onClick={() => run(async () => {
                          await supabase.from('animaux_proprietes').delete().eq('id', r.id);
                          await notify(r.uid_proprio, r.profile_id_proprio, 'coproprio_retire', 'Co-propriété retirée', `Vous n'êtes plus co-propriétaire de ${animalNom}.`);
                        })} className="text-xs font-semibold px-3 py-1.5 rounded-xl border border-red-200 text-red-500 disabled:opacity-50">Retirer</button>
                      </>
                    )}
                  </div>
                )}
              </div>
            );
          })}

          {amPrincipal && (
            showSearch ? (
              <div className="bg-white rounded-xl p-3 shadow-sm">
                <div className="flex gap-2">
                  <input value={q} onChange={e => setQ(e.target.value)} onKeyDown={e => e.key === 'Enter' && search()}
                    placeholder="E-mail exact ou nom" className="flex-1 border border-gray-200 rounded-lg px-3 py-1.5 text-sm" />
                  <button disabled={searching} onClick={search} className="text-xs font-semibold px-3 py-1.5 rounded-lg bg-[#6E9E57] text-white disabled:opacity-50">OK</button>
                </div>
                {searching && <p className="text-xs text-gray-400 mt-2">Recherche…</p>}
                {searchDone && !searching && results.length === 0 && <p className="text-xs text-gray-400 mt-2">Aucun compte trouvé.</p>}
                {results.map(u => (
                  <button key={u.uid} onClick={() => invite(u)} className="w-full text-left mt-2 flex items-center justify-between hover:bg-gray-50 rounded-lg px-2 py-1.5">
                    <span><span className="text-sm font-medium text-[#1F2A2E]">{u.name}</span><span className="block text-xs text-gray-400">{u.email}</span></span>
                    <span className="text-[#6E9E57] text-lg">＋</span>
                  </button>
                ))}
                <button onClick={() => { setShowSearch(false); setQ(''); setResults([]); setSearchDone(false); }} className="text-xs text-gray-400 mt-2">Annuler</button>
              </div>
            ) : (
              <button onClick={() => setShowSearch(true)} className="w-full text-sm font-semibold py-2 rounded-xl bg-[#6E9E57] text-white" style={{ fontFamily: 'Galey, sans-serif' }}>
                + Inviter un co-propriétaire
              </button>
            )
          )}

          {!amPrincipal && myRow?.statut === 'actif' && (
            <button disabled={busy} onClick={() => run(async () => {
              await supabase.from('animaux_proprietes').delete().eq('id', myRow!.id);
              if (principalRow?.uid_proprio) await notify(principalRow.uid_proprio, principalRow.profile_id_proprio, 'coproprio_quitte', 'Un co-propriétaire a quitté', `${myName} ne co-gère plus la fiche de ${animalNom}.`);
            })} className="w-full text-sm font-medium py-2 rounded-xl border border-red-200 text-red-500 disabled:opacity-50">
              Quitter la copropriété
            </button>
          )}
        </div>
      )}
    </div>
  );
}

// ─── Page principale ──────────────────────────────────────────────────────────

function AnimalFichePageInner() {
  // /mes-animaux/ajouter (création) n'a pas de segment [id] : mode création,
  // même fiche (mêmes champs) qu'en modification.
  const id = useParams<{ id?: string }>().id ?? 'ajouter';
  // Puce déjà enregistrée à la création : proposer de récupérer la fiche.
  const [verifPuce, setVerifPuce] = useState<VerifPuce | null>(null);
  // Stérilisation d'un reproducteur (actif ou futur) : nouveau statut à confirmer.
  const [choixSteril, setChoixSteril] = useState<{ options: { vers: Destination; label: string }[]; resolve: (d: Destination | null) => void } | null>(null);
  const demanderStatutApresSterilisation = (options: { vers: Destination; label: string }[]) =>
    new Promise<Destination | null>(resolve => setChoixSteril({ options, resolve }));
  const [puceVerifiee, setPuceVerifiee] = useState('');
  const { user, userData, availableProfiles } = useAuth();
  const activeProfileId = useActiveProfile();
  const router = useRouter();
  // Partage de la fiche (lien + QR code, onglets au choix).
  const [partageOuvert, setPartageOuvert] = useState(false);
  // Profil actif particulier : pas de vente ni de réservation, seulement
  // confier l'animal à une association (abandon).
  const profilActif = activeProfileId
    ? availableProfiles.find(p => p.id === activeProfileId)
    : availableProfiles.find(p => p.is_main);
  const estParticulier = profilActif?.profile_type === 'particulier';
  // uid Firebase réel du propriétaire du profil actif (élevage) — jamais
  // forcément user.uid : un cogérant (elevage_cogerants) a un uid différent
  // du gérant. Pour un animal déjà chargé, `animal.uid_eleveur` (lu
  // directement depuis la ligne animaux) est encore plus fiable et prime.
  const [ownerUid, setOwnerUid] = useState<string | null>(null);
  useEffect(() => {
    if (!user) { setOwnerUid(null); return; }
    let cancelled = false;
    (async () => {
      let resolved = user.uid;
      if (activeProfileId) {
        const { data } = await supabase.from('user_profiles_complet').select('uid').eq('id', activeProfileId).maybeSingle();
        resolved = (data?.uid as string | undefined) ?? user.uid;
      }
      if (!cancelled) setOwnerUid(resolved);
    })();
    return () => { cancelled = true; };
  }, [user, activeProfileId]);
  const searchParams = useSearchParams();
  const isEleveur = userData?.isElevage === true;
  // isOwner = l'utilisateur est bien le propriétaire de cet animal (pas juste un employé)
  // Déterminé après chargement de l'animal (voir useMemo ci-dessous)
  const isNew = id === 'ajouter';

  // Deep-link depuis une notification santé (rappel vaccin/vermifuge/
  // antiparasitaire) : ?tab=sante&cat=antiparasitaires ouvre directement
  // l'onglet et déplie/scrolle la bonne section, au lieu de forcer l'usager
  // à retrouver la catégorie lui-même.
  const tabParam = searchParams.get('tab');
  const catParam = searchParams.get('cat');
  // ?rappel=<id> : ouvre directement le formulaire de rappel de cette entrée.
  const rappelParam = searchParams.get('rappel');
  // ?cr=<id> (notification « compte rendu ») : ce compte rendu déplié et mis en avant.
  const crParam = searchParams.get('cr');
  const rappelOuvertRef = useRef(false);

  // ── État identité
  const [loading, setLoading] = useState(!isNew);
  const [saving, setSaving] = useState(false);
  const [editing, setEditing] = useState(isNew);
  const [tab, setTab] = useState<'identite'|'sante'|'repro'|'alimentation'|'consultations'|'documents'|'education'|'pension'>(
    (['sante', 'repro', 'education', 'pension', 'documents'] as const).includes(tabParam as never)
      ? (tabParam as 'sante') : 'identite'
  );

  const [animal, setAnimal] = useState<Animal>({ id:'', espece:'chien', sexe:'male' });
  // Recherche d'un contact PetsMatch pour Contacts urgence
  const [showContactSearch, setShowContactSearch] = useState(false);
  const [contactQuery, setContactQuery] = useState('');
  const [contactResults, setContactResults] = useState<{ nom: string; tel: string }[]>([]);
  const [contactSearching, setContactSearching] = useState(false);
  const [contactSearchDone, setContactSearchDone] = useState(false);
  // Propriétaire courant selon animaux_proprietes (date_fin IS NULL) — source
  // de vérité pour la propriété (voir migration_fix_animaux_proprietes_
  // unique_constraint.sql), contrairement à animaux.uid_eleveur/uid_
  // proprietaire qui ne bougent pas forcément à chaque cession/transfert.
  const [currentProprioUid, setCurrentProprioUid] = useState<string | null>(null);
  // Le viewer a possédé l'animal (ligne clôturée) et n'en est plus
  // propriétaire : animal cédé puis repris par une asso / un élevage.
  const [estAncienProprio, setEstAncienProprio] = useState(false);
  // Cogérance (elevage_cogerants) : un cogérant actif a exactement les mêmes
  // droits que le gérant principal sur les animaux de l'élevage — lire,
  // éditer, céder. Miroir de signer-contrat/[token]/page.tsx::isCogerantActif.
  const [isCogerantActif, setIsCogerantActif] = useState(false);
  useEffect(() => {
    const gerantUid = animal.uid_eleveur;
    if (!user || !gerantUid || gerantUid === user.uid) { setIsCogerantActif(false); return; }
    let cancelled = false;
    supabase.from('elevage_cogerants').select('id')
      .eq('uid_gerant', gerantUid).eq('uid_cogerant', user.uid)
      .eq('statut', 'actif').is('date_fin', null).maybeSingle()
      .then(({ data }) => { if (!cancelled) setIsCogerantActif(!!data); });
    return () => { cancelled = true; };
  }, [animal.uid_eleveur, user]);
  const steriliseSavedRef = useRef(false);
  // Parents tels qu'enregistrés : corrigés sur un petit d'une portée, ils
  // sont reportés sur ses frères et sœurs (même portée = mêmes parents).
  const parentsSavedRef = useRef('');
  // Poids lu à l'ouverture : seul un poids modifié est renvoyé à l'enregistrement.
  const poidsSavedRef = useRef<number | null>(null);
  const [breeds, setBreeds] = useState<string[]>([]);

  // ── Cession
  const [showCession, setShowCession] = useState(false);
  const [cessionEnCours, setCessionEnCours] = useState<Record<string, unknown> | null>(null);
  const [confirmingCession, setConfirmingCession] = useState(false);
  const [revokingCession, setRevokingCession] = useState(false);
  const [editingCession, setEditingCession] = useState(false);

  // ── Réservation (avant cession)
  const [showReservation, setShowReservation] = useState(false);
  const [reservation, setReservation] = useState<Reservation | null>(null);
  const [cancelingReservation, setCancelingReservation] = useState(false);

  // ── État enregistre entrée/sortie
  const [showRegistre, setShowRegistre] = useState(false);
  const [mouvements, setMouvements] = useState<{id:string;type:string;date_mouvement:string;motif?:string;provenance_qualite?:string;provenance_nom?:string;destinataire_qualite?:string;destinataire_nom?:string}[]>([]);
  const [showAddMvt, setShowAddMvt] = useState(false);
  const [mvtForm, setMvtForm] = useState({type:'entree',date:new Date().toISOString().slice(0,10),motif:'',provQualite:'',provNom:'',destQualite:'',destNom:'',notes:''});
  const [savingMvt, setSavingMvt] = useState(false);

  // ── État alerte perdue
  const [alerteId, setAlerteId] = useState<string|null>(null);
  const [alerteStatut, setAlerteStatut] = useState<string|null>(null);

  // ── État santé
  const [health, setHealth] = useState<Record<string, HealthRecord[]>>({
    vaccinations:[], traitements:[], visites:[], vermifuges:[], antiparasitaires:[], chirurgies:[], allergies:[], poids:[]
  });
  const [addOpen, setAddOpen] = useState<string|null>(null);
  // Traitement dont on ajoute l'étape suivante (posologie progressive).
  const [etapeDe, setEtapeDe] = useState<HealthRecord | null>(null);
  const [savingHealth, setSavingHealth] = useState(false);
  const [optsVermifuge, setOptsVermifuge] = useState<OptionsVermifuge>(optionsVermifugeVides());
  const [optsAntiparasitaire, setOptsAntiparasitaire] = useState<OptionsVermifuge>(optionsVermifugeVides());
  const [editPoids, setEditPoids] = useState<string|null>(null);
  // "+ Rappel" sur un vaccin : pré-remplit le formulaire d'ajout avec le
  // même vaccin/vétérinaire, il ne reste qu'à changer date et lot.
  const [rappelPrefill, setRappelPrefill] = useState<Record<string,string>|null>(null);
  // « + Étape suivante » : le formulaire s'ouvre en haut de la rubrique — souvent
  // hors de l'écran quand le soin est plus bas dans la liste. On y amène la page.
  // (« + Rappel » s'ouvre dans une fenêtre : addFormModal.)
  const allerAuFormulaire = (sectionId: string) => {
    setTimeout(() => document.getElementById(sectionId)?.scrollIntoView({ behavior: 'smooth', block: 'start' }), 50);
  };

  // ── État documents vétérinaires
  const [ordonnances, setOrdonnances] = useState<HealthRecord[]>([]);
  const [radios, setRadios] = useState<HealthRecord[]>([]);
  const [crs, setCrs] = useState<HealthRecord[]>([]);
  // Bilans morphologiques (ex-onglet Morphologie) : carnet › Comptes rendus
  // Soins & Rééducation (comptes rendus de séance partagés) — cartes + filtres
  // Comptes rendus de toilettage que le salon a choisi de partager.
  // Comptes rendus faits par les pros eux-mêmes (PDF / photo chargés : documents_animaux « compte_rendu_pro »).
  const [docsPro, setDocsPro] = useState<{ id: string; titre: string | null; url: string; created_at: string; _pro?: string }[]>([]);
  const [toilettagesCr, setToilettagesCr] = useState<{ id: string; date_seance: string; travaux: string[] | null; compte_rendu: string | null; conseils_pelage?: string | null; finition?: string | null; produits?: string | null; _pro?: string }[]>([]);
  const [morphos, setMorphos] = useState<{ id: string; date: string; type_suivi: string; source?: string | null; intitule?: string | null; _pro?: string; _categorie?: string }[]>([]);
  const [filtreSoins, setFiltreSoins] = useState('tous');
  const [addDocOpen, setAddDocOpen] = useState<string|null>(null);
  const [savingDoc, setSavingDoc] = useState(false);
  const [vetNames, setVetNames] = useState<Record<string,string>>({});

  // ── Accès vétérinaires (animal_access)
  const [vetAcces, setVetAcces] = useState<{id:string;pro_profile_id:string;vet_nom:string;statut:string;granted_at?:string;profile_type?:string}[]>([]);
  const [vetAccesSaving, setVetAccesSaving] = useState<string|null>(null);
  const [hasPensionUpdates, setHasPensionUpdates] = useState(false);
  const [hasEducationRapports, setHasEducationRapports] = useState(false);
  const [showEducationRapports, setShowEducationRapports] = useState(false);
  const [educationRapports, setEducationRapports] = useState<{ id: string; date_seance: string; contenu: string; exercices_conseilles: string | null }[]>([]);
  const [showJournal, setShowJournal] = useState(false);

  // ── État repro
  const [chaleurs, setChaleurs] = useState<HealthRecord[]>([]);
  const [saillies, setSaillies] = useState<HealthRecord[]>([]);
  const [gestations, setGestations] = useState<HealthRecord[]>([]);
  const [reproAdd, setReproAdd] = useState<string|null>(null);
  const [savingRepro, setSavingRepro] = useState(false);
  const [isEmployeOfOwner, setIsEmployeOfOwner] = useState(false);
  const [employePerms, setEmployePerms] = useState<string[]>([]);

  // ── État documents
  const [uploading, setUploading] = useState(false);
  const [pendingDocType, setPendingDocType] = useState<string>('autre');
  const [uploadingPedigree, setUploadingPedigree] = useState(false);
  const [photoUploading, setPhotoUploading] = useState(false);
  const [cropSrc, setCropSrc] = useState<string | null>(null);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [nomElevage, setNomElevage] = useState('');
  const [adresseElevage, setAdresseElevage] = useState('');
  const [toutesFemelles, setToutesFemelles] = useState<{id:string;nom:string;nom_pedigree?:string;identification?:string;race?:string;photo_url?:string;date_naissance?:string}[]>([]);
  // Mère proposée : reproductrice active, ou retraitée après la naissance de
  // l'animal (données anciennes) — jamais cédée (lib/reproducteurs).
  const mesFemelles = toutesFemelles.filter(f => parentPossible(f as Parameters<typeof parentPossible>[0], animal.date_naissance));
  const [showMerePicker, setShowMerePicker] = useState(false);
  const [mereSearch, setMereSearch] = useState('');
  const [tousMales, setTousMales] = useState<{id:string;nom:string;nom_pedigree?:string;identification?:string;race?:string;photo_url?:string;date_naissance?:string}[]>([]);
  // Père proposé parmi mes chiens : reproducteur actif, ou retraité après la naissance de l'animal.
  const mesMales = tousMales.filter(f => parentPossible(f as Parameters<typeof parentPossible>[0], animal.date_naissance));
  const [showPerePicker, setShowPerePicker] = useState(false);
  const [pereSearch, setPereSearch] = useState('');
  // Rattachement par puce : recherche l'animal (tous propriétaires confondus,
  // ex. saillie extérieure) correspondant au numéro de puce saisi, pour
  // permettre plus tard une vraie généalogie inter-éleveurs.
  const [perePuceMatch, setPerePuceMatch] = useState<{id:string;nom:string;race?:string}|null>(null);
  const [merePuceMatch, setMerePuceMatch] = useState<{id:string;nom:string;race?:string}|null>(null);

  // ── Chargement
  const loadAnimal = useCallback(async () => {
    if (!user || isNew) return;
    const { data } = await supabase.from('animaux').select('*').eq('id', id).single();
    if (data) {
      setAnimal(data as Animal);
      steriliseSavedRef.current = data.sterilise === true;
      parentsSavedRef.current = JSON.stringify(CHAMPS_PARENTS.map(k => String((data as Record<string, unknown>)[k] ?? '').trim()));
      poidsSavedRef.current = poidsKg(data.poids);
      supabase.from('animaux_proprietes').select('uid_proprio')
        .eq('animal_id', id).is('date_fin', null).maybeSingle()
        .then(({ data: prop }) => setCurrentProprioUid(prop?.uid_proprio ?? null));
      supabase.from('animaux_proprietes').select('date_fin')
        .eq('animal_id', id).eq('uid_proprio', user.uid).eq('statut', 'actif')
        .then(({ data: mesLignes }) => {
          const l = mesLignes ?? [];
          setEstAncienProprio(l.length > 0 && l.every(r => r.date_fin != null));
        });
      if (data.uid_eleveur && data.uid_eleveur !== user.uid) {
        // Employé : relation résolue par le PROFIL propriétaire de l'animal
        // (animaux_proprietes.profile_id_proprio, sinon animaux.profile_id) —
        // jamais par le seul uid de l'employeur, qui peut avoir plusieurs
        // profils (élevage, pension, association…) avec des droits différents.
        // Les relations employé sont portées par le profil particulier de
        // l'employé (resoudreEmployeur), quel que soit son profil actif.
        const { data: propRow } = await supabase.from('animaux_proprietes')
          .select('profile_id_proprio')
          .eq('animal_id', data.id).eq('uid_proprio', data.uid_eleveur).is('date_fin', null)
          .not('profile_id_proprio', 'is', null)
          .limit(1).maybeSingle();
        const profilProprio = (propRow?.profile_id_proprio as string | undefined) ?? (data.profile_id as string | undefined) ?? '';
        const ctx = profilProprio ? await resoudreEmployeur(profilProprio, user.uid) : null;
        if (ctx) {
          setIsEmployeOfOwner(true);
          setEmployePerms(ctx.perms);
        }
      }
    }
    setLoading(false);
  }, [id, user, isNew, activeProfileId]);

  const loadHealth = useCallback(async () => {
    if (!id || isNew) return;
    const tables = ['vaccinations','traitements','visites','vermifuges','antiparasitaires','chirurgies','allergies','poids'];
    const results = await Promise.all(
      tables.map(t => supabase.from(t).select('*').eq('animal_id', id).order('date', { ascending: false }))
    );
    const newHealth: Record<string,HealthRecord[]> = {};
    tables.forEach((t,i) => { newHealth[t] = (results[i].data ?? []) as HealthRecord[]; });
    setHealth(newHealth);
  }, [id, isNew]);

  const loadRepro = useCallback(async () => {
    if (!id || isNew || (!isEleveur && !isEmployeOfOwner)) return;
    const [ch, sa, ge] = await Promise.all([
      supabase.from('chaleurs').select('*').eq('animal_id', id).order('date', { ascending: false }),
      supabase.from('saillies').select('*').eq('animal_id', id).order('date', { ascending: false }),
      supabase.from('gestations').select('*').eq('animal_id', id).order('date', { ascending: false }),
    ]);
    setChaleurs((ch.data ?? []) as HealthRecord[]);
    setSaillies((sa.data ?? []) as HealthRecord[]);
    setGestations((ge.data ?? []) as HealthRecord[]);
  }, [id, isNew, isEleveur, isEmployeOfOwner]);

  const loadAlerte = useCallback(async () => {
    if (!id || isNew) return;
    const { data } = await supabase.from('alertes_perdus').select('id, statut')
      .eq('animal_id', id).eq('statut', 'perdu').maybeSingle();
    if (data) { setAlerteId(data.id); setAlerteStatut(data.statut); }
  }, [id, isNew]);

  const loadDocs = useCallback(async () => {
    if (!id || isNew) return;
    const [ord, rad, cr, grants, mo] = await Promise.all([
      // Pas de colonne « date » sur ordonnances / comptes_rendus (le tri dessus
      // échouait : rien ne s'affichait) — date_emit / created_at.
      supabase.from('ordonnances').select('*').eq('animal_id', id).neq('statut', 'brouillon').order('created_at', { ascending: false }),
      supabase.from('radios').select('*').eq('animal_id', id).order('date', { ascending: false }),
      supabase.from('comptes_rendus').select('*').eq('animal_id', id).order('created_at', { ascending: false }),
      supabase.from('animal_access').select('id, pro_profile_id, statut, granted_at').eq('animal_id', id).neq('statut', 'revoked'),
      // '*' : intitule / pro_profile_id selon les migrations passées
      supabase.from('suivis_morpho').select('*').eq('animal_id', id).order('date', { ascending: false }),
    ]);
    // Bilan d'un pro non encore envoyé : pas visible côté propriétaire
    type MorphoRow = { id: string; date: string; type_suivi: string; source?: string | null; notifie_a?: string | null;
      intitule?: string | null; pro_profile_id?: string | null; professionnel_nom?: string | null };
    const morphoRows = ((mo.data ?? []) as MorphoRow[]).filter(m => m.source !== 'professionnel' || !!m.notifie_a);
    const proIds = [...new Set(morphoRows.map(m => m.pro_profile_id).filter((x): x is string => !!x))];
    const proNoms: Record<string, string> = {};
    const metiers: Record<string, { profession?: string | null; cat_pro?: string | null }> = {};
    if (proIds.length) {
      const { data: pros } = await supabase.from('user_profiles_complet').select('id, nom, firstname, lastname, profession_pro, cat_pro').in('id', proIds);
      for (const pr of (pros ?? []) as { id: string; nom?: string | null; firstname?: string | null; lastname?: string | null; profession_pro?: string | null; cat_pro?: string | null }[]) {
        const nom = (pr.nom ?? '').trim() || `${pr.firstname ?? ''} ${pr.lastname ?? ''}`.trim();
        proNoms[pr.id] = [nom, (pr.profession_pro ?? '').trim()].filter(Boolean).join(' — ');
        metiers[pr.id] = { profession: pr.profession_pro, cat_pro: pr.cat_pro };
      }
    }
    // Catégorie d'après le métier de l'auteur (bilan d'un ostéo → Ostéopathie).
    setMorphos(morphoRows.map(m => {
      const mt = m.pro_profile_id ? metiers[m.pro_profile_id] : undefined;
      return {
        ...m,
        _pro: (m.pro_profile_id && proNoms[m.pro_profile_id]) || m.professionnel_nom || '',
        _categorie: categorieConsultation(m.type_suivi, mt?.profession, mt?.cat_pro),
      };
    }));
    {
      const { data: tg } = await supabase.from('seances_toilettage').select('*')
        .eq('animal_id', id).eq('partage_proprietaire', true).order('date_seance', { ascending: false });
      const rows = (tg ?? []) as { id: string; date_seance: string; travaux: string[] | null; compte_rendu: string | null; conseils_pelage?: string | null; finition?: string | null; produits?: string | null; pro_profile_id: string | null }[];
      const pids = [...new Set(rows.map(r => r.pro_profile_id).filter((x): x is string => !!x))];
      const noms: Record<string, string> = {};
      if (pids.length) {
        const { data: sal } = await supabase.from('user_profiles_complet').select('id, nom, firstname, lastname').in('id', pids);
        for (const x of (sal ?? []) as { id: string; nom?: string | null; firstname?: string | null; lastname?: string | null }[])
          noms[x.id] = (x.nom ?? '').trim() || `${x.firstname ?? ''} ${x.lastname ?? ''}`.trim();
      }
      setToilettagesCr(rows.map(r => ({ ...r, _pro: r.pro_profile_id ? noms[r.pro_profile_id] : undefined })));
    }
    {
      const { data: dp } = await supabase.from('documents_animaux').select('id, titre, url, created_at, pro_profile_id')
        .eq('animal_id', id).eq('type', 'compte_rendu_pro').order('created_at', { ascending: false });
      const rows = (dp ?? []) as { id: string; titre: string | null; url: string; created_at: string; pro_profile_id: string | null }[];
      const pids = [...new Set(rows.map(r => r.pro_profile_id).filter((x): x is string => !!x))];
      const noms: Record<string, string> = {};
      if (pids.length) {
        const { data: pr } = await supabase.from('user_profiles_complet').select('id, nom, firstname, lastname').in('id', pids);
        for (const x of (pr ?? []) as { id: string; nom?: string | null; firstname?: string | null; lastname?: string | null }[])
          noms[x.id] = (x.nom ?? '').trim() || `${x.firstname ?? ''} ${x.lastname ?? ''}`.trim();
      }
      setDocsPro(rows.map(r => ({ ...r, _pro: r.pro_profile_id ? noms[r.pro_profile_id] : undefined })));
    }
    const allDocs = [...(ord.data ?? []), ...(rad.data ?? []), ...(cr.data ?? [])] as HealthRecord[];
    setOrdonnances((ord.data ?? []) as HealthRecord[]);
    setRadios((rad.data ?? []) as HealthRecord[]);
    setCrs((cr.data ?? []) as HealthRecord[]);
    // Résoudre les noms des vétérinaires (docs + accès)
    const grantRows = (grants.data ?? []) as {id:string;pro_profile_id:string;statut:string;granted_at?:string}[];
    const proProfileIds = grantRows.map(g => g.pro_profile_id).filter(Boolean);
    let profileUidMap: Record<string,string> = {};
    let profileTypeMap: Record<string,string> = {};
    if (proProfileIds.length > 0) {
      const { data: profiles } = await supabase.from('user_profiles_complet').select('id, uid, profile_type').in('id', proProfileIds);
      (profiles ?? []).forEach((p: {id:string;uid:string;profile_type?:string}) => {
        profileUidMap[p.id] = p.uid;
        profileTypeMap[p.id] = p.profile_type ?? '';
      });
    }
    const vetUids = Object.values(profileUidMap);
    const proUids = [...new Set([...allDocs.map(d => d.pro_uid as string).filter(Boolean), ...vetUids])];
    const names: Record<string,string> = {};
    // Noms bruts (sans « Dr. ») pour le bloc d'accès unifié, qui mélange
    // véto/pension/garde/etc. — le titre « Dr. » n'est ajouté qu'à l'affichage,
    // seulement pour les grants dont le profil est réellement vétérinaire
    // (documents santé eux restent 100% rédigés par des vétérinaires depuis le
    // verrouillage d'accès côté carnet de santé, donc gardent leur préfixe).
    const bareNames: Record<string,string> = {};
    if (proUids.length > 0) {
      const { data: users } = await supabase.from('user_profiles_complet').select('uid, firstname, lastname').in('uid', proUids).eq('is_main', true);
      (users ?? []).forEach((u: Record<string,unknown>) => {
        const nom = `${u.firstname ?? ''} ${u.lastname ?? ''}`.trim();
        names[u.uid as string] = nom ? `Dr. ${nom}` : 'Vétérinaire';
        bareNames[u.uid as string] = nom || 'Professionnel';
      });
      setVetNames(names);
    }
    setVetAcces(grantRows.map(g => ({
      ...g,
      vet_nom: bareNames[profileUidMap[g.pro_profile_id]] ?? 'Professionnel',
      profile_type: profileTypeMap[g.pro_profile_id] ?? '',
    })));
  }, [id, isNew]);

  const loadMouvements = useCallback(async () => {
    if (!id || isNew || !user) return;
    const { data } = await supabase.from('registre_mouvements').select('id, type, date_mouvement, motif, provenance_qualite, provenance_nom, destinataire_qualite, destinataire_nom')
      .eq('animal_id', id).eq('uid_eleveur', animal.uid_eleveur ?? ownerUid ?? user.uid).order('date_mouvement', { ascending: false });
    setMouvements(data ?? []);
  }, [id, isNew, user, animal.uid_eleveur, ownerUid]);

  const loadCessionEnCours = useCallback(async () => {
    // 'cession_en_cours' = cession lancée depuis l'app (ligne `cessions`),
    // 'en_attente_cession' = cession du site (pas toujours de ligne `cessions`).
    if (!id || isNew || (animal.statut !== 'cession_en_cours' && animal.statut !== 'en_attente_cession')) return;
    const { data } = await supabase
      .from('cessions')
      .select('*')
      .eq('animal_id', id)
      // Pas une cession déjà confirmée d'un précédent passage de main
      .not('statut', 'in', '(revoquee,confirme)')
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    setCessionEnCours(data ?? null);
  }, [id, isNew, animal.statut]);

  async function confirmerCession() {
    if (!cessionEnCours || !user) return;
    setConfirmingCession(true);
    // Re-cession par un particulier acquéreur : le cédant est celui qui a
    // lancé la cession, pas l'éleveur d'origine.
    const cedantUid = (cessionEnCours.uid_eleveur as string | null) ?? animal.uid_eleveur ?? ownerUid ?? user.uid;
    const now = new Date().toISOString();
    const dateCession = (cessionEnCours.date_cession as string) ?? now.split('T')[0];
    await supabase.from('cessions').update({ statut: 'confirme', confirmed_at: now }).eq('id', cessionEnCours.id);
    const acqUidC = cessionEnCours.uid_acquereur as string | null;
    const acqProfileId = await resolveAcquereurProfileId(
      acqUidC,
      (cessionEnCours.qualite as string | undefined) ?? null,
      (cessionEnCours.acquereur_profile_id as string | undefined) ?? null,
    );
    await supabase.from('animaux').update({
      statut: 'sorti',
      date_sortie: dateCession,
      destinataire_nom: cessionEnCours.nom_acquereur,
      destinataire_adresse: cessionEnCours.adresse_acquereur ?? null,
      destinataire_qualite: cessionEnCours.qualite ?? 'particulier',
      uid_acquereur: acqUidC ?? null,
      ...(acqProfileId ? { profile_id_acquereur: acqProfileId } : {}),
    }).eq('id', id);

    // Historique de propriété — bascule seulement maintenant que la cession
    // est définitive (confirmée par l'éleveur), pas avant : sinon l'animal
    // apparaîtrait comme "ancien" dans la liste dès la création de la
    // cession alors que l'éleveur pouvait encore la révoquer.
    //
    // Transfert atomique côté base (migration_cession_transfert_propriete) :
    // l'index « un seul principal actif » faisait échouer en silence l'ouverture
    // de la ligne acquéreur → animal absent de ses « Mes animaux ».
    if (acqUidC) {
      const { error: transfertErr } = await supabase.rpc('ceder_propriete_animal', {
        p_animal_id: id,
        p_uid_acquereur: acqUidC,
        p_profile_acquereur: acqProfileId,
        p_date: dateCession,
      });
      if (transfertErr) throw transfertErr;
    }

    // Registre entrées / sorties : SORTIE pour le cédant (+ ENTRÉE pour
    // l'acquéreur éleveur / association).
    try {
      if (acqUidC) {
        const { data: dejaSorti } = await supabase.from('registre_mouvements')
          .select('id').eq('animal_id', id).eq('type', 'sortie').eq('motif', 'cession').limit(1);
        if (!dejaSorti || dejaSorti.length === 0) {
          const { data: acqU } = await supabase.from('users_complet')
            .select('firstname, lastname, name_elevage, is_elevage, is_association').eq('uid', acqUidC).maybeSingle();
          const acqNom = (acqU?.name_elevage as string || '').trim()
            || `${acqU?.firstname ?? ''} ${acqU?.lastname ?? ''}`.trim()
            || (cessionEnCours.nom_acquereur as string | undefined) || '';
          const acqEleveur = acqU?.is_elevage === true;
          const acqAsso = acqU?.is_association === true;
          await supabase.from('registre_mouvements').insert({
            animal_id: id, uid_eleveur: cedantUid, type: 'sortie',
            date_mouvement: dateCession, motif: 'cession',
            destinataire_qualite: acqEleveur ? 'eleveur' : acqAsso ? 'association' : 'particulier',
            destinataire_nom: acqNom, cession_id: cessionEnCours.id,
          });
          if (acqEleveur || acqAsso) {
            const { data: acqProf } = await supabase.from('user_profiles_complet')
              .select('id').eq('uid', acqUidC).eq('is_main', true).maybeSingle();
            await supabase.from('registre_mouvements').insert({
              animal_id: id, uid_eleveur: acqUidC,
              ...(acqProf?.id ? { eleveur_profile_id: acqProf.id } : {}),
              type: 'entree', date_mouvement: dateCession, motif: 'cession',
              provenance_qualite: 'eleveur', cession_id: cessionEnCours.id,
            });
          }
        }
      }
    } catch { /* pas bloquant */ }

    setAnimal(p => ({ ...p, statut: 'sorti', date_sortie: dateCession, destinataire_nom: cessionEnCours.nom_acquereur as string }));
    setCessionEnCours(null);
    setConfirmingCession(false);
  }

  /** Cession faite hors PetsMatch (contrat papier) : finalise le transfert
   *  sans signature électronique, avec ou sans ligne `cessions` (cession
   *  créée sur le site). Contrats encore à signer annulés (trace conservée). */
  async function validerSansSignature() {
    if (!user || !id) return;
    if (!confirm(`La cession de ${animal.nom ?? 'cet animal'} a été faite hors PetsMatch (contrat papier) ? Le transfert sera finalisé sans contrat signé dans l'application ; les documents encore à signer seront annulés.`)) return;
    setConfirmingCession(true);
    try {
      const cedantUid = animal.uid_eleveur ?? ownerUid ?? user.uid;
      const row = cessionEnCours;
      const acqUid = (row?.uid_acquereur as string | null | undefined) ?? animal.uid_acquereur ?? null;
      const dateCession = (row?.date_cession as string | undefined) ?? (animal.date_sortie ?? '').slice(0, 10) ?? '';
      const date = dateCession || new Date().toISOString().slice(0, 10);
      if (row) await supabase.from('cessions').update({ statut: 'confirme', confirmed_at: new Date().toISOString() }).eq('id', row.id);
      const acqProfileId = acqUid ? await resolveAcquereurProfileId(acqUid, (row?.qualite as string | undefined) ?? null, (row?.acquereur_profile_id as string | undefined) ?? null) : null;
      const { error } = await supabase.from('animaux').update({
        statut: 'sorti', date_sortie: date,
        ...(row ? { destinataire_nom: row.nom_acquereur, destinataire_adresse: row.adresse_acquereur ?? null, destinataire_qualite: row.qualite ?? 'particulier' } : {}),
        ...(acqUid ? { uid_acquereur: acqUid } : {}),
        ...(acqProfileId ? { profile_id_acquereur: acqProfileId } : {}),
      }).eq('id', id);
      if (error) throw error;
      if (acqUid) {
        const { error: e2 } = await supabase.rpc('ceder_propriete_animal', { p_animal_id: id, p_uid_acquereur: acqUid, p_profile_acquereur: acqProfileId, p_date: date });
        if (e2) throw e2;
      } else {
        await supabase.from('animaux_proprietes').update({ date_fin: date }).eq('animal_id', id).eq('uid_proprio', cedantUid).is('date_fin', null);
      }
      // Registre : sortie du cédant (déjà inscrite pour une cession du site).
      try {
        const { data: deja } = await supabase.from('registre_mouvements').select('id').eq('animal_id', id).eq('uid_eleveur', cedantUid).eq('type', 'sortie').limit(1);
        if (!deja?.length) {
          await supabase.from('registre_mouvements').insert({
            animal_id: id, uid_eleveur: cedantUid, ...(activeProfileId ? { eleveur_profile_id: activeProfileId } : {}),
            type: 'sortie', date_mouvement: date, motif: 'cession',
            destinataire_qualite: (row?.qualite as string | undefined) ?? 'particulier',
            destinataire_nom: (row?.nom_acquereur as string | undefined) ?? animal.destinataire_nom ?? null,
          });
        }
      } catch { /* pas bloquant */ }
      // Contrats de cession encore à signer : annulés (cession faite sur papier).
      try {
        await supabase.from('documents_animaux').update({ statut: 'annule' }).eq('animal_id', id)
          .in('type', ['contrat_vente', 'certificat_cession'])
          .in('statut', ['brouillon', 'en_attente', 'genere', 'partiellement_signe', 'signe_acquereur', 'signe_vendeur']);
      } catch { /* pas bloquant */ }
      setCessionEnCours(null);
      await loadAnimal();
    } catch (e) {
      setSaveError(`Validation impossible : ${(e as Error).message}`);
    } finally {
      setConfirmingCession(false);
    }
  }

  async function revoquerCession() {
    if (!user || !confirm('Annuler la cession ? L\'animal restera dans votre élevage.')) return;
    setRevokingCession(true);
    const cedantUid = animal.uid_eleveur ?? ownerUid ?? user.uid;
    if (cessionEnCours) await supabase.from('cessions').update({ statut: 'revoquee' }).eq('id', cessionEnCours.id);
    // Cession annulée : plus d'acquéreur ni de condition de stérilisation
    // (sinon les rappels « stérilisation en retard » continuaient chaque jour).
    const annulation = {
      uid_acquereur: null, profile_id_acquereur: null,
      sterilisation_requise: false, sterilisation_echeance: null,
      sterilisation_eleveur_uid: null, sterilisation_eleveur_profile_id: null,
    };
    if (animal.statut === 'en_attente_cession') {
      // Cession du site : la sortie avait déjà été inscrite au registre et la
      // date de sortie posée sur la fiche — l'animal n'est finalement pas parti.
      await supabase.from('animaux').update({ statut: 'present', date_sortie: null, ...annulation }).eq('id', id);
      await supabase.from('registre_mouvements').delete()
        .eq('animal_id', id).eq('uid_eleveur', cedantUid).eq('type', 'sortie').eq('motif', 'cession');
    } else {
      await supabase.from('animaux').update({ statut: 'present', ...annulation }).eq('id', id);
    }
    // Contrats de cette cession avortée : tout ce qui n'est pas signé des
    // deux côtés est supprimé (brouillon, généré, en attente, signé par une
    // seule partie) ; un contrat de vente / certificat déjà signé passe en
    // « Annulé » (trace conservée). Un contrat de réservation signé reste
    // valable. Même règle que l'appli (animal_fiche.dart).
    const { error: errContrats } = await supabase.from('documents_animaux').delete()
      .eq('animal_id', id)
      .in('type', ['contrat_vente', 'contrat_reservation', 'certificat_cession'])
      .in('statut', ['brouillon', 'en_attente', 'genere', 'partiellement_signe', 'signe_acquereur', 'signe_vendeur']);
    if (errContrats) console.error('Révocation cession — contrats', errContrats.message);
    await supabase.from('documents_animaux').update({ statut: 'annule' })
      .eq('animal_id', id)
      .in('type', ['contrat_vente', 'certificat_cession'])
      .eq('statut', 'signe');
    setAnimal(p => ({ ...p, statut: 'present', ...(p.statut === 'en_attente_cession' ? { date_sortie: undefined } : {}) }));
    setCessionEnCours(null);
    setRevokingCession(false);
    loadMouvements();
  }

  // Téléphone / email du destinataire (registre, animal sorti) — pas stockés
  // sur la fiche : mêmes sources que le bouton « Coordonnées » des cartes.
  const [destContact, setDestContact] = useState<ContactAcquereur | null>(null);
  useEffect(() => {
    if (!animal.id || animal.statut !== 'sorti') { setDestContact(null); return; }
    let cancelled = false;
    fetchContactAcquereur({ id: animal.id, uid_acquereur: animal.uid_acquereur, destinataire_nom: animal.destinataire_nom })
      .then(r => { if (!cancelled) setDestContact(r.contact); })
      .catch(() => {});
    return () => { cancelled = true; };
  }, [animal.id, animal.statut, animal.uid_acquereur, animal.destinataire_nom]);

  const loadReservation = useCallback(async () => {
    if (!id || isNew || animal.statut !== 'reserve') { setReservation(null); return; }
    const { data } = await supabase
      .from('reservations_animaux')
      .select('*')
      .eq('animal_id', id)
      .eq('statut', 'active')
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();
    setReservation((data ?? null) as Reservation | null);
  }, [id, isNew, animal.statut]);

  async function annulerReservation() {
    if (!reservation || !confirm('Annuler la réservation ?')) return;
    setCancelingReservation(true);
    await supabase.from('reservations_animaux').update({ statut: 'annulee', updated_at: new Date().toISOString() }).eq('id', reservation.id);
    await supabase.from('animaux').update({ statut: 'present' }).eq('id', id);
    setAnimal(p => ({ ...p, statut: 'present' }));
    setReservation(null);
    setCancelingReservation(false);
  }

  useEffect(() => { loadBreeds(animal.espece ?? 'chien').then(setBreeds); }, [animal.espece]);

  useEffect(() => {
    const puce = (animal.puce_pere ?? '').trim();
    if (puce.length < 4) { setPerePuceMatch(null); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('animaux').select('id,nom,race')
        .eq('identification', puce).neq('id', id ?? '').limit(1);
      setPerePuceMatch(data && data[0] ? data[0] : null);
    }, 500);
    return () => clearTimeout(t);
  }, [animal.puce_pere, id]);

  useEffect(() => {
    const puce = (animal.puce_mere ?? '').trim();
    if (puce.length < 4) { setMerePuceMatch(null); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('animaux').select('id,nom,race')
        .eq('identification', puce).neq('id', id ?? '').limit(1);
      setMerePuceMatch(data && data[0] ? data[0] : null);
    }, 500);
    return () => clearTimeout(t);
  }, [animal.puce_mere, id]);
  useEffect(() => { loadAnimal(); loadHealth(); loadRepro(); loadAlerte(); loadDocs(); loadMouvements(); }, [loadAnimal, loadHealth, loadRepro, loadAlerte, loadDocs, loadMouvements]);
  // Deep-link depuis une notification santé : scrolle jusqu'à la section
  // ouverte par ?cat=... une fois l'onglet Santé affiché.
  useEffect(() => {
    if (tab !== 'sante' || !catParam) return;
    const el = document.getElementById(`health-${catParam}`);
    if (el) el.scrollIntoView({ behavior: 'smooth', block: 'center' });
  }, [tab, catParam, loading]);
  // Lien « Rappel » (Mon quotidien) : formulaire de rappel pré-rempli, comme
  // le bouton Renouvellement de l'entrée.
  useEffect(() => {
    if (rappelOuvertRef.current || tab !== 'sante' || !catParam || !rappelParam) return;
    const champs: Record<string, string[]> = {
      vaccinations: ['vaccin', 'veterinaire', 'categorie'],
      vermifuges: ['produit', 'dosage', 'frequence'],
      antiparasitaires: ['produit', 'type', 'frequence'],
    };
    const r = (health[catParam] ?? []).find(x => String(x.id) === rappelParam) as Record<string, unknown> | undefined;
    if (!r || !champs[catParam]) return;
    rappelOuvertRef.current = true;
    setRappelPrefill(Object.fromEntries(champs[catParam].map(k => [k, String(r[k] ?? '')])));
    setAddOpen(catParam);
  }, [tab, catParam, rappelParam, health]);
  useEffect(() => { loadCessionEnCours(); }, [loadCessionEnCours]);
  useEffect(() => { loadReservation(); }, [loadReservation]);
  useEffect(() => {
    if (!id || isNew) return;
    supabase.from('pension_updates').select('id').eq('animal_id', id).limit(1)
      .then(({ data }) => setHasPensionUpdates((data ?? []).length > 0));
    Promise.all([
      // Brouillons de l'éducateur exclus (filtrés ci-dessous).
      supabase.from('education_progression').select('*').eq('animal_id', id).limit(20),
      supabase.from('education_objectifs').select('id').eq('animal_id', id).limit(1),
      supabase.from('exercices_attribues').select('id').eq('animal_id', id).limit(1),
      supabase.from('forfaits_souscrits').select('id').eq('animal_id', id).limit(1),
      supabase.from('education_attestations').select('id').eq('animal_id', id).limit(1),
    ]).then(([r, o, e, f, at]) => setHasEducationRapports(
      ((r.data ?? []) as { statut?: string | null }[]).some(x => x.statut !== 'brouillon') || (o.data ?? []).length > 0 || (e.data ?? []).length > 0 || (f.data ?? []).length > 0 || (at.data ?? []).length > 0));
  }, [id, isNew]);
  useEffect(() => {
    if (!user || !isEleveur || !ownerUid) return;
    supabase.from('user_profiles_complet').select('nom, rue_pro, ville_pro').eq('uid', ownerUid).eq('is_main', true).maybeSingle()
      .then(({ data }) => {
        if (data) {
          setNomElevage((data as {nom?:string}).nom ?? '');
          const parts = [(data as {rue_pro?:string;ville_pro?:string}).rue_pro, (data as {ville_pro?:string}).ville_pro].filter(Boolean);
          setAdresseElevage(parts.join(', '));
        }
      });
  }, [user, isEleveur, ownerUid]);

  useEffect(() => {
    if (!user || !isEleveur || !ownerUid) return;
    // Parents proposés : animaux dont le profil de la fiche (sinon le profil
    // actif) est propriétaire — pas ceux d'un autre profil du compte (association…).
    type Parent = {id:string;nom:string;nom_pedigree?:string;identification?:string;race?:string;photo_url?:string;date_naissance?:string};
    const profil = (animal as { profile_id?: string | null }).profile_id || (ownerUid === user.uid ? activeProfileId : null);
    const cols = 'id, nom, nom_pedigree, identification, race, photo_url, date_naissance';
    // Mère : reproductrices actives seulement (ni cédées, ni stérilisées, ni retraitées).
    // Retraitées gardées : filtrées à l'affichage selon la date de naissance de l'animal.
    animauxProfil<Parent>(ownerUid, profil,
      `${cols}, statut, reproducteur, is_retraite, destination, sterilise, date_retraite`, q => q.eq('sexe', 'femelle'))
      .then(setToutesFemelles)
      .catch(() => animauxProfil<Parent>(ownerUid, profil, `${cols}, statut, reproducteur, is_retraite, destination, sterilise`, q => q.eq('sexe', 'femelle'))
        .then(setToutesFemelles).catch(() => {}));
    // Père choisi parmi mes chiens : même règle que la mère (un étalon
    // extérieur se saisit à la main, nom et puce).
    animauxProfil<Parent>(ownerUid, profil,
      `${cols}, statut, reproducteur, is_retraite, destination, sterilise, date_retraite`, q => q.eq('sexe', 'male'))
      .then(setTousMales)
      .catch(() => animauxProfil<Parent>(ownerUid, profil, `${cols}, statut, reproducteur, is_retraite, destination, sterilise`, q => q.eq('sexe', 'male'))
        .then(setTousMales).catch(() => {}));
  }, [user, isEleveur, ownerUid, activeProfileId, (animal as { profile_id?: string | null }).profile_id]);

  // ── Sauvegarde identité
  async function approveVetAcces(grantId: string) {
    setVetAccesSaving(grantId);
    try {
      await supabase.from('animal_access').update({ statut: 'active', granted_at: new Date().toISOString() }).eq('id', grantId);
      setVetAcces(prev => prev.map(g => g.id === grantId ? { ...g, statut: 'active', granted_at: new Date().toISOString() } : g));
    } finally { setVetAccesSaving(null); }
  }

  // Le propriétaire autorise explicitement l'écriture santé (ex. ajout/suppression
  // de vaccins) à un pro non-santé qui en a fait la demande depuis sa fiche
  // (ex. pet-sitter, cf. mes-patients/[id]/page.tsx requestWriteAccess()).
  async function approveWriteAcces(grantId: string) {
    setVetAccesSaving(grantId);
    try {
      await supabase.from('animal_access').update({ statut: 'active_write' }).eq('id', grantId);
      setVetAcces(prev => prev.map(g => g.id === grantId ? { ...g, statut: 'active_write' } : g));
    } finally { setVetAccesSaving(null); }
  }

  async function revokeVetAcces(grantId: string) {
    if (!confirm('Révoquer l\'accès de ce vétérinaire au carnet de santé ?')) return;
    setVetAccesSaving(grantId);
    try {
      await supabase.from('animal_access').update({ statut: 'revoked' }).eq('id', grantId);
      setVetAcces(prev => prev.filter(g => g.id !== grantId));
    } finally { setVetAccesSaving(null); }
  }

  async function saveAnimal() {
    if (!user) return;
    if (!animal.nom?.trim()) { setSaveError('Le nom est requis.'); return; }
    const erreurDate = erreurNaissanceAnimal(animal.date_naissance, animal.espece);
    if (erreurDate) { setSaveError(erreurDate); return; }
    const errPoids = erreurPoids(animal.poids, animal.espece);
    if (errPoids) { setSaveError(errPoids); return; }
    const ident = animal.identification ?? '';
    if (isNew && ident.replace(/\D/g, '').length >= 8 && ident !== puceVerifiee) {
      try {
        const v = await verifierPuce(ident);
        setPuceVerifiee(ident);
        if (v.etat !== 'aucun') { setVerifPuce(v); return; }
      } catch { /* vérification indisponible : création normale */ }
    }
    setSaveError(null);
    setSaving(true);
    try {
      const payload: Partial<Animal> = {
        nom: animal.nom?.trim(), nom_pedigree: animal.nom_pedigree?.trim() || undefined, espece: animal.espece,
        espece_autre: animal.espece === 'autre' ? (animal.espece_autre || undefined) : undefined,
        race: animal.race, sexe: animal.sexe,
        date_naissance: animal.date_naissance || undefined, couleur: animal.couleur, couleur_yeux: animal.couleur_yeux,
        identification: animal.identification, sterilise: animal.sterilise,
        num_sire: animal.espece === 'cheval' ? (animal.num_sire || undefined) : undefined,
        carte_immatriculation: animal.espece === 'cheval' ? (animal.carte_immatriculation || undefined) : undefined,
        livret_signaletique: animal.espece === 'cheval' ? (animal.livret_signaletique || undefined) : undefined,
        description: animal.description, notes: animal.notes,
        type_poil: animal.type_poil, taille: animal.taille,
        // Poids inchangé : non renvoyé, pour ne pas écraser une pesée ajoutée
        // entre-temps à la courbe (la fiche reprend le dernier point en base).
        ...(isNew || poidsKg(animal.poids) !== poidsSavedRef.current ? { poids: poidsKg(animal.poids) } : {}),
        pedigree: animal.pedigree, pedigree_lof: animal.pedigree_lof, pedigree_numero: animal.pedigree_numero,
        club_registre: animal.club_registre, pedigree_url: animal.pedigree_url,
        passeport_europeen: animal.passeport_europeen,
        nom_pere: animal.nom_pere, puce_pere: animal.puce_pere, race_pere: animal.race_pere,
        nom_mere: animal.nom_mere, puce_mere: animal.puce_mere, race_mere: animal.race_mere,
        nom_pedigree_pere: animal.nom_pedigree_pere || undefined, nom_pedigree_mere: animal.nom_pedigree_mere || undefined,
        date_naissance_pere: animal.date_naissance_pere || undefined,
        contacts_urgence: animal.contacts_urgence,
        photo_url: animal.photo_url,
        statut: animal.statut || 'present',
        date_entree: animal.date_entree || undefined,
        provenance_qualite: animal.provenance_qualite || undefined,
        provenance_nom: animal.provenance_nom || undefined,
        provenance_adresse: animal.provenance_adresse || undefined,
        importation_ref: animal.importation_ref || undefined,
        date_naissance_mere: animal.date_naissance_mere || undefined,
        date_sortie: animal.date_sortie || undefined,
        destinataire_qualite: animal.destinataire_qualite || undefined,
        destinataire_nom: animal.destinataire_nom || undefined,
        destinataire_adresse: animal.destinataire_adresse || undefined,
        cause_mort: animal.cause_mort || undefined,
        circonstances_deces: animal.statut === 'decede' ? (animal.circonstances_deces?.trim() || null) : null,
      };

      if (isNew || !id) {
        const newId = crypto.randomUUID();
        const creatorUid = isEleveur ? (ownerUid ?? user.uid) : user.uid;
        const row = {
          ...payload, id: newId,
          uid_eleveur: isEleveur ? creatorUid : null,
          uid_proprietaire: !isEleveur ? creatorUid : null,
          created_at: new Date().toISOString(),
        };
        const { error } = await supabase.from('animaux').insert(row);
        if (error) throw error;
        // Initialise animaux_proprietes avec le profil actif — sans ça,
        // l'animal n'apparaît jamais dans "Mes Animaux" une fois la
        // migration profile_id_proprio jouée sur l'élevage (miroir app).
        try {
          const dateStr = (animal.date_entree || new Date().toISOString()).split('T')[0];
          await supabase.from('animaux_proprietes').upsert({
            animal_id: newId,
            uid_proprio: creatorUid,
            date_debut: dateStr,
            ...(activeProfileId ? { profile_id_proprio: activeProfileId } : {}),
          }, { onConflict: 'animal_id,uid_proprio' });
        } catch {}
        router.replace(`/mes-animaux/${newId}`);
      } else {
        // Stérilisation déclarée (false → true) alors que l'éleveur l'exige :
        // horodater et notifier l'éleveur pour qu'il valide.
        const declareSteril = !!animal.sterilise && !steriliseSavedRef.current
          && !!animal.sterilisation_requise && !animal.sterilisation_validee;
        const updatePayload: Record<string, unknown> = { ...payload, updated_at: new Date().toISOString() };
        // Stérilisation enregistrée sur un reproducteur actif ou futur : il ne
        // l'est plus — l'éleveur choisit retraité ou animal de compagnie
        // (sinon la base bascule d'office, migration_sterilisation_reproduction.sql).
        if (animal.sterilise === true && !steriliseSavedRef.current) {
          const { data: dest } = await supabase.from('animaux').select('destination, reproducteur, is_retraite, sexe').eq('id', id).maybeSingle();
          const options = dest ? destinationsApresSterilisation(dest as AnimalStatut) : [];
          if (options.length) {
            const choix = await demanderStatutApresSterilisation(options);
            if (!choix) { setSaving(false); return; }
            updatePayload.destination = choix;
          }
        }
        if (declareSteril) updatePayload.sterilisation_declaree_at = new Date().toISOString();
        const { error } = await supabase.from('animaux').update(updatePayload).eq('id', id);
        if (error) throw new Error(messageRefusDestination(error.message));
        steriliseSavedRef.current = animal.sterilise === true;
        // Parents corrigés sur un petit d'une portée : mêmes parents pour toute la portée.
        const porteeId = String((animal as { portee_id?: string | null }).portee_id ?? '');
        if (porteeId && parentsSavedRef.current) {
          // Seuls les champs modifiés sont reportés (un champ vide ici n'efface
          // pas ce que les autres petits ont déjà).
          const avant = JSON.parse(parentsSavedRef.current) as string[];
          const maj: Record<string, unknown> = {};
          CHAMPS_PARENTS.forEach((k, i) => {
            const v = String((animal as unknown as Record<string, unknown>)[k] ?? '').trim();
            if (v !== avant[i]) maj[k] = v || null;
          });
          if (Object.keys(maj).length) await supabase.from('animaux').update(maj).eq('portee_id', porteeId).neq('id', id);
        }
        // Personnes autorisées : écrit à part (colonne ajoutée par migration_personnes_autorisees.sql).
        try {
          await supabase.from('animaux').update({
            personnes_autorisees: (animal.personnes_autorisees ?? []).filter(c => c.nom?.trim() || c.tel?.trim()),
          }).eq('id', id);
        } catch { /* migration pas encore passée */ }
        if (declareSteril && animal.sterilisation_eleveur_uid) {
          await supabase.from('notifications').insert({
            uid:   animal.sterilisation_eleveur_uid,
            type:  'sterilisation_declaree',
            title: `✂️ Stérilisation déclarée — ${animal.nom ?? 'Animal'}`,
            body:  `Le propriétaire de ${animal.nom ?? 'l\'animal'} a déclaré la stérilisation. À valider dans le suivi des cessions.`,
            ...(animal.sterilisation_eleveur_profile_id ? { profile_id: animal.sterilisation_eleveur_profile_id } : {}),
            data:  { animalId: id, tab: 'suivi' },
            read:  false,
          });
        }
        setEditing(false);
        await loadAnimal();
      }
    } catch (e: unknown) {
      const msg = e instanceof Error ? e.message : (e as { message?: string })?.message ?? 'Erreur inconnue';
      setSaveError(msg);
    } finally {
      setSaving(false);
    }
  }

  // ── Upload photo animal
  function handlePhotoChange(e: React.ChangeEvent<HTMLInputElement>) {
    const file = e.target.files?.[0];
    if (!file) return;
    setCropSrc(URL.createObjectURL(file));
    e.target.value = '';
  }

  async function handleCropConfirm(blob: Blob) {
    if (!user) return;
    setCropSrc(null);
    setPhotoUploading(true);
    try {
      const url = await uploadBlob(blob, `animaux/${user.uid}/${Date.now()}.jpg`);
      if (!isNew) {
        await supabase.from('animaux').update({ photo_url: url }).eq('id', id);
      }
      set('photo_url', url);
    } catch { /* ignore */ }
    finally { setPhotoUploading(false); }
  }

  function handleCropCancel() {
    if (cropSrc) URL.revokeObjectURL(cropSrc);
    setCropSrc(null);
  }

  // ── Sauvegarde registre
  async function saveRegistre() {
    if (!id) return;
    // Statut avant modification (relu en base — le state `animal` local a déjà
    // la nouvelle valeur au moment du save) — pour répercuter un passage
    // « présent → sorti » sur animaux_proprietes + registre_mouvements,
    // sinon l'animal reste "présent" dans Mes Animaux malgré un statut
    // "sorti" (même correctif que côté appli).
    const { data: before } = await supabase.from('animaux').select('statut, uid_eleveur').eq('id', id).maybeSingle();
    const oldStatut = before?.statut ?? 'present';
    const ownerUid = before?.uid_eleveur;

    await supabase.from('animaux').update({
      statut: animal.statut, date_entree: animal.date_entree,
      provenance_qualite: animal.provenance_qualite, provenance_nom: animal.provenance_nom,
      provenance_adresse: animal.provenance_adresse,
      importation_ref: animal.importation_ref || null,
      date_naissance_mere: animal.date_naissance_mere || null,
      date_sortie: animal.date_sortie,
      destinataire_qualite: animal.destinataire_qualite, destinataire_nom: animal.destinataire_nom,
      destinataire_adresse: animal.destinataire_adresse, cause_mort: animal.cause_mort,
      circonstances_deces: animal.statut === 'decede' ? (animal.circonstances_deces?.trim() || null) : null,
    }).eq('id', id);
    // Décès déjà au registre : circonstances / cause modifiées reprises sur la sortie.
    if (animal.statut === 'decede' && ['sorti', 'decede'].includes(oldStatut)) {
      try {
        await supabase.from('registre_mouvements').update({ circonstances_deces: animal.circonstances_deces?.trim() || null, ...(animal.cause_mort ? { cause_mort: animal.cause_mort } : {}) })
          .eq('animal_id', id).eq('type', 'sortie').not('cause_mort', 'is', null);
      } catch { /* ignore */ }
    }

    // Sortie/décès déclarés directement dans le registre (sans passer par la
    // modale de cession) : clôturer/rouvrir aussi la ligne animaux_proprietes
    // du propriétaire actuel (sinon l'animal reste compté comme « présent »
    // dans Mes Animaux malgré un statut sorti/décédé) et journaliser la
    // sortie dans registre_mouvements (sinon le registre légal ne voit
    // jamais ce mouvement).
    const oldSorti = ['sorti', 'decede'].includes(oldStatut);
    const newSorti = ['sorti', 'decede'].includes(animal.statut ?? 'present');
    const dateMvt = animal.date_sortie || new Date().toISOString().slice(0, 10);
    if (newSorti && !oldSorti && ownerUid) {
      try {
        await supabase.from('animaux_proprietes').update({ date_fin: dateMvt })
          .eq('animal_id', id).eq('uid_proprio', ownerUid).is('date_fin', null);
      } catch { /* ignore */ }
      try {
        const { data: dejaSorti } = await supabase.from('registre_mouvements')
          .select('id').eq('animal_id', id).eq('type', 'sortie').limit(1);
        if (!dejaSorti || dejaSorti.length === 0) {
          await supabase.from('registre_mouvements').insert({
            animal_id: id, uid_eleveur: ownerUid, type: 'sortie', date_mouvement: dateMvt,
            motif: animal.statut === 'decede' ? 'autre' : 'cession',
            ...(animal.destinataire_qualite ? { destinataire_qualite: animal.destinataire_qualite } : {}),
            ...(animal.destinataire_nom ? { destinataire_nom: animal.destinataire_nom } : {}),
            ...(animal.destinataire_adresse ? { destinataire_adresse: animal.destinataire_adresse } : {}),
            ...(animal.statut === 'decede' && animal.cause_mort ? { cause_mort: animal.cause_mort } : {}),
            ...(animal.statut === 'decede' && animal.circonstances_deces?.trim() ? { circonstances_deces: animal.circonstances_deces.trim() } : {}),
          });
        }
      } catch { /* ignore */ }
    } else if (!newSorti && oldSorti && ownerUid) {
      try {
        await supabase.from('animaux_proprietes').update({ date_fin: null })
          .eq('animal_id', id).eq('uid_proprio', ownerUid).not('date_fin', 'is', null);
      } catch { /* ignore */ }
    }

    setShowRegistre(false);
  }

  // ── Ajout enregistrement santé
  // Répercute un acte de santé (créé, modifié) dans le registre sanitaire.
  // Une ligne existante liée à ce même enregistrement (source_table +
  // source_id) est mise à jour plutôt que dupliquée. Le site n'écrivait
  // jamais dans ce registre jusqu'ici (seule l'app le faisait, et
  // uniquement à la création) : les vaccins/soins saisis ici n'y
  // apparaissaient donc jamais, et une suppression ne nettoyait rien.
  const REGISTRE_TYPE_ACTE: Record<string,string> = {
    vaccinations: 'vaccination', vermifuges: 'vermifuge',
    antiparasitaires: 'antiparasitaire', traitements: 'traitement',
    // visites : inscrites au registre par la base (trigger pm_registre_depuis_visite).
  };
  function registreDescription(table: string, data: Record<string,unknown>): string {
    switch (table) {
      case 'vaccinations': {
        const lot = String(data.lot ?? '').trim();
        return `Vaccin : ${data.vaccin}${lot ? ` (lot ${lot})` : ''}`;
      }
      case 'vermifuges': {
        const dosage = String(data.dosage ?? '').trim();
        return `${data.produit}${dosage ? ` — ${dosage}` : ''}`;
      }
      case 'antiparasitaires':
        return String(data.produit ?? '');
      case 'traitements': {
        const posologie = String(data.posologie ?? '').trim();
        return `${data.nom}${posologie ? ` — ${posologie}` : ''}`;
      }
      case 'visites': {
        const diag = String(data.diagnostic ?? '').trim();
        return diag || 'Visite vétérinaire';
      }
      default:
        return '';
    }
  }
  /** autre : un autre animal que celui de la page (saisie groupée). */
  async function writeRegistreActe(table: string, recordId: string, data: Record<string,unknown>,
    autre?: { id: string; nom?: string | null; espece?: string | null; date_naissance?: string | null; identification?: string | null; sexe?: string | null }) {
    const typeActe = REGISTRE_TYPE_ACTE[table];
    if (!typeActe || !user || !id) return;
    const cible = autre ?? { id, nom: animal.nom, espece: animal.espece, date_naissance: animal.date_naissance, identification: animal.identification, sexe: animal.sexe };
    const dateActe = String(data.date ?? '');
    if (!dateActe) return;
    try {
      // Registre de l'élevage propriétaire (employé / cogérant : celui de l'employeur).
      const proprio = animal.uid_eleveur ?? ownerUid ?? user.uid;
      const reg = await cibleRegistre(proprio, user.uid, activeProfileId ?? null, (animal as { profile_id?: string | null }).profile_id ?? null);
      await supabase.from('registre_sanitaire').upsert({
        uid_eleveur: proprio,
        ...(reg.profileId ? { eleveur_profile_id: reg.profileId } : {}),
        animal_id: cible.id,
        animal_nom: cible.nom ?? '',
        espece: cible.espece ?? '',
        date_naissance: cible.date_naissance ?? null,
        identification: cible.identification ?? '',
        sexe: cible.sexe ?? '',
        date_acte: dateActe,
        type_acte: typeActe,
        intervenant: String(data.veterinaire ?? '').trim() || moiIntervenant(userData),
        description: registreDescription(table, data),
        ordonnance_num: '',
        profil_source: reg.source,
        source_table: table,
        source_id: recordId,
      }, { onConflict: 'source_table,source_id' });
    } catch {}
  }
  async function deleteRegistreActe(table: string, recordId: string) {
    if (!REGISTRE_TYPE_ACTE[table]) return;
    try {
      await supabase.from('registre_sanitaire').delete().eq('source_table', table).eq('source_id', recordId);
    } catch {}
  }

  // Vermifuge : durée / rappels de prise + plusieurs animaux d'un coup
  // (components/animaux/VermifugeOptions.tsx).
  // false : rien d'enregistré, le formulaire reste ouvert avec la saisie.
  async function saveVermifuge(data: Record<string,string>): Promise<boolean> {
    if (!id) return false;
    if (optsVermifuge.rappel && optsVermifuge.heures.length === 0) { alert('Ajoutez au moins une heure de rappel (ou décochez « Rappel à chaque prise »).'); return false; }
    setSavingHealth(true);
    for (const animalId of [id, ...optsVermifuge.autres]) {
      const recordId = crypto.randomUUID();
      const ligne = { ...data, animal_id: animalId, id: recordId, ...colonnesPrises(optsVermifuge, data.date) };
      await supabase.from('vermifuges').insert(ligne);
      if (animalId === id) {
        await writeRegistreActe('vermifuges', recordId, data);
      } else {
        const { data: autre } = await supabase.from('animaux')
          .select('id, nom, espece, date_naissance, identification, sexe').eq('id', animalId).maybeSingle();
        if (autre) await writeRegistreActe('vermifuges', recordId, data, autre as { id: string });
      }
    }
    await poserRappelAgenda({ table: 'vermifuges', uid: user?.uid, profilActif: activeProfileId, animalId: id, autres: optsVermifuge.autres, nom: data.produit, dateRappel: data.date_rappel });
    setOptsVermifuge(optionsVermifugeVides());
    await loadHealth();
    setAddOpen(null);
    setSavingHealth(false);
    return true;
  }

  // Antiparasitaire : plusieurs animaux d'un coup (même bloc que le vermifuge).
  async function saveAntiparasitaire(data: Record<string,string>) {
    if (!id) return;
    setSavingHealth(true);
    for (const animalId of [id, ...optsAntiparasitaire.autres]) {
      const recordId = crypto.randomUUID();
      await supabase.from('antiparasitaires').insert({ ...data, animal_id: animalId, id: recordId });
      if (animalId === id) {
        await writeRegistreActe('antiparasitaires', recordId, data);
      } else {
        const { data: autre } = await supabase.from('animaux')
          .select('id, nom, espece, date_naissance, identification, sexe').eq('id', animalId).maybeSingle();
        if (autre) await writeRegistreActe('antiparasitaires', recordId, data, autre as { id: string });
      }
    }
    await poserRappelAgenda({ table: 'antiparasitaires', uid: user?.uid, profilActif: activeProfileId, animalId: id, autres: optsAntiparasitaire.autres, nom: data.produit, dateRappel: data.date_rappel });
    setOptsAntiparasitaire(optionsVermifugeVides());
    await loadHealth();
    setAddOpen(null);
    setSavingHealth(false);
  }

  // Après une pesée : la fiche reprend le dernier point de la courbe (trigger
  // pm_poids_courbe_vers_fiche) — sans cela, un enregistrement de la fiche
  // avec l'ancien poids affiché réécrirait la courbe.
  async function rafraichirPoidsFiche(table: string) {
    if (table !== 'poids' || !id) return;
    const { data } = await supabase.from('animaux').select('poids').eq('id', id).maybeSingle();
    if (!data) return;
    poidsSavedRef.current = poidsKg(data.poids);
    setAnimal(a => ({ ...a, poids: data.poids }));
  }

  async function saveHealthRecord(table: string, data: Record<string,string>) {
    if (!id) return;
    setSavingHealth(true);
    const recordId = crypto.randomUUID();
    await supabase.from(table).insert({ ...data, animal_id: id, id: recordId });
    await writeRegistreActe(table, recordId, data);
    await poserRappelAgenda({ table, uid: user?.uid, profilActif: activeProfileId, animalId: id, nom: data.vaccin ?? data.produit, dateRappel: data.date_rappel });
    await loadHealth();
    await rafraichirPoidsFiche(table);
    setAddOpen(null);
    setSavingHealth(false);
  }

  // Traitement avec rappels récurrents (ex: piqûre tous les 3 jours pendant
  // 3 semaines) : transforme les champs texte du formulaire générique en
  // colonnes typées (booléen, entiers, tableau d'heures, date de fin
  // calculée) avant l'insert.
  // Ajout d'un traitement en étapes (une ligne par étape, dates enchaînées) ;
  // [etapeDe] : étapes ajoutées à une posologie existante (même groupe).
  async function saveTraitementEtapes(d: { base: Record<string, string | null>; debut: string; etapes: Etape[]; rappels: boolean; notes: string }, etapeDe?: HealthRecord) {
    if (!id) return;
    setSavingHealth(true);
    const lignes = lignesEtapes({ base: { ...d.base, animal_id: id }, debut: d.debut, etapes: d.etapes, rappels: d.rappels, notes: d.notes });
    if (etapeDe) {
      const gid = String(etapeDe.groupe_id ?? etapeDe.id);
      const { data: freres } = await supabase.from('traitements').select('id, notes, date')
        .eq('animal_id', id).or(`groupe_id.eq.${gid},id.eq.${etapeDe.id}`);
      const liste = ((freres ?? []) as { id: string; notes: string | null; date: string | null }[])
        .sort((a, b) => String(a.date ?? '').localeCompare(String(b.date ?? '')));
      const n = liste.length + lignes.length;
      for (const [k, f] of liste.entries()) {
        const sans = String(f.notes ?? '').replace(/^Phase \d+\/\d+( — )?/, '').trim();
        await supabase.from('traitements').update({ groupe_id: gid, notes: [`Phase ${k + 1}/${n}`, sans].filter(Boolean).join(' — ') }).eq('id', f.id);
      }
      lignes.forEach((l, k) => {
        l.groupe_id = gid;
        l.notes = [`Phase ${liste.length + k + 1}/${n}`, d.notes.trim()].filter(Boolean).join(' — ');
      });
    }
    const { error } = await supabase.from('traitements').insert(lignes);
    if (error) alert(`Enregistrement impossible : ${error.message}`);
    else await writeRegistreActe('traitements', String(lignes[0].id), {
      ...lignes[0], posologie: d.etapes.map(libelleEtape).join(', puis '),
    } as Record<string, unknown>);
    await loadHealth();
    setAddOpen(null);
    setSavingHealth(false);
  }

  // Traitement modifié : ses étapes sont réécrites (mêmes éléments qu'à la création).
  async function remplacerTraitement(phases: HealthRecord[], d: { base: Record<string, string | null>; debut: string; etapes: Etape[]; rappels: boolean; notes: string }) {
    if (!id) return;
    setSavingHealth(true);
    const lignes = lignesEtapes({ base: { ...d.base, animal_id: id }, debut: d.debut, etapes: d.etapes, rappels: d.rappels, notes: d.notes });
    const gid = phases.find(p => p.groupe_id)?.groupe_id;
    if (gid && lignes.length > 1) lignes.forEach(l => { l.groupe_id = gid; });
    const { error } = await supabase.from('traitements').insert(lignes);
    if (error) { alert(`Enregistrement impossible : ${error.message}`); setSavingHealth(false); return; }
    for (const p of phases) {
      await supabase.from('traitements').delete().eq('id', p.id);
      await deleteRegistreActe('traitements', String(p.id));
    }
    await writeRegistreActe('traitements', String(lignes[0].id), { ...lignes[0], posologie: d.etapes.map(libelleEtape).join(', puis ') } as Record<string, unknown>);
    await loadHealth();
    setSavingHealth(false);
  }

  async function updateVermifuge(recordId: string, data: Record<string,string>, o: OptionsVermifuge): Promise<boolean> {
    if (o.rappel && o.heures.length === 0) { alert('Ajoutez au moins une heure de rappel (ou décochez « Rappel à chaque prise »).'); return false; }
    setSavingHealth(true);
    const maj = { ...data, ...colonnesPrises(o, data.date) };
    const avantVermifuge = health.vermifuges.find(r => String(r.id) === String(recordId));
    await supabase.from('vermifuges').update(maj).eq('id', recordId);
    await writeRegistreActe('vermifuges', recordId, maj as Record<string, unknown>);
    // Date de rappel changée : l'ancien événement est retiré côté serveur, le nouveau posé ici.
    if (id && String(avantVermifuge?.date_rappel ?? '').slice(0, 10) !== (data.date_rappel ?? '').slice(0, 10)) {
      await poserRappelAgenda({ table: 'vermifuges', uid: user?.uid, profilActif: activeProfileId, animalId: id, nom: data.produit, dateRappel: data.date_rappel });
    }
    await loadHealth();
    setSavingHealth(false);
    return true;
  }

  async function saveTraitement(data: Record<string,string>, recordId?: string, etapeDe?: HealthRecord) {
    if (!id) return;
    setSavingHealth(true);
    // Étape suivante d'une posologie progressive : même groupe, notes « Phase i/n ».
    let groupe: { id: string; n: number } | null = null;
    if (etapeDe && !recordId) {
      const gid = String(etapeDe.groupe_id ?? etapeDe.id);
      const { data: freres } = await supabase.from('traitements').select('id, notes, date')
        .eq('animal_id', id).or(`groupe_id.eq.${gid},id.eq.${etapeDe.id}`);
      const liste = ((freres ?? []) as { id: string; notes: string | null; date: string | null }[])
        .sort((a, b) => String(a.date ?? '').localeCompare(String(b.date ?? '')));
      const n = liste.length + 1;
      for (const [i, f] of liste.entries()) {
        const sans = String(f.notes ?? '').replace(/^Phase \d+\/\d+( — )?/, '').trim();
        await supabase.from('traitements').update({
          groupe_id: gid, notes: [`Phase ${i + 1}/${n}`, sans].filter(Boolean).join(' — '),
        }).eq('id', f.id);
      }
      groupe = { id: gid, n };
    }
    const rappelActif = data.rappel_actif === 'true';
    const payload: Record<string, unknown> = {
      ...(recordId ? {} : { animal_id: id, id: crypto.randomUUID() }),
      nom: data.nom, type: data.type, description_maladie: data.description_maladie || null,
      posologie: data.posologie,
      date: data.date || null, date_fin: data.date_fin || null,
      notes: groupe ? [`Phase ${groupe.n}/${groupe.n}`, data.notes].filter(Boolean).join(' — ') : (data.notes || null),
      rappel_actif: rappelActif,
      ...(groupe ? { groupe_id: groupe.id } : {}),
    };
    if (rappelActif) {
      const frequence = parseInt(data.rappel_frequence_jours || '1', 10) || 1;
      const duree = parseInt(data.rappel_duree_jours || '7', 10) || 7;
      const heures = lireHeures(data.rappel_heures || '').heures;
      payload.rappel_frequence_jours = frequence;
      payload.rappel_duree_jours = duree;
      payload.rappel_heures = heures;
      // Quantité de chaque prise (même ordre que les heures) ; aucune → posologie générale.
      const quantites = (data.rappel_quantites ?? '').split('|').map(q => q.trim());
      payload.rappel_quantites = quantites.some(Boolean) ? heures.map((_, i) => quantites[i] ?? '') : null;
      if (data.date) {
        // Dernier jour inclus : la durée correspond aux dates de la fiche.
        const fin = new Date(`${data.date.slice(0, 10)}T12:00:00`);
        fin.setDate(fin.getDate() + duree - 1);
        payload.rappel_fin = fin.toISOString().slice(0, 10);
        payload.date_fin = payload.rappel_fin;
      }
    }
    if (recordId) {
      await supabase.from('traitements').update(payload).eq('id', recordId);
      await writeRegistreActe('traitements', recordId, payload as Record<string,unknown>);
    } else {
      await supabase.from('traitements').insert(payload);
      await writeRegistreActe('traitements', payload.id as string, payload as Record<string,unknown>);
    }
    await loadHealth();
    setAddOpen(null);
    setSavingHealth(false);
  }

  async function updateHealthRecord(table: string, recordId: string, data: Record<string,string>) {
    setSavingHealth(true);
    const avant = (health[table as keyof typeof health] as HealthRecord[] | undefined)?.find(r => String(r.id) === String(recordId));
    await supabase.from(table).update(data).eq('id', recordId);
    await writeRegistreActe(table, recordId, data);
    // Date de rappel changée : l'ancien événement est retiré côté serveur, le nouveau posé ici.
    if (id && 'date_rappel' in data && String(avant?.date_rappel ?? '').slice(0, 10) !== (data.date_rappel ?? '').slice(0, 10)) {
      await poserRappelAgenda({ table, uid: user?.uid, profilActif: activeProfileId, animalId: id, nom: data.vaccin ?? data.produit, dateRappel: data.date_rappel });
    }
    await loadHealth();
    await rafraichirPoidsFiche(table);
    setEditPoids(null);
    setSavingHealth(false);
  }

  async function deleteHealthRecord(table: string, recordId: string) {
    // Précis : « Supprimer ce vaccin « Nobivac » ? » (plus « cette entrée »).
    const entree = (health[table as keyof typeof health] as HealthRecord[] | undefined)?.find(r => String(r.id) === String(recordId));
    if (!confirm(messageSuppressionSante(table, nomEntreeSante(entree)))) return;
    // .select() : une suppression refusée par la base ne renvoie aucune ligne
    // (avant : rien ne se passait, sans message).
    const { data: supprime, error } = await supabase.from(table).delete().eq('id', recordId).select('id');
    if (error || !supprime?.length) {
      alert('Suppression impossible : seuls les propriétaires de l’animal (et les cogérants de l’élevage) peuvent supprimer une entrée du carnet.');
      return;
    }
    await deleteRegistreActe(table, recordId);
    await loadHealth();
    await rafraichirPoidsFiche(table);
  }

  async function saveRadio(file: File, titre: string, notes: string, date: string) {
    if (!id || !user) return;
    setSavingDoc(true);
    try {
      const ext = file.name.split('.').pop() ?? 'pdf';
      const url = await uploadDocToStorage(file, `radios/${user.uid}/${crypto.randomUUID()}.${ext}`);
      const { error } = await supabase.from('radios').insert({
        id: crypto.randomUUID(), animal_id: id, titre: titre.trim() || 'Radio / Examen', notes: notes.trim() || null, image_url: url, date,
      });
      if (error) throw error;
      await loadDocs();
      setAddDocOpen(null);
    } catch (e) { alert(`Enregistrement impossible : ${e instanceof Error ? e.message : (e as { message?: string })?.message ?? String(e)}`); }
    setSavingDoc(false);
  }

  async function deleteRadio(recordId: string) {
    if (!confirm(messageSuppressionSante('radios', nomEntreeSante(radios.find(r => String(r.id) === recordId))))) return;
    const { data, error } = await supabase.from('radios').delete().eq('id', recordId).select('id');
    if (error || !data?.length) alert('Suppression impossible.');
    await loadDocs();
  }

  // ── Ajout repro
  async function saveRepro(table: string, data: Record<string,string>) {
    if (!id || !user) return;
    setSavingRepro(true);
    const reproOwnerUid = animal.uid_eleveur ?? ownerUid ?? user.uid;
    const processed: Record<string, unknown> = { ...data };
    if ('gestation_confirmee' in processed) {
      processed.gestation_confirmee = processed.gestation_confirmee === 'true';
    }
    // Les colonnes DATE n'acceptent pas '' : on convertit en null.
    for (const k of Object.keys(processed)) {
      if (processed[k] === '') processed[k] = null;
    }
    await supabase.from(table).insert({ ...processed, animal_id: id, id: crypto.randomUUID() });

    // Protocoles automatiques
    if (table === 'chaleurs' && data.date) {
      triggerAutoProtocoles({
        uid: reproOwnerUid, declencheur: 'chaleurs',
        animalId: id, dateEvenement: new Date(data.date),
        espece: animal.espece,
      }).catch(() => {});
      // Rappels agenda J-7 et J-1 pour la prochaine chaleur — miroir de
      // l'appli (_AddChaleursDialog.onSave) pour que le calendrier affiche
      // la même chose que sur mobile.
      const interval = animal.intervalle_chaleurs_jours ?? CHALEURS_INTERVAL[animal.espece ?? ''];
      if (interval) {
        const startDate = new Date(data.date);
        const nextHeat = new Date(startDate);
        nextHeat.setDate(nextHeat.getDate() + interval);
        const nomAnimal = animal.nom || 'animal';
        // Profil propriétaire de l'animal (miroir appli _scheduleRappelAgenda).
        const proProfileRappel = await profilPourAnimal(id, user.uid, activeProfileId);
        for (const offset of [7, 1]) {
          const rappel = new Date(nextHeat);
          rappel.setDate(rappel.getDate() - offset);
          if (rappel.getTime() > Date.now()) {
            const dateAt8 = new Date(rappel.getFullYear(), rappel.getMonth(), rappel.getDate(), 8, 0, 0);
            await supabase.from('agenda_events').insert({
              uid: reproOwnerUid,
              titre: `Chaleurs prévues J-${offset} — ${nomAnimal}`,
              type: 'medication',
              date_debut: dateAt8.toISOString(),
              animal_id: Number.isFinite(Number(id)) ? Number(id) : null,
              ...(proProfileRappel ? { pro_profile_id: proProfileRappel, profile_id: proProfileRappel } : {}),
            }).then(({ error }) => { if (error) console.error('agenda_events chaleurs error:', error.message); });
          }
        }
      }
    }
    if (table === 'gestations' && processed.gestation_confirmee === true && data.date_prevue) {
      triggerAutoProtocoles({
        uid: reproOwnerUid, declencheur: 'gestation',
        animalId: id, dateEvenement: new Date(data.date_prevue),
        espece: animal.espece,
      }).catch(() => {});
    }

    await loadRepro();
    setReproAdd(null);
    setSavingRepro(false);
  }

  async function deleteRepro(table: string, recordId: string) {
    await supabase.from(table).delete().eq('id', recordId);
    // La gestation supprimée peut avoir un événement "Mise-bas prévue" lié
    // dans l'agenda (agenda_events.gestation_id) : sans ce nettoyage, il
    // reste orphelin et continue de s'afficher indéfiniment.
    if (table === 'gestations') {
      await supabase.from('agenda_events').delete().eq('gestation_id', recordId);
    }
    await loadRepro();
  }

  async function updateRepro(table: string, recordId: string, data: Record<string, string>) {
    if (!id || !user) return;
    setSavingRepro(true);
    try {
      const processed: Record<string, unknown> = { ...data };
      if ('gestation_confirmee' in processed) {
        processed.gestation_confirmee = processed.gestation_confirmee === 'true';
      }
      if (typeof processed.dates === 'string') {
        try { processed.dates = JSON.parse(processed.dates as string); }
        catch { processed.dates = parseSaillieDates(processed.dates as string); }
      }
      for (const k of Object.keys(processed)) {
        if (processed[k] === '') processed[k] = null;
      }
      await supabase.from(table).update(processed).eq('id', recordId);

      // Protocoles automatiques gestation lors de la confirmation
      if (table === 'gestations' && processed.gestation_confirmee === true && data.date_prevue) {
        // Vérifier que la gestation n'était pas déjà confirmée
        const prev = gestations.find(g => g.id === recordId);
        if (!prev?.gestation_confirmee) {
          triggerAutoProtocoles({
            uid: animal.uid_eleveur ?? ownerUid ?? user.uid, declencheur: 'gestation',
            animalId: id, dateEvenement: new Date(data.date_prevue),
            espece: animal.espece,
          }).catch(() => {});
        }
      }

      await loadRepro();
    } finally {
      setSavingRepro(false);
    }
  }

  async function saveSaillie(data: Record<string, string>) {
    if (!id || !user) return;
    setSavingRepro(true);
    try {
      const dates = parseSaillieDates(data.dates, data.date);
      const premiere = dates[0] ?? data.date;
      const { error: errSaillie } = await supabase.from('saillies').insert({
        ...data, partenaire_animal_id: data.partenaire_animal_id || null,
        dates, date: premiere, animal_id: id, id: crypto.randomUUID(),
      });
      if (errSaillie) {
        alert(errSaillie.message.includes('REPRO_NON_ELIGIBLE')
          ? 'Enregistrement refusé : reproducteur non éligible (retraité, stérilisé, cédé ou non coché « Reproducteur »).'
          : `Erreur : ${errSaillie.message}`);
        return;
      }
      if (data.partenaire_animal_id) {
        await supabase.from('saillies').insert({
          id: crypto.randomUUID(),
          animal_id: data.partenaire_animal_id,
          date: premiere,
          dates,
          nom_partenaire: animal.nom ?? '',
          ident_partenaire: animal.identification ?? '',
          methode: data.methode ?? '',
          notes: data.notes ?? '',
          partenaire_animal_id: id,
        });
      }
      // A07 — Gestation automatique pour la femelle (fenêtre de mise-bas)
      if (animal.sexe === 'femelle' && premiere) {
        const gestData: Record<string, unknown> = {
          id: crypto.randomUUID(),
          animal_id: id,
          date: premiere,
          gestation_confirmee: false,
        };
        const fen = fenetreMiseBas(dates, animal.espece ?? '');
        if (fen) {
          gestData.date_prevue = fen.debut;
          gestData.date_prevue_fin = fen.fin;
        }
        await supabase.from('gestations').insert(gestData);
      }
      await loadRepro();
      setReproAdd(null);
    } finally {
      setSavingRepro(false);
    }
  }

  // ── Alerte perdue
  async function marquerRetrouve() {
    if (!alerteId) return;
    await supabase.from('alertes_perdus').update({
      statut: 'retrouve', date_retrouve: new Date().toISOString().substring(0,10)
    }).eq('id', alerteId);
    setAlerteId(null); setAlerteStatut(null);
  }

  // ── Upload document
  async function uploadDocument(file: File) {
    if (!id || !user) return;
    setUploading(true);
    try {
      const path = `documents/${user.uid}/${id}/${Date.now()}_${file.name.replace(/\s/g, '_')}`;
      const { error } = await supabase.storage.from('media').upload(path, file);
      if (error) throw error;
      const { data: { publicUrl } } = supabase.storage.from('media').getPublicUrl(path);
      const newDocs = [...(animal.documents ?? []), { nom: file.name, url: publicUrl, type: file.type, categorie: pendingDocType }];
      await supabase.from('animaux').update({ documents: newDocs }).eq('id', id);
      set('documents', newDocs);
    } catch (e) {
      alert(`Envoi impossible : ${e instanceof Error ? e.message : String(e)}\nFormats acceptés : ${FORMATS_DOCUMENTS}.`);
    }
    finally { setUploading(false); }
  }

  async function deleteDocument(index: number) {
    const newDocs = (animal.documents ?? []).filter((_, i) => i !== index);
    await supabase.from('animaux').update({ documents: newDocs }).eq('id', id);
    set('documents', newDocs);
  }

  // ── Export CSV
  function exportCSV() {
    const rows = [
      ['Nom', animal.nom ?? ''],
      ['Espèce', animal.espece ?? ''],
      ['Race', animal.race ?? ''],
      ['Sexe', animal.sexe ?? ''],
      ['Date de naissance', animal.date_naissance ?? ''],
      ['Couleur', animal.couleur ?? ''],
      ['Couleur des yeux', animal.couleur_yeux ?? ''],
      ['Identification', animal.identification ?? ''],
      ['Stérilisé(e)', animal.sterilise === true ? 'Oui' : animal.sterilise === false ? 'Non' : 'Non renseigné'],
      ['Passeport', animal.passeport_europeen ?? ''],
      ['Père', animal.nom_pere ?? ''],
      ['Race père', animal.race_pere ?? ''],
      ['Mère', animal.nom_mere ?? ''],
      ['Race mère', animal.race_mere ?? ''],
      ['Statut', animal.statut ?? ''],
      ['Date entrée', animal.date_entree ?? ''],
      ['Provenance', animal.provenance_nom ?? ''],
    ];
    const csv = rows.map(r => r.map(v => `"${v}"`).join(';')).join('\n');
    const blob = new Blob(['﻿' + csv], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url; a.download = `${animal.nom ?? 'animal'}_fiche.csv`; a.click();
    URL.revokeObjectURL(url);
  }

  const set = (k: keyof Animal, v: unknown) => setAnimal(p => ({ ...p, [k]: v }));

  // Recherche d'un contact PetsMatch (Contacts urgence) — alternative à la
  // saisie manuelle, pas un remplacement : le contact ajouté (nom + tel)
  // reste ensuite modifiable comme n'importe quel contact saisi à la main.
  async function searchContactPetsMatch() {
    const q = contactQuery.trim();
    if (!q) return;
    setContactSearching(true);
    setContactSearchDone(false);
    try {
      const isEmail = q.includes('@');
      let rows: { firstname?: string; lastname?: string; phone_number?: string }[] = [];
      if (isEmail) {
        const userRow = await trouverUtilisateurParEmail(q.toLowerCase());
        if (userRow) {
          const { data: cp } = await supabase.from('user_profiles_complet')
              .select('firstname, lastname, phone_number')
              .eq('uid', userRow.uid).eq('is_main', true).maybeSingle();
          rows = cp ? [cp] : [];
        }
      } else {
        const { data } = await supabase.from('user_profiles_complet')
            .select('firstname, lastname, phone_number')
            .or(`firstname.ilike.%${q}%,lastname.ilike.%${q}%`)
            .eq('is_main', true)
            .limit(8);
        rows = data ?? [];
      }
      setContactResults(rows.map(r => ({
        nom: `${r.firstname ?? ''} ${r.lastname ?? ''}`.trim() || 'Utilisateur PetsMatch',
        tel: r.phone_number ?? '',
      })));
    } finally {
      setContactSearching(false);
      setContactSearchDone(true);
    }
  }

  function addContactFromSearch(c: { nom: string; tel: string }) {
    set('contacts_urgence', [...(animal.contacts_urgence ?? []), c]);
    setShowContactSearch(false);
    setContactQuery('');
    setContactResults([]);
    setContactSearchDone(false);
  }

  // Suggestions dès la saisie (2 caractères), sans attendre le bouton
  // « Chercher » ou la touche Entrée.
  useEffect(() => {
    if (!showContactSearch) return;
    if (contactQuery.trim().length < 2) {
      setContactResults([]);
      setContactSearchDone(false);
      return;
    }
    const t = setTimeout(() => { searchContactPetsMatch(); }, 350);
    return () => clearTimeout(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [contactQuery, showContactSearch]);

  if (loading) {
    return <div className="flex items-center justify-center py-32"><div className="w-8 h-8 border-2 border-[#0C5C6C] border-t-transparent rounded-full animate-spin"/></div>;
  }

  const isAcquereur = !!user && user.uid === animal.uid_acquereur;
  // isOwner : propriétaire courant selon animaux_proprietes (source de
  // vérité, gère les cessions/transferts) — repli sur les colonnes
  // uid_eleveur/uid_proprietaire/uid_acquereur si l'animal n'a pas (encore)
  // de ligne animaux_proprietes (ex: anciennes fiches jamais migrées).
  const isOwner = !!user && (
    isCogerantActif
    || (!estAncienProprio && (currentProprioUid != null
      ? user.uid === currentProprioUid
      : (user.uid === animal.uid_eleveur || user.uid === animal.uid_proprietaire || isAcquereur)))
  );
  // canWrite : propriétaire OU employé avec write_animaux
  const canWrite = isOwner || (isEmployeOfOwner && employePerms.includes('write_animaux'));
  // canWriteSante : propriétaire OU employé avec write_sante (ou write_animaux)
  const canWriteSante = isOwner || (isEmployeOfOwner && (employePerms.includes('write_sante') || employePerms.includes('write_animaux')));
  // isCede du point de vue de l'éleveur original (pas de l'acquéreur qui a les droits d'écriture)
  // Ancien propriétaire d'un animal repris par une asso / un élevage : la
  // fiche n'est plus au nom du cédant ni au statut « sorti ».
  const isAncienProprio = estAncienProprio && !isCogerantActif && !isEmployeOfOwner && !isAcquereur;
  const isCede = ((animal.statut === 'sorti' || animal.statut === 'decede') && !isAcquereur) || isAncienProprio;
  const isOriginalBreeder = isEleveur && !!user && (user.uid === animal.uid_eleveur || isCogerantActif);
  // Cédé à un particulier SANS compte PetsMatch : l'élevage garde la fiche
  // complète en écriture jusqu'à ce que l'acquéreur la récupère.
  const cedeSansCompte = animal.statut === 'sorti' && !animal.uid_acquereur && isOriginalBreeder;
  // Animal cédé vu par l'éleveur d'origine → lecture seule, juste Identité
  const tabs = ((isCede && isOriginalBreeder && !isAcquereur && !cedeSansCompte) || isAncienProprio)
    ? [{ key:'identite', label:'Identité' }, { key:'documents', label:'Administratif' }]
    : (isEleveur || isEmployeOfOwner)
    ? [{ key:'identite', label:'Identité' }, { key:'sante', label:'Carnet de santé' }, { key:'repro', label:'Suivi repro' }, { key:'alimentation', label:'Alimentation' }, { key:'consultations', label:'Consultations' }, { key:'documents', label:'Administratif' }]
    : [
        { key:'identite', label:'Identité' },
        { key:'sante', label:'Carnet de santé' },
        { key:'alimentation', label:'Alimentation' },
        { key:'consultations', label:'Consultations' },
        { key:'documents', label:'Administratif' },
        ...(hasEducationRapports ? [{ key:'education', label:'Éducation' }] : []),
        ...(hasPensionUpdates ? [{ key:'pension', label:'Pension & Garde' }] : []),
      ];

  const isMale = (animal.sexe ?? '').toLowerCase().startsWith('m');
  const showPoil = ['chien','chat'].includes(animal.espece ?? '');
  const showTaille = animal.espece !== 'oiseau';

  return (
    <div className="max-w-3xl mx-auto px-4 py-6">
      {choixSteril && (
        <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/40 p-0 sm:p-4" role="dialog" aria-modal="true">
          <div className="bg-white w-full sm:max-w-md rounded-t-3xl sm:rounded-2xl shadow-2xl p-5 space-y-4">
            <h2 className="text-base font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey,sans-serif' }}>
              Stérilisation de {animal.nom || 'cet animal'}
            </h2>
            <p className="text-sm text-gray-600">
              Un animal stérilisé ne fait plus partie des reproducteurs actifs ni des futurs reproducteurs.
              Il reste présent dans l&apos;élevage, avec tout son historique. Quel est son nouveau statut ?
            </p>
            <div className="space-y-2">
              {choixSteril.options.map(o => (
                <button key={o.vers} type="button"
                  onClick={() => { choixSteril.resolve(o.vers); setChoixSteril(null); }}
                  className="w-full py-2.5 rounded-xl text-sm font-semibold text-white bg-[#0C5C6C] hover:bg-[#094F5D]">
                  {o.label}
                </button>
              ))}
              <button type="button" onClick={() => { choixSteril.resolve(null); setChoixSteril(null); }}
                className="w-full py-2.5 border border-gray-200 rounded-xl text-sm text-gray-600">
                Annuler
              </button>
            </div>
          </div>
        </div>
      )}
      {verifPuce && (
        <RecuperationModal verif={verifPuce} profileId={activeProfileId || null}
          onFermer={() => setVerifPuce(null)}
          onFini={nid => { setVerifPuce(null); router.push(nid ? `/mes-animaux/${nid}` : '/mes-animaux'); }} />
      )}
      {/* Header */}
      <div className="flex items-center gap-3 mb-6">
        <button type="button" onClick={() => router.back()} className="text-gray-400 hover:text-gray-600 text-2xl">←</button>
        <div className="flex-1 min-w-0">
          <h1 className="text-xl font-bold text-[#1F2A2E] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>
            {isNew ? 'Nouvel animal' : (animal.nom ?? 'Sans nom')}
          </h1>
          {!isNew && (
            <p className="text-sm text-gray-500">
              {[animal.espece && ESPECE_EMOJI[animal.espece], animal.race || (animal.espece === 'autre' ? animal.espece_autre : animal.espece) || animal.espece, animal.date_naissance && age(animal.date_naissance)].filter(Boolean).join(' · ')}
            </p>
          )}
        </div>
        {!isNew && !editing && (
          <div className="flex items-center gap-2">
            <button onClick={() => window.print()} title="Imprimer"
              className="w-8 h-8 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-500 text-sm transition-colors">
              🖨️
            </button>
            <button onClick={exportCSV} title="Exporter CSV"
              className="w-8 h-8 rounded-full bg-gray-100 hover:bg-gray-200 flex items-center justify-center text-gray-500 text-sm transition-colors">
              📊
            </button>
            {/* Réservation : petits destinés à la vente seulement (règle aussi vérifiée par la base). */}
            {isOwner && !estParticulier && !isCede && animal.statut === 'present' && estAPlacer(animal as AnimalStatut) && (
              <button onClick={() => setShowReservation(true)}
                className="text-sm text-amber-700 font-semibold border border-amber-300 rounded-full px-3 py-1.5 hover:bg-amber-50 transition-colors">
                🔖 Réserver
              </button>
            )}
            {isOwner && animal.statut === 'reserve' && (
              <button onClick={annulerReservation} disabled={cancelingReservation}
                className="text-sm text-gray-500 font-semibold border border-gray-200 rounded-full px-3 py-1.5 hover:bg-gray-50 disabled:opacity-50 transition-colors">
                {cancelingReservation ? '…' : 'Annuler la réservation'}
              </button>
            )}
            {isOwner && !isCede && animal.statut !== 'cession_en_cours' && (
              <button onClick={() => setShowCession(true)}
                title={estParticulier ? 'Confier cet animal à une association (abandon)' : undefined}
                className="text-sm text-amber-700 font-semibold border border-amber-300 rounded-full px-3 py-1.5 hover:bg-amber-50 transition-colors">
                {estParticulier ? '🏠 Confier à une association' : '🤝 Céder'}
              </button>
            )}
            {isEleveur && isOwner && !isCede && animal.statut !== 'cession_en_cours' && (
              <button onClick={async () => {
                if (!id) return;
                if (!confirm(`Déclarer ${animal.nom || 'cet animal'} décédé ? Il passera dans l'onglet Décédés.`)) return;
                const dateStr = animal.date_sortie || new Date().toISOString().split('T')[0];
                setSaveError(null);
                try {
                  // Écriture directe et minimale (statut + date) : indépendante
                  // de l'état des autres champs du registre, pour que le
                  // décès s'enregistre de façon fiable en un clic.
                  const { error } = await supabase.from('animaux')
                    .update({ statut: 'decede', date_sortie: dateStr }).eq('id', id);
                  if (error) throw error;
                  try {
                    const deathOwnerUid = animal.uid_eleveur || animal.uid_proprietaire || user?.uid;
                    if (deathOwnerUid) {
                      await supabase.from('animaux_proprietes')
                        .update({ date_fin: dateStr })
                        .eq('animal_id', id).eq('uid_proprio', deathOwnerUid).is('date_fin', null);
                    }
                  } catch {}
                  set('statut', 'decede');
                  set('date_sortie', dateStr);
                } catch (e) {
                  setSaveError(`Erreur lors de l'enregistrement du décès : ${(e as Error).message}`);
                }
              }}
                className="text-sm text-red-600 font-semibold border border-red-200 rounded-full px-3 py-1.5 hover:bg-red-50 transition-colors">
                🖤 Décéder
              </button>
            )}
            {/* « Modifier » n'édite que l'identité : seulement sur cet onglet. */}
            {tab === 'identite' && ((canWrite && !isCede) || cedeSansCompte) && animal.statut !== 'cession_en_cours' && (
              <button onClick={() => setEditing(true)}
                className="text-sm text-[#0C5C6C] font-semibold border border-[#0C5C6C]/30 rounded-full px-3 py-1.5 hover:bg-[#0C5C6C]/5">
                Modifier
              </button>
            )}
            {(isEleveur || isEmployeOfOwner) && !canWrite && !isCede && (
              <span className="text-xs text-gray-400 border border-gray-200 rounded-full px-3 py-1.5">
                Lecture seule
              </span>
            )}
          </div>
        )}
        {editing && (
          <button onClick={saveAnimal} disabled={saving}
            className="text-sm bg-[#6E9E57] hover:bg-[#5A8A45] text-white font-semibold rounded-full px-4 py-1.5 disabled:opacity-50">
            {saving ? '…' : 'Enregistrer'}
          </button>
        )}
      </div>
      {saveError && (
        <div className="mb-4 px-4 py-3 bg-red-50 border border-red-200 rounded-xl text-sm text-red-700">
          {saveError}
        </div>
      )}

      {/* Bannière cession EN COURS — acquéreur (lecture seule, doit signer) */}
      {animal.statut === 'cession_en_cours' && isAcquereur && cessionEnCours && (() => {
        const hasSigned = cessionEnCours.statut === 'signe_acquereur' || cessionEnCours.statut === 'confirme';
        const token = cessionEnCours.token as string | undefined;
        const signingUrl = token ? `/signer-cession/${token}` : null;
        const prix = cessionEnCours.prix as number | null;
        const dateC = cessionEnCours.date_cession as string | undefined;
        const contratUrl  = cessionEnCours.contrat_url    as string | null;
        const certifUrl   = cessionEnCours.certificat_url as string | null;
        return (
          <div className="mb-4 bg-blue-50 border border-blue-300 rounded-2xl p-4 space-y-3">
            <div className="flex items-start gap-3">
              <span className="text-2xl">📦</span>
              <div className="flex-1 min-w-0">
                <p className="text-sm font-bold text-blue-800" style={{ fontFamily:'Galey,sans-serif' }}>
                  Animal en cours de transfert vers vous
                </p>
                <p className="text-xs text-blue-700 mt-0.5">
                  Signez les documents et validez le paiement pour finaliser la cession. La fiche est en lecture seule jusqu'à confirmation.
                </p>
                {(dateC || prix) && (
                  <p className="text-xs text-blue-600 mt-1">
                    {dateC && <>Date prévue : <strong>{new Date(dateC).toLocaleDateString('fr-FR')}</strong></>}
                    {dateC && prix ? ' · ' : ''}
                    {prix && prix > 0 && <>Prix : <strong>{prix} €</strong></>}
                  </p>
                )}
                {/* Statut documents */}
                <div className="flex gap-3 mt-2 text-xs">
                  <span className={contratUrl ? 'text-green-600' : 'text-orange-500'}>
                    {contratUrl ? '✅' : '○'} Contrat
                  </span>
                  <span className={certifUrl ? 'text-green-600' : 'text-orange-500'}>
                    {certifUrl ? '✅' : '○'} Certificat
                  </span>
                </div>
              </div>
            </div>
            {!hasSigned && signingUrl && (
              <a href={signingUrl}
                className="block w-full text-center text-sm font-semibold text-white bg-blue-600 hover:bg-blue-700 rounded-xl py-2.5 transition-colors">
                ✍️ Signer les documents
              </a>
            )}
            {hasSigned && (
              <div className="flex items-center gap-2 text-xs text-green-700 font-semibold bg-green-50 rounded-xl px-3 py-2">
                <span>✅</span>
                <span>Documents signés — en attente de confirmation du vendeur.</span>
              </div>
            )}
          </div>
        );
      })()}

      {/* Bannière réservation active */}
      {animal.statut === 'reserve' && reservation && (
        <div className="mb-4 bg-amber-50 border border-amber-300 rounded-2xl p-4">
          <div className="flex items-start gap-3">
            <span className="text-2xl">🔖</span>
            <div className="flex-1 min-w-0">
              <p className="text-sm font-bold text-amber-800" style={{ fontFamily:'Galey,sans-serif' }}>
                Réservé pour {reservation.nom as string}
              </p>
              <p className="text-xs text-amber-700 mt-0.5">
                {[reservation.email, reservation.tel].filter(Boolean).join(' · ')}
                {reservation.date_reservation ? ` · réservé le ${new Date(reservation.date_reservation as string).toLocaleDateString('fr-FR')}` : ''}
              </p>
              <p className="text-xs text-amber-600 mt-2">
                Les infos seront préremplies quand vous cliquerez sur « 🤝 Céder ».
              </p>
            </div>
          </div>
        </div>
      )}

      {/* Bannière cession EN COURS — cédant (peut modifier / confirmer / annuler
          tant que les deux parties n'ont pas signé) */}
      {(animal.statut === 'cession_en_cours' || animal.statut === 'en_attente_cession') && !isAcquereur && (
        <div className="mb-4 bg-amber-50 border border-amber-300 rounded-2xl p-4">
          <div className="flex items-start gap-3">
            <span className="text-2xl">⏳</span>
            <div className="flex-1 min-w-0">
              <p className="text-sm font-bold text-amber-800" style={{ fontFamily:'Galey,sans-serif' }}>
                Cession en attente de signature
              </p>
              {!cessionEnCours && animal.destinataire_nom && (
                <p className="text-xs text-amber-700 mt-0.5">
                  Acquéreur : <strong>{animal.destinataire_nom}</strong>
                  {animal.date_sortie ? ` · Date prévue : ${new Date(animal.date_sortie).toLocaleDateString('fr-FR')}` : ''}
                </p>
              )}
              {cessionEnCours && (
                <p className="text-xs text-amber-700 mt-0.5">
                  Acquéreur : <strong>{cessionEnCours.nom_acquereur as string}</strong>
                  {cessionEnCours.email_acquereur ? ` · ${cessionEnCours.email_acquereur}` : ''}
                  {cessionEnCours.statut === 'signe_acquereur'
                    ? ' · ✍️ Signé par l\'acquéreur'
                    : ' · En attente de signature acquéreur'}
                </p>
              )}
              <div className="flex gap-2 mt-3 flex-wrap">
                <button
                  onClick={() => setEditingCession(true)}
                  disabled={confirmingCession || revokingCession}
                  className="text-xs font-semibold border border-[#0C5C6C] text-[#0C5C6C] hover:bg-[#0C5C6C]/5 px-3 py-1.5 rounded-lg transition-colors disabled:opacity-50">
                  ✏️ Modifier la cession
                </button>
                {cessionEnCours && <button
                  onClick={confirmerCession}
                  disabled={confirmingCession || revokingCession}
                  className="text-xs font-semibold bg-[#6E9E57] hover:bg-[#5a8a45] text-white px-3 py-1.5 rounded-lg transition-colors disabled:opacity-50">
                  {confirmingCession ? '…' : '✅ Confirmer le transfert'}
                </button>}
                <button
                  onClick={validerSansSignature}
                  disabled={confirmingCession || revokingCession}
                  className="text-xs font-semibold border border-[#6E9E57] text-[#4E7E3A] hover:bg-[#6E9E57]/10 px-3 py-1.5 rounded-lg transition-colors disabled:opacity-50">
                  {confirmingCession ? '…' : 'Valider sans signature (cession faite sur papier)'}
                </button>
                <button
                  onClick={revoquerCession}
                  disabled={confirmingCession || revokingCession}
                  className="text-xs font-semibold border border-red-300 text-red-600 hover:bg-red-50 px-3 py-1.5 rounded-lg transition-colors disabled:opacity-50">
                  {revokingCession ? '…' : '✕ Annuler la cession'}
                </button>
              </div>
            </div>
          </div>
        </div>
      )}
      {editingCession && user && (
        <EditCessionModal
          animal={animal}
          cession={cessionEnCours}
          cedantUid={animal.uid_eleveur ?? ownerUid ?? user.uid}
          onClose={() => setEditingCession(false)}
          onSaved={() => { setEditingCession(false); loadAnimal(); loadCessionEnCours(); loadMouvements(); }}
        />
      )}

      {/* Bannière condition de stérilisation — vue propriétaire / acquéreur */}
      {isAcquereur && animal.sterilisation_requise && !animal.sterilise && !animal.sterilisation_validee && (() => {
        const ech = animal.sterilisation_echeance ? new Date(animal.sterilisation_echeance) : null;
        const enRetard = !!ech && ech < new Date(new Date().toDateString());
        return (
          <div className={`mb-4 rounded-2xl p-4 border ${enRetard ? 'bg-red-50 border-red-200' : 'bg-orange-50 border-orange-200'}`}>
            <div className="flex items-start gap-3">
              <span className="text-2xl">✂️</span>
              <div className="flex-1">
                <p className={`text-sm font-bold ${enRetard ? 'text-red-800' : 'text-orange-900'}`} style={{ fontFamily:'Galey,sans-serif' }}>
                  {enRetard ? 'Stérilisation en retard' : 'Stérilisation à réaliser'}
                </p>
                <p className={`text-xs mt-0.5 ${enRetard ? 'text-red-700' : 'text-orange-800'}`}>
                  L&apos;éleveur demande la stérilisation de {animal.nom ?? 'cet animal'}
                  {ech ? ` avant le ${ech.toLocaleDateString('fr-FR')}` : ''}. Modifiez la fiche et activez « Stérilisé(e) » une fois faite pour qu&apos;il valide.
                </p>
              </div>
            </div>
          </div>
        );
      })()}

      {/* Bannière cession TERMINÉE */}
      {isCede && animal.date_sortie && (
        <div className="mb-4 bg-blue-50 border border-blue-200 rounded-2xl p-4">
          <div className="flex items-start gap-3">
            <span className="text-2xl">🤝</span>
            <div className="flex-1">
              <p className="text-sm font-bold text-blue-800" style={{ fontFamily:'Galey,sans-serif' }}>
                Animal {animal.statut === 'decede' ? 'décédé' : 'cédé'} le {new Date(animal.date_sortie).toLocaleDateString('fr-FR')}
              </p>
              {animal.destinataire_nom && (
                <p className="text-xs text-blue-600 mt-0.5">
                  Acquéreur : {animal.destinataire_nom}
                  {animal.destinataire_adresse ? ` · ${animal.destinataire_adresse}` : ''}
                </p>
              )}
              {animal.cession_prix && <p className="text-xs text-blue-600">Prix : {animal.cession_prix} €</p>}
              <div className="flex gap-2 mt-2 flex-wrap">
                {animal.cession_certificat_url && (
                  <LienDocument href={animal.cession_certificat_url} target="_blank" rel="noopener"
                    className="text-xs font-semibold text-blue-700 border border-blue-300 px-2.5 py-1 rounded-lg hover:bg-blue-100 transition-colors">
                    📜 Certificat de cession
                  </LienDocument>
                )}
                {animal.cession_contrat_url && (
                  <LienDocument href={animal.cession_contrat_url} target="_blank" rel="noopener"
                    className="text-xs font-semibold text-blue-700 border border-blue-300 px-2.5 py-1 rounded-lg hover:bg-blue-100 transition-colors">
                    🤝 Contrat de vente
                  </LienDocument>
                )}
                {animal.uid_acquereur && (
                  <span className="text-xs font-semibold text-blue-700 bg-blue-100 px-2.5 py-1 rounded-lg">
                    ✓ Acquéreur sur PetsMatch
                  </span>
                )}
                {animal.statut === 'sorti' && !animal.uid_acquereur && animal.id && (
                  <InviterAcquereurBouton animalId={String(animal.id)} />
                )}
              </div>
              {animal.cession_notes && <p className="text-xs text-blue-500 mt-1 italic">{animal.cession_notes}</p>}
              {isOriginalBreeder && (
                <p className="text-[11px] text-blue-600 mt-1">
                  {cedeSansCompte
                    ? "Acquéreur sans compte PetsMatch : vous gardez la fiche en écriture jusqu'à ce qu'il la récupère."
                    : 'Fiche gérée par son nouveau propriétaire : lecture seule.'}
                </p>
              )}
              {isOriginalBreeder && animal.statut === 'sorti' && (
                <SterilisationCedee animal={animal} profileId={activeProfileId || null}
                  modifiable={cedeSansCompte || !!animal.uid_acquereur}
                  onChange={v => setAnimal(p => ({ ...p, ...(v as Partial<Animal>) }))} />
              )}
            </div>
          </div>
        </div>
      )}

      {/* Tabs */}
      <div className="overflow-x-auto mb-6 -mx-4 px-4">
        <div className="flex gap-1 bg-gray-100 rounded-xl p-1 min-w-max">
          {tabs.map(t => (
            <button key={t.key} onClick={() => setTab(t.key as typeof tab)}
              className={`whitespace-nowrap px-4 py-2 text-sm font-semibold rounded-lg transition-all ${
                tab === t.key ? 'bg-white text-[#0C5C6C] shadow-sm' : 'text-gray-500 hover:text-gray-700'
              }`}
              style={{ fontFamily: 'Galey, sans-serif' }}>
              {t.label}
            </button>
          ))}
        </div>
      </div>

      {/* ── TAB IDENTITÉ ──────────────────────────────────────────────────── */}
      {tab === 'identite' && (
        <div className="space-y-4">
          {/* Photo */}
          <div className="flex justify-center">
            <label className={`w-28 h-28 rounded-2xl overflow-hidden bg-[#EEF5EA] flex items-center justify-center relative ${editing ? 'cursor-pointer' : ''}`}>
              {animal.photo_url ? (
                <img src={animal.photo_url} alt="" className="w-full h-full object-cover"/>
              ) : (
                <span className="text-5xl">{ESPECE_EMOJI[animal.espece ?? ''] ?? ''}</span>
              )}
              {editing && (
                <>
                  <div className="absolute inset-0 bg-black/30 flex items-center justify-center">
                    {photoUploading ? (
                      <div className="w-6 h-6 border-2 border-white border-t-transparent rounded-full animate-spin"/>
                    ) : (
                      <span className="text-white text-2xl">📷</span>
                    )}
                  </div>
                  <input type="file" accept="image/*" className="hidden"
                    onChange={handlePhotoChange} disabled={photoUploading} />
                </>
              )}
            </label>
          </div>

          {/* Alerte */}
          {!isNew && alerteId && alerteStatut === 'perdu' && (
            <div className="flex items-center gap-3 bg-amber-50 border border-amber-300 rounded-2xl p-4">
              <span className="text-2xl">🔍</span>
              <div className="flex-1">
                <p className="font-bold text-amber-800 text-sm">Alerte perdue active</p>
              </div>
              <button onClick={marquerRetrouve}
                className="text-xs bg-[#6E9E57] text-white font-semibold px-3 py-1.5 rounded-full hover:bg-[#5A8A45]">
                Retrouvé !
              </button>
            </div>
          )}
          {!isNew && isOwner && (
            <button type="button" onClick={() => setPartageOuvert(true)}
              className="w-full flex items-center gap-3 border border-[#6E9E57]/30 rounded-2xl p-4 hover:bg-[#6E9E57]/5 transition-colors text-left">
              <svg className="w-6 h-6 text-[#6E9E57]" fill="none" stroke="currentColor" strokeWidth={1.8} viewBox="0 0 24 24" aria-hidden>
                <path strokeLinecap="round" strokeLinejoin="round" d="M13.2 10.8a4 4 0 010 5.6l-2 2a4 4 0 01-5.6-5.6l1-1m3.2-1.6a4 4 0 010-5.6l2-2a4 4 0 015.6 5.6l-1 1" />
              </svg>
              <span className="flex-1">
                <span className="block text-sm font-medium text-[#1F2A2E]">Partager la fiche</span>
                <span className="block text-xs text-gray-500">Lien et QR code en lecture seule, onglets au choix (carnet de santé…)</span>
              </span>
              <span className="text-gray-400">›</span>
            </button>
          )}
          {partageOuvert && user && id && (
            <PartageAnimalModal animalId={String(id)} animalNom={animal.nom ?? 'Animal'} uid={user.uid}
              profileId={activeProfileId || availableProfiles.find(p => p.is_main)?.id || null}
              onClose={() => setPartageOuvert(false)} />
          )}
          {!isNew && !alerteId && (
            <Link href={`/animaux-perdus/declarer?animal=${id}`}
              className="flex items-center gap-3 border border-amber-200 rounded-2xl p-4 hover:bg-amber-50 transition-colors">
              <span className="text-2xl">🔍</span>
              <span className="text-sm font-medium text-amber-700">Déclarer perdu</span>
              <span className="ml-auto text-amber-400">›</span>
            </Link>
          )}

          {/* Identité */}
          <div className="bg-white rounded-2xl p-4 space-y-4 shadow-sm">
            <h3 className="font-bold text-[#1F2A2E] text-sm uppercase tracking-wide" style={{ fontFamily:'Galey,sans-serif' }}>Identité</h3>
            {editing ? (
              <>
                <Field label="Nom" value={animal.nom??''} onChange={v=>set('nom',v)} required />
                <Field label="Nom de pedigree / affixe" value={animal.nom_pedigree??''} onChange={v=>set('nom_pedigree',v)} />
                <SelectField label="Espèce" value={animal.espece??'chien'} onChange={v=>set('espece',v)}
                  options={ESPECES.map(e=>({ value:e, label:e.charAt(0).toUpperCase()+e.slice(1) }))} />
                {animal.espece === 'autre' && (
                  <Field label="Préciser l'espèce" value={animal.espece_autre??''} onChange={v=>set('espece_autre',v)} />
                )}
                <div>
                  <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Race</label>
                  <input list={`breeds-${id}`} value={animal.race??''} onChange={e=>set('race',e.target.value)}
                    className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30" placeholder="Sélectionner ou saisir" />
                  <datalist id={`breeds-${id}`}>{breeds.map(b => <option key={b} value={b}/>)}</datalist>
                </div>
                <div>
                  <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Sexe</label>
                  <div className="flex gap-2">
                    {['male','femelle','inconnu'].map(s => (
                      <button key={s} onClick={()=>set('sexe',s)}
                        className={`flex-1 py-2 rounded-xl border text-sm font-medium transition-colors ${animal.sexe===s ? 'bg-[#0C5C6C] border-[#0C5C6C] text-white' : 'border-gray-200 text-gray-600 hover:border-gray-300'}`}>
                        {s==='male'?'♂ Mâle':s==='femelle'?'♀ Femelle':'Inconnu'}
                      </button>
                    ))}
                  </div>
                </div>
                <Field label="Date de naissance" value={animal.date_naissance??''} onChange={v=>{ set('date_naissance',v); if (animal.provenance_qualite === 'naissance' && v) set('date_entree', v.substring(0, 10)); }} type="date"
                  min={bornesNaissanceAnimal(animal.espece).min} max={bornesNaissanceAnimal(animal.espece).max} />
                <Field label="Couleur / Robe" value={animal.couleur??''} onChange={v=>set('couleur',v)} />
                <Field label="Couleur des yeux" value={animal.couleur_yeux??''} onChange={v=>set('couleur_yeux',v)} />
                {animal.espece === 'cheval' ? (
                  <>
                    <Field label="N° de transpondeur (puce)" value={animal.identification??''} onChange={v=>set('identification',v)} />
                    <Field label="N° SIRE" value={animal.num_sire??''} onChange={v=>set('num_sire',v)} />
                    <Field label="N° carte d'immatriculation" value={animal.carte_immatriculation??''} onChange={v=>set('carte_immatriculation',v)} />
                    <Field label="N° livret / document d'identification" value={animal.livret_signaletique??''} onChange={v=>set('livret_signaletique',v)} />
                  </>
                ) : (
                  <>
                    <Field label={['chien','chat'].includes(animal.espece ?? '') ? "Identification (I-CAD, 15 chiffres)" : "Identification (puce / tatouage)"}
                      value={animal.identification??''} onChange={v=>set('identification',v)}
                      digitsOnly={['chien','chat'].includes(animal.espece ?? '')} />
                    {animal.espece !== 'oiseau' && <Field label="Passeport européen n°" value={animal.passeport_europeen??''} onChange={v=>set('passeport_europeen',v)} />}
                  </>
                )}
                <div className="flex items-center justify-between">
                  <span className="text-sm text-gray-700">Stérilisé(e)</span>
                  <button onClick={()=>set('sterilise',!animal.sterilise)}
                    className={`w-12 h-6 rounded-full transition-colors relative ${animal.sterilise ? 'bg-[#6E9E57]' : 'bg-gray-400'}`}>
                    <div className={`w-5 h-5 bg-white rounded-full absolute top-0.5 transition-transform ${animal.sterilise ? 'translate-x-6' : 'translate-x-0.5'}`}/>
                  </button>
                </div>
                {animal.sterilisation_requise && !animal.sterilise && !animal.sterilisation_validee && (
                  <p className="text-xs text-orange-700 -mt-1">
                    Stérilisation demandée par l&apos;éleveur
                    {animal.sterilisation_echeance ? ` avant le ${fmtDate(animal.sterilisation_echeance)}` : ''}. Activez ce réglage une fois faite pour qu&apos;il valide.
                  </p>
                )}
                {showPoil && <SelectField label="Type de poil" value={animal.type_poil??''} onChange={v=>set('type_poil',v)}
                  options={[{value:'',label:'—'}, ...[...TYPES_POIL, ...(animal.espece==='chien' ? ['Dur'] : [])].map(t=>({value:t,label:t}))]} />}
                {showTaille && <Field label={animal.espece==='cheval'?'Taille au garrot (cm)':'Taille (cm)'} value={animal.taille??''} onChange={v=>set('taille',v)} />}
                {animal.espece!=='oiseau' && <Field label="Poids (kg)" value={animal.poids != null ? String(animal.poids) : ''} onChange={v=>set('poids',v)} />}
                <Field label="Description" value={animal.description??''} onChange={v=>set('description',v)} rows={3} />
                <Field label="Notes" value={animal.notes??''} onChange={v=>set('notes',v)} rows={2} />
              </>
            ) : (
              <div className="space-y-2">
                {[
                  { label:'Nom', value:animal.nom },
                  { label:'Espèce', value: animal.espece === 'autre'
                      ? (animal.espece_autre || 'Autre')
                      : (animal.espece ? animal.espece.charAt(0).toUpperCase()+animal.espece.slice(1) : undefined) },
                  { label:'Race', value:animal.race },
                  { label:'Sexe', value:animal.sexe==='male'?'♂ Mâle':animal.sexe==='femelle'?'♀ Femelle':'Inconnu' },
                  { label:'Naissance', value: animal.date_naissance ? `${fmtDate(animal.date_naissance)} (${age(animal.date_naissance)})` : undefined },
                  { label:'Couleur', value:animal.couleur },
                  { label:'Couleur des yeux', value:animal.couleur_yeux },
                  { label: animal.espece === 'cheval' ? 'Transpondeur' : 'Identification', value:animal.identification },
                  { label:'N° SIRE', value:animal.num_sire, show: animal.espece === 'cheval' },
                  { label:'Carte immat.', value:animal.carte_immatriculation, show: animal.espece === 'cheval' },
                  { label:'Livret', value:animal.livret_signaletique, show: animal.espece === 'cheval' },
                  { label:'Passeport', value:animal.passeport_europeen, show: animal.espece !== 'oiseau' && animal.espece !== 'cheval' },
                  { label:'Stérilisé(e)', value:animal.sterilise===true?'Oui':animal.sterilise===false?'Non':'Non renseigné' },
                  { label:'Type de poil', value:animal.type_poil, show: showPoil },
                  { label:'Taille', value:animal.taille ? animal.taille+' cm' : undefined, show: showTaille },
                  { label:'Poids', value:animal.poids ? animal.poids+' kg' : undefined, show: animal.espece !== 'oiseau' },
                ].filter(r=>r.show!==false).map(r=>(
                  <div key={r.label} className="flex gap-2 text-sm">
                    <span className="text-gray-400 w-28 flex-shrink-0">{r.label}</span>
                    <span className={r.value ? 'text-[#1F2A2E] font-medium' : 'text-gray-400 italic'}>
                      {r.value || 'Non renseigné'}
                    </span>
                  </div>
                ))}
                <div className="pt-2 border-t border-gray-100 space-y-1">
                  <p className="text-gray-400 text-xs font-semibold uppercase">Description</p>
                  <p className={animal.description ? 'text-sm text-gray-600' : 'text-sm text-gray-400 italic'}>
                    {animal.description || 'Non renseigné'}
                  </p>
                </div>
                <div className="space-y-1">
                  <p className="text-gray-400 text-xs font-semibold uppercase">Notes</p>
                  <p className={animal.notes ? 'text-sm text-gray-600' : 'text-sm text-gray-400 italic'}>
                    {animal.notes || 'Non renseigné'}
                  </p>
                </div>
              </div>
            )}
          </div>

          {/* Pedigree */}
          {editing && (
            <div className="bg-white rounded-2xl p-4 space-y-4 shadow-sm">
              <h3 className="font-bold text-[#1F2A2E] text-sm uppercase tracking-wide" style={{ fontFamily:'Galey,sans-serif' }}>🏅 Pedigree & Registre de race</h3>
              <div>
                <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-2 block">
                  {PEDIGREE_CONFIG[animal.espece ?? '']?.label ?? 'Inscription au registre'}
                </label>
                <div className="flex flex-wrap gap-2">
                  {(PEDIGREE_CONFIG[animal.espece ?? '']?.types ?? ['Oui', 'Non']).map(t => (
                    <button key={t} type="button" onClick={() => { set('pedigree_lof', t); set('pedigree', !t.toLowerCase().startsWith('non')); }}
                      className={`px-4 py-2 rounded-xl border text-sm font-medium transition-colors ${animal.pedigree_lof === t ? 'bg-[#0C5C6C] border-[#0C5C6C] text-white' : 'border-gray-200 text-gray-600 hover:border-gray-300'}`}>
                      {libellePedigree(t)}
                    </button>
                  ))}
                </div>
              </div>
              {animal.pedigree_lof && !animal.pedigree_lof.toLowerCase().startsWith('non') && (
                <>
                  <Field label={animal.pedigree_lof?.startsWith('Club') ? "N° de pedigree / d'inscription au club" : 'N° de pedigree (LOF, LOOF, SIRE…)'} value={animal.pedigree_numero ?? ''} onChange={v => set('pedigree_numero', v)} />
                  <Field label={animal.pedigree_lof?.startsWith('Club') ? 'Nom du club de race' : 'Club / Registre'} value={animal.club_registre ?? ''} onChange={v => set('club_registre', v)} />
                  <div>
                    <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Document pedigree</label>
                    <div className="flex items-center gap-3">
                      <label className={`inline-flex items-center gap-2 px-4 py-2 rounded-xl border text-sm cursor-pointer transition-colors ${uploadingPedigree ? 'bg-gray-50 text-gray-400 border-gray-200' : 'border-[#0C5C6C]/40 text-[#0C5C6C] hover:bg-[#0C5C6C]/5'}`}>
                        {uploadingPedigree ? '⏳ Envoi…' : '📄 Joindre le pedigree'}
                        <input type="file" className="hidden" accept=".pdf,.jpg,.jpeg,.png,.webp" disabled={uploadingPedigree}
                          onChange={async e => {
                            const file = e.target.files?.[0]; if (!file || !user) return;
                            setUploadingPedigree(true);
                            try {
                              const path = `documents/${user.uid}/${id ?? 'new'}/${Date.now()}_pedigree.${file.name.split('.').pop()}`;
                              const { error } = await supabase.storage.from('media').upload(path, file);
                              if (!error) {
                                const { data: { publicUrl } } = supabase.storage.from('media').getPublicUrl(path);
                                set('pedigree_url', publicUrl);
                                if (!isNew && id) await supabase.from('animaux').update({ pedigree_url: publicUrl }).eq('id', id);
                              }
                            } finally { setUploadingPedigree(false); e.target.value = ''; }
                          }} />
                      </label>
                      {animal.pedigree_url && (
                        <a href={animal.pedigree_url} target="_blank" rel="noopener noreferrer"
                          className="text-xs text-[#0C5C6C] hover:underline">Voir →</a>
                      )}
                    </div>
                  </div>
                </>
              )}
            </div>
          )}
          {/* Pedigree — vue */}
          {!editing && (
            <div className="bg-white rounded-2xl p-4 space-y-2 shadow-sm">
              <h3 className="font-bold text-[#1F2A2E] text-sm uppercase tracking-wide mb-2" style={{ fontFamily:'Galey,sans-serif' }}>🏅 Pedigree & Registre</h3>
              <div className="flex gap-2 text-sm">
                <span className="text-gray-400 w-28 flex-shrink-0">Inscription</span>
                <span className={animal.pedigree_lof ? 'font-medium text-[#1F2A2E]' : 'text-gray-400 italic'}>
                  {animal.pedigree_lof ? libellePedigree(animal.pedigree_lof) : 'Non renseigné'}
                </span>
              </div>
              {animal.pedigree_numero && (
                <div className="flex gap-2 text-sm">
                  <span className="text-gray-400 w-28 flex-shrink-0">N° pedigree</span>
                  <span className="font-medium text-[#1F2A2E]">{animal.pedigree_numero}</span>
                </div>
              )}
              <div className="flex gap-2 text-sm">
                <span className="text-gray-400 w-28 flex-shrink-0">Club / Registre</span>
                <span className={animal.club_registre ? 'font-medium text-[#1F2A2E]' : 'text-gray-400 italic'}>
                  {animal.club_registre || 'Non renseigné'}
                </span>
              </div>
              {animal.pedigree_url && (
                <a href={animal.pedigree_url} target="_blank" rel="noopener noreferrer"
                  className="inline-flex items-center gap-1 text-sm text-[#0C5C6C] hover:underline">📄 Document pedigree</a>
              )}
            </div>
          )}

          {/* Généalogie (éleveur) */}
          {isEleveur && (
            <div className="bg-white rounded-2xl p-4 space-y-4 shadow-sm">
              <h3 className="font-bold text-[#1F2A2E] text-sm uppercase tracking-wide" style={{ fontFamily:'Galey,sans-serif' }}>Généalogie</h3>
              {editing ? (
                <div className="grid grid-cols-2 gap-3">
                  {mesMales.length > 0 && (
                    <div className="col-span-2 flex items-center justify-between pt-1">
                      <span className="text-xs font-semibold text-gray-400 uppercase tracking-wide">♂ Père</span>
                      <button type="button" onClick={() => setShowPerePicker(true)}
                        className="text-xs text-[#0C5C6C] font-semibold hover:text-[#094F5D]">
                        Choisir parmi mes animaux
                      </button>
                    </div>
                  )}
                  <Field label="Nom du père" value={animal.nom_pere??''} onChange={v=>set('nom_pere',v)} />
                  <Field label="Puce père" value={animal.puce_pere??''} onChange={v=>set('puce_pere',v)} />
                  <Field label="Nom de pedigree du père (affixe)" value={animal.nom_pedigree_pere??''} onChange={v=>set('nom_pedigree_pere',v)} />
                  <Field label="Date de naissance du père" value={animal.date_naissance_pere??''} onChange={v=>set('date_naissance_pere',v)} type="date" />
                  {perePuceMatch && animal.nom_pere !== perePuceMatch.nom && (
                    <div className="col-span-2 flex items-center justify-between gap-2 bg-blue-50 border border-blue-100 rounded-lg px-3 py-2">
                      <span className="text-xs text-[#0C5C6C]">
                        🔗 Puce trouvée en base : <strong>{perePuceMatch.nom}</strong>{perePuceMatch.race ? ` (${perePuceMatch.race})` : ''}
                      </span>
                      <button type="button" onClick={() => {
                        set('nom_pere', perePuceMatch.nom);
                        set('race_pere', perePuceMatch.race ?? '');
                        setPerePuceMatch(null);
                      }} className="text-xs font-semibold text-[#0C5C6C] hover:underline flex-shrink-0">Rattacher</button>
                    </div>
                  )}
                  <div className="col-span-2">
                    <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Race du père</label>
                    <input list={`breeds-pere-${id}`} value={animal.race_pere??''} onChange={e=>set('race_pere',e.target.value)}
                      className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30" placeholder="Sélectionner ou saisir" />
                    <datalist id={`breeds-pere-${id}`}>{breeds.map(b => <option key={b} value={b}/>)}</datalist>
                  </div>
                  {mesFemelles.length > 0 && (
                    <div className="col-span-2 flex items-center justify-between pt-1">
                      <span className="text-xs font-semibold text-gray-400 uppercase tracking-wide">♀ Mère</span>
                      <button type="button" onClick={() => setShowMerePicker(true)}
                        className="text-xs text-[#6E9E57] font-semibold hover:text-[#5A8A45]">
                        Choisir parmi mes animaux
                      </button>
                    </div>
                  )}
                  <Field label="Nom de la mère" value={animal.nom_mere??''} onChange={v=>set('nom_mere',v)} />
                  <Field label="Puce mère" value={animal.puce_mere??''} onChange={v=>set('puce_mere',v)} />
                  <Field label="Nom de pedigree de la mère (affixe)" value={animal.nom_pedigree_mere??''} onChange={v=>set('nom_pedigree_mere',v)} />
                  <Field label="Date de naissance de la mère" value={(animal.date_naissance_mere??'').slice(0, 10)} onChange={v=>set('date_naissance_mere',v)} type="date" />
                  {merePuceMatch && animal.nom_mere !== merePuceMatch.nom && (
                    <div className="col-span-2 flex items-center justify-between gap-2 bg-green-50 border border-green-100 rounded-lg px-3 py-2">
                      <span className="text-xs text-[#5A8A45]">
                        🔗 Puce trouvée en base : <strong>{merePuceMatch.nom}</strong>{merePuceMatch.race ? ` (${merePuceMatch.race})` : ''}
                      </span>
                      <button type="button" onClick={() => {
                        set('nom_mere', merePuceMatch.nom);
                        set('race_mere', merePuceMatch.race ?? '');
                        setMerePuceMatch(null);
                      }} className="text-xs font-semibold text-[#5A8A45] hover:underline flex-shrink-0">Rattacher</button>
                    </div>
                  )}
                  <div className="col-span-2">
                    <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-1 block">Race de la mère</label>
                    <input list={`breeds-mere-${id}`} value={animal.race_mere??''} onChange={e=>set('race_mere',e.target.value)}
                      className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 focus:ring-[#0C5C6C]/30" placeholder="Sélectionner ou saisir" />
                    <datalist id={`breeds-mere-${id}`}>{breeds.map(b => <option key={b} value={b}/>)}</datalist>
                  </div>
                </div>
              ) : (
                <div className="space-y-2">
                  {[
                    { label:'♂ Père', nom:animal.nom_pere, puce:animal.puce_pere, race:animal.race_pere, ped:animal.nom_pedigree_pere, dn:animal.date_naissance_pere },
                    { label:'♀ Mère', nom:animal.nom_mere, puce:animal.puce_mere, race:animal.race_mere, ped:animal.nom_pedigree_mere, dn:animal.date_naissance_mere },
                  ].map(row => (row.nom || row.puce || row.race || row.ped) && (
                    <div key={row.label} className="text-sm space-y-0.5">
                      <p className="text-gray-400 text-xs font-semibold uppercase">{row.label}</p>
                      <div className="flex flex-wrap gap-3">
                        {row.nom && <span className="text-[#1F2A2E] font-medium">{row.nom}</span>}
                        {row.ped && <span className="text-[#1F2A2E]">{row.ped}</span>}
                        {row.dn && <span className="text-gray-500">né{row.label.includes('Mère') ? 'e' : ''} le {new Date(row.dn).toLocaleDateString('fr-FR')}</span>}
                        {row.race && <span className="text-gray-500">{row.race}</span>}
                        {row.puce && <span className="text-gray-400 text-xs">#{row.puce}</span>}
                      </div>
                    </div>
                  ))}
                  {!animal.nom_pere && !animal.nom_mere && <p className="text-sm text-gray-400">Non renseignée</p>}
                </div>
              )}
            </div>
          )}

          {/* Contacts urgence */}
          {(
            <div className="bg-white rounded-2xl p-4 space-y-3 shadow-sm">
              <div className="flex items-center justify-between">
                <h3 className="font-bold text-[#1F2A2E] text-sm uppercase tracking-wide" style={{ fontFamily:'Galey,sans-serif' }}>Contacts urgence</h3>
                {editing && (
                  <div className="flex items-center gap-3">
                    <button onClick={()=>{ setShowContactSearch(v=>!v); setContactResults([]); setContactSearchDone(false); }}
                      className="text-xs text-[#0C5C6C] font-semibold">🔍 Rechercher</button>
                    <button onClick={()=>set('contacts_urgence', [...(animal.contacts_urgence??[]), {nom:'',tel:''}])}
                      className="text-xs text-[#0C5C6C] font-semibold">+ Ajouter</button>
                  </div>
                )}
              </div>
              {editing && showContactSearch && (
                <div className="border border-gray-200 rounded-xl p-3 space-y-2 bg-gray-50">
                  <p className="text-xs text-gray-500">Nom, prénom ou email d&apos;un utilisateur PetsMatch.</p>
                  <div className="flex gap-2">
                    <input value={contactQuery} onChange={e=>setContactQuery(e.target.value)}
                      onKeyDown={e=>{ if (e.key==='Enter') searchContactPetsMatch(); }}
                      placeholder="Nom, prénom ou email…"
                      className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm bg-white" />
                    <button onClick={searchContactPetsMatch} disabled={contactSearching}
                      className="px-3 py-2 rounded-xl bg-[#0C5C6C] text-white text-sm font-semibold disabled:opacity-50">
                      {contactSearching ? '…' : 'Chercher'}
                    </button>
                  </div>
                  {contactResults.map((r,i) => (
                    <button key={i} onClick={()=>addContactFromSearch(r)}
                      className="w-full flex items-center gap-2 border border-gray-200 rounded-xl px-3 py-2 bg-white text-left hover:bg-gray-50">
                      <span className="text-[#0C5C6C]">👤</span>
                      <span className="flex-1">
                        <span className="block text-sm font-semibold text-[#1F2A2E]">{r.nom}</span>
                        {r.tel && <span className="block text-xs text-gray-400">{r.tel}</span>}
                      </span>
                      <span className="text-gray-400">›</span>
                    </button>
                  ))}
                  {contactSearchDone && contactResults.length === 0 && (
                    <p className="text-sm text-gray-400">Aucun utilisateur trouvé.</p>
                  )}
                </div>
              )}
              {(animal.contacts_urgence ?? []).map((c,i) => (
                <div key={i} className="flex gap-2 items-center">
                  {editing ? (
                    <>
                      <input value={c.nom} onChange={e=>{
                        const arr = [...(animal.contacts_urgence??[])];
                        arr[i] = {...arr[i], nom:e.target.value};
                        set('contacts_urgence',arr);
                      }} placeholder="Nom" className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm" />
                      <input value={c.tel} onChange={e=>{
                        const arr = [...(animal.contacts_urgence??[])];
                        arr[i] = {...arr[i], tel:e.target.value};
                        set('contacts_urgence',arr);
                      }} placeholder="Téléphone" className="flex-1 border border-gray-200 rounded-xl px-3 py-2 text-sm" />
                      <button onClick={()=>{
                        const arr = (animal.contacts_urgence??[]).filter((_,j)=>j!==i);
                        set('contacts_urgence',arr);
                      }} className="text-red-400 hover:text-red-600 text-lg">×</button>
                    </>
                  ) : (
                    <div className="text-sm">
                      <span className="font-medium text-[#1F2A2E]">{c.nom}</span>
                      {c.tel && <a href={`tel:${c.tel}`} className="ml-2 text-[#0C5C6C] hover:underline">{c.tel}</a>}
                    </div>
                  )}
                </div>
              ))}
              {!(animal.contacts_urgence?.length) && !editing && <p className="text-sm text-gray-400">Aucun contact</p>}
            </div>
          )}

          {/* Personnes autorisées à déposer / récupérer (pension, pet-sitter) — miroir appli */}
          {(editing || (animal.personnes_autorisees?.length ?? 0) > 0) && (
            <div className="bg-white rounded-2xl p-4 space-y-3 shadow-sm">
              <div className="flex items-center justify-between">
                <h3 className="font-bold text-[#1F2A2E] text-sm uppercase tracking-wide" style={{ fontFamily:'Galey,sans-serif' }}>Personnes autorisées à déposer / récupérer</h3>
                {editing && (
                  <button onClick={()=>set('personnes_autorisees', [...(animal.personnes_autorisees??[]), {nom:'',tel:'',lien:''}])}
                    className="text-xs text-[#0C5C6C] font-semibold">+ Ajouter</button>
                )}
              </div>
              <p className="text-xs text-gray-400">Pour la pension ou le pet-sitter (en plus de vous-même).</p>
              {(animal.personnes_autorisees ?? []).map((c,i) => (
                <div key={i} className="flex flex-wrap gap-2 items-center">
                  {editing ? (
                    <>
                      {(['nom','lien','tel'] as const).map(k => (
                        <input key={k} value={c[k] ?? ''} onChange={e=>{
                          const arr = [...(animal.personnes_autorisees??[])];
                          arr[i] = {...arr[i], [k]: e.target.value};
                          set('personnes_autorisees',arr);
                        }} placeholder={k==='nom' ? 'Nom' : k==='lien' ? 'Lien (ex. conjoint, voisin)' : 'Téléphone'}
                          className="flex-1 min-w-[120px] border border-gray-200 rounded-xl px-3 py-2 text-sm" />
                      ))}
                      <button onClick={()=>set('personnes_autorisees', (animal.personnes_autorisees??[]).filter((_,j)=>j!==i))}
                        className="text-red-400 hover:text-red-600 text-lg" aria-label="Retirer">×</button>
                    </>
                  ) : (
                    <div className="text-sm">
                      <span className="font-medium text-[#1F2A2E]">{c.nom}</span>
                      {c.lien && <span className="text-gray-400"> ({c.lien})</span>}
                      {c.tel && <a href={`tel:${c.tel}`} className="ml-2 text-[#0C5C6C] hover:underline">{c.tel}</a>}
                    </div>
                  )}
                </div>
              ))}
            </div>
          )}

          {/* Registre Entrée/Sortie (éleveur) */}
          {isEleveur && (
            <div id="registre-section" className="bg-white rounded-2xl shadow-sm overflow-hidden">
              <button onClick={()=>setShowRegistre(!showRegistre)}
                className="w-full flex items-center gap-3 p-4 hover:bg-gray-50 transition-colors">
                <span className="text-xl">📂</span>
                <span className="flex-1 text-left font-semibold text-sm text-[#1F2A2E]" style={{ fontFamily:'Galey,sans-serif' }}>Registre Entrée / Sortie</span>
                {!showRegistre && animal.statut && (
                  <span className={`text-xs font-semibold px-2 py-0.5 rounded-full mr-1 ${STATUT_FR[animal.statut]?.color ?? ''}`}>
                    {STATUT_FR[animal.statut]?.label}
                  </span>
                )}
                <svg className={`w-4 h-4 text-gray-400 transition-transform ${showRegistre?'rotate-180':''}`} fill="none" stroke="currentColor" viewBox="0 0 24 24">
                  <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M19 9l-7 7-7-7"/>
                </svg>
              </button>
              {showRegistre && (
                <div className="border-t border-gray-100 p-4 space-y-4">
                  {!editing ? (
                    /* ── Vue lecture seule ── */
                    <div className="space-y-2">
                      {(() => {
                        const st = STATUT_FR[animal.statut ?? 'present'];
                        return <span className={`inline-flex items-center px-2.5 py-1 rounded-full text-xs font-semibold ${st.color}`}>{st.label}</span>;
                      })()}
                      {[
                        { label:"Date d'entrée", value: animal.date_entree ? new Date(animal.date_entree).toLocaleDateString('fr-FR') : undefined },
                        { label:'Provenance', value: PROV_FR[animal.provenance_qualite??''] },
                        { label:'Fournisseur', value: animal.provenance_nom },
                        { label:'Adresse', value: animal.provenance_adresse },
                        { label:'Réf. import.', value: animal.importation_ref },
                        ...(animal.provenance_qualite === 'naissance' ? [
                          { label:'Mère (puce)', value: animal.puce_mere },
                          { label:'Race mère', value: animal.race_mere },
                        ] : []),
                        { label:'Naissance mère', value: animal.date_naissance_mere ? new Date(animal.date_naissance_mere).toLocaleDateString('fr-FR') : undefined },
                        ...(animal.statut==='sorti' ? [
                          { label:'Date de sortie', value: animal.date_sortie ? new Date(animal.date_sortie).toLocaleDateString('fr-FR') : undefined },
                          { label:'Destinataire', value: DEST_FR[animal.destinataire_qualite??''] },
                          { label:'Nom destinataire', value: animal.destinataire_nom },
                          { label:'Adresse dest.', value: animal.destinataire_adresse },
                          { label:'Tél. dest.', value: destContact?.tel,
                            href: destContact?.tel ? `tel:${destContact.tel}` : undefined },
                          { label:'Email dest.', value: destContact?.email,
                            href: destContact?.email ? `mailto:${destContact.email}` : undefined },
                        ] : []),
                        ...(animal.statut==='decede' ? [
                          { label:'Date de décès', value: animal.date_sortie ? new Date(animal.date_sortie).toLocaleDateString('fr-FR') : undefined },
                          { label:'Cause', value: MORT_FR[animal.cause_mort??''] },
                          { label:'Circonstances', value: animal.circonstances_deces ?? undefined },
                        ] : []),
                      ].filter(r=>r.value).map((r: { label: string; value?: string; href?: string })=>(
                        <div key={r.label} className="flex gap-2 text-sm">
                          <span className="text-gray-400 w-36 flex-shrink-0">{r.label}</span>
                          {r.href
                            ? <a href={r.href} className="text-[#0C5C6C] font-medium hover:underline break-all">{r.value}</a>
                            : <span className="text-[#1F2A2E] font-medium">{r.value}</span>}
                        </div>
                      ))}
                    </div>
                  ) : (
                    /* ── Mode édition ── */
                    <>
                      {/* Statut */}
                      <div>
                        <label className="text-xs font-semibold text-gray-400 uppercase tracking-wide mb-2 block">Statut</label>
                        <div className="flex gap-2">
                          {[{v:'present',l:'Présent',c:'#6E9E57'},{v:'sorti',l:'Sorti',c:'#0C5C6C'},{v:'decede',l:'Décédé',c:'#EF4444'}].map(s=>(
                            <button key={s.v} onClick={()=>set('statut',s.v)}
                              style={animal.statut===s.v ? {backgroundColor:s.c,borderColor:s.c,color:'#fff'} : {borderColor:'#d1d5db',color:s.c}}
                              className="flex-1 py-2 rounded-xl border text-sm font-semibold transition-colors">
                              {s.l}
                            </button>
                          ))}
                        </div>
                      </div>
                      {/* Entrée */}
                      <Field label="Date d'entrée" value={animal.date_entree??''} onChange={v=>set('date_entree',v)} type="date" />
                      <SelectField label="Qualité du fournisseur" value={animal.provenance_qualite??''}
                        onChange={v => {
                          set('provenance_qualite', v);
                          if (v === 'naissance') {
                            if (!animal.provenance_nom && nomElevage) set('provenance_nom', nomElevage);
                            if (!animal.provenance_adresse && adresseElevage) set('provenance_adresse', adresseElevage);
                            // Né à l'élevage : l'entrée au registre, c'est la naissance.
                            if (animal.date_naissance) set('date_entree', animal.date_naissance.substring(0, 10));
                          }
                        }}
                        options={[{value:'',label:'—'}, ...PROV_QUALITES.map(q=>({value:q,label:PROV_FR[q]??q}))]} />
                      <Field label="Nom / Élevage fournisseur" value={animal.provenance_nom??''} onChange={v=>set('provenance_nom',v)} />
                      <Field label="Adresse fournisseur" value={animal.provenance_adresse??''} onChange={v=>set('provenance_adresse',v)} />
                      {animal.provenance_qualite === 'naissance' && (animal.nom_mere || animal.puce_mere) && (
                        <div className="flex items-center gap-2 px-3 py-2 rounded-xl bg-[#F0F8EE] border border-[#A7C79A] text-sm">
                          <span className="text-[#6E9E57]">♀</span>
                          <span className="text-[#4A7A3A]">Mère : {animal.nom_mere || '—'}{animal.puce_mere ? ` · Puce ${animal.puce_mere}` : ''}</span>
                        </div>
                      )}
                      {animal.provenance_qualite === 'importation' && (
                        <Field label="Référence d'importation" value={animal.importation_ref??''} onChange={v=>set('importation_ref',v)} />
                      )}
                      <Field label="Date de naissance de la mère" value={animal.date_naissance_mere??''} onChange={v=>set('date_naissance_mere',v)} type="date" />
                      {/* Sortie */}
                      {animal.statut === 'sorti' && (
                        <>
                          <Field label="Date de sortie" value={animal.date_sortie??''} onChange={v=>set('date_sortie',v)} type="date" />
                          <SelectField label="Qualité du destinataire" value={animal.destinataire_qualite??''} onChange={v=>set('destinataire_qualite',v)}
                            options={[{value:'',label:'—'}, ...DEST_QUALITES.map(q=>({value:q,label:DEST_FR[q]??q}))]} />
                          <Field label="Nom du destinataire" value={animal.destinataire_nom??''} onChange={v=>set('destinataire_nom',v)} />
                          <Field label="Adresse destinataire" value={animal.destinataire_adresse??''} onChange={v=>set('destinataire_adresse',v)} />
                        </>
                      )}
                      {/* Décès */}
                      {animal.statut === 'decede' && (
                        <>
                          <Field label="Date de décès" value={animal.date_sortie??''} onChange={v=>set('date_sortie',v)} type="date" />
                          <SelectField label="Cause du décès" value={animal.cause_mort??''} onChange={v=>set('cause_mort',v)}
                            options={[{value:'',label:'—'}, ...CAUSES_MORT.map(c=>({value:c,label:MORT_FR[c]??c}))]} />
                          {/* Texte libre repris au registre des entrées / sorties. */}
                          <label className="block">
                            <span className="text-xs font-medium text-gray-500">Circonstances</span>
                            <textarea value={animal.circonstances_deces ?? ''} onChange={e=>set('circonstances_deces', e.target.value)} rows={3}
                              placeholder="Ex : retrouvé mort au box le matin, euthanasie après…"
                              className="mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C] resize-none" />
                          </label>
                        </>
                      )}
                      {!isNew && (
                        <button onClick={saveRegistre}
                          className="w-full py-2.5 bg-[#0C5C6C] hover:bg-[#094F5D] text-white text-sm font-semibold rounded-xl transition-colors">
                          Enregistrer le registre
                        </button>
                      )}
                    </>
                  )}
                  {/* ── Historique mouvements ── */}
                  <div className="pt-2 border-t border-gray-100">
                    <div className="flex items-center justify-between mb-2">
                      <span className="text-xs font-semibold text-gray-400 uppercase tracking-wide">Historique des mouvements</span>
                      <button onClick={() => setShowAddMvt(true)}
                        className="text-xs font-semibold text-[#6E9E57] hover:text-[#4A7A3A] flex items-center gap-1">
                        <svg className="w-3.5 h-3.5" fill="none" stroke="currentColor" viewBox="0 0 24 24"><path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M12 4v16m8-8H4"/></svg>
                        Ajouter
                      </button>
                    </div>
                    {mouvements.length === 0 ? (
                      <p className="text-xs text-gray-400">Aucun mouvement · utilisez &quot;Ajouter&quot; pour saillies, pensions…</p>
                    ) : (
                      <div className="space-y-2">
                        {mouvements.map(m => {
                          const isE = m.type === 'entree';
                          const motifLabels: Record<string,string> = {cession:'Cession',saillie:'Saillie',pension:'Pension / Garde',retraite:'Retraite',adoption:'Adoption',vente:'Vente',naissance:'Naissance',achat:'Achat',retour_saillie:'Retour saillie',retour_pension:'Retour pension',autre:'Autre'};
                          const provFr: Record<string,string> = {eleveur:'Éleveur',particulier:'Particulier',refuge:'Refuge',association:'Association',naissance:'Naissance',importation:'Importation',autre:'Autre'};
                          const tiers = isE ? [provFr[m.provenance_qualite??''], m.provenance_nom].filter(Boolean).join(' — ') : [provFr[m.destinataire_qualite??''], m.destinataire_nom].filter(Boolean).join(' — ');
                          return (
                            <div key={m.id} className={`flex items-start gap-2 px-3 py-2 rounded-xl text-xs ${isE ? 'bg-[#F0F8EE] border border-[#A7C79A]' : 'bg-orange-50 border border-orange-200'}`}>
                              <span className={isE ? 'text-[#6E9E57]' : 'text-orange-600'}>{isE ? '↓' : '↑'}</span>
                              <div className="flex-1 min-w-0">
                                <span className={`font-semibold ${isE ? 'text-[#4A7A3A]' : 'text-orange-700'}`}>{isE ? 'Entrée' : 'Sortie'}</span>
                                {m.motif && <span className="text-gray-500"> · {motifLabels[m.motif] ?? m.motif}</span>}
                                {tiers && <div className="text-gray-500 truncate">{tiers}</div>}
                              </div>
                              <span className="text-gray-400 whitespace-nowrap">{new Date(m.date_mouvement).toLocaleDateString('fr-FR')}</span>
                            </div>
                          );
                        })}
                      </div>
                    )}
                  </div>
                </div>
              )}
            </div>
          )}
          {/* Documents */}
          {!isNew && (
            <div className="bg-white rounded-2xl shadow-sm overflow-hidden">
              <div className="flex items-center gap-3 p-4 border-b border-gray-100">
                <span className="text-xl">📎</span>
                <span className="flex-1 font-semibold text-sm text-[#1F2A2E]" style={{ fontFamily:'Galey,sans-serif' }}>Documents</span>
                <select value={pendingDocType} onChange={e => setPendingDocType(e.target.value)}
                  className="text-xs border border-gray-200 rounded-lg px-2 py-1.5 bg-white focus:outline-none focus:border-[#0C5C6C] mr-1">
                  {DOC_TYPES.map(t => <option key={t.value} value={t.value}>{t.icon} {t.label}</option>)}
                </select>
                <label className={`text-xs font-semibold px-3 py-1.5 rounded-full cursor-pointer transition-colors ${uploading ? 'bg-gray-200 text-gray-400' : 'bg-[#0C5C6C] text-white hover:bg-[#094F5D]'}`}>
                  {uploading ? 'Envoi…' : '+ Ajouter'}
                  <input type="file" className="hidden" disabled={uploading}
                    accept={ACCEPT_DOCUMENTS}
                    onChange={e => { const f = e.target.files?.[0]; if (f) uploadDocument(f); e.target.value = ''; }} />
                </label>
              </div>
              <p className="px-4 pt-2 text-[11px] text-gray-400">Formats acceptés : {FORMATS_DOCUMENTS}.</p>
              <div className="divide-y divide-gray-50">
                {(animal.documents ?? []).length === 0 && (
                  <p className="p-4 text-sm text-gray-400">Aucun document</p>
                )}
                {(animal.documents ?? []).map((doc, i) => (
                  <div key={i} className="flex items-center gap-3 px-4 py-3">
                    <span className="text-2xl flex-shrink-0">
                      {DOC_TYPES.find(t => t.value === doc.categorie)?.icon ?? (doc.type?.includes('pdf') ? '📄' : doc.type?.includes('image') ? '🖼️' : '📁')}
                    </span>
                    <div className="flex-1 min-w-0">
                      <p className="text-sm font-medium text-[#1F2A2E] truncate">{doc.nom}</p>
                      {doc.categorie && doc.categorie !== 'autre' && (
                        <p className="text-xs text-gray-400">{DOC_TYPES.find(t => t.value === doc.categorie)?.label}</p>
                      )}
                    </div>
                    <LienDocument href={doc.url} target="_blank" rel="noopener noreferrer"
                      className="text-xs text-[#0C5C6C] hover:underline mr-2">Voir</LienDocument>
                    <button onClick={() => deleteDocument(i)} className="text-red-300 hover:text-red-500 text-lg">×</button>
                  </div>
                ))}
              </div>
            </div>
          )}
        {/* ── Journal de pension ───────────────────────────────────────────── */}
        {!isNew && hasPensionUpdates && (
          <button onClick={() => setShowJournal(true)}
            className="w-full text-left rounded-2xl border border-[#6E9E57]/30 bg-[#6E9E57]/5 p-4 hover:bg-[#6E9E57]/10 transition-colors">
            <div className="flex items-center gap-2">
              <span className="text-base">📸</span>
              <p className="font-bold text-sm text-[#6E9E57]" style={{ fontFamily: 'Galey, sans-serif' }}>
                Nouvelles de la pension
              </p>
              <span className="ml-auto text-gray-400">›</span>
            </div>
          </button>
        )}
        {showJournal && (
          <PensionJournal
            animalId={id}
            animalNom={animal.nom || 'Animal'}
            readOnly
            onClose={() => setShowJournal(false)}
          />
        )}
        {/* ── Suivi de progression éducateur/comportementaliste ────────────── */}
        {!isNew && hasEducationRapports && (
          <button onClick={() => {
            setShowEducationRapports(true);
            supabase.from('education_progression').select('*')
              .eq('animal_id', id).order('date_seance', { ascending: false })
              .then(({ data }) => setEducationRapports(((data ?? []) as { statut?: string | null }[]).filter(r => r.statut !== 'brouillon') as typeof educationRapports));
          }}
            className="w-full text-left rounded-2xl border border-[#7B5EA7]/30 bg-[#7B5EA7]/5 p-4 hover:bg-[#7B5EA7]/10 transition-colors">
            <div className="flex items-center gap-2">
              <span className="text-base">🐾</span>
              <p className="font-bold text-sm text-[#7B5EA7]" style={{ fontFamily: 'Galey, sans-serif' }}>
                Suivi de progression
              </p>
              <span className="ml-auto text-gray-400">›</span>
            </div>
          </button>
        )}
        {showEducationRapports && (
          <div className="fixed inset-0 bg-black/50 z-50 flex items-end md:items-center justify-center p-4"
            onClick={() => setShowEducationRapports(false)}>
            <div className="bg-white rounded-2xl w-full max-w-lg max-h-[85vh] flex flex-col" onClick={e => e.stopPropagation()}>
              <div className="flex items-center justify-between p-5 border-b border-gray-100">
                <h3 className="font-bold font-galey text-[#7B5EA7]">Suivi — {animal.nom || 'Animal'}</h3>
                <button onClick={() => setShowEducationRapports(false)} className="text-gray-400 hover:text-gray-600 text-xl">✕</button>
              </div>
              <div className="overflow-y-auto flex-1 p-4">
                {educationRapports.length === 0 ? (
                  <p className="text-center text-gray-400 font-galey py-10">Aucun rapport de séance pour l&apos;instant</p>
                ) : (
                  <div className="space-y-3">
                    {educationRapports.map(r => (
                      <div key={r.id} className="rounded-xl border border-gray-100 p-3">
                        <p className="text-xs font-galey text-gray-400 mb-1">{r.date_seance}</p>
                        <div className="text-sm font-galey text-gray-800"><RichText value={r.contenu} /></div>
                        {r.exercices_conseilles && (
                          <div className="mt-2 bg-[#EEF5EA] rounded-lg px-2.5 py-1.5">
                            <p className="text-xs font-semibold font-galey text-[#4A7A32] mb-0.5">🏋️ Exercices conseillés</p>
                            <p className="text-xs font-galey text-[#4A7A32]">{r.exercices_conseilles}</p>
                          </div>
                        )}
                      </div>
                    ))}
                  </div>
                )}
              </div>
            </div>
          </div>
        )}
        {/* ── Co-propriétaires ─────────────────────────────────────────────── */}
        {!isNew && (
          <CoproprietairesSection animalId={id} animalNom={animal.nom || 'Animal'} userUid={user?.uid} />
        )}
        {/* ── Accès professionnels ─────────────────────────────────────────── */}
        {!isNew && vetAcces.length > 0 && (
          <div className="rounded-2xl border border-[#26A69A]/20 bg-[#26A69A]/5 p-4">
            <div className="flex items-center gap-2 mb-3">
              <span className="text-base">🔑</span>
              <p className="font-bold text-sm text-[#26A69A]" style={{ fontFamily: 'Galey, sans-serif' }}>
                Accès professionnels
              </p>
            </div>
            <div className="space-y-2">
              {vetAcces.map(g => {
                const isVetGrant = g.profile_type === 'veterinaire';
                const badge = g.statut === 'active_write' ? { label: 'Écriture autorisée', cls: 'bg-green-100 text-green-700' }
                  : g.statut === 'write_requested' ? { label: 'Demande d\'accès écriture', cls: 'bg-amber-100 text-amber-700' }
                  : g.statut === 'active' ? { label: 'Accès accordé', cls: 'bg-green-100 text-green-700' }
                  : g.statut === 'identite' ? { label: 'Identité seule · carnet non partagé', cls: 'bg-gray-100 text-gray-700' }
                  : { label: 'En attente de validation', cls: 'bg-amber-100 text-amber-700' };
                return (
                  <div key={g.id} className="flex items-center justify-between bg-white rounded-xl px-3 py-2 shadow-sm">
                    <div>
                      <p className="text-sm font-semibold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>
                        {isVetGrant ? 'Dr. ' : ''}{g.vet_nom}
                      </p>
                      <span className={`text-[10px] font-bold px-2 py-0.5 rounded-full ${badge.cls}`}>
                        {badge.label}
                      </span>
                    </div>
                    <div className="flex gap-2">
                      {g.statut === 'identite' && (
                        <button
                          onClick={() => approveVetAcces(g.id)}
                          disabled={vetAccesSaving === g.id}
                          className="text-xs font-semibold px-3 py-1.5 rounded-xl bg-[#26A69A] text-white hover:bg-[#1e9087] disabled:opacity-50"
                          style={{ fontFamily: 'Galey, sans-serif' }}
                        >
                          {vetAccesSaving === g.id ? '…' : 'Partager le carnet'}
                        </button>
                      )}
                      {g.statut === 'pending' && (
                        <button
                          onClick={() => approveVetAcces(g.id)}
                          disabled={vetAccesSaving === g.id}
                          className="text-xs font-semibold px-3 py-1.5 rounded-xl bg-[#26A69A] text-white hover:bg-[#1e9087] disabled:opacity-50"
                          style={{ fontFamily: 'Galey, sans-serif' }}
                        >
                          {vetAccesSaving === g.id ? '…' : '✓ Approuver'}
                        </button>
                      )}
                      {g.statut === 'write_requested' && (
                        <button
                          onClick={() => approveWriteAcces(g.id)}
                          disabled={vetAccesSaving === g.id}
                          className="text-xs font-semibold px-3 py-1.5 rounded-xl bg-[#26A69A] text-white hover:bg-[#1e9087] disabled:opacity-50"
                          style={{ fontFamily: 'Galey, sans-serif' }}
                        >
                          {vetAccesSaving === g.id ? '…' : 'Autoriser l\'écriture'}
                        </button>
                      )}
                      {(g.statut === 'active' || g.statut === 'active_write' || g.statut === 'identite') && (
                        <button
                          onClick={() => revokeVetAcces(g.id)}
                          disabled={vetAccesSaving === g.id}
                          className="text-xs font-semibold px-3 py-1.5 rounded-xl border border-red-200 text-red-500 hover:bg-red-50 disabled:opacity-50"
                          style={{ fontFamily: 'Galey, sans-serif' }}
                        >
                          {vetAccesSaving === g.id ? '…' : 'Révoquer'}
                        </button>
                      )}
                    </div>
                  </div>
                );
              })}
            </div>
          </div>
        )}
        </div>
      )}

      {/* ── TAB CARNET DE SANTÉ ────────────────────────────────────────────── */}
      {tab === 'sante' && (
        <div className="space-y-6">
          <HealthPanel>
          {/* Vaccinations */}
          <HealthSection id="health-vaccinations" defaultOpen={catParam==='vaccinations'}
            title="Vaccinations" icon="💉" color={SANTE_COULEURS.vaccinations} count={health.vaccinations.length}
            onAdd={canWriteSante ? ()=>{ setRappelPrefill(null); setAddOpen(addOpen==='vaccinations'?null:'vaccinations'); } : undefined}
            addFormOpen={addOpen==='vaccinations'}
            addFormModal={rappelPrefill ? 'Rappel de vaccin' : undefined}
            onCloseModal={()=>{ setAddOpen(null); setRappelPrefill(null); }}
            addForm={<AddHealthForm key={JSON.stringify(rappelPrefill)} saving={savingHealth} onCancel={()=>{ setAddOpen(null); setRappelPrefill(null); }}
              onSave={async d=>{ await saveHealthRecord('vaccinations',d); setRappelPrefill(null); }}
              initial={rappelPrefill ?? undefined}
              espece={animal.espece}
              existingCategories={health.vaccinations.map(v=>String(v.categorie??'')).filter(Boolean)}
              fields={[{key:'categorie',label:'Type de vaccin',type:'select',options:categorieOptions(animal.espece)},{key:'vaccin',label:'Vaccin (marque/produit)',required:true},{key:'date',label:'Date',type:'date'},{key:'date_validite_debut',label:'Valide à partir de',type:'date'},{key:'date_rappel',label:'Date de rappel',type:'date'},{key:'lot',label:'N° de lot'},{key:'veterinaire',label:'Vétérinaire'}]}/>}>
            {health.vaccinations.map(r=>(
              <HealthRecord key={r.id} record={r} onDelete={()=>deleteHealthRecord('vaccinations',r.id)}
                onSave={d=>updateHealthRecord('vaccinations',r.id,d)} saving={savingHealth} canWrite={canWriteSante}
                champsEdition={[{key:'categorie',label:'Type de vaccin',type:'select',options:categorieOptions(animal.espece)},{key:'vaccin',label:'Vaccin (marque/produit)',required:true},{key:'date',label:'Date',type:'date'},{key:'date_validite_debut',label:'Valide à partir de',type:'date'},{key:'date_rappel',label:'Date de rappel',type:'date'},{key:'lot',label:'N° de lot'},{key:'veterinaire',label:'Vétérinaire'}]}
                espece={animal.espece}
                existingCategories={health.vaccinations.map(v=>String(v.categorie??'')).filter(Boolean)}
                onRappel={canWriteSante && !soinRemplace('vaccinations', r, health.vaccinations) ? ()=>{
                  setRappelPrefill({ vaccin: String(r.vaccin??''), veterinaire: String(r.veterinaire??''), categorie: String(r.categorie??'') });
                  setAddOpen('vaccinations');
                } : undefined}
                fields={[{key:'vaccin',label:'Vaccin',required:true},{key:'date',label:'Date',type:'date'},{key:'categorie',label:'Type de vaccin',type:'select',options:categorieOptions(animal.espece)},{key:'date_validite_debut',label:'Valide à partir de',type:'date'},{key:'date_rappel',label:'Rappel',type:'date'},{key:'lot',label:'Lot'},{key:'veterinaire',label:'Vétérinaire'}]}/>
            ))}
            {health.vaccinations.length===0 && <p className="p-4 text-sm text-gray-400">Aucune vaccination</p>}
          </HealthSection>

          {/* Vermifuges */}
          <HealthSection id="health-vermifuges" defaultOpen={catParam==='vermifuges'}
            title="Vermifuges" icon="🧪" color={SANTE_COULEURS.vermifuges} count={health.vermifuges.length}
            onAdd={canWriteSante ? ()=>{ setRappelPrefill(null); setAddOpen(addOpen==='vermifuges'?null:'vermifuges'); } : undefined}
            addFormOpen={addOpen==='vermifuges'}
            addFormModal={rappelPrefill ? 'Rappel de vermifuge' : undefined}
            onCloseModal={()=>{ setAddOpen(null); setRappelPrefill(null); }}
            addForm={<AddHealthForm key={JSON.stringify(rappelPrefill)} saving={savingHealth} onCancel={()=>{ setAddOpen(null); setRappelPrefill(null); }}
              onSave={async d=>{ if (await saveVermifuge(d)) setRappelPrefill(null); }}
              initial={rappelPrefill ?? undefined}
              extra={id ? <VermifugeOptions animalId={id} value={optsVermifuge} onChange={setOptsVermifuge} /> : null}
              fields={[{key:'produit',label:'Produit',required:true},{key:'date',label:'Date',type:'date'},{key:'frequence',label:'Fréquence',type:'frequence'},{key:'date_rappel',label:'Date de rappel',type:'date'},{key:'dosage',label:'Dosage'},{key:'notes',label:'Notes'}]}/>}>
            {health.vermifuges.map(r=>(
              <HealthRecord key={r.id} record={r} onDelete={()=>deleteHealthRecord('vermifuges',r.id)}
                onSave={d=>updateHealthRecord('vermifuges',r.id,d)} saving={savingHealth} canWrite={canWriteSante}
                champsEdition={[{key:'produit',label:'Produit',required:true},{key:'date',label:'Date',type:'date'},{key:'frequence',label:'Fréquence',type:'frequence'},{key:'date_rappel',label:'Date de rappel',type:'date'},{key:'dosage',label:'Dosage'},{key:'notes',label:'Notes'}]}
                formulaireEdition={fermer => (
                  <EditionVermifuge record={r} champs={[{key:'produit',label:'Produit',required:true},{key:'date',label:'Date',type:'date'},{key:'frequence',label:'Fréquence',type:'frequence'},{key:'date_rappel',label:'Date de rappel',type:'date'},{key:'dosage',label:'Dosage'},{key:'notes',label:'Notes'}]} saving={savingHealth}
                    onCancel={fermer} onSave={async (d, o) => { if (await updateVermifuge(r.id, d, o)) fermer(); }} />
                )}
                onRappel={canWriteSante && !soinRemplace('vermifuges', r, health.vermifuges) ? ()=>{
                  setRappelPrefill({ produit: String(r.produit??''), dosage: String(r.dosage??''), frequence: String(r.frequence??'') });
                  setAddOpen('vermifuges');
                } : undefined}
                fields={[{key:'produit',label:'Produit',required:true},{key:'date',label:'Date',type:'date'},{key:'frequence',label:'Fréquence',type:'frequence'},{key:'date_rappel',label:'Rappel',type:'date'},{key:'dosage',label:'Dosage'},{key:'notes',label:'Notes'}]}/>
            ))}
            {health.vermifuges.length===0 && <p className="p-4 text-sm text-gray-400">Aucun vermifuge</p>}
          </HealthSection>

          {/* Antiparasitaires */}
          <HealthSection id="health-antiparasitaires" defaultOpen={catParam==='antiparasitaires'}
            title="Antiparasitaires" icon="🛡️" color={SANTE_COULEURS.antiparasitaires} count={health.antiparasitaires.length}
            onAdd={canWriteSante ? ()=>{ setRappelPrefill(null); setAddOpen(addOpen==='antiparasitaires'?null:'antiparasitaires'); } : undefined}
            addFormOpen={addOpen==='antiparasitaires'}
            addFormModal={rappelPrefill ? "Rappel d'antiparasitaire" : undefined}
            onCloseModal={()=>{ setAddOpen(null); setRappelPrefill(null); }}
            addForm={<AddHealthForm key={JSON.stringify(rappelPrefill)} saving={savingHealth} onCancel={()=>{ setAddOpen(null); setRappelPrefill(null); }}
              onSave={async d=>{ await saveAntiparasitaire(d); setRappelPrefill(null); }}
              initial={rappelPrefill ?? undefined}
              extra={id ? <VermifugeOptions animalId={id} value={optsAntiparasitaire} onChange={setOptsAntiparasitaire} prises={false} /> : null}
              fields={[{key:'produit',label:'Produit',required:true},{key:'type',label:'Type (collier, pipette…)'},{key:'date',label:'Date',type:'date'},{key:'frequence',label:'Fréquence',type:'frequence'},{key:'date_rappel',label:'Date de rappel',type:'date'},{key:'notes',label:'Notes'}]}/>}>
            {health.antiparasitaires.map(r=>(
              <HealthRecord key={r.id} record={r} onDelete={()=>deleteHealthRecord('antiparasitaires',r.id)}
                onSave={d=>updateHealthRecord('antiparasitaires',r.id,d)} saving={savingHealth} canWrite={canWriteSante}
                champsEdition={[{key:'produit',label:'Produit',required:true},{key:'type',label:'Type (collier, pipette…)'},{key:'date',label:'Date',type:'date'},{key:'frequence',label:'Fréquence',type:'frequence'},{key:'date_rappel',label:'Date de rappel',type:'date'},{key:'notes',label:'Notes'}]}
                onRappel={canWriteSante && !soinRemplace('antiparasitaires', r, health.antiparasitaires) ? ()=>{
                  setRappelPrefill({ produit: String(r.produit??''), type: String(r.type??''), frequence: String(r.frequence??'') });
                  setAddOpen('antiparasitaires');
                } : undefined}
                fields={[{key:'produit',label:'Produit',required:true},{key:'type',label:'Type'},{key:'date',label:'Date',type:'date'},{key:'frequence',label:'Fréquence',type:'frequence'},{key:'date_rappel',label:'Rappel',type:'date'},{key:'notes',label:'Notes'}]}/>
            ))}
            {health.antiparasitaires.length===0 && <p className="p-4 text-sm text-gray-400">Aucun antiparasitaire</p>}
          </HealthSection>

          {/* Traitements */}
          <HealthSection id="health-traitements" defaultOpen={catParam==='traitements'}
            title="Traitements" icon="💊" color={SANTE_COULEURS.traitements} count={health.traitements.length}
            onAdd={canWriteSante ? ()=>setAddOpen(addOpen==='traitements'?null:'traitements') : undefined}
            addFormOpen={addOpen==='traitements'}
            addForm={<FormTraitementEtapes saving={savingHealth} onCancel={()=>setAddOpen(null)}
              onSave={d => saveTraitementEtapes(d)} />}>
            {etapeDe && (
              <div className="px-4 py-3 bg-[#E6F4F7]/40 border-b border-gray-100">
                <p className="text-sm font-semibold text-[#1F2A2E] mb-2">Étape suivante — {String(etapeDe.nom ?? '')}</p>
                <FormTraitementEtapes key={String(etapeDe.id)} saving={savingHealth} onCancel={() => setEtapeDe(null)}
                  onSave={async d => { await saveTraitementEtapes(d, etapeDe); setEtapeDe(null); }}
                  initial={initialEtape(etapeDe)} />
              </div>
            )}
            {grouperTraitements(health.traitements).map(g => g.phases.length === 1 ? (
              <HealthRecord key={g.cle} record={g.phases[0]} onDelete={()=>deleteHealthRecord('traitements',g.phases[0].id)}
                formulaireEdition={fermer => (
                  <FormTraitementEtapes saving={savingHealth} onCancel={fermer} initial={initialGroupe(g.phases)}
                    onSave={async d => { await remplacerTraitement(g.phases, d); fermer(); }} />
                )}
                onEtape={() => { setEtapeDe(g.phases[0]); allerAuFormulaire('health-traitements'); }}
                onSave={d=>saveTraitement(d, g.phases[0].id)} saving={savingHealth} canWrite={canWriteSante}
                fields={CHAMPS_TRAITEMENT} resume={resumeTraitement(g.phases[0])}/>
            ) : (
              <div key={g.cle} className="border-l-4 border-[#0C5C6C]/20">
                <p className="px-4 pt-3 text-sm font-semibold text-[#1F2A2E]">
                  {String(g.phases[0].nom ?? '')}
                  <span className="ml-2 text-xs font-normal text-gray-500">posologie en {g.phases.length} étapes</span>
                </p>
                {g.phases.map((r, i) => (
                  <HealthRecord key={r.id} record={r} titre={`Étape ${i + 1}`} onDelete={()=>deleteHealthRecord('traitements',r.id)}
                    formulaireEdition={fermer => (
                      <FormTraitementEtapes saving={savingHealth} onCancel={fermer} initial={initialGroupe(g.phases)}
                        onSave={async d => { await remplacerTraitement(g.phases, d); fermer(); }} />
                    )}
                    onEtape={i === g.phases.length - 1 ? () => { setEtapeDe(r); allerAuFormulaire('health-traitements'); } : undefined}
                    onSave={d=>saveTraitement(d, r.id)} saving={savingHealth} canWrite={canWriteSante}
                    fields={CHAMPS_TRAITEMENT} resume={resumeTraitement(r)}/>
                ))}
              </div>
            ))}
            {health.traitements.length===0 && <p className="p-4 text-sm text-gray-400">Aucun traitement</p>}
          </HealthSection>

          {/* Chirurgie / Hospitalisation */}
          <HealthSection id="health-chirurgies" defaultOpen={catParam==='chirurgies'}
            title="Chirurgie / Hospitalisation" icon="🏥" color={SANTE_COULEURS.chirurgies} count={health.chirurgies.length}
            onAdd={canWriteSante ? ()=>setAddOpen(addOpen==='chirurgies'?null:'chirurgies') : undefined}
            addFormOpen={addOpen==='chirurgies'}
            addForm={<AddHealthForm saving={savingHealth} onCancel={()=>setAddOpen(null)}
              onSave={d=>saveHealthRecord('chirurgies', { ...d, type: d.type || 'chirurgie', statut: d.statut || 'prevu' })}
              fields={[
                {key:'type',label:'Type',type:'select',options:[{value:'chirurgie',label:'Chirurgie'},{value:'hospitalisation',label:'Hospitalisation'}]},
                {key:'intitule',label:'Intervention (ex : stérilisation, détartrage sous AG)',required:true},
                {key:'date',label:'Date (prévue ou réalisée)',type:'date',required:true},
                {key:'statut',label:'Statut',type:'select',options:[{value:'prevu',label:'Prévue'},{value:'realise',label:'Réalisée'},{value:'annule',label:'Annulée'}]},
                {key:'clinique',label:'Clinique / vétérinaire'},
                {key:'protocole_preop',label:'Protocole pré-opératoire (jeûne, prémédication, anesthésie…)',type:'textarea'},
                {key:'protocole_postop',label:'Protocole post-opératoire (analgésie, soins de plaie, repos, contrôle…)',type:'textarea'},
                {key:'notes',label:'Notes'},
              ]}/>}>
            {health.chirurgies.map(r=>(
              <div key={r.id}>
              <HealthRecord record={r} onDelete={()=>deleteHealthRecord('chirurgies',r.id)}
                onSave={d=>updateHealthRecord('chirurgies',r.id,d)} saving={savingHealth} canWrite={canWriteSante}
                champsEdition={[
                {key:'type',label:'Type',type:'select',options:[{value:'chirurgie',label:'Chirurgie'},{value:'hospitalisation',label:'Hospitalisation'}]},
                {key:'intitule',label:'Intervention (ex : stérilisation, détartrage sous AG)',required:true},
                {key:'date',label:'Date (prévue ou réalisée)',type:'date',required:true},
                {key:'statut',label:'Statut',type:'select',options:[{value:'prevu',label:'Prévue'},{value:'realise',label:'Réalisée'},{value:'annule',label:'Annulée'}]},
                {key:'clinique',label:'Clinique / vétérinaire'},
                {key:'protocole_preop',label:'Protocole pré-opératoire (jeûne, prémédication, anesthésie…)',type:'textarea'},
                {key:'protocole_postop',label:'Protocole post-opératoire (analgésie, soins de plaie, repos, contrôle…)',type:'textarea'},
                {key:'notes',label:'Notes'},
              ]}
                fields={[
                  {key:'intitule',label:'Intervention',required:true},
                  {key:'type',label:'Type',type:'select',options:[{value:'chirurgie',label:'Chirurgie'},{value:'hospitalisation',label:'Hospitalisation'}]},
                  {key:'date',label:'Date',type:'date',required:true},
                  {key:'statut',label:'Statut',type:'select',options:[{value:'prevu',label:'Prévue'},{value:'realise',label:'Réalisée'},{value:'annule',label:'Annulée'}]},
                  {key:'clinique',label:'Clinique / vétérinaire'},
                  {key:'protocole_preop',label:'Protocole pré-opératoire',type:'textarea'},
                  {key:'protocole_postop',label:'Protocole post-opératoire',type:'textarea'},
                  {key:'notes',label:'Notes'},
                ]}/>
              {/* Comptes rendus pré / opératoire validés par le vétérinaire (PDF). */}
              {(!!r.preop_doc_url || !!r.operatoire_doc_url || !!r.consignes_doc_url) && (
                <div className="flex flex-wrap gap-3 px-4 pb-3 -mt-1">
                  {!!r.preop_doc_url && <LienDocument href={String(r.preop_doc_url)} target="_blank" rel="noopener noreferrer" className="text-xs font-semibold text-[#0C5C6C] hover:underline">Compte rendu préopératoire (PDF)</LienDocument>}
                  {!!r.operatoire_doc_url && <LienDocument href={String(r.operatoire_doc_url)} target="_blank" rel="noopener noreferrer" className="text-xs font-semibold text-[#0C5C6C] hover:underline">Compte rendu opératoire (PDF)</LienDocument>}
                  {!!r.consignes_doc_url && <LienDocument href={String(r.consignes_doc_url)} target="_blank" rel="noopener noreferrer" className="text-xs font-semibold text-[#0C5C6C] hover:underline">Consignes après l&apos;intervention (PDF)</LienDocument>}
                </div>
              )}
              </div>
            ))}
            {health.chirurgies.length===0 && <p className="p-4 text-sm text-gray-400">Aucune intervention</p>}
          </HealthSection>

          {/* Allergies */}
          <HealthSection title="Allergies" icon="⚠️" color={SANTE_COULEURS.allergies} count={health.allergies.length}
            onAdd={canWriteSante ? ()=>setAddOpen(addOpen==='allergies'?null:'allergies') : undefined}
            addFormOpen={addOpen==='allergies'}
            addForm={<AddHealthForm saving={savingHealth} onCancel={()=>setAddOpen(null)}
              onSave={d=>saveHealthRecord('allergies',d)}
              fields={[{key:'description',label:'Description',required:true},{key:'type',label:'Type'},{key:'severite',label:'Sévérité (légère/modérée/sévère)'},{key:'date',label:'Date constatée',type:'date',passee:true},{key:'notes',label:'Notes'}]}/>}>
            {health.allergies.map(r=>(
              <HealthRecord key={r.id} record={r} onDelete={()=>deleteHealthRecord('allergies',r.id)}
                onSave={d=>updateHealthRecord('allergies',r.id,d)} saving={savingHealth} canWrite={canWriteSante}
                champsEdition={[{key:'description',label:'Description',required:true},{key:'type',label:'Type'},{key:'severite',label:'Sévérité (légère/modérée/sévère)'},{key:'date',label:'Date constatée',type:'date',passee:true},{key:'notes',label:'Notes'}]}
                fields={[{key:'description',label:'Description',required:true},{key:'type',label:'Type'},{key:'severite',label:'Sévérité'},{key:'date',label:'Date',type:'date'},{key:'notes',label:'Notes'}]}/>
            ))}
            {health.allergies.length===0 && <p className="p-4 text-sm text-gray-400">Aucune allergie</p>}
          </HealthSection>

          {/* Poids */}
          <HealthSection title="Courbe de poids" icon="⚖️" color={SANTE_COULEURS.poids} count={health.poids.length}
            onAdd={canWriteSante ? ()=>setAddOpen(addOpen==='poids'?null:'poids') : undefined}
            addFormOpen={addOpen==='poids'}
            addForm={<WeightForm saving={savingHealth} onCancel={()=>setAddOpen(null)}
              espece={animal.espece} dateNaissance={animal.date_naissance}
              lastKg={(() => {
                const s = [...health.poids].sort((a,b)=>String(a.date??'').localeCompare(String(b.date??'')));
                return s.length ? (parseFloat(String(s[s.length-1].valeur??'0'))||null) : null;
              })()}
              onSave={d=>saveHealthRecord('poids',d)}/>}>
            {(() => {
              const sorted = [...health.poids].sort((a,b) => String(a.date??'').localeCompare(String(b.date??'')));
              const maxPoids = Math.max(...sorted.map(r => parseFloat(String(r.valeur??'0'))||0), 0.1);
              const isJuvenile = !!animal.date_naissance && (Date.now() - new Date(animal.date_naissance).getTime()) / 86400000 < 548;
              return (
                <>
                  {sorted.length >= 2 && (
                    <WeightChartSVG data={sorted as { date?: unknown; valeur?: unknown }[]} isJuvenile={isJuvenile} dateNaissance={animal.date_naissance} />
                  )}
                  {sorted.map(r => {
                    const val = parseFloat(String(r.valeur??'0'));
                    const pct = Math.round((val/maxPoids)*100);
                    const isEditing = editPoids === r.id;
                    return (
                      <div key={r.id} className="px-4 py-3 border-b border-gray-50 last:border-0">
                        {isEditing ? (
                          <WeightForm saving={savingHealth} onCancel={()=>setEditPoids(null)}
                            espece={animal.espece} dateNaissance={animal.date_naissance}
                            onSave={d=>updateHealthRecord('poids',r.id,d)}
                            initial={{ valeur: String(r.valeur??''), date: String(r.date??''), notes: String(r.notes??'') }}/>
                        ) : (
                          <>
                            <div className="flex items-center gap-2 mb-1">
                              <span className="font-semibold text-sm text-[#5F9EAA]">{poidsLabel(val)}</span>
                              <span className="text-xs text-gray-400 flex-1">{fmtDate(String(r.date??''))}</span>
                              <button onClick={()=>setEditPoids(r.id)} className="text-xs text-[#0C5C6C] hover:text-[#094F5D] font-medium px-1">✏️</button>
                              <button onClick={()=>deleteHealthRecord('poids',r.id)} className="text-xs text-red-400 hover:text-red-600">×</button>
                            </div>
                            <div className="h-1.5 bg-gray-100 rounded-full overflow-hidden">
                              <div className="h-full rounded-full transition-all" style={{ width:`${pct}%`, backgroundColor:'#5F9EAA' }}/>
                            </div>
                            {!!r.notes && <p className="text-xs text-gray-400 mt-1">{String(r.notes)}</p>}
                          </>
                        )}
                      </div>
                    );
                  })}
                </>
              );
            })()}
            {health.poids.length===0 && <p className="p-4 text-sm text-gray-400">Aucune mesure</p>}
          </HealthSection>


          {/* Visites vétérinaires : élevage seulement (registre sanitaire obligatoire).
              Particulier : les consultations sont dans l'onglet Consultations.
              Inscrites au registre par la base (comme les comptes rendus validés du vétérinaire). */}
          {(isEleveur || isEmployeOfOwner) && (() => {
            const champsVisite = [{key:'motif',label:'Motif',required:true},{key:'date',label:'Date',type:'date',required:true},{key:'veterinaire',label:'Vétérinaire',required:true},{key:'ordonnance_num',label:"N° d'ordonnance"},{key:'diagnostic',label:'Diagnostic'},{key:'notes',label:'Notes'}];
            return (
              <HealthSection title="Visites vétérinaires" color="#26A69A" count={health.visites.length}
                onAdd={canWriteSante ? ()=>setAddOpen(addOpen==='visites'?null:'visites') : undefined}
                addFormOpen={addOpen==='visites'}
                addForm={<AddHealthForm saving={savingHealth} onCancel={()=>setAddOpen(null)}
                  onSave={d=>saveHealthRecord('visites',d)} fields={champsVisite}/>}>
                <p className="px-4 pt-2 text-xs text-gray-500">Visites hors PetsMatch. Les consultations faites par un vétérinaire sur PetsMatch (onglet Consultations) sont inscrites d&apos;office au registre sanitaire.</p>
                {health.visites.map(r=>(
                  <HealthRecord key={r.id} record={r} onDelete={()=>deleteHealthRecord('visites',r.id)}
                    onSave={d=>updateHealthRecord('visites',r.id,d)} saving={savingHealth} canWrite={canWriteSante && r.source !== 'veterinaire'}
                    fields={champsVisite}/>
                ))}
                {health.visites.length===0 && <p className="p-4 text-sm text-gray-400">Aucune visite</p>}
              </HealthSection>
            );
          })()}

          {/* Génétique & tests : particulier ici, éleveur dans le suivi repro. */}
          {!(isEleveur || isEmployeOfOwner) && especeHasGenetics(animal.espece) && id && (
            <TestsGenetiques animalId={id} espece={animal.espece ?? ''} uid={user?.uid ?? ''} canWrite={canWriteSante}
              dateNaissance={animal.date_naissance} />
          )}

          </HealthPanel>
        </div>
      )}

      {/* ── TAB SUIVI REPRO (éleveur + employé avec accès repro) ────────── */}
      {tab === 'repro' && (isEleveur || isEmployeOfOwner) && (
        <SuiviReproTab
          isMale={isMale}
          espece={animal.espece ?? 'chien'}
          race={animal.race ?? null}
          uidEleveur={animal.uid_eleveur ?? ownerUid ?? user?.uid ?? ''}
          animalId={id ?? ''}
          userId={animal.uid_eleveur ?? ownerUid ?? user?.uid ?? ''}
          animalNom={animal.nom ?? ''}
          animalIdent={animal.identification ?? ''}
          chaleurs={chaleurs}
          saillies={saillies}
          gestations={gestations}
          reproAdd={reproAdd}
          setReproAdd={setReproAdd}
          savingRepro={savingRepro}
          saveRepro={saveRepro}
          saveSaillie={saveSaillie}
          updateRepro={updateRepro}
          deleteRepro={deleteRepro}
          intervalleCustom={animal.intervalle_chaleurs_jours ?? null}
          onSaveIntervalleCustom={async (val) => {
            await supabase.from('animaux').update({ intervalle_chaleurs_jours: val }).eq('id', id ?? '');
            setAnimal(prev => ({ ...prev, intervalle_chaleurs_jours: val }));
          }}
          readOnly={isEmployeOfOwner && !employePerms.includes('write_repro')}
        />
      )}
      {tab === 'repro' && (isEleveur || isEmployeOfOwner) && especeHasGenetics(animal.espece) && id && (
        <div className="mt-4">
          <HealthPanel>
            <TestsGenetiques animalId={id} espece={animal.espece ?? ''} uid={user?.uid ?? ''}
              canWrite={!(isEmployeOfOwner && !employePerms.includes('write_repro'))} dateNaissance={animal.date_naissance} />
          </HealthPanel>
        </div>
      )}

      {/* ── TAB CONSULTATIONS VÉTÉRINAIRES ───────────────────────────────── */}
      {/* Consultations : TOUS les comptes rendus, rangés par catégorie —
          vétérinaire, ostéopathie, kiné / rééducation, bilans (miroir appli). */}
      {tab === 'consultations' && !isNew && (() => {
        // Ostéopathie, Kiné, Vétérinaire, Autres — présentes seulement.
        const presentes = CATEGORIES_CONSULTATION.map(c => c.key).filter(k =>
          morphos.some(m => m._categorie === k) || (k === 'veterinaire' && (crs.length > 0 || ordonnances.length > 0 || radios.length > 0))
          || (k === 'toilettage' && toilettagesCr.length > 0));
        const libelle = (k: string) => CATEGORIES_CONSULTATION.find(c => c.key === k)?.label ?? k;
        const voir = (c: string) => filtreSoins === 'tous' || filtreSoins === c;
        const seances = morphos.filter(m => voir(m._categorie ?? 'autre'));
        return (
          <div className="space-y-4">
            {/* Filtres dès qu'il y a un compte rendu (catégories vides masquées) */}
            {presentes.length > 0 && (
              <div className="flex flex-wrap gap-2">
                {['tous', ...presentes].map(c => (
                  <button key={c} type="button" onClick={() => setFiltreSoins(c)}
                    className="px-3 py-1.5 rounded-full text-xs font-semibold border"
                    style={filtreSoins === c ? { background: '#0C5C6C', borderColor: '#0C5C6C', color: 'white' } : { borderColor: '#D1D5DB', color: '#374151', background: 'white' }}>
                    {c === 'tous' ? 'Tous' : libelle(c)}
                  </button>
                ))}
              </div>
            )}
            {canWriteSante && (
              <div className="flex justify-end">
                <button type="button" onClick={() => setAddDocOpen(addDocOpen === 'radios' ? null : 'radios')}
                  className="text-sm font-semibold text-[#0C5C6C] hover:underline">+ Ajouter une radio / imagerie</button>
              </div>
            )}
            {voir('veterinaire') && <ConsultationsVetTab crs={crs} ordonnances={ordonnances} vetNames={vetNames} autres={radios.length + morphos.length + toilettagesCr.length + docsPro.length} crCible={crParam} />}
            {(addDocOpen === 'radios' || (voir('veterinaire') && radios.length > 0)) && (
              <HealthPanel>
                <HealthSection title="Radios / Imagerie" color="#546E7A" count={radios.length}
                  addFormOpen={addDocOpen === 'radios'}
                  addForm={<RadioUploadForm saving={savingDoc} onCancel={() => setAddDocOpen(null)} onSave={saveRadio} />}
                  defaultOpen>
                  {radios.map(r => (
                    <RadioCard key={r.id} record={r}
                      // Seules les radios déposées par le propriétaire se suppriment.
                      onDelete={canWriteSante && r.source !== 'veterinaire' ? () => deleteRadio(String(r.id)) : undefined} />
                  ))}
                  {radios.length === 0 && <p className="p-4 text-sm text-gray-400">Aucune radio / image</p>}
                </HealthSection>
              </HealthPanel>
            )}
            {seances.length > 0 && (
              <div className="bg-white rounded-2xl border border-gray-100 overflow-hidden">
                <p className="px-4 pt-3 pb-1 text-sm font-bold text-[#0C5C6C]">Comptes rendus de séance</p>
                {seances.map(m => (
                  <a key={m.id} href={`/sante/suivis/${m.id}`}
                    className="flex items-center justify-between gap-3 px-4 py-3 hover:bg-gray-50 border-t border-gray-50">
                    <span className="min-w-0">
                      <span className="block text-sm font-semibold text-[#1F2A2E]">
                        {m.source === 'professionnel' ? titreCompteRendu(m.type_suivi) : labelTypeSuivi(m.type_suivi)}
                      </span>
                      <span className="block text-xs text-gray-500">
                        {[new Date(m.date).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', year: 'numeric' }), m._pro].filter(Boolean).join(' — ')}
                      </span>
                      {m.intitule?.trim() && <span className="block text-xs text-gray-400 truncate">{m.intitule}</span>}
                    </span>
                    <span className="text-xs font-semibold text-[#0C5C6C] flex-shrink-0">Consulter le compte rendu ›</span>
                  </a>
                ))}
              </div>
            )}
            {voir('toilettage') && toilettagesCr.length > 0 && (
              <div className="bg-white rounded-2xl border border-gray-100 overflow-hidden">
                <p className="px-4 pt-3 pb-1 text-sm font-bold text-[#0C5C6C]">Toilettage</p>
                {toilettagesCr.map(t => (
                  <div key={t.id} className="px-4 py-3 border-t border-gray-50">
                    <p className="text-xs text-gray-500">{[new Date(t.date_seance).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', year: 'numeric' }), t._pro].filter(Boolean).join(' — ')}</p>
                    {(t.travaux ?? []).length > 0 && <p className="text-sm font-semibold text-[#1F2A2E]">{(t.travaux ?? []).map(labelTravail).join(', ')}</p>}
                    {t.finition && <p className="text-xs text-gray-600 mt-0.5">Finition : {t.finition}</p>}
                    {t.produits && <p className="text-xs text-gray-600">Produits utilisés : {t.produits}</p>}
                    {t.compte_rendu && <p className="text-sm text-gray-700 whitespace-pre-line mt-0.5">{t.compte_rendu}</p>}
                    {t.conseils_pelage && (
                      <div className="mt-2 rounded-xl bg-[#F1F7F8] px-3 py-2">
                        <p className="text-xs font-bold text-[#0C5C6C]">Conseils de soin du pelage</p>
                        <p className="text-sm text-gray-700 whitespace-pre-line">{t.conseils_pelage}</p>
                      </div>
                    )}
                  </div>
                ))}
              </div>
            )}
            {filtreSoins === 'tous' && docsPro.length > 0 && (
              <div className="bg-white rounded-2xl border border-gray-100 overflow-hidden">
                <p className="px-4 pt-3 pb-1 text-sm font-bold text-[#0C5C6C]">Documents de vos professionnels</p>
                {docsPro.map(d => (
                  <button key={d.id} type="button" onClick={() => ouvrirDocument(d.url)}
                    className="w-full text-left px-4 py-3 border-t border-gray-50 hover:bg-gray-50">
                    <p className="text-sm font-semibold text-[#1F2A2E]">{d.titre || 'Compte rendu'}</p>
                    <p className="text-xs text-gray-500">{[new Date(d.created_at).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long', year: 'numeric' }), d._pro].filter(Boolean).join(' — ')} · PDF</p>
                  </button>
                ))}
              </div>
            )}
            {voir('osteopathie') && <AnatomieOwnerSection animalId={id ?? ''} espece={animal.espece ?? ''} />}
          </div>
        );
      })()}

      {tab === 'alimentation' && !isNew && (
        <AlimentationPlanTab
          animalId={id ?? ''}
          espece={animal.espece ?? 'chien'}
          race={animal.race ?? ''}
          sexe={animal.sexe ?? ''}
          sterilise={animal.sterilise ?? false}
          dateNaissance={animal.date_naissance}
          nom={animal.nom}
          poidsFiche={animal.poids ?? null}
        />
      )}

      {/* ── TAB DOCUMENTS ───────────────────────────────────────────────── */}
      {tab === 'documents' && !isNew && (
        <DocumentsAnimalTab animalId={id ?? ''} ownerUid={animal.uid_eleveur ?? ownerUid} />
      )}

      {tab === 'education' && !isNew && (
        <EducationRapportsTab animalId={id ?? ''} />
      )}

      {tab === 'pension' && !isNew && (
        <PensionJournalTab animalId={id ?? ''} animalNom={animal.nom || 'Animal'} />
      )}

      {showPerePicker && (
        <div className="fixed inset-0 bg-black/50 z-50 flex items-end sm:items-center justify-center p-4"
          onClick={() => { setShowPerePicker(false); setPereSearch(''); }}>
          <div className="bg-white rounded-2xl w-full max-w-md max-h-[70vh] overflow-hidden shadow-2xl"
            onClick={e => e.stopPropagation()}>
            <div className="p-4 border-b border-gray-100">
              <h3 className="font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>Choisir le père</h3>
            </div>
            <div className="p-3 border-b border-gray-100">
              <input type="text" autoFocus value={pereSearch} onChange={e => setPereSearch(e.target.value)}
                placeholder="Rechercher par nom…"
                className="w-full border border-gray-200 rounded-lg px-3 py-1.5 text-sm focus:outline-none focus:border-[#0C5C6C]" />
            </div>
            <div className="overflow-y-auto max-h-[55vh]">
              {mesMales
                .filter(m => m.nom?.toLowerCase().includes(pereSearch.trim().toLowerCase()))
                .map(m => (
                <button key={m.id} type="button"
                  onClick={() => {
                    set('nom_pere', m.nom);
                    set('puce_pere', m.identification ?? '');
                    set('race_pere', m.race ?? '');
                    set('nom_pedigree_pere', m.nom_pedigree ?? '');
                    if (m.date_naissance) set('date_naissance_pere', m.date_naissance.substring(0, 10));
                    setShowPerePicker(false);
                    setPereSearch('');
                  }}
                  className="w-full flex items-center gap-3 px-4 py-3 hover:bg-blue-50 transition-colors text-left border-b border-gray-50">
                  <div className="w-10 h-10 rounded-xl overflow-hidden bg-blue-50 flex-shrink-0 flex items-center justify-center">
                    {m.photo_url
                      ? <img src={m.photo_url} alt="" className="w-full h-full object-cover" />
                      : <span className="text-lg">♂</span>}
                  </div>
                  <div>
                    <p className="font-semibold text-sm text-[#1F2A2E]">{m.nom}</p>
                    <p className="text-xs text-gray-400">{[m.race, m.identification ? `#${m.identification}` : null].filter(Boolean).join(' · ')}</p>
                  </div>
                </button>
              ))}
            </div>
          </div>
        </div>
      )}

      {showMerePicker && (
        <div className="fixed inset-0 bg-black/50 z-50 flex items-end sm:items-center justify-center p-4"
          onClick={() => { setShowMerePicker(false); setMereSearch(''); }}>
          <div className="bg-white rounded-2xl w-full max-w-md max-h-[70vh] overflow-hidden shadow-2xl"
            onClick={e => e.stopPropagation()}>
            <div className="p-4 border-b border-gray-100">
              <h3 className="font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>Choisir la mère</h3>
            </div>
            <div className="p-3 border-b border-gray-100">
              <input type="text" autoFocus value={mereSearch} onChange={e => setMereSearch(e.target.value)}
                placeholder="Rechercher par nom…"
                className="w-full border border-gray-200 rounded-lg px-3 py-1.5 text-sm focus:outline-none focus:border-[#0C5C6C]" />
            </div>
            <div className="overflow-y-auto max-h-[55vh]">
              {mesFemelles
                .filter(f => f.nom?.toLowerCase().includes(mereSearch.trim().toLowerCase()))
                .map(f => (
                <button key={f.id} type="button"
                  onClick={() => {
                    set('nom_mere', f.nom);
                    set('puce_mere', f.identification ?? '');
                    set('race_mere', f.race ?? '');
                    set('nom_pedigree_mere', f.nom_pedigree ?? '');
                    if (f.date_naissance) set('date_naissance_mere', f.date_naissance.substring(0, 10));
                    setShowMerePicker(false);
                    setMereSearch('');
                  }}
                  className="w-full flex items-center gap-3 px-4 py-3 hover:bg-[#F0F8EE] transition-colors text-left border-b border-gray-50">
                  <div className="w-10 h-10 rounded-xl overflow-hidden bg-[#EEF5EA] flex-shrink-0 flex items-center justify-center">
                    {f.photo_url
                      ? <img src={f.photo_url} alt="" className="w-full h-full object-cover" />
                      : <span className="text-lg">♀</span>}
                  </div>
                  <div>
                    <p className="font-semibold text-sm text-[#1F2A2E]">{f.nom}</p>
                    <p className="text-xs text-gray-400">{[f.race, f.identification ? `#${f.identification}` : null].filter(Boolean).join(' · ')}</p>
                  </div>
                </button>
              ))}
            </div>
          </div>
        </div>
      )}

      {cropSrc && (
        <ImageCropModal src={cropSrc} aspect={1} maxDim={800}
          onConfirm={handleCropConfirm} onCancel={handleCropCancel} />
      )}

      {showCession && user && (
        <CessionModal
          animal={animal}
          // Particulier (animal acquis ou ajouté lui-même) : c'est LUI le
          // cédant (pas l'éleveur d'origine), cession en don / abandon.
          uid={animal.uid_eleveur !== user.uid && !isCogerantActif ? user.uid : (animal.uid_eleveur ?? ownerUid ?? user.uid)}
          isReCession={animal.uid_eleveur !== user.uid && !isCogerantActif}
          associationSeulement={estParticulier}
          profileId={activeProfileId || null}
          eleveurInfo={{ nom: nomElevage || user.email || 'Éleveur', adresse: adresseElevage, email: user.email ?? '' }}
          reservation={animal.statut === 'reserve' ? reservation : null}
          onClose={() => setShowCession(false)}
          onCeded={() => { setShowCession(false); setReservation(null); loadAnimal(); }}
        />
      )}

      {showReservation && user && (
        <ReservationModal
          animal={animal}
          uid={animal.uid_eleveur ?? ownerUid ?? user.uid}
          profileId={activeProfileId || null}
          onClose={() => setShowReservation(false)}
          onReserved={() => { setShowReservation(false); loadAnimal(); loadReservation(); }}
        />
      )}

      {showAddMvt && user && (
        <div className="fixed inset-0 bg-black/40 z-50 flex items-end sm:items-center justify-center p-4" onClick={() => setShowAddMvt(false)}>
          <div className="bg-white rounded-2xl w-full max-w-md" onClick={e => e.stopPropagation()}>
            <div className="p-5 space-y-3">
              <h3 className="font-bold text-[#1F2A2E] text-base" style={{fontFamily:'Galey,sans-serif'}}>Ajouter un mouvement</h3>
              <div className="flex gap-2">
                {[['entree','Entrée'],['sortie','Sortie']].map(([v,l])=>(
                  <button key={v} onClick={()=>setMvtForm(f=>({...f,type:v,motif:''}))}
                    className={`flex-1 py-2 rounded-xl text-sm font-semibold border-2 transition-colors ${mvtForm.type===v?'bg-[#0C5C6C] border-[#0C5C6C] text-white':'border-gray-200 text-gray-600'}`}>{l}</button>
                ))}
              </div>
              <input type="date" value={mvtForm.date} onChange={e=>setMvtForm(f=>({...f,date:e.target.value}))}
                className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]" />
              <select value={mvtForm.motif} onChange={e=>setMvtForm(f=>({...f,motif:e.target.value}))}
                className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C] bg-white">
                <option value="">Motif (optionnel)</option>
                {(mvtForm.type==='entree'?[['naissance','Naissance'],['achat','Achat'],['cession','Cession'],['retour_saillie','Retour saillie'],['retour_pension','Retour pension'],['autre','Autre']]:[['cession','Cession'],['saillie','Saillie'],['pension','Pension / Garde'],['retraite','Retraite'],['adoption','Adoption'],['vente','Vente'],['autre','Autre']]).map(([v,l])=>(
                  <option key={v} value={v}>{l}</option>
                ))}
              </select>
              {mvtForm.type==='entree' ? (
                <>
                  <select value={mvtForm.provQualite} onChange={e=>setMvtForm(f=>({...f,provQualite:e.target.value}))}
                    className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C] bg-white">
                    <option value="">Qualité fournisseur</option>
                    {[['eleveur','Éleveur'],['particulier','Particulier'],['refuge','Refuge'],['naissance','Naissance'],['importation','Importation'],['autre','Autre']].map(([v,l])=><option key={v} value={v}>{l}</option>)}
                  </select>
                  <input placeholder="Nom / Élevage" value={mvtForm.provNom} onChange={e=>setMvtForm(f=>({...f,provNom:e.target.value}))}
                    className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]" />
                </>
              ) : (
                <>
                  <select value={mvtForm.destQualite} onChange={e=>setMvtForm(f=>({...f,destQualite:e.target.value}))}
                    className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C] bg-white">
                    <option value="">Qualité destinataire</option>
                    {[['eleveur','Éleveur'],['particulier','Particulier'],['refuge','Refuge'],['association','Association'],['autre','Autre']].map(([v,l])=><option key={v} value={v}>{l}</option>)}
                  </select>
                  <input placeholder="Nom / Élevage" value={mvtForm.destNom} onChange={e=>setMvtForm(f=>({...f,destNom:e.target.value}))}
                    className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]" />
                </>
              )}
              <input placeholder="Notes (optionnel)" value={mvtForm.notes} onChange={e=>setMvtForm(f=>({...f,notes:e.target.value}))}
                className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C]" />
              <div className="flex gap-2 pt-1">
                <button disabled={savingMvt} onClick={async () => {
                  setSavingMvt(true);
                  const payload: Record<string,string> = {
                    animal_id: id as string, uid_eleveur: animal.uid_eleveur ?? ownerUid ?? user.uid,
                    type: mvtForm.type, date_mouvement: mvtForm.date,
                    ...(activeProfileId ? { eleveur_profile_id: activeProfileId } : {}),
                  };
                  if (mvtForm.motif) payload.motif = mvtForm.motif;
                  if (mvtForm.type==='entree') {
                    if (mvtForm.provQualite) payload.provenance_qualite = mvtForm.provQualite;
                    if (mvtForm.provNom) payload.provenance_nom = mvtForm.provNom;
                  } else {
                    if (mvtForm.destQualite) payload.destinataire_qualite = mvtForm.destQualite;
                    if (mvtForm.destNom) payload.destinataire_nom = mvtForm.destNom;
                  }
                  if (mvtForm.notes) payload.notes = mvtForm.notes;
                  await supabase.from('registre_mouvements').insert(payload);
                  setSavingMvt(false);
                  setShowAddMvt(false);
                  setMvtForm({type:'entree',date:new Date().toISOString().slice(0,10),motif:'',provQualite:'',provNom:'',destQualite:'',destNom:'',notes:''});
                  loadMouvements();
                }}
                  className="flex-1 bg-[#0C5C6C] disabled:opacity-60 text-white font-semibold py-2.5 rounded-xl text-sm">
                  {savingMvt ? 'Enregistrement…' : 'Enregistrer'}
                </button>
                <button onClick={()=>setShowAddMvt(false)} className="flex-1 border border-gray-200 text-gray-600 font-medium py-2.5 rounded-xl text-sm">Annuler</button>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

export default function AnimalFichePage() {
  return (
    <Suspense fallback={null}>
      <AnimalFichePageInner />
    </Suspense>
  );
}
