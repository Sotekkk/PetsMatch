'use client';
import { chevauchementGarde } from '@/lib/garde-chevauchement';
import { forfaitsToilettageCatalogue, type ForfaitToilettage } from '@/lib/forfait-toilettage';
import { uniteForfaitGarde } from '@/lib/forfait-garde';
import { libelleMoyens, moyensPaiement } from '@/lib/moyens-paiement';
import { etatEssaiClient, MOTIF_ESSAI, reglagesEssai, type EtatEssai } from '@/lib/garde-essai';
import { portfolioPublic, type ItemPortfolio } from '@/lib/portfolio';
import { questionnaire } from '@/lib/consignes-rdv';
import { dureeImposeeGarde } from '@/lib/garde-facturation';

import { cleMotif } from '@/lib/salles-clinique';
import { TARIFS_VETO_GROUPES, libelleTarifVeto } from '@/lib/tarifs-veto';
import { useEffect, useState, useRef, Suspense } from 'react';
import { useParams, useSearchParams, useRouter } from 'next/navigation';
import Link from 'next/link';
import { telephoneOuVide } from '@/lib/contact-acquereur';
import { supabase } from '@/lib/supabase';
import { useAuth } from '@/lib/auth-context';
import { useActiveProfile } from '@/hooks/useActiveProfile';
import VerificationBadge, { getBadgeLevel } from '@/components/VerificationBadge';
import { PENSION_ESPECES, PENSION_ESPECE_FERME_LEGACY, pensionTarifEquin } from '@/lib/pension-especes';
import { gardeMotifLabel, ACCES_LOGEMENT, accesLogementLabel } from '@/lib/garde-labels';
import EducationReservationModal from '@/components/education/EducationReservationModal';
import ReservationSejourModal from '@/components/pension/ReservationSejourModal';
import ReservationSejourInvite from '@/components/pension/ReservationSejourInvite';
import AvisPro from '@/components/AvisPro';
import ContactModal from '@/components/ContactModal';
import { geocodeAddress, distanceKm } from '@/lib/geocoding';
import { getClientKnownAddress } from '@/lib/client-address';
import { AnimalPickerField, AnimalMultiPickerField } from '@/components/AnimalPickerField';
import AutresAnimauxRdv from '@/components/rdv/AutresAnimauxRdv';
import { estHorsPriseEnCharge } from '@/lib/protocoles';
import { CATEGORIES_ANNUAIRE } from '@/lib/annuaire-filtres';
import { RdvSection, RdvChoiceGrid, RdvSegmented, RdvIntervenantList, RdvDateStrip, RdvTimeGrid,
  RdvTextArea, RdvRecap, RdvPrimaryButton, RdvVide, type RdvIconName } from '@/components/rdv/RdvForm';

// Vitesse moyenne heuristique (à vol d'oiseau, pas d'API Directions payante)
// + marge de sécurité — même heuristique que EducationReservationModal.tsx.
const VITESSE_TRAJET_KMH = 30;
const MARGE_TRAJET_MIN = 15;

// photos_galerie (jsonb) : liste de string (URL) OU {url, legende}
function normGalerie(raw: unknown): { url: string; legende: string }[] {
  if (!Array.isArray(raw)) return [];
  return raw
    .map((it) =>
      typeof it === 'string'
        ? { url: it, legende: '' }
        : { url: String((it as { url?: string })?.url ?? ''), legende: String((it as { legende?: string })?.legende ?? '') })
    .filter((p) => p.url);
}
import { setOptions, importLibrary } from '@googlemaps/js-api-loader';
import { chargerPrestationsEducation, lignesTarifsPublics, type PrestationEducation } from '@/lib/prestations-education';
import { useEstAdmin } from '@/lib/use-est-admin';

/** Téléphone FR → format international sans « + » pour wa.me. */
function waPhone(raw: string): string {
  let d = raw.replace(/[^0-9]/g, '');
  if (d.startsWith('0')) d = `33${d.slice(1)}`;
  return d;
}

// ─── Types ─────────────────────────────────────────────────────────────────────

interface ProData {
  uid: string; name: string; profession: string; description: string;
  ville: string; adresse: string; code_postal: string;
  photo: string; banner: string; accept_new_clients: boolean;
  especes: string[]; horaires: Record<string, string>;
  certifications: { nom: string; numero?: string }[];
  photos_galerie: { url: string; legende: string }[];
  /** Photographe : portfolio publiable (masquées / sans autorisation exclues). */
  portfolio?: ItemPortfolio[];
  tarifs: string; site_web: string; instagram: string; facebook: string; phone: string;
  /** E-mail de contact du profil (user_profiles.email_contact). */
  email?: string;
  rayon: number; cat_pro: string; profileTableId?: string;
  statut_pro?: string; siret?: string; is_premium?: boolean;
  tarifs_education?: Record<string, number>;
  education_bilan_requis?: boolean;
  tarifs_education_visibles?: boolean;
  tarifs_education_extra?: { label: string; prix: number; description?: string }[];
  education_bilan_description?: string;
  /** Moyens de paiement acceptés (lib/moyens-paiement.ts). */
  moyens_paiement?: string[];
  /** Toiletteur : supplément déplacement des RDV à domicile (€ TTC). */
  supplement_domicile?: number | null;
  /** Profil pro (user_profiles.id). */
  profile_id?: string;
  delai_min_reservation_h?: number | null;
  forfaits_education?: { id: string; nom: string; nb_seances: number; prix: number }[];
  tarifs_taxi?: { prise_en_charge?: number; prix_km?: number; minimum?: number };
  tarifs_garde?: Record<string, number>;
  tarifs_garde_extra?: { label: string; prix: number; description?: string }[];
  tarifs_garde_visibles?: boolean;
  garde_chevauchement_ok?: boolean;
  tarifs_sante?: Record<string, number>;
  tarifs_sante_visibles?: boolean;
  tarifs_sante_extra?: { label: string; prix: number; description?: string }[];
  tarifs_veto?: Record<string, number>;
  tarifs_veto_visibles?: boolean;
  tarifs_veto_extra?: { label: string; prix: number; description?: string }[];
  se_deplace?: boolean;
  trajet_origine_defaut?: string;
  autre_domicile_lat?: number | null;
  autre_domicile_lng?: number | null;
  latitude?: number | null; longitude?: number | null; lat?: number | null; lng?: number | null;
  tarifs_pension?: {
    especes?: { espece: string; prix_seul: number; prix_partage?: number; prix_box?: number | null; prix_pre?: number | null }[];
    afficher_public?: boolean;
  };
}
interface Prestation {
  id: string; nom: string; description?: string; duree_minutes?: number;
  prix?: number; prix_base?: number; grille_prix?: { prix: number }[];
  nb_photos?: number | null; prix_photo_supp?: number | null; delai_livraison_jours?: number | null;
}
interface Slot { date: string; heureDebut: string; heureFin: string; capacite?: number; typeGarde?: string | null; domicileOk?: boolean; trajetOrigine?: string | null; praticien?: string | null; }
// Plage occupée (pm_plages_occupees — RDV de tous les clients + indisponibilités).
interface Occupe { debut: number; fin: number; praticien: string | null; salle: string | null }
interface Animal { id: number; nom: string; espece: string; race?: string | null; photo_url?: string | null; portee_id?: string | null; nom_mere?: string | null; statut?: string | null; date_sortie?: string | null; }
/** Seulement les animaux présents : pas ceux qui sont sortis (cédés, vendus),
 *  adoptés, transférés ou décédés. Miroir appli _loadAnimaux. */
const animalPresent = (a: Animal) => !estHorsPriseEnCharge(a) && !a.date_sortie;
interface CoursCollectif {
  id: string; titre: string; date_heure: string; capacite_max: number; lieu?: string | null;
  pro_profile_id?: string | null; serie_id?: string | null; prestation_id?: string | null;
}

// ─── Données statiques ─────────────────────────────────────────────────────────

const JOURS = ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'];

const CAT_COLORS: Record<string, string> = {
  veterinaire: '#2196F3', sante: '#2196F3', education: '#FF9800',
  garde: '#4CAF50', toilettage: '#00BCD4', photographe: '#E91E63',
  marechal_ferrant: '#795548', referencement: '#CDDC39', pension: '#4CAF50',
  taxi_animalier: '#00838F',
};

// Rendez-vous à domicile possible (créneaux marqués « à domicile », trajet vérifié).
const domicilePossible = (cat?: string | null) => cat === 'sante' || cat === 'toilettage';

const MOTIFS_BY_CAT: Record<string, { key: string; label: string; icon: string; duree: number }[]> = {
  veterinaire: [
    { key: 'consultation', label: 'Consultation',  icon: '🩺', duree: 30 },
    { key: 'vaccination',  label: 'Vaccination',   icon: '💉', duree: 20 },
    { key: 'bilan',        label: 'Bilan annuel',  icon: '📋', duree: 45 },
    { key: 'urgence',      label: 'Urgence',       icon: '🚨', duree: 60 },
    { key: 'chirurgie',    label: 'Chirurgie',     icon: '🔬', duree: 120 },
    { key: 'autre',        label: 'Autre',         icon: '➕', duree: 30 },
  ],
  sante: [
    { key: 'bilan_osteo',              label: 'Bilan ostéopathique',      icon: '📋', duree: 60 },
    { key: 'seance_suivi',             label: 'Séance de suivi',          icon: '💆', duree: 45 },
    { key: 'consultation_ponctuelle',  label: 'Consultation ponctuelle',  icon: '🩺', duree: 30 },
    { key: 'suivi_sportif',            label: 'Suivi sportif',            icon: '🏃', duree: 45 },
    { key: 'autre',                    label: 'Autre',                    icon: '➕', duree: 30 },
  ],
  garde: [
    { key: 'promenade_30min',  label: 'Promenade 30 min',  icon: '🦮', duree: 30 },
    { key: 'promenade_1h',     label: 'Promenade 1h',      icon: '🦮', duree: 60 },
    { key: 'promenade_2h',     label: 'Promenade 2h',      icon: '🦮', duree: 120 },
    { key: 'visite_domicile',  label: 'Visite à domicile', icon: '🏠', duree: 30 },
    { key: 'garde_journee',    label: 'Garde journée',     icon: '🌙', duree: 480 },
    { key: 'autre',            label: 'Autre',             icon: '➕', duree: 60 },
  ],
  // Pension : un seul motif — arrivées / départs = réservation de séjour.
  pension: [
    { key: 'visite',   label: 'Visite de la pension', icon: '🏡', duree: 30 },
  ],
  education: [
    { key: 'cours_individuel', label: 'Cours individuel', icon: '🎓', duree: 60 },
    { key: 'cours_collectif',  label: 'Cours collectif',  icon: '👥', duree: 90 },
    { key: 'evaluation',       label: 'Évaluation',       icon: '📝', duree: 45 },
    { key: 'autre',            label: 'Autre',            icon: '➕', duree: 60 },
  ],
  toilettage: [
    { key: 'bain',               label: 'Bain',               icon: '🛁', duree: 45 },
    { key: 'toilettage_complet', label: 'Toilettage complet', icon: '✂️', duree: 90 },
    { key: 'coupe',              label: 'Coupe',              icon: '✂️', duree: 60 },
    { key: 'autre',              label: 'Autre',              icon: '➕', duree: 60 },
  ],
  taxi_animalier: [
    { key: 'course',  label: 'Course',  icon: '🚕', duree: 30 },
    { key: 'urgence', label: 'Urgence', icon: '🚨', duree: 20 },
    { key: 'autre',   label: 'Autre',   icon: '➕', duree: 30 },
  ],
};
// Formulaire vétérinaire : icône + courte description de chaque motif.
const VET_MOTIF_UI: Record<string, { icon: RdvIconName; description: string }> = {
  consultation: { icon: 'stethoscope', description: 'Examen, symptôme ou suivi' },
  vaccination:  { icon: 'syringe',     description: 'Primo-vaccination ou rappel' },
  bilan:        { icon: 'clipboard',   description: 'Check-up de santé complet' },
  urgence:      { icon: 'alert',       description: 'Prise en charge rapide' },
  chirurgie:    { icon: 'bandage',     description: 'Intervention programmée' },
  autre:        { icon: 'more',        description: 'Précisez votre demande' },
};

const DEFAULT_MOTIFS = [
  { key: 'rdv',   label: 'Rendez-vous', icon: '📅', duree: 30 },
  { key: 'autre', label: 'Autre',       icon: '➕', duree: 30 },
];

function fmtTime(t: string) { return t.substring(0, 5); }
function fmtDate(str: string) {
  const d = new Date(str + 'T00:00:00');
  return d.toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });
}
function toDateStr(d: Date) {
  return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`;
}

// ─── Page ──────────────────────────────────────────────────────────────────────

function ProDetailContent() {
  const { uid } = useParams<{ uid: string }>();
  const searchParams = useSearchParams();
  const profileTableId = searchParams.get('profileId') ?? undefined;
  const router = useRouter();
  const { user } = useAuth();
  // Admin : consulte aussi les profils en cours de validation.
  const estAdmin = useEstAdmin();
  const activeProfileId = useActiveProfile();

  const [pro, setPro] = useState<ProData | null>(null);
  const [loading, setLoading] = useState(true);
  const [tab, setTab] = useState<'presentation' | 'horaires'>('presentation');

  // RDV
  const [showRdv, setShowRdv] = useState(false);
  // « Contacter » : téléphone, SMS, e-mail ou messagerie PetsMatch (au choix).
  const [showContact, setShowContact] = useState(false);
  const [showEducationReservation, setShowEducationReservation] = useState(false);
  // Pension : réservation d'un séjour (dates) au lieu d'un rendez-vous.
  const [showSejour, setShowSejour] = useState(false);
  // Pension, visiteur sans compte : demande saisie puis reprise une fois connecté.
  const [sejourInvite, setSejourInvite] = useState<'invite' | 'reprise' | null>(null);
  const [slots, setSlots] = useState<Slot[]>([]);
  const [slotsLoading, setSlotsLoading] = useState(false);
  // Plages occupées + clinique vétérinaire (praticiens, salles) — miroir appli.
  const [occupes, setOccupes] = useState<Occupe[]>([]);
  const [praticiens, setPraticiens] = useState<{ id: string | null; nom: string; photo: string | null }[]>([]);
  const [salles, setSalles] = useState<{ id: string; type: string }[]>([]);
  const [sallesParMotif, setSallesParMotif] = useState<Record<string, string>>({});
  const [dureesMotifsPro, setDureesMotifsPro] = useState<Record<string, number>>({});
  const [choixPraticien, setChoixPraticien] = useState('*');
  // Réglage de la clinique : le client peut choisir son vétérinaire.
  const [choixPraticienPermis, setChoixPraticienPermis] = useState(true);
  // RDV commencé sans compte (à la Doctolib) : nom de l'animal saisi, étape
  // « créer un compte / se connecter / appeler », reprise après connexion.
  const [animalNomInvite, setAnimalNomInvite] = useState('');
  const [etapeCompte, setEtapeCompte] = useState(false);
  const [selectedDate, setSelectedDate] = useState('');
  const [selectedSlot, setSelectedSlot] = useState<Slot | null>(null);
  const [animaux, setAnimaux] = useState<Animal[]>([]);
  const [selectedAnimalId, setSelectedAnimalId] = useState<number | null>(null);
  const [motifKey, setMotifKey] = useState('');
  const [premiereVisite, setPremiereVisite] = useState<boolean | null>(null);
  // Vétérinaire / santé : le propriétaire partage le carnet de santé dès la réservation.
  const [partagerCarnet, setPartagerCarnet] = useState(true);
  const [notes, setNotes] = useState('');
  // Toiletteur : consignes du questionnaire remplies dès la demande de RDV
  // (sinon demandées ensuite par le salon). Miroir appli : rdv_booking_page.
  const [consignesResa, setConsignesResa] = useState<Record<string, string>>({});
  const [saving, setSaving] = useState(false);
  const [rdvSuccess, setRdvSuccess] = useState(false);
  /** Le RDV est demandé mais le carnet n'a pas pu être partagé avec le cabinet. */
  const [partageEchoue, setPartageEchoue] = useState(false);
  const [rdvCount, setRdvCount] = useState(1);
  // Garde-journée : plage de dates + gardes-journée déjà réservées par jour.
  const [gardeDebut, setGardeDebut] = useState('');
  const [gardeFin, setGardeFin] = useState('');
  const [gardeJourCounts, setGardeJourCounts] = useState<Record<string, number>>({});
  // Garde : RDV en cours du pet-sitter avec leur nombre d'animaux
  // (pm_garde_occupation) — les places d'un créneau se comptent en animaux.
  const [occupGarde, setOccupGarde] = useState<{ debut: number; fin: number; nb: number }[]>([]);

  // Santé/ostéo : rendez-vous à domicile ou au cabinet, avec calcul du temps
  // de trajet — même mécanisme que EducationReservationModal.tsx (colonnes
  // génériques creneaux_pro.domicile_ok/trajet_origine, user_profiles.
  // trajet_origine_defaut/autre_domicile_*, rdv.lieu_lat/lieu_lng).
  const [domicile, setDomicile] = useState(false);
  // Pet-sitting (promenade) : récupérer l'animal au domicile ou autre lieu de RDV.
  const [gardeRecupDomicile, setGardeRecupDomicile] = useState(true);
  const [adresseDomicile, setAdresseDomicile] = useState('');
  // Adresse connue du profil client (pré-remplissage) — cf. getClientKnownAddress.
  const [clientAdresseConnue, setClientAdresseConnue] = useState<string | null>(null);
  const [domicileLatLng, setDomicileLatLng] = useState<{ lat: number; lng: number } | null>(null);
  const [geocodingDomicile, setGeocodingDomicile] = useState(false);
  const [cabinetLatLng, setCabinetLatLng] = useState<{ lat: number; lng: number } | null>(null);
  const [autreDomicileLatLng, setAutreDomicileLatLng] = useState<{ lat: number; lng: number } | null>(null);
  const [rdvsDuJourByDate, setRdvsDuJourByDate] = useState<Record<string, { startMin: number; endMin: number; lat: number | null; lng: number | null }[]>>({});

  // Taxi animalier : trajet départ/arrivée + animaux transportés
  const [adresseDepart, setAdresseDepart] = useState('');
  const [adresseArrivee, setAdresseArrivee] = useState('');
  const [animauxTaxiIds, setAnimauxTaxiIds] = useState<number[]>([]);
  // Vétérinaire, ostéo, toiletteur, éducateur : d'autres animaux sur le même
  // RDV, chacun avec son motif et sa durée (rdv.animaux_ids + animaux_detail).
  const [autresAnimaux, setAutresAnimaux] = useState<(number | string)[]>([]);
  const [motifsAutres, setMotifsAutres] = useState<Record<string, string>>({});

  // Autocomplétion d'adresse (Google Places) pour le trajet taxi
  const autocompleteService = useRef<google.maps.places.AutocompleteService | null>(null);
  const placesService = useRef<google.maps.places.PlacesService | null>(null);
  const departDebounce = useRef<ReturnType<typeof setTimeout> | null>(null);
  const arriveeDebounce = useRef<ReturnType<typeof setTimeout> | null>(null);
  const [departPredictions, setDepartPredictions] = useState<google.maps.places.AutocompletePrediction[]>([]);
  const [arriveePredictions, setArriveePredictions] = useState<google.maps.places.AutocompletePrediction[]>([]);
  const [latDepart, setLatDepart] = useState<number | null>(null);
  const [lngDepart, setLngDepart] = useState<number | null>(null);
  const [latArrivee, setLatArrivee] = useState<number | null>(null);
  const [lngArrivee, setLngArrivee] = useState<number | null>(null);

  useEffect(() => {
    const apiKey = process.env.NEXT_PUBLIC_GOOGLE_MAPS_API_KEY;
    if (!apiKey) return;
    setOptions({ key: apiKey, v: 'weekly', language: 'fr' });
    importLibrary('places').then(() => {
      autocompleteService.current = new window.google.maps.places.AutocompleteService();
      const dummyDiv = document.createElement('div');
      placesService.current = new window.google.maps.places.PlacesService(dummyDiv);
    }).catch(() => {});
  }, []);

  function onDepartChange(val: string) {
    setAdresseDepart(val);
    if (departDebounce.current) clearTimeout(departDebounce.current);
    if (val.trim().length < 3) { setDepartPredictions([]); return; }
    departDebounce.current = setTimeout(() => {
      autocompleteService.current?.getPlacePredictions(
        { input: val, componentRestrictions: { country: ['fr', 'be', 'ch', 'lu'] }, language: 'fr' } as google.maps.places.AutocompletionRequest,
        (preds, status) => setDepartPredictions(status === window.google.maps.places.PlacesServiceStatus.OK && preds ? preds : [])
      );
    }, 400);
  }

  function onArriveeChange(val: string) {
    setAdresseArrivee(val);
    if (arriveeDebounce.current) clearTimeout(arriveeDebounce.current);
    if (val.trim().length < 3) { setArriveePredictions([]); return; }
    arriveeDebounce.current = setTimeout(() => {
      autocompleteService.current?.getPlacePredictions(
        { input: val, componentRestrictions: { country: ['fr', 'be', 'ch', 'lu'] }, language: 'fr' } as google.maps.places.AutocompletionRequest,
        (preds, status) => setArriveePredictions(status === window.google.maps.places.PlacesServiceStatus.OK && preds ? preds : [])
      );
    }, 400);
  }

  function selectDepartPrediction(pred: google.maps.places.AutocompletePrediction) {
    setAdresseDepart(pred.description);
    setDepartPredictions([]);
    placesService.current?.getDetails({ placeId: pred.place_id, fields: ['geometry'] }, (place, status) => {
      const loc = status === window.google.maps.places.PlacesServiceStatus.OK ? place?.geometry?.location : null;
      if (loc) { setLatDepart(loc.lat()); setLngDepart(loc.lng()); }
    });
  }

  function selectArriveePrediction(pred: google.maps.places.AutocompletePrediction) {
    setAdresseArrivee(pred.description);
    setArriveePredictions([]);
    placesService.current?.getDetails({ placeId: pred.place_id, fields: ['geometry'] }, (place, status) => {
      const loc = status === window.google.maps.places.PlacesServiceStatus.OK ? place?.geometry?.location : null;
      if (loc) { setLatArrivee(loc.lat()); setLngArrivee(loc.lng()); }
    });
  }

  // Garde uniquement : RDV récurrent (visites/promenades hebdomadaires)
  const [recurrent, setRecurrent] = useState(false);
  const [occurrences, setOccurrences] = useState(4);
  // Pet-sitting — fréquence (une fois / chaque semaine / certains jours / tous
  // les jours), autres horaires du jour, plusieurs animaux, accès au logement,
  // forfait. Les passages forment une série (rdv.serie_id). Miroir appli
  // rdv_booking_page.dart (_gardeOccurrences, _buildFrequenceGardeSection).
  const [gardeFrequence, setGardeFrequence] = useState<'une_fois' | 'hebdo' | 'jours' | 'quotidien'>('une_fois');
  const [gardeJours, setGardeJours] = useState<number[]>([]);
  const [horairesSupp, setHorairesSupp] = useState<string[]>([]);
  const [animauxGarde, setAnimauxGarde] = useState<(number | string)[]>([]);
  const [accesLogement, setAccesLogement] = useState<string | null>(null);
  const [forfaitsGarde, setForfaitsGarde] = useState<{ id: string; nom: string; nb_visites: number; prix: number; type_prestation?: string }[]>([]);
  const [forfaitId, setForfaitId] = useState<string | null>(null);
  // Toiletteur : cartes de séances proposées et carte en cours du client.
  const [forfaitsToil, setForfaitsToil] = useState<ForfaitToilettage[]>([]);
  const [mesCartesToil, setMesCartesToil] = useState<{ id: string; nom_snapshot: string | null; nb_seances_total: number; nb_seances_utilisees: number; prestation_toilettage_id: string | null; valide_jusqu_au: string | null }[]>([]);

  // Cours collectifs (éducateur/comportementaliste)
  const [coursCollectifs, setCoursCollectifs] = useState<CoursCollectif[]>([]);
  const [participantsCount, setParticipantsCount] = useState<Record<string, number>>({});
  // Éducateur : catalogue (cours actifs) — source des prix affichés.
  const [prestationsEdu, setPrestationsEdu] = useState<PrestationEducation[]>([]);
  const [forfaitsPublics, setForfaitsPublics] = useState<{ id: string; nom: string; nb_seances: number; prix: number }[]>([]);
  const [inscriptionCours, setInscriptionCours] = useState<CoursCollectif | null>(null);
  const [inscriptionSerie, setInscriptionSerie] = useState(false);
  const [myParticipation, setMyParticipation] = useState<Record<string, { id: string; statut: string }>>({});
  const [inscriptionAnimalId, setInscriptionAnimalId] = useState<number | null>(null);
  const [inscrivant, setInscrivant] = useState(false);
  const [isFirstTimeEducationClient, setIsFirstTimeEducationClient] = useState(false);
  // Pet-sitter : visite d'essai d'un nouveau client (lib/garde-essai.ts).
  const [essaiClient, setEssaiClient] = useState<{ etat: EtatEssai; date?: string; motif?: string | null }>({ etat: 'connu' });

  // Prestations (photographe / toilettage)
  const [prestations, setPrestations] = useState<Prestation[]>([]);
  // Photographe : prestation du catalogue et lieu du shooting
  // ('domicile' = adresse du client, 'photographe' = lieu proposé par le pro).
  const [prestationPhotoId, setPrestationPhotoId] = useState<string | null>(null);
  const [lieuPhoto, setLieuPhoto] = useState<'domicile' | 'photographe' | null>(null);
  const [adressePhoto, setAdressePhoto] = useState('');
  const [souhaitPhoto, setSouhaitPhoto] = useState('');

  useEffect(() => { loadPro(); }, [uid]);

  async function loadPro() {
    setLoading(true);
    try {
      let row: Record<string, unknown> | null = null;
      if (profileTableId) {
        const { data } = await supabase.from('user_profiles_complet').select('*').eq('id', profileTableId).maybeSingle();
        if (data) row = {
          uid: data.uid, name: (data.nom as string) || (data.name_elevage as string) || '',
          profession: data.profession_pro || '',
          description: data.desc_entreprise || data.description || '',
          ville: data.ville || '', adresse: data.adresse || '', code_postal: data.code_postal || '',
          photo: data.avatar_url || '', banner: data.banner_url || '',
          accept_new_clients: data.accept_new_clients ?? true,
          especes: Array.isArray(data.especes_acceptees) ? data.especes_acceptees : [],
          horaires: (data.horaires && typeof data.horaires === 'object') ? data.horaires : {},
          certifications: Array.isArray(data.certifications) ? data.certifications : [],
          photos_galerie: normGalerie(data.photos_galerie),
          portfolio: portfolioPublic(data.photos_galerie),
          tarifs: data.tarifs || '', site_web: data.site_web || '',
          instagram: data.instagram || '', facebook: data.facebook || '',
          // numero_elevage : téléphone de l'élevage OU SIREN selon le formulaire (repli si c'est un téléphone).
          phone: (data.phone_number || data.phone || telephoneOuVide(data.numero_elevage as string | null)) as string,
          email: (data.email_contact || '') as string,
          rayon: data.rayon_intervention || 0,
          cat_pro: data.profile_type || data.cat_pro || '',
          tarifs_education: (data.tarifs_education as Record<string, number>) ?? {},
          education_bilan_requis: (data.education_bilan_requis as boolean) ?? true,
          delai_min_reservation_h: (data.delai_min_reservation_h as number | null) ?? 0,
          tarifs_education_visibles: (data.tarifs_education_visibles as boolean) ?? false,
          tarifs_education_extra: Array.isArray(data.tarifs_education_extra) ? data.tarifs_education_extra : [],
          education_bilan_description: (data.education_bilan_description as string) ?? '',
          moyens_paiement: moyensPaiement(data.moyens_paiement),
          supplement_domicile: data.supplement_domicile != null ? Number(data.supplement_domicile) : null,
          tarifs_taxi: (data.tarifs_taxi as ProData['tarifs_taxi']) ?? {},
          tarifs_pension: (data.tarifs_pension as ProData['tarifs_pension']) ?? undefined,
          tarifs_garde: (data.tarifs_garde as Record<string, number>) ?? {},
          tarifs_garde_extra: Array.isArray(data.tarifs_garde_extra) ? data.tarifs_garde_extra : [],
          tarifs_garde_visibles: data.tarifs_garde_visibles !== false,
          tarifs_sante: (data.tarifs_sante as Record<string, number>) ?? {},
          tarifs_sante_visibles: (data.tarifs_sante_visibles as boolean) ?? false,
          tarifs_sante_extra: Array.isArray(data.tarifs_sante_extra) ? data.tarifs_sante_extra : [],
          tarifs_veto: (data.tarifs_veto as Record<string, number>) ?? {},
          tarifs_veto_visibles: (data.tarifs_veto_visibles as boolean) ?? false,
          tarifs_veto_extra: Array.isArray(data.tarifs_veto_extra) ? data.tarifs_veto_extra : [],
          se_deplace: data.se_deplace !== false,
          garde_chevauchement_ok: (data.garde_chevauchement_ok as boolean | null) ?? true,
          statut_pro: data.statut_pro || '', siret: data.siret || '', is_premium: data.is_premium ?? false,
          trajet_origine_defaut: (data.trajet_origine_defaut as string) || 'cabinet',
          autre_domicile_lat: (data.autre_domicile_lat as number | null) ?? null,
          autre_domicile_lng: (data.autre_domicile_lng as number | null) ?? null,
          latitude: (data.latitude as number | null) ?? null, longitude: (data.longitude as number | null) ?? null,
          lat: (data.lat as number | null) ?? null, lng: (data.lng as number | null) ?? null,
        };
      } else {
        const { data } = await supabase.from('user_profiles_complet').select('*').eq('uid', uid).eq('is_main', true).maybeSingle();
        if (data) row = {
          uid: data.uid, name: data.nom || data.firstname || '',
          profession: data.profession_pro || '',
          description: data.desc_entreprise || '',
          ville: data.ville_pro || data.ville || '',
          adresse: data.adresse || '',
          code_postal: data.code_postal_pro || data.code_postal || '',
          photo: data.profile_picture_url_pro || data.avatar_url || '',
          banner: data.banner_url || '',
          accept_new_clients: data.accept_new_clients ?? true,
          especes: Array.isArray(data.especes_acceptees) ? data.especes_acceptees : [],
          horaires: (data.horaires && typeof data.horaires === 'object') ? data.horaires : {},
          certifications: Array.isArray(data.certifications) ? data.certifications : [],
          photos_galerie: normGalerie(data.photos_galerie),
          portfolio: portfolioPublic(data.photos_galerie),
          tarifs: data.tarifs || '', site_web: data.site_web || '',
          instagram: data.instagram || '', facebook: data.facebook || '',
          // numero_elevage : téléphone de l'élevage OU SIREN selon le formulaire (repli si c'est un téléphone).
          phone: (data.phone_number || data.phone || telephoneOuVide(data.numero_elevage as string | null)) as string,
          email: (data.email_contact || '') as string,
          rayon: data.rayon_intervention || 0, cat_pro: data.cat_pro || '',
          tarifs_education: (data.tarifs_education as Record<string, number>) ?? {},
          education_bilan_requis: (data.education_bilan_requis as boolean) ?? true,
          delai_min_reservation_h: (data.delai_min_reservation_h as number | null) ?? 0,
          tarifs_education_visibles: (data.tarifs_education_visibles as boolean) ?? false,
          tarifs_education_extra: Array.isArray(data.tarifs_education_extra) ? data.tarifs_education_extra : [],
          education_bilan_description: (data.education_bilan_description as string) ?? '',
          moyens_paiement: moyensPaiement(data.moyens_paiement),
          supplement_domicile: data.supplement_domicile != null ? Number(data.supplement_domicile) : null,
          tarifs_pension: (data.tarifs_pension as ProData['tarifs_pension']) ?? undefined,
          tarifs_garde: (data.tarifs_garde as Record<string, number>) ?? {},
          tarifs_garde_extra: Array.isArray(data.tarifs_garde_extra) ? data.tarifs_garde_extra : [],
          tarifs_garde_visibles: data.tarifs_garde_visibles !== false,
          tarifs_sante: (data.tarifs_sante as Record<string, number>) ?? {},
          tarifs_sante_visibles: (data.tarifs_sante_visibles as boolean) ?? false,
          tarifs_sante_extra: Array.isArray(data.tarifs_sante_extra) ? data.tarifs_sante_extra : [],
          tarifs_veto: (data.tarifs_veto as Record<string, number>) ?? {},
          tarifs_veto_visibles: (data.tarifs_veto_visibles as boolean) ?? false,
          tarifs_veto_extra: Array.isArray(data.tarifs_veto_extra) ? data.tarifs_veto_extra : [],
          se_deplace: data.se_deplace !== false,
          garde_chevauchement_ok: (data.garde_chevauchement_ok as boolean | null) ?? true,
          statut_pro: data.statut_pro || '', siret: data.siret || '', is_premium: data.is_premium ?? false,
          trajet_origine_defaut: (data.trajet_origine_defaut as string) || 'cabinet',
          autre_domicile_lat: (data.autre_domicile_lat as number | null) ?? null,
          autre_domicile_lng: (data.autre_domicile_lng as number | null) ?? null,
          latitude: (data.latitude as number | null) ?? null, longitude: (data.longitude as number | null) ?? null,
          lat: (data.lat as number | null) ?? null, lng: (data.lng as number | null) ?? null,
        };
      }
      if (row) setPro({ ...(row as unknown as ProData), profileTableId });
      const proRow = row as unknown as ProData | null;
      if (proRow && proRow.cat_pro === 'education') {
        await loadCoursCollectifs(proRow.uid);
        setPrestationsEdu(await chargerPrestationsEducation(proRow.uid, profileTableId || null, { reservablesSeulement: true }));
        if (proRow.tarifs_education_visibles) {
          const { data: fRows } = await supabase.from('forfaits_education')
            .select('id, nom, nb_seances, prix')
            .eq('pro_uid', proRow.uid).eq('actif', true).eq('affiche_public', true)
            .order('created_at');
          setForfaitsPublics((fRows ?? []) as { id: string; nom: string; nb_seances: number; prix: number }[]);
        }
      }
      if (proRow && (proRow.cat_pro === 'photographe' || proRow.cat_pro === 'toilettage')) {
        await loadPrestations(proRow.uid, proRow.cat_pro);
      }
      if (proRow && proRow.cat_pro === 'garde' && profileTableId) {
        const { data: fg } = await supabase.from('forfaits_garde').select('*')
          .eq('pro_profile_id', profileTableId).eq('actif', true).order('nb_visites');
        setForfaitsGarde(((fg ?? []) as { id: string; nom: string; nb_visites: number; prix: number; affiche_public?: boolean }[])
          .filter(f => f.affiche_public !== false));
      }
    } finally {
      setLoading(false);
    }
  }

  async function loadCoursCollectifs(proUid: string) {
    const { data: cours } = await supabase.from('cours_collectifs')
      .select('id, titre, date_heure, capacite_max, lieu, pro_profile_id, serie_id, prestation_id')
      .eq('pro_uid', proUid).eq('statut', 'planifie')
      .gte('date_heure', new Date().toISOString())
      .order('date_heure');
    const list = (cours ?? []) as CoursCollectif[];
    setCoursCollectifs(list);
    const coursIds = list.map(c => c.id);
    if (coursIds.length === 0) { setParticipantsCount({}); setMyParticipation({}); return; }
    const { data: parts } = await supabase.from('cours_collectifs_participants')
      .select('cours_id, id, statut, client_uid').in('cours_id', coursIds).neq('statut', 'annule');
    const counts: Record<string, number> = {};
    const mine: Record<string, { id: string; statut: string }> = {};
    for (const p of parts ?? []) {
      counts[p.cours_id] = (counts[p.cours_id] ?? 0) + 1;
      if (user && p.client_uid === user.uid) mine[p.cours_id] = { id: p.id, statut: p.statut };
    }
    setParticipantsCount(counts);
    setMyParticipation(mine);
  }

  async function loadPrestations(proUid: string, catPro: string) {
    const table = catPro === 'toilettage' ? 'prestations_toilettage' : 'prestations_photographe';
    let q = supabase.from(table).select('*').eq('pro_uid', proUid).eq('actif', true);
    if (profileTableId) q = q.eq('pro_profile_id', profileTableId);
    const { data } = await q.order('created_at');
    setPrestations((data ?? []) as Prestation[]);
    if (catPro === 'toilettage' && profileTableId) {
      setForfaitsToil(await forfaitsToilettageCatalogue(profileTableId));
      if (user) {
        const { data: mes } = await supabase.from('forfaits_souscrits')
          .select('id, nom_snapshot, nb_seances_total, nb_seances_utilisees, prestation_toilettage_id, valide_jusqu_au')
          .eq('pro_profile_id', profileTableId).eq('client_uid', user.uid).eq('statut', 'actif').not('forfait_toilettage_id', 'is', null);
        setMesCartesToil((mes ?? []) as typeof mesCartesToil);
      }
    }
  }

  function prestationPrixLabel(p: Prestation, catPro: string) {
    if (catPro !== 'toilettage') return `${(p.prix ?? 0).toFixed(0)} €`;
    // Toiletteur : prix masqués si le pro l'a choisi (profil).
    if ((pro as { tarifs_toilettage_visibles?: boolean | null } | null)?.tarifs_toilettage_visibles === false) return 'Sur devis';
    const grille = p.grille_prix ?? [];
    if (grille.length === 0) return `à partir de ${(p.prix_base ?? 0).toFixed(0)} €`;
    const prices = grille.map(t => t.prix);
    const min = Math.min(...prices), max = Math.max(...prices);
    return min === max ? `${min.toFixed(0)} €` : `${min.toFixed(0)}-${max.toFixed(0)} €`;
  }

  async function openInscription(cours: CoursCollectif) {
    if (!user) { router.push('/connexion'); return; }
    setInscriptionCours(cours);
    setInscriptionAnimalId(null);
    setInscriptionSerie(false);
    if (animaux.length === 0) {
      let q = supabase.from('animaux').select('id, nom, espece, statut, date_sortie')
        .or(`uid_eleveur.eq.${user.uid},uid_proprietaire.eq.${user.uid}`).order('nom');
      if (activeProfileId) q = q.eq('profile_id', activeProfileId);
      const { data } = await q;
      setAnimaux(((data ?? []) as Animal[]).filter(animalPresent));
    }
  }

  /** Prix d'un cours collectif : celui du cours du catalogue relié, sinon le
   *  seul cours collectif actif du catalogue s'il n'y en a qu'un. */
  function prixCoursCollectif(c: CoursCollectif): number | null {
    const lie = c.prestation_id ? prestationsEdu.find(p => p.id === c.prestation_id) : undefined;
    if (lie) return lie.prix ?? null;
    const collectifs = prestationsEdu.filter(p => p.type === 'collectif');
    return collectifs.length === 1 ? collectifs[0].prix ?? null : null;
  }

  async function confirmInscription() {
    if (!inscriptionCours || !user || !pro) return;
    setInscrivant(true);
    try {
      const prixCours = prixCoursCollectif(inscriptionCours);

      // Cible : cette occurrence seule, ou toutes les occurrences à venir
      // déjà générées de la série (les vagues futures sont prises en charge
      // par generateCoursCollectifsOccurrences côté Cloud Function).
      let occurrences: { id: string; capacite_max: number }[] = [inscriptionCours];
      if (inscriptionSerie && inscriptionCours.serie_id) {
        const { data: rows } = await supabase.from('cours_collectifs')
          .select('id, capacite_max').eq('serie_id', inscriptionCours.serie_id).eq('statut', 'planifie')
          .gte('date_heure', new Date().toISOString()).order('date_heure');
        occurrences = (rows ?? []) as { id: string; capacite_max: number }[];
      }

      let uneEnAttente = false;
      for (const occ of occurrences) {
        const { data: current } = await supabase.from('cours_collectifs_participants')
          .select('id').eq('cours_id', occ.id).neq('statut', 'annule');
        const complet = (current ?? []).length >= occ.capacite_max;
        if (complet) uneEnAttente = true;
        await supabase.from('cours_collectifs_participants').insert({
          cours_id: occ.id,
          client_uid: user.uid,
          ...(activeProfileId ? { client_profile_id: activeProfileId } : {}),
          animal_id: inscriptionAnimalId || null,
          ...(inscriptionSerie && inscriptionCours.serie_id ? { serie_id: inscriptionCours.serie_id } : {}),
          ...(prixCours ? { prix: prixCours } : {}),
          statut: complet ? 'en_attente' : 'demande',
        });
      }

      const animalNom = animaux.find(a => a.id === inscriptionAnimalId)?.nom ?? 'son animal';
      const { data: userData } = await supabase.from('user_profiles_complet').select('firstname, lastname').eq('uid', user.uid).eq('is_main', true).maybeSingle();
      const clientName = userData ? `${userData.firstname ?? ''} ${userData.lastname ?? ''}`.trim() : 'Un client';
      const dateStr = new Date(inscriptionCours.date_heure).toLocaleString('fr-FR', { dateStyle: 'short', timeStyle: 'short' });
      await supabase.from('notifications').insert({
        uid: pro.uid, type: 'cours_collectif_inscription',
        title: `Demande d'inscription — ${inscriptionCours.titre}`,
        body: inscriptionSerie
          ? `${clientName || 'Un client'} souhaite inscrire ${animalNom} à toute la série "${inscriptionCours.titre}" — en attente de votre confirmation.`
          : `${clientName || 'Un client'} souhaite inscrire ${animalNom} au cours du ${dateStr} — en attente de votre confirmation.`,
        ...(inscriptionCours.pro_profile_id ? { profile_id: inscriptionCours.pro_profile_id } : {}),
        data: { coursId: inscriptionCours.id },
        read: false,
      });
      await loadCoursCollectifs(pro.uid);
      setInscriptionCours(null);
      alert(uneEnAttente
        ? 'Demande envoyée — en liste d\'attente pour une ou plusieurs séances complètes.'
        : 'Demande envoyée — en attente de confirmation du professionnel.');
    } finally {
      setInscrivant(false);
    }
  }

  // Promeut le plus ancien participant en liste d'attente d'un cours quand
  // une place se libère.
  async function promouvoirListeAttente(coursId: string) {
    const { data: attente } = await supabase.from('cours_collectifs_participants')
      .select('id, client_uid, client_profile_id').eq('cours_id', coursId).eq('statut', 'en_attente')
      .order('created_at').limit(1);
    const row = attente?.[0];
    if (!row) return;
    await supabase.from('cours_collectifs_participants').update({ statut: 'inscrit' }).eq('id', row.id);
    const cours = coursCollectifs.find(c => c.id === coursId);
    if (!cours) return;
    const dateStr = new Date(cours.date_heure).toLocaleString('fr-FR', { dateStyle: 'short', timeStyle: 'short', timeZone: 'Europe/Paris' });
    await supabase.from('notifications').insert({
      uid: row.client_uid, type: 'cours_collectif_place_liberee',
      title: 'Une place s\'est libérée !',
      body: `Vous êtes maintenant inscrit au cours "${cours.titre}" du ${dateStr}.`,
      ...(row.client_profile_id ? { profile_id: row.client_profile_id } : {}),
      data: { coursId }, read: false,
    });
  }

  async function seDesinscrire(cours: CoursCollectif) {
    const participation = myParticipation[cours.id];
    if (!participation || !pro) return;
    setInscrivant(true);
    try {
      // Libère une place (à promouvoir depuis la liste d'attente) si on
      // occupait réellement une place — 'inscrit' (confirmé) ou 'demande'
      // (en attente de confirmation, compte quand même dans la capacité).
      const occupaitUnePlace = participation.statut === 'inscrit' || participation.statut === 'demande';
      await supabase.from('cours_collectifs_participants').update({ statut: 'annule' }).eq('id', participation.id);
      if (occupaitUnePlace) await promouvoirListeAttente(cours.id);
      await loadCoursCollectifs(pro.uid);
    } finally {
      setInscrivant(false);
    }
  }

  /** `animauxPre` : pension — animaux déjà cochés dans la demande de séjour, gardés. */
  async function openRdv(animauxPre: string[] = [], premierePre: boolean | null = null) {
    // Sans compte : on laisse choisir motif / vétérinaire / créneau ; le
    // compte est proposé à la confirmation (etapeCompte).
    setEtapeCompte(false);
    setShowRdv(true);
    setRdvSuccess(false);
    setMotifKey('');
    setPremiereVisite(null);
    setSelectedDate('');
    setSelectedSlot(null);
    setSelectedAnimalId(null);
    if (pro?.cat_pro === 'pension') {
      setMotifKey('visite');
      // « Déjà venu ? » répondu dans la demande de séjour : repris tel quel.
      setPremiereVisite(premierePre);
      setAnimauxGarde(animauxPre);
      if (animauxPre[0]) setSelectedAnimalId(animauxPre[0] as unknown as number);
    }
    setNotes('');
    setRecurrent(false);
    setOccurrences(4);
    setDomicile(false);
    setAdresseDomicile('');
    setClientAdresseConnue(null);
    setDomicileLatLng(null);
    setSlotsLoading(true);
    const profileId = profileTableId ?? '';
    if (domicilePossible(pro?.cat_pro)) {
      setCabinetLatLng(
        pro.latitude != null && pro.longitude != null ? { lat: pro.latitude, lng: pro.longitude }
        : pro.lat != null && pro.lng != null ? { lat: pro.lat, lng: pro.lng }
        : null
      );
      setAutreDomicileLatLng(
        pro.autre_domicile_lat != null && pro.autre_domicile_lng != null
          ? { lat: pro.autre_domicile_lat, lng: pro.autre_domicile_lng } : null
      );
    }
    // Scopé au profil actif du client réservant le RDV (pas tout le compte
    // Firebase) — sinon un compte multi-profil (ex. particulier + éleveur)
    // voit les animaux de tous ses profils au lieu du seul profil courant.
    const moiUid = user?.uid ?? '-';
    let animauxQ = supabase.from('animaux').select('id, nom, espece, race, photo_url, portee_id, nom_mere, statut, date_sortie')
      .or(`uid_eleveur.eq.${moiUid},uid_proprietaire.eq.${moiUid}`)
      .order('nom');
    if (activeProfileId) animauxQ = animauxQ.eq('profile_id', activeProfileId);
    // animaux_proprietes = source de vérité pour la propriété actuelle
    // (notamment après une cession — animaux.uid_proprietaire n'est pas
    // mis à jour lors d'une cession, seul animaux_proprietes l'est).
    let ownQ = supabase.from('animaux_proprietes').select('animal_id')
      .eq('uid_proprio', moiUid).is('date_fin', null);
    if (activeProfileId) ownQ = ownQ.eq('profile_id_proprio', activeProfileId);
    // Créneaux : PostgREST plafonne à 1000 lignes/réponse → un pro très chargé
    // ne verrait jamais les dates lointaines. On pagine.
    async function fetchAllSlots() {
      const out: { date: string; heure_debut: string; heure_fin: string; type_prestation?: string | null; capacite?: number | null; type_garde?: string | null; domicile_ok?: boolean | null; trajet_origine?: string | null; praticien_profile_id?: string | null }[] = [];
      for (let page = 0; page < 6; page++) {
        const { data } = await supabase.from('creneaux_pro').select('date, heure_debut, heure_fin, type_prestation, capacite, type_garde, domicile_ok, trajet_origine, praticien_profile_id')
          .eq('pro_uid', uid).eq('statut', 'disponible').eq('pro_profile_id', profileId)
          .gte('date', toDateStr(new Date()))
          .order('date').order('heure_debut')
          .range(page * 1000, page * 1000 + 999);
        const rows = (data ?? []) as typeof out;
        out.push(...rows);
        if (rows.length < 1000) break;
      }
      return { data: out };
    }
    // Santé/ostéo : RDV futurs géolocalisés (rendez-vous à domicile) —
    // utilisés pour chaîner le calcul de trajet (avant/après le créneau
    // envisagé), même mécanisme que EducationReservationModal.tsx.
    async function fetchRdvsDuJour() {
      if (pro?.cat_pro !== 'sante') return {};
      const { data } = await supabase.from('rdv')
        .select('date_heure, duree_minutes, lieu_lat, lieu_lng')
        .eq('pro_uid', uid).eq('pro_profile_id', profileId)
        .in('statut', ['confirme', 'demande'])
        .gte('date_heure', new Date().toISOString());
      const byDate: Record<string, { startMin: number; endMin: number; lat: number | null; lng: number | null }[]> = {};
      for (const r of (data ?? []) as { date_heure: string; duree_minutes: number | null; lieu_lat: number | null; lieu_lng: number | null }[]) {
        const dh = new Date(r.date_heure);
        const key = toDateStr(dh);
        const start = dh.getHours() * 60 + dh.getMinutes();
        (byDate[key] ??= []).push({ startMin: start, endMin: start + (r.duree_minutes ?? 30), lat: r.lieu_lat, lng: r.lieu_lng });
      }
      for (const key in byDate) byDate[key].sort((a, b) => a.startMin - b.startMin);
      return byDate;
    }
    // Plages occupées de TOUS les clients (+ indisponibilités) sans donnée
    // personnelle : depuis la RLS, un client ne lit que SES rdv.
    async function fetchOccupes() {
      const fin = new Date(); fin.setMonth(fin.getMonth() + 3);
      const { data } = await supabase.rpc('pm_plages_occupees', {
        p_pro_profile_id: profileId, p_debut: new Date().toISOString(), p_fin: fin.toISOString(),
      });
      setOccupes(((data ?? []) as { date_heure: string; duree_minutes: number; praticien_profile_id: string | null; salle_id: string | null }[])
        .map(r => {
          const d = new Date(r.date_heure).getTime();
          return { debut: d, fin: d + (r.duree_minutes ?? 30) * 60000, praticien: r.praticien_profile_id, salle: r.salle_id };
        }));
      if (pro?.cat_pro === 'veterinaire' && profileId) {
        const [{ data: pr }, { data: sa }, { data: pf }] = await Promise.all([
          supabase.rpc('pm_praticiens_clinique', { p_pro_profile_id: profileId }),
          supabase.rpc('pm_salles_actives', { p_pro_profile_id: profileId }),
          supabase.from('user_profiles_complet').select('salles_par_motif, durees_motifs, rdv_choix_praticien').eq('id', profileId).maybeSingle(),
        ]);
        setPraticiens(((pr ?? []) as { praticien_profile_id: string | null; nom: string | null; avatar_url: string | null }[])
          .map(p => ({ id: p.praticien_profile_id, nom: p.nom?.trim() || 'Vétérinaire', photo: p.avatar_url })));
        setSalles(((sa ?? []) as { id: string; type_salle: string }[]).map(x => ({ id: x.id, type: x.type_salle })));
        setSallesParMotif((pf?.salles_par_motif ?? {}) as Record<string, string>);
        setDureesMotifsPro((pf?.durees_motifs ?? {}) as Record<string, number>);
        setChoixPraticienPermis(pf?.rdv_choix_praticien !== false);
      } else if (profileId) {
        const { data: pf } = await supabase.from('user_profiles_complet').select('durees_motifs').eq('id', profileId).maybeSingle();
        setDureesMotifsPro((pf?.durees_motifs ?? {}) as Record<string, number>);
      }
    }
    const [slotsRes, animauxRes, ownRes, rdvsDuJour, clientAdresse] = await Promise.all([
      fetchAllSlots().then(async r => { await fetchOccupes(); return r; }),
      animauxQ,
      ownQ,
      fetchRdvsDuJour(),
      (domicilePossible(pro?.cat_pro) || pro?.cat_pro === 'garde' || pro?.cat_pro === 'photographe') && user ? getClientKnownAddress(user.uid, activeProfileId) : Promise.resolve(null),
    ]);
    setRdvsDuJourByDate(rdvsDuJour);
    if (clientAdresse) {
      setClientAdresseConnue(clientAdresse.text);
      setAdresseDomicile(clientAdresse.text);
      setDomicileLatLng(clientAdresse.lat != null && clientAdresse.lng != null ? { lat: clientAdresse.lat, lng: clientAdresse.lng } : null);
    } else {
      setClientAdresseConnue(null);
    }

    // Éducateur : un nouveau client ne peut réserver qu'un bilan tant qu'il
    // n'a pas eu de séance confirmée avec ce pro (sauf si le pro désactive
    // cette exigence dans son profil).
    if (pro?.cat_pro === 'garde' && user) {
      setEssaiClient(await etatEssaiClient(user.uid, profileId || null, uid));
    }
    if (pro?.cat_pro === 'education' && user) {
      const { data: priorRdv } = await supabase.from('rdv').select('id')
        .eq('client_uid', user.uid).eq('pro_uid', uid).eq('pro_profile_id', profileId)
        .in('statut', ['confirme', 'termine']).limit(1);
      setIsFirstTimeEducationClient((priorRdv ?? []).length === 0);
    }
    const rawSlots = (slotsRes.data ?? []) as { date: string; heure_debut: string; heure_fin: string; type_prestation?: string | null; capacite?: number | null; type_garde?: string | null; domicile_ok?: boolean | null; trajet_origine?: string | null; praticien_profile_id?: string | null }[];
    // Un créneau marqué "collectif" par l'éducateur est réservé à ses cours
    // collectifs (planifiés séparément) — non proposé ici pour un RDV individuel.
    const individualSlots = pro?.cat_pro === 'education'
      ? rawSlots.filter(s => s.type_prestation !== 'collectif')
      : rawSlots;
    setSlots(individualSlots.map(s => ({
      date: s.date, heureDebut: s.heure_debut, heureFin: s.heure_fin, capacite: s.capacite ?? 1, typeGarde: s.type_garde ?? null,
      domicileOk: s.domicile_ok === true, trajetOrigine: s.trajet_origine ?? null,
      praticien: s.praticien_profile_id ?? null,
    })));

    // Garde : RDV demandés/confirmés de TOUS les clients avec leur nombre
    // d'animaux (places comptées en animaux). Sans la fonction
    // (migration_garde_places_animaux.sql) : lecture directe, 1 animal par RDV.
    if (pro?.cat_pro === 'garde') {
      const finOcc = new Date(); finOcc.setMonth(finOcc.getMonth() + 3);
      type Occ = { date_heure: string; motif: string | null; duree_minutes?: number | null; nb_animaux?: number | null };
      const rpc = await supabase.rpc('pm_garde_occupation', {
        p_pro_profile_id: profileId, p_debut: new Date().toISOString(), p_fin: finOcc.toISOString(),
      });
      let lignes: Occ[] = (rpc.data ?? []) as Occ[];
      if (rpc.error) {
        const { data: gj } = await supabase.from('rdv')
          .select('date_heure, motif, duree_minutes')
          .eq('pro_uid', uid).eq('pro_profile_id', profileId)
          .in('statut', ['demande', 'confirme'])
          .gte('date_heure', new Date().toISOString());
        lignes = (gj ?? []) as Occ[];
      }
      const counts: Record<string, number> = {};
      for (const r of lignes) {
        const m = (r.motif ?? '').toLowerCase();
        if (!m.includes('garde') || !m.includes('journ')) continue;
        const key = toDateStr(new Date(r.date_heure));
        counts[key] = (counts[key] ?? 0) + (r.nb_animaux ?? 1);
      }
      setGardeJourCounts(counts);
      setOccupGarde(lignes.map(r => {
        const d = new Date(r.date_heure).getTime();
        return { debut: d, fin: d + (r.duree_minutes ?? 30) * 60000, nb: r.nb_animaux ?? 1 };
      }));
    }

    const direct = (animauxRes.data ?? []) as Animal[];
    const cessionIds = [...new Set((ownRes.data ?? []).map(r => r.animal_id as string))];
    const missingIds = cessionIds.filter(id => !direct.some(a => String(a.id) === id));
    let viaCession: Animal[] = [];
    if (missingIds.length > 0) {
      const { data } = await supabase.from('animaux').select('id, nom, espece, race, photo_url, portee_id, nom_mere, statut, date_sortie').in('id', missingIds);
      viaCession = (data ?? []) as Animal[];
    }
    setAnimaux([...direct, ...viaCession].filter(animalPresent).sort((a, b) => a.nom.localeCompare(b.nom)));
    setSlotsLoading(false);
  }

  // Récurrence (garde uniquement) : même jour de semaine + heure, sur les
  // semaines suivantes, en ne retenant que celles où le créneau apparaît
  // encore comme disponible dans les données déjà chargées.
  function occurrenceSlots(): Slot[] {
    if (!selectedSlot) return [];
    if (pro?.cat_pro === 'garde') {
      // Passages selon la fréquence ; seuls les créneaux libres du pet-sitter sont gardés.
      const hhmm = (h: string) => h.slice(0, 5);
      const heures = [hhmm(selectedSlot.heureDebut), ...horairesSupp.filter(h => h !== hhmm(selectedSlot.heureDebut))];
      const [y, mo, d0] = selectedSlot.date.split('-').map(Number);
      const jourIso = (d: Date) => ((d.getDay() + 6) % 7) + 1;
      const base = new Date(y, mo - 1, d0);
      const jours: string[] = [selectedSlot.date];
      if (gardeFrequence !== 'une_fois') {
        for (let i = 1; i < 7 * occurrences; i++) {
          const d = new Date(y, mo - 1, d0 + i);
          const ok = gardeFrequence === 'hebdo' ? jourIso(d) === jourIso(base)
            : gardeFrequence === 'jours' ? (gardeJours.includes(jourIso(d)) || jourIso(d) === jourIso(base))
            : true;
          if (ok) jours.push(toDateStr(d));
        }
      }
      const res: Slot[] = [];
      for (const date of jours) {
        for (const h of heures) {
          if (date === selectedSlot.date && h === hhmm(selectedSlot.heureDebut)) { res.push(selectedSlot); continue; }
          const m = slots.find(x => x.date === date && hhmm(x.heureDebut) === h && slotForPrestation(x));
          if (m && (chevauchementOk || !estOccupe(m))) res.push(m);
          if (res.length >= 120) return res;
        }
      }
      return res;
    }
    if (!recurrent) return [selectedSlot];
    const result: Slot[] = [selectedSlot];
    const base = new Date(`${selectedSlot.date}T00:00:00`);
    for (let i = 1; i < occurrences; i++) {
      const d = new Date(base);
      d.setDate(base.getDate() + 7 * i);
      const dateStr = toDateStr(d);
      const match = slots.find(s => s.date === dateStr && s.heureDebut === selectedSlot.heureDebut);
      if (match) result.push(match);
    }
    return result;
  }

  const isTaxi = pro?.cat_pro === 'taxi_animalier';

  // Sélection mémorisée pendant l'inscription / la connexion.
  const CLE_RDV = 'pm_rdv_en_attente';
  function memoriserRdv() {
    try {
      sessionStorage.setItem(CLE_RDV, JSON.stringify({
        proUid: uid, motifKey, choixPraticien, slot: selectedSlot, notes, animalNom: animalNomInvite,
        premiereVisite, savedAt: Date.now(),
      }));
    } catch { /* stockage indisponible : l'utilisateur reprendra sa sélection */ }
  }

  // Pension : retour d'inscription / connexion → finaliser la demande de séjour.
  useEffect(() => {
    if (!user || !pro || pro.cat_pro !== 'pension') return;
    if (new URLSearchParams(window.location.search).get('sejour') !== 'reprise') return;
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setSejourInvite('reprise');
  }, [user, pro]);

  useEffect(() => {
    if (!user || !pro || showRdv) return;
    if (new URLSearchParams(window.location.search).get('rdv') !== 'reprise') return;
    let p: { proUid: string; motifKey: string; choixPraticien: string; slot: Slot | null; notes: string; animalNom: string; premiereVisite: boolean | null; savedAt: number } | null = null;
    try { p = JSON.parse(sessionStorage.getItem(CLE_RDV) ?? 'null'); } catch { p = null; }
    if (!p || p.proUid !== uid || Date.now() - p.savedAt > 24 * 3600_000) return;
    const pending = p;
    sessionStorage.removeItem(CLE_RDV);
    router.replace(window.location.pathname);
    (async () => {
      await openRdv();
      setMotifKey(pending.motifKey);
      setChoixPraticien(pending.choixPraticien || '*');
      setNotes(pending.notes ?? '');
      setAnimalNomInvite(pending.animalNom ?? '');
      setPremiereVisite(pending.premiereVisite);
      if (pending.slot) { setSelectedDate(pending.slot.date); setSelectedSlot(pending.slot); }
    })();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [user, pro]);

  async function confirmRdv() {
    if (!user && motifKey && pro) { memoriserRdv(); setEtapeCompte(true); return; }
    if (!motifKey || !user || !pro) return;
    if (!isGardeJournee && !selectedSlot) return;
    if (premiereRequise && premiereVisite === null) return;
    if (isTaxi && (!adresseDepart.trim() || !adresseArrivee.trim() || animauxTaxiIds.length === 0)) return;
    if (domicilePossible(pro.cat_pro) && domicile && !domicileLatLng) {
      alert('Veuillez indiquer et valider votre adresse.');
      return;
    }
    if (gardeAvecAdresse && !adresseDomicile.trim()) {
      alert(gardePromenade && !gardeRecupDomicile ? 'Veuillez indiquer le lieu de rendez-vous.' : "Veuillez indiquer l'adresse où récupérer l'animal.");
      return;
    }
    if (gardeAvecAdresse && gardeChezClient && !accesLogement) {
      alert('Indiquez comment le pet-sitter accède au logement.');
      return;
    }
    const photoGeo = pro.cat_pro === 'photographe' && lieuPhoto === 'domicile' && adressePhoto.trim()
      ? await geocodeAddress(adressePhoto.trim()) : null;
    let gardeGeo = domicileLatLng;
    if (gardeAvecAdresse && !gardeGeo) gardeGeo = await geocodeAddress(adresseDomicile.trim());
    const notesGarde = [gardeAvecAdresse ? gardeLieuNote : '', notes.trim()].filter(Boolean).join('\n');
    setSaving(true);
    try {
      const motifInfo = motifsCat.find(m => m.key === motifKey);
      const motifLabel = pro.cat_pro === 'photographe' && prestationPhotoId
        ? (prestations.find(x => x.id === prestationPhotoId)?.nom ?? 'Séance photo')
        : motifKey === 'essai' ? MOTIF_ESSAI : (motifInfo?.label ?? motifKey);
      const premiereSuffix = premiereVisite !== null ? `${premiereVisite ? ' (1ère visite)' : ''}` : '';
      // Plusieurs animaux : détail par animal (motif + durée), motif combiné.
      const nomAnimal = (id: number | string) => animaux.find(a => a.id === id)?.nom ?? '';
      const detailAnimaux = animauxEnPlus.length > 0 && selectedAnimalId ? [
        { id: String(selectedAnimalId), nom: nomAnimal(selectedAnimalId), motif: motifLabel, motif_cle: motifKey, duree_minutes: dureeMotifCle(motifKey),
          ...(motifsToilettage.length ? { prestation_id: motifKey } : {}) },
        ...animauxEnPlus.map(id => {
          const o = optionAutre(id);
          return { id: String(id), nom: nomAnimal(id), motif: o?.label ?? motifLabel, motif_cle: o?.key ?? motifKey, duree_minutes: o?.duree ?? 30,
            ...(motifsToilettage.length ? { prestation_id: o?.key ?? motifKey } : {}) };
        }),
      ] : null;
      const motifRdv = (() => {
        if (!detailAnimaux) return motifLabel;
        const parMotif = new Map<string, string[]>();
        for (const d of detailAnimaux) parMotif.set(d.motif, [...(parMotif.get(d.motif) ?? []), d.nom]);
        return parMotif.size === 1 ? motifLabel : [...parMotif].map(([m, noms]) => `${m} (${noms.join(', ')})`).join(' + ');
      })();

      // Pet-sitter : pas deux gardes / visites / promenades du même animal en même temps.
      if (pro.cat_pro === 'garde') {
        const idsAnimaux = [...new Set([...(selectedAnimalId ? [String(selectedAnimalId)] : []), ...animauxGarde.map(String)])];
        const plages = isGardeJournee
          ? gardeJourOkDays.map(({ date }) => { const d = new Date(`${date}T09:00:00`); return { debut: d, fin: new Date(d.getTime() + 480 * 60000) }; })
          : (motifKey === 'essai' && selectedSlot ? [selectedSlot] : (selectedSlot ? occurrenceSlots() : []))
            .map(sl => ({ debut: new Date(`${sl.date}T${sl.heureDebut}`), fin: new Date(`${sl.date}T${sl.heureFin}`) }));
        const conflit = await chevauchementGarde(pro.profileTableId, idsAnimaux, plages,
          id => animaux.find(a => String(a.id) === id)?.nom ?? 'Votre animal');
        if (conflit) { alert(conflit); setSaving(false); return; }
      }

      // Garde-journée : une ligne rdv par jour disponible de la plage.
      if (isGardeJournee) {
        for (const { date } of gardeJourOkDays) {
          const dh = new Date(`${date}T09:00:00`);
          await supabase.from('rdv').insert({
            pro_uid: pro.uid, client_uid: user.uid,
            animal_id: selectedAnimalId || null,
            ...(animauxGarde.length > 1 ? { animaux_ids: animauxGarde.map(String) } : {}),
            date_heure: dh.toISOString(), duree_minutes: 480,
            statut: 'demande',
            motif: `${motifLabel}${premiereSuffix}`,
            ...(premiereVisite !== null ? { premiere_visite: premiereVisite } : {}),
            notes_client: notes || null,
            pro_profile_id: pro.profileTableId || null,
            ...(activeProfileId ? { client_profile_id: activeProfileId } : {}),
          });
        }
        await supabase.from('notifications').insert({
          uid: pro.uid, type: 'rdv_demande', title: 'Nouvelle demande de garde',
          body: gardeJourOkDays.length > 1
            ? `Demande de garde du ${fmtDate(gardeJourOkDays[0].date)} au ${fmtDate(gardeJourOkDays[gardeJourOkDays.length - 1].date)} (${gardeJourOkDays.length} jours).`
            : `Demande de garde le ${fmtDate(gardeJourOkDays[0].date)}.`,
          ...(pro.profileTableId ? { profile_id: pro.profileTableId } : {}),
          data: { pro_uid: pro.uid },
        });
        setRdvCount(gardeJourOkDays.length);
        setRdvSuccess(true);
        setSaving(false);
        return;
      }

      if (!selectedSlot) return;
      const slotRef = selectedSlot;
      // Visite d'essai : un seul passage.
      const targetSlots = motifKey === 'essai' ? [selectedSlot] : occurrenceSlots();
      const skipReserve = pro.cat_pro === 'garde' && pro.garde_chevauchement_ok !== false;
      const serieId = pro.cat_pro === 'garde' && targetSlots.length > 1 ? crypto.randomUUID() : null;
      // Pet-sitting et photographe : plusieurs animaux (même tarif pour la séance photo).
      const animauxSel = (pro.cat_pro === 'garde' || pro.cat_pro === 'photographe' || pro.cat_pro === 'pension') && animauxGarde.length > 0
        ? animauxGarde.map(id => animaux.find(a => a.id === id)).filter(Boolean) as typeof animaux : null;
      const extraGarde: Record<string, unknown> = pro.cat_pro === 'garde' ? {
        ...(serieId ? { serie_id: serieId } : {}),
        ...(gardeAvecAdresse && gardeChezClient && accesLogement ? { acces_logement: accesLogement } : {}),
        ...(forfaitId ? { forfait_id: forfaitId } : {}),
      } : {};

      for (const slot of targetSlots) {
        const dateDebut = new Date(`${slot.date}T${slot.heureDebut}`);
        const dateFin   = new Date(`${slot.date}T${slot.heureFin}`);
        // Pet-sitting : la durée est celle de la prestation (« Promenade 30 min »,
        // durée réglée par le pro pour une visite), pas la longueur du créneau.
        const dureeGarde = pro.cat_pro === 'garde' && motifKey === 'essai' ? essaiReg.duree
          : pro.cat_pro === 'garde' && motifKey !== 'garde_journee'
          ? (dureeImposeeGarde(motifKey) ?? (Number(dureesMotifsPro[motifKey]) || ((MOTIFS_BY_CAT.garde ?? []).find(m => m.key === motifKey)?.duree ?? null)))
          : null;
        const dureeMinutes = dureeGarde ?? Math.round((dateFin.getTime() - dateDebut.getTime()) / 60000);
        const ligneRdv = {
          ...(pro.cat_pro === 'veterinaire' && slot.praticien ? { instructeur_profile_id: slot.praticien } : {}),
          // « Peu importe » : posé sur le premier praticien libre, visible dans
          // l'agenda de tous jusqu'à validation (migration_rdv_praticien_indifferent.sql).
          ...(pro.cat_pro === 'veterinaire' && choixPraticien === '*' && praticiens.length > 1 ? { praticien_indifferent: true } : {}),
          pro_uid: pro.uid, client_uid: user.uid,
          animal_id: isTaxi ? (animauxTaxiIds[0] ?? null) : (selectedAnimalId || null),
          ...(!selectedAnimalId && !isTaxi && animalNomInvite.trim() ? { animal_nom_manuel: animalNomInvite.trim() } : {}),
          // Nom figé : le pro le voit même sans accès à la fiche de l'animal.
          ...(selectedAnimalId && !isTaxi ? { animal_nom_manuel: animaux.find(a => a.id === selectedAnimalId)?.nom ?? null } : {}),
          date_heure: dateDebut.toISOString(), duree_minutes: dureeMinutes,
          statut: 'demande',
          motif: `${motifRdv}${premiereSuffix}`,
          ...(pro.cat_pro === 'garde' && motifKey === 'essai' ? { est_essai: true } : {}),
          ...(premiereVisite !== null ? { premiere_visite: premiereVisite } : {}),
          notes_client: (pro.cat_pro === 'garde' ? notesGarde : notes) || null,
          ...(pro.cat_pro === 'toilettage' && Object.values(consignesResa).some(v => v.trim())
            ? { consignes: Object.fromEntries(Object.entries(consignesResa).map(([k, v]) => [k, v.trim()]).filter(([, v]) => v)), consignes_le: new Date().toISOString() }
            : {}),
          pro_profile_id: pro.profileTableId || null,
          ...(activeProfileId ? { client_profile_id: activeProfileId } : {}),
          ...(isTaxi ? {
            adresse_depart: adresseDepart.trim(),
            adresse_arrivee: adresseArrivee.trim(),
            nombre_animaux: animauxTaxiIds.length,
            animaux_ids: animauxTaxiIds,
            ...(latDepart != null ? { lat_depart: latDepart, lng_depart: lngDepart } : {}),
            ...(latArrivee != null ? { lat_arrivee: latArrivee, lng_arrivee: lngArrivee } : {}),
          } : {}),
          ...(gardeAvecAdresse ? {
            lieu: adresseDomicile.trim(),
            ...(gardeGeo ? { lieu_lat: gardeGeo.lat, lieu_lng: gardeGeo.lng } : {}),
          } : {}),
          // Toiletteur à domicile : supplément figé à la réservation (repris sur la facture).
          ...(pro.cat_pro === 'toilettage' && domicile && (pro.supplement_domicile ?? 0) > 0 ? { supplement_deplacement: pro.supplement_domicile } : {}),
          // Toiletteur : prestation du catalogue (prix et contrat) et carte de séances choisie.
          ...(pro.cat_pro === 'toilettage' && motifsToilettage.some(m => m.key === motifKey) ? { prestation_id: motifKey } : {}),
          ...(pro.cat_pro === 'toilettage' && forfaitId && !carteEnCoursToil && offresCartesToil.some(f => f.id === forfaitId) ? { forfait_id: forfaitId } : {}),
          ...(domicilePossible(pro.cat_pro) && domicile ? {
            lieu: adresseDomicile.trim(),
            ...(domicileLatLng ? { lieu_lat: domicileLatLng.lat, lieu_lng: domicileLatLng.lng } : {}),
          } : {}),
          ...(pro.cat_pro === 'photographe' ? {
            ...(prestationPhotoId ? { prestation_id: prestationPhotoId } : {}),
            lieu_type: lieuPhoto,
            ...(lieuPhoto === 'domicile'
              ? { adresse_depart: adressePhoto.trim(), ...(photoGeo ? { lat_depart: photoGeo.lat, lng_depart: photoGeo.lng } : {}) }
              : { lieu: souhaitPhoto.trim() ? `Souhait : ${souhaitPhoto.trim()}` : 'Lieu proposé par le photographe' }),
          } : {}),
          ...(animauxSel ? {
            animal_nom_manuel: animauxSel.map(a => a.nom).filter(Boolean).join(' + '),
            animaux_ids: animauxSel.map(a => a.id),
          } : {}),
          ...(detailAnimaux ? {
            animal_nom_manuel: detailAnimaux.map(d => d.nom).filter(Boolean).join(' + '),
            animaux_ids: detailAnimaux.map(d => d.id),
            animaux_detail: detailAnimaux,
            nombre_animaux: detailAnimaux.length,
          } : {}),
        };
        let { error: rdvErr } = await supabase.from('rdv').insert({ ...ligneRdv, ...extraGarde });
        // migration_garde_demande_serie.sql pas encore passée : demande envoyée
        // sans les nouvelles colonnes (l'accès reste dans les consignes).
        if (rdvErr && Object.keys(extraGarde).length > 0 && (rdvErr.code === 'PGRST204' || rdvErr.message.includes('column'))) {
          ({ error: rdvErr } = await supabase.from('rdv').insert(ligneRdv));
        }
        // migration_rdv_animaux_detail.sql pas encore passée : animaux dans le nom affiché.
        if (rdvErr && detailAnimaux && (rdvErr.code === 'PGRST204' || rdvErr.message.includes('column'))) {
          const { animaux_detail: _sansDetail, ...sansDetail } = ligneRdv as typeof ligneRdv & { animaux_detail?: unknown };
          void _sansDetail;
          ({ error: rdvErr } = await supabase.from('rdv').insert({ ...sansDetail, ...extraGarde }));
        }
        if (rdvErr) {
          // Contrôle en base (clinique) : créneau pris entre-temps.
          alert(rdvErr.message.includes("vient d'être pris") || rdvErr.message.includes('Plus de salle')
            ? rdvErr.message : 'Erreur lors de la réservation. Veuillez réessayer.');
          setSelectedSlot(null);
          setSaving(false);
          return;
        }
        if (!skipReserve) {
          await supabase.from('creneaux_pro').update({ statut: 'reserve' })
            .eq('pro_uid', pro.uid)
            .eq('date', slot.date)
            .eq('heure_debut', slot.heureDebut);
        }
      }

      // Partage du carnet de santé avec le cabinet (consentement du propriétaire).
      setPartageEchoue(false);
      if (['veterinaire', 'sante'].includes(pro.cat_pro) && partagerCarnet && selectedAnimalId && pro.profileTableId) {
        // Plusieurs animaux : le carnet de chacun est partagé.
        const { error: errPartage } = await supabase.from('animal_access').upsert([selectedAnimalId, ...animauxEnPlus].map(id => ({
          animal_id: id, pro_profile_id: pro.profileTableId,
          ...(activeProfileId ? { granted_by_profile_id: activeProfileId } : {}),
          permissions: pro.cat_pro === 'veterinaire' ? ['read_basic', 'read_health', 'write_health'] : ['read_basic', 'write_notes'],
          statut: 'active', granted_at: new Date().toISOString(),
        })), { onConflict: 'animal_id,pro_profile_id' });
        if (errPartage) { console.warn('Partage du carnet refusé', errPartage); setPartageEchoue(true); }
      }

      const isSerie = targetSlots.length > 1;
      await supabase.from('notifications').insert({
        uid: pro.uid, type: 'rdv_demande',
        title: isSerie ? 'Nouvelle série de RDV récurrents' : 'Nouvelle demande de RDV',
        body: isSerie
          ? `Demande de ${targetSlots.length} RDV récurrents à partir du ${fmtDate(slotRef.date)} à ${fmtTime(slotRef.heureDebut)} — ${motifLabel}.`
          : `Demande pour le ${fmtDate(slotRef.date)} à ${fmtTime(slotRef.heureDebut)} — ${motifRdv}.`,
        ...(pro.profileTableId ? { profile_id: pro.profileTableId } : {}),
        data: { pro_uid: pro.uid },
      });
      setRdvCount(targetSlots.length);
      setRdvSuccess(true);
    } catch {
      alert('Erreur lors de la réservation. Veuillez réessayer.');
    } finally {
      setSaving(false);
    }
  }

  async function geocoderDomicile() {
    const adresse = adresseDomicile.trim();
    if (!adresse) return;
    setGeocodingDomicile(true);
    const geo = await geocodeAddress(adresse);
    setDomicileLatLng(geo);
    setSelectedSlot(null);
    setGeocodingDomicile(false);
    if (!geo) alert('Adresse introuvable — précisez-la pour voir les créneaux à domicile.');
  }

  // Délai minimum de réservation imposé par le pro : on masque tout créneau
  // qui commence avant « maintenant + délai » (repli 30 min si aucun délai).
  const delaiMinH = Number(pro?.delai_min_reservation_h) || 0;
  const earliestBookable = new Date(Date.now() + (delaiMinH > 0 ? delaiMinH * 3600_000 : 30 * 60_000));
  // Garde : un créneau « journée » ne sert pas la grille horaire promenade/visite
  // et inversement (typeGarde null = les deux).
  const slotForJournee = (s: Slot) => !s.typeGarde || s.typeGarde === 'journee';
  const slotForPrestation = (s: Slot) => !s.typeGarde || s.typeGarde === 'prestation';

  // Santé/ostéo, mode domicile : vérifie qu'il reste assez de temps pour le
  // trajet avant/après ce créneau — origine = le RDV précédent ce jour-là
  // s'il est géolocalisé, sinon l'origine du créneau (ou le défaut du pro).
  // Même heuristique que EducationReservationModal.tsx (30 km/h + 15 min).
  function trajetOk(s: Slot): boolean {
    if (!domicileLatLng) return true;
    const [sh, sm] = s.heureDebut.split(':').map(Number);
    const [eh, em] = s.heureFin.split(':').map(Number);
    const startMin = sh * 60 + sm, endMin = eh * 60 + em;
    const origine = s.trajetOrigine ?? pro?.trajet_origine_defaut ?? 'cabinet';
    const base = origine === 'autre_domicile' ? autreDomicileLatLng : cabinetLatLng;
    const rdvsDuJour = rdvsDuJourByDate[s.date] ?? [];
    let precedent: { endMin: number; lat: number | null; lng: number | null } | null = null;
    let suivant: { startMin: number; lat: number | null; lng: number | null } | null = null;
    for (const r of rdvsDuJour) {
      if (r.endMin <= startMin) precedent = r;
      if (r.startMin >= endMin && !suivant) suivant = r;
    }
    const avantLat = precedent?.lat ?? base?.lat ?? null;
    const avantLng = precedent?.lng ?? base?.lng ?? null;
    const avantFin = precedent?.endMin ?? 0;
    if (avantLat != null && avantLng != null) {
      const distKm = distanceKm(avantLat, avantLng, domicileLatLng.lat, domicileLatLng.lng);
      const trajetMin = Math.ceil((distKm / VITESSE_TRAJET_KMH) * 60) + MARGE_TRAJET_MIN;
      if (startMin - avantFin < trajetMin) return false;
    }
    if (suivant && suivant.lat != null && suivant.lng != null) {
      const distKm = distanceKm(domicileLatLng.lat, domicileLatLng.lng, suivant.lat, suivant.lng);
      const trajetMin = Math.ceil((distKm / VITESSE_TRAJET_KMH) * 60) + MARGE_TRAJET_MIN;
      if (suivant.startMin - endMin < trajetMin) return false;
    }
    return true;
  }

  const chevauchementOk = pro?.cat_pro === 'garde' && pro?.garde_chevauchement_ok !== false;
  const estOccupe = (s: Slot) => {
    const d = new Date(`${s.date}T${s.heureDebut}`).getTime();
    const f = new Date(`${s.date}T${s.heureFin}`).getTime();
    return occupes.some(o => d < o.fin && f > o.debut);
  };
  // Garde : animaux de la demande (au moins 1).
  const nbAnimauxGarde = Math.max(1, animauxGarde.length);
  // Prestations qui se chevauchent : plus de place si les animaux déjà pris +
  // ceux de la demande dépassent les places du créneau (1 place = pas de
  // limite, comme avant). Miroir appli : rdv_booking_page._capaciteA.
  const placesManquantes = (s: Slot) => {
    const cap = s.capacite ?? 1;
    if (!chevauchementOk || cap <= 1) return false;
    const d = new Date(`${s.date}T${s.heureDebut}`).getTime();
    const f = new Date(`${s.date}T${s.heureFin}`).getTime();
    const pris = occupGarde.reduce((t, o) => (d < o.fin && f > o.debut ? t + o.nb : t), 0);
    return pris + nbAnimauxGarde > cap;
  };

  // Plusieurs animaux sur le même RDV : durée de chaque animal selon son
  // motif, créneau de la somme des durées (miroir appli _selectedDuration).
  const multiAnimaux = !!pro && !!user && !isTaxi && ['veterinaire', 'sante', 'toilettage', 'education'].includes(pro.cat_pro);
  // Toiletteur : les prestations de son catalogue (durée réglée dans « Mes
  // prestations »), comme l'appli ; motifs génériques s'il n'en a pas.
  const motifsToilettage = pro?.cat_pro === 'toilettage'
    ? prestations.map(p => ({ key: p.id, label: p.nom, icon: '', duree: Number(p.duree_minutes) || 60 })) : [];
  const motifsCat = motifsToilettage.length ? motifsToilettage : (MOTIFS_BY_CAT[pro?.cat_pro ?? ''] ?? DEFAULT_MOTIFS);
  const dureeMotifCle = (k: string) => motifsToilettage.length
    ? (motifsToilettage.find(m => m.key === k)?.duree ?? 60)
    : Number(dureesMotifsPro[k]) || (motifsCat.find(m => m.key === k)?.duree ?? 30);
  const optionsAutres = motifsCat.filter(m => m.key !== 'autre').map(m => ({ key: m.key, label: m.label, duree: dureeMotifCle(m.key) }));
  const animauxEnPlus = multiAnimaux && selectedAnimalId ? autresAnimaux.filter(id => id !== selectedAnimalId) : [];
  const optionAutre = (id: number | string) =>
    optionsAutres.find(o => o.key === (motifsAutres[String(id)] ?? motifKey)) ?? optionsAutres[0];
  const dureeEnPlus = animauxEnPlus.reduce<number>((s, id) => s + (optionAutre(id)?.duree ?? 30), 0);
  // Toiletteur : carte en cours qui couvre la prestation choisie (séance
  // décomptée), sinon cartes de séances proposées.
  const aujourdhuiIso = new Date().toISOString().slice(0, 10);
  const carteEnCoursToil = pro?.cat_pro === 'toilettage' && motifKey
    ? mesCartesToil.find(c => (Number(c.nb_seances_total) - Number(c.nb_seances_utilisees)) > 0
      && (!c.prestation_toilettage_id || c.prestation_toilettage_id === motifKey)
      && (!c.valide_jusqu_au || c.valide_jusqu_au >= aujourdhuiIso)) ?? null
    : null;
  const offresCartesToil = pro?.cat_pro === 'toilettage' && motifKey && !carteEnCoursToil
    ? forfaitsToil.filter(f => !f.prestation_id || f.prestation_id === motifKey) : [];

  // Autres métiers, plusieurs animaux : créneaux de la durée totale dans les
  // plages du pro (fusionnées), sans chevaucher un RDV existant.
  function slotsDureeTotale(duree: number): Record<string, Slot[]> {
    const toMin = (h: string) => { const [a, b] = h.split(':').map(Number); return a * 60 + b; };
    const hm = (m: number) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}:00`;
    const parDate: Record<string, { s: number; e: number; origine: string | null }[]> = {};
    for (const sl of slots) {
      if (domicilePossible(pro?.cat_pro) && domicile && !sl.domicileOk) continue;
      (parDate[sl.date] ??= []).push({ s: toMin(sl.heureDebut), e: toMin(sl.heureFin), origine: sl.trajetOrigine ?? null });
    }
    const out: Record<string, Slot[]> = {};
    for (const [date, fen] of Object.entries(parDate)) {
      fen.sort((a, b) => a.s - b.s);
      const fusion: { s: number; e: number; origine: string | null }[] = [];
      for (const w of fen) {
        const last = fusion[fusion.length - 1];
        if (last && w.s <= last.e) last.e = Math.max(last.e, w.e); else fusion.push({ ...w });
      }
      const [y, mo, d] = date.split('-').map(Number);
      for (const w of fusion) {
        for (let t = w.s; t + duree <= w.e; t += 15) {
          const debut = new Date(y, mo - 1, d, 0, t).getTime();
          if (debut < earliestBookable.getTime()) continue;
          const fin = debut + duree * 60000;
          if (occupes.some(o => debut < o.fin && fin > o.debut)) continue;
          const s: Slot = { date, heureDebut: hm(t), heureFin: hm(t + duree), domicileOk: true, trajetOrigine: w.origine };
          if (domicilePossible(pro?.cat_pro) && domicile && !trajetOk(s)) continue;
          (out[date] ??= []).push(s);
        }
      }
    }
    return out;
  }

  // Vétérinaire : créneaux par praticien (durée du motif) + salle libre du
  // type du motif ; « peu importe » = premier praticien libre. Miroir appli
  // (rdv_booking_page.dart _slotsClinique), contrôle final en base.
  function slotsVeto(): Record<string, Slot[]> {
    const motifDuree = (MOTIFS_BY_CAT.veterinaire ?? []).find(m => m.key === motifKey)?.duree ?? 30;
    const duree = (Number(dureesMotifsPro[motifKey]) || motifDuree) + dureeEnPlus;
    const typeSalle = sallesParMotif[cleMotif(motifKey)] ?? 'consultation';
    const sallesType = new Set(salles.filter(x => x.type === typeSalle).map(x => x.id));
    if (salles.length > 0 && sallesType.size === 0) return {};
    const candidats = choixPraticien === '*' ? (praticiens.length ? praticiens : [{ id: null, nom: '' }])
      : praticiens.filter(p => (p.id ?? '') === choixPraticien);
    const res: Record<string, Map<number, string | null>> = {};
    const toMin = (h: string) => { const [a, b] = h.split(':').map(Number); return a * 60 + b; };
    for (const p of candidats) {
      const parDate: Record<string, { s: number; e: number }[]> = {};
      for (const sl of slots) {
        if ((sl.praticien ?? '') !== (p.id ?? '')) continue;
        (parDate[sl.date] ??= []).push({ s: toMin(sl.heureDebut), e: toMin(sl.heureFin) });
      }
      for (const [date, fen] of Object.entries(parDate)) {
        fen.sort((a, b) => a.s - b.s);
        const fusion: { s: number; e: number }[] = [];
        for (const w of fen) {
          const last = fusion[fusion.length - 1];
          if (last && w.s <= last.e) last.e = Math.max(last.e, w.e); else fusion.push({ ...w });
        }
        const [y, mo, d] = date.split('-').map(Number);
        for (const w of fusion) {
          for (let t = w.s; t + duree <= w.e; t += 15) {
            const debut = new Date(y, mo - 1, d, 0, t).getTime();
            if (debut < earliestBookable.getTime()) continue;
            const fin = debut + duree * 60000;
            const chev = occupes.filter(o => debut < o.fin && fin > o.debut);
            if (chev.some(o => (o.praticien ?? '') === (p.id ?? ''))) continue;
            if (sallesType.size > 0 && chev.filter(o => o.salle && sallesType.has(o.salle)).length >= sallesType.size) continue;
            const m = (res[date] ??= new Map());
            if (!m.has(t)) m.set(t, p.id);
          }
        }
      }
    }
    const hm = (m: number) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}:00`;
    const out: Record<string, Slot[]> = {};
    for (const [date, m] of Object.entries(res)) {
      out[date] = [...m.keys()].sort((a, b) => a - b)
        .map(t => ({ date, heureDebut: hm(t), heureFin: hm(t + duree), praticien: m.get(t) ?? null }));
    }
    return out;
  }

  const slotsByDate = pro?.cat_pro === 'veterinaire' ? slotsVeto()
    : dureeEnPlus > 0 || (motifsToilettage.length > 0 && !!motifKey) ? slotsDureeTotale(dureeMotifCle(motifKey) + dureeEnPlus)
    : slots.reduce<Record<string, Slot[]>>((acc, s) => {
    if (pro?.cat_pro === 'garde' && !slotForPrestation(s)) return acc;
    if (!chevauchementOk && estOccupe(s)) return acc;
    if (pro?.cat_pro === 'garde' && placesManquantes(s)) return acc;
    if (domicilePossible(pro?.cat_pro) && domicile && (!s.domicileOk || !trajetOk(s))) return acc;
    const [dy, dmo, dd] = s.date.split('-').map(Number);
    const [sh, sm] = s.heureDebut.split(':').map(Number);
    if (new Date(dy, dmo - 1, dd, sh || 0, sm || 0) < earliestBookable) return acc;
    if (!acc[s.date]) acc[s.date] = [];
    acc[s.date].push(s);
    return acc;
  }, {});
  const availableDates = Object.keys(slotsByDate).sort();

  // ── Garde : capacité / garde-journée ──────────────────────────────────────
  const isGardeJournee = pro?.cat_pro === 'garde' && motifKey === 'garde_journee';
  function dayCapacity(date: string): number {
    let cap = 1;
    for (const s of slots) if (s.date === date && slotForJournee(s) && (s.capacite ?? 1) > cap) cap = s.capacite ?? 1;
    return cap;
  }
  const gardeJourDays: { date: string; ok: boolean }[] = (() => {
    if (!gardeDebut || !gardeFin) return [];
    const out: { date: string; ok: boolean }[] = [];
    const d = new Date(`${gardeDebut}T00:00:00`);
    const end = new Date(`${gardeFin}T00:00:00`);
    while (d <= end) {
      const key = toDateStr(d);
      const hasSlot = slots.some(s => s.date === key && slotForJournee(s));
      // Places comptées en animaux : ceux déjà gardés + ceux de la demande.
      out.push({ date: key, ok: hasSlot && (gardeJourCounts[key] ?? 0) + nbAnimauxGarde <= dayCapacity(key) });
      d.setDate(d.getDate() + 1);
    }
    return out;
  })();
  const gardeJourOkDays = gardeJourDays.filter(x => x.ok);

  const requiresBilanFirst = pro?.cat_pro === 'education' && pro.education_bilan_requis !== false && isFirstTimeEducationClient;

  // Tarifs éducateur : catalogue « Prestations & tarifs » (cours dont le
  // prix est affiché) + options tarifaires.
  const educationTarifs: { label: string; prix: string }[] =
    pro?.cat_pro === 'education' && pro.tarifs_education_visibles
      ? lignesTarifsPublics(prestationsEdu.filter(p => p.affiche_public), pro.tarifs_education, pro.tarifs_education_extra)
      : [];
  const GARDE_TARIF_LABELS: Record<string, string> = {
    promenade_30min: 'Promenade (30 min)',
    promenade_1h: 'Promenade (1h)',
    promenade_2h: 'Promenade (2h)',
    visite: 'Visite à domicile',
    garde_journee: 'Garde à domicile (journée)',
    animal_supplementaire: 'Animal supplémentaire (par passage)',
    autre: 'Autre prestation',
  };
  // Pet-sitter : tarifs masqués dans « Tarifs & forfaits » → « sur demande »
  // (le prix reste affiché à la réservation).
  const gardeTarifsMasques = pro?.cat_pro === 'garde' && pro.tarifs_garde_visibles === false;
  const gardeTarifs: { label: string; prix: string }[] =
    pro?.cat_pro === 'garde' && !gardeTarifsMasques
      ? [
          ...Object.entries(GARDE_TARIF_LABELS)
            .filter(([k]) => (pro.tarifs_garde?.[k] ?? 0) > 0)
            .map(([k, label]) => ({ label, prix: `${pro.tarifs_garde![k]} €` })),
          ...(reglagesEssai(pro.tarifs_garde).actif
            ? [{ label: "Visite d'essai (nouveau client)", prix: reglagesEssai(pro.tarifs_garde).prix > 0 ? `${reglagesEssai(pro.tarifs_garde).prix} €` : '—' }]
            : []),
          ...(pro.tarifs_garde_extra ?? [])
            .filter(e => e.label?.trim())
            .map(e => ({
              label: e.description?.trim() ? `${e.label.trim()} — ${e.description.trim()}` : e.label.trim(),
              prix: (e.prix ?? 0) > 0 ? `${e.prix} €` : '—',
            })),
          ...forfaitsGarde.map(f => ({
            label: `Forfait ${f.nom} (${f.nb_visites} ${uniteForfaitGarde(f.type_prestation)})`,
            prix: `${Number(f.prix).toFixed(0)} €`,
          })),
        ]
      : [];

  const SANTE_TARIF_LABELS: Record<string, string> = {
    consultation: 'Consultation',
    seance: 'Séance de suivi',
    deplacement: 'Supplément déplacement',
    autre: 'Autre prestation',
  };
  const santeTarifs: { label: string; prix: string }[] =
    pro?.cat_pro === 'sante' && pro.tarifs_sante_visibles
      ? [
          ...Object.entries(SANTE_TARIF_LABELS)
            .filter(([k]) => (pro.tarifs_sante?.[k] ?? 0) > 0)
            .map(([k, label]) => ({ label, prix: `${pro.tarifs_sante![k]} €` })),
          ...(pro.tarifs_sante_extra ?? [])
            .filter(e => e.label?.trim())
            .map(e => ({
              label: e.description?.trim() ? `${e.label.trim()} — ${e.description.trim()}` : e.label.trim(),
              prix: (e.prix ?? 0) > 0 ? `${e.prix} €` : '—',
            })),
        ]
      : [];

  // Vétérinaire : même carte « Tarifs » (miroir appli).
  if (pro?.cat_pro === 'veterinaire' && pro.tarifs_veto_visibles) {
    for (const g of TARIFS_VETO_GROUPES) {
      for (const t of g.items) {
        const v = pro.tarifs_veto?.[t.key] ?? 0;
        if (v > 0) santeTarifs.push({ label: libelleTarifVeto(g.groupe, t.label), prix: `${v} €` });
      }
    }
    for (const e of pro.tarifs_veto_extra ?? []) {
      if (!e.label?.trim()) continue;
      santeTarifs.push({
        label: e.description?.trim() ? `${e.label.trim()} — ${e.description.trim()}` : e.label.trim(),
        prix: (e.prix ?? 0) > 0 ? `${e.prix} €` : '—',
      });
    }
  }

  // Pet-sitter : essai proposé (ou seul possible) pour un nouveau client ;
  // essai en attente du résultat (obligatoire) ou non concluant : rien à réserver.
  const essaiReg = reglagesEssai(pro?.tarifs_garde as Record<string, unknown> | undefined);
  const essaiGarde = pro?.cat_pro === 'garde' && essaiReg.actif;
  const essaiBloque = pro?.cat_pro === 'garde' && (essaiClient.etat === 'non_concluant'
    || (essaiReg.actif && essaiReg.obligatoire && essaiClient.etat === 'en_attente'));
  const motifEssai = { key: 'essai', label: MOTIF_ESSAI, icon: '🤝', duree: essaiReg.duree };
  const motifs = requiresBilanFirst
    ? (MOTIFS_BY_CAT.education ?? []).filter(m => m.key === 'evaluation')
    : essaiBloque ? []
    : essaiGarde && essaiClient.etat === 'nouveau'
      ? (essaiReg.obligatoire ? [motifEssai] : [motifEssai, ...(MOTIFS_BY_CAT.garde ?? [])])
    : motifsCat;
  const catColor = CAT_COLORS[pro?.cat_pro ?? ''] ?? '#0C5C6C';
  const selectedEspece = animaux.find(a => a.id === selectedAnimalId)?.espece;
  const motifLabelFor = (key: string, fallback: string) =>
    pro?.cat_pro === 'garde' ? gardeMotifLabel(key, selectedEspece) : fallback;

  const premiereRequise = ['veterinaire', 'sante', 'pension', 'garde'].includes(pro?.cat_pro ?? '');
  // Pet-sitting (promenade / visite) : adresse de prise en charge de l'animal.
  const gardeAvecAdresse = pro?.cat_pro === 'garde' && !!motifKey && !isGardeJournee;
  const gardePromenade = motifKey.startsWith('promenade');
  // Le pet-sitter vient chez le client (visite, ou promenade avec récupération).
  const gardeChezClient = !gardePromenade || gardeRecupDomicile;
  const gardeLieuNote = [
    gardePromenade ? (gardeRecupDomicile ? "Récupération de l'animal à domicile." : 'Rendez-vous au lieu indiqué.') : '',
    gardeChezClient && accesLogement ? `Accès : ${accesLogementLabel(accesLogement)}.` : '',
  ].filter(Boolean).join(' ');
  const photoOk = pro?.cat_pro !== 'photographe'
    || (!!lieuPhoto && (lieuPhoto !== 'domicile' || !!adressePhoto.trim()) && (prestations.length === 0 || !!prestationPhotoId));
  const canConfirm = !!motifKey && photoOk &&
    (isGardeJournee ? gardeJourOkDays.length > 0 : !!selectedSlot) &&
    (!premiereRequise || premiereVisite !== null) &&
    (!gardeAvecAdresse || !!adresseDomicile.trim()) &&
    (!gardeAvecAdresse || !gardeChezClient || !!accesLogement) &&
    (!isTaxi || (!!adresseDepart.trim() && !!adresseArrivee.trim() && animauxTaxiIds.length > 0));

  if (loading) return (
    <div className="min-h-screen bg-[#F8F8F8] flex items-center justify-center">
      <div className="w-8 h-8 border-4 border-[#0C5C6C] border-t-transparent rounded-full animate-spin" />
    </div>
  );
  if (!pro) return (
    <div className="min-h-screen bg-[#F8F8F8] flex flex-col items-center justify-center gap-3">
      <span className="text-5xl">🔍</span>
      <p className="text-gray-500" style={{ fontFamily: 'Galey, sans-serif' }}>Profil introuvable</p>
      <Link href="/services/carte" className="text-[#0C5C6C] text-sm underline">← Retour aux services</Link>
    </div>
  );

  // Un profil pro non activé n'est visible que par son propriétaire (pour
  // qu'il puisse voir son brouillon) — pas dans les listings (déjà filtré
  // ailleurs) ni via un lien direct vers cette page.
  const isOwner = user?.uid === pro.uid;
  if (!['actif', 'validated'].includes(pro.statut_pro || '') && !isOwner && !estAdmin) {
    return (
      <div className="min-h-screen bg-[#F8F8F8] flex flex-col items-center justify-center gap-3 px-4 text-center">
        <span className="text-5xl">⏳</span>
        <p className="text-gray-700 font-semibold" style={{ fontFamily: 'Galey, sans-serif' }}>
          Ce profil est en cours de validation
        </p>
        <p className="text-gray-500 text-sm max-w-sm" style={{ fontFamily: 'Galey, sans-serif' }}>
          Il sera visible dès que notre équipe l&apos;aura approuvé.
        </p>
        <Link href="/services/carte" className="text-[#0C5C6C] text-sm underline">← Retour aux services</Link>
      </div>
    );
  }

  const fullAddress = [pro.adresse, pro.code_postal, pro.ville].filter(Boolean).join(' ');

  return (
    <div className="min-h-screen bg-[#F8F8F8]">

      {/* ── Bannière + avatar ── */}
      <div className="relative">
        <div className="h-64 sm:h-80 lg:h-96 w-full overflow-hidden" style={{
          background: `linear-gradient(135deg, ${catColor}cc, #1E2025)`,
        }}>
          {(pro.banner || pro.photo) && (
            <img src={pro.banner || pro.photo} alt="" className="w-full h-full object-cover"
              style={{ filter: 'brightness(0.65)' }} />
          )}
        </div>
        <Link href="/services/carte"
          className="absolute top-4 left-4 w-9 h-9 rounded-full bg-black/30 flex items-center justify-center text-white text-lg hover:bg-black/50 transition-colors">
          ←
        </Link>
        <div className="absolute left-4" style={{ bottom: '-40px' }}>
          <div className="w-20 h-20 rounded-full border-white bg-white shadow-lg overflow-hidden flex items-center justify-center"
            style={{ borderWidth: 3, borderStyle: 'solid' }}>
            {pro.photo
              ? <img src={pro.photo} alt={pro.name} className="w-full h-full object-cover" />
              : <span className="text-3xl">💼</span>
            }
          </div>
        </div>
        <div className="absolute right-4" style={{ bottom: '-16px' }}>
          <span className={`text-xs font-bold px-3 py-1.5 rounded-full ${
            pro.accept_new_clients ? 'bg-green-100 text-green-700' : 'bg-orange-100 text-orange-700'
          }`} style={{ fontFamily: 'Galey, sans-serif' }}>
            {pro.accept_new_clients ? '✓ Disponible' : 'Complet'}
          </span>
        </div>
      </div>

      {/* ── Info + CTA ── */}
      <div className="bg-white pt-14 pb-5 px-4 border-b border-gray-100">
        <div className="flex items-center gap-2">
          <h1 className="text-xl font-bold text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>
            {pro.name || 'Professionnel'}
          </h1>
          <VerificationBadge level={getBadgeLevel({ statutPro: pro.statut_pro, siret: pro.siret, isPremium: pro.is_premium })} size="md" />
        </div>
        {pro.profession && (
          <p className="text-sm font-semibold mt-0.5" style={{ color: catColor, fontFamily: 'Galey, sans-serif' }}>
            {pro.profession}
          </p>
        )}

        {/* Adresse */}
        {(fullAddress || pro.rayon > 0) && (
          <p className="text-sm text-gray-500 mt-1.5 flex items-center gap-1" style={{ fontFamily: 'Galey, sans-serif' }}>
            <span>📍</span>
            <span>{fullAddress || pro.ville}{pro.se_deplace === false ? ' · Au cabinet uniquement' : pro.rayon > 0 ? ` · Rayon ${pro.rayon} km` : ''}</span>
          </p>
        )}

        {/* Espèces */}
        {pro.especes.length > 0 && (
          <div className="flex flex-wrap gap-1.5 mt-3">
            {pro.especes.map(e => (
              <span key={e} className="text-xs font-semibold px-2.5 py-1 rounded-full"
                style={{ backgroundColor: `${catColor}18`, color: catColor, fontFamily: 'Galey, sans-serif' }}>
                {e}
              </span>
            ))}
          </div>
        )}

        {/* Contact & réseaux */}
        {(pro.phone || pro.site_web || pro.instagram || pro.facebook) && (
          <div className="flex gap-2 mt-3 flex-wrap">
            {pro.phone && (
              <a href={`tel:${pro.phone.replace(/[^0-9+]/g, '')}`}
                className="text-xs border border-[#6E9E57]/40 rounded-full px-3 py-1 text-[#5A8A45] hover:bg-[#6E9E57]/10"
                style={{ fontFamily: 'Galey, sans-serif' }}>
                📞 Appeler
              </a>
            )}
            {pro.phone && (
              <a href={`https://wa.me/${waPhone(pro.phone)}`} target="_blank" rel="noopener noreferrer"
                className="text-xs border border-[#25D366]/40 rounded-full px-3 py-1 text-[#1a9e4b] hover:bg-[#25D366]/10"
                style={{ fontFamily: 'Galey, sans-serif' }}>
                💬 WhatsApp
              </a>
            )}
            {pro.site_web && (
              <a href={pro.site_web.startsWith('http') ? pro.site_web : `https://${pro.site_web}`}
                target="_blank" rel="noopener noreferrer"
                className="text-xs border border-gray-200 rounded-full px-3 py-1 text-gray-600 hover:bg-gray-50"
                style={{ fontFamily: 'Galey, sans-serif' }}>
                🌐 Site web
              </a>
            )}
            {pro.instagram && (
              <a href={`https://instagram.com/${pro.instagram.replace('@', '')}`}
                target="_blank" rel="noopener noreferrer"
                className="text-xs border border-gray-200 rounded-full px-3 py-1 text-gray-600 hover:bg-gray-50"
                style={{ fontFamily: 'Galey, sans-serif' }}>
                📸 Instagram
              </a>
            )}
            {pro.facebook && (
              <a href={pro.facebook.startsWith('http') ? pro.facebook : `https://${pro.facebook}`}
                target="_blank" rel="noopener noreferrer"
                className="text-xs border border-gray-200 rounded-full px-3 py-1 text-gray-600 hover:bg-gray-50"
                style={{ fontFamily: 'Galey, sans-serif' }}>
                👤 Facebook
              </a>
            )}
          </div>
        )}

        {/* Boutons CTA — dans le profil, pas en bas */}
        <div className="flex gap-3 mt-4">
          <button type="button" onClick={() => setShowContact(true)}
            className="flex-1 flex items-center justify-center gap-2 border border-gray-200 rounded-2xl py-3 text-sm font-semibold text-[#1E2025] hover:bg-gray-50 transition-colors"
            style={{ fontFamily: 'Galey, sans-serif' }}>
            Contacter
          </button>
          <button
            onClick={() => { if (pro.cat_pro === 'education' || (pro.cat_pro === 'pension' && pro.profileTableId)) { if (!user) { if (pro.cat_pro === 'pension') { setSejourInvite('invite'); return; } router.push('/connexion'); return; } if (pro.cat_pro === 'pension') setShowSejour(true); else setShowEducationReservation(true); } else { openRdv(); } }}
            disabled={!pro.accept_new_clients}
            className="flex-1 flex items-center justify-center gap-2 rounded-2xl py-3 text-sm font-semibold text-white transition-colors disabled:opacity-50"
            style={{ backgroundColor: catColor, fontFamily: 'Galey, sans-serif' }}>
            📅 {!pro.accept_new_clients ? 'Complet' : pro.cat_pro === 'education' ? 'Réserver un cours' : (pro.cat_pro === 'pension' || pro.cat_pro === 'garde') ? 'Réserver' : 'Prendre RDV'}
          </button>
        </div>
        {showContact && (
          <ContactModal nom={pro.name} uid={pro.uid} profileId={pro.profileTableId ?? profileTableId ?? null}
            tel={pro.phone} email={pro.email} onClose={() => setShowContact(false)} />
        )}
      </div>

      {/* ── Onglets ── */}
      <div className="bg-white border-b border-gray-100 px-4">
        <div className="flex max-w-2xl mx-auto">
          {(['presentation', 'horaires'] as const).map(t => (
            <button key={t} onClick={() => setTab(t)}
              className={`flex-1 py-3 text-sm font-semibold border-b-2 transition-colors ${
                tab === t ? 'border-[#0C5C6C] text-[#0C5C6C]' : 'border-transparent text-gray-400'
              }`}
              style={{ fontFamily: 'Galey, sans-serif' }}>
              {t === 'presentation' ? 'Présentation' : 'Horaires'}
            </button>
          ))}
        </div>
      </div>

      {/* ── Contenu onglets ── */}
      <div className="max-w-2xl mx-auto px-4 py-4 space-y-4 pb-10">
        {tab === 'presentation' && (
          <>
            <div className="bg-white rounded-2xl p-4 shadow-sm">
              <p className="font-bold text-[#1E2025] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>À propos</p>
              <p className="text-sm text-gray-600 leading-relaxed" style={{ fontFamily: 'Galey, sans-serif' }}>
                {pro.description || 'Aucune description disponible.'}
              </p>
            </div>
            {pro.cat_pro === 'photographe' && (pro.portfolio ?? []).length > 0 && (
              <div className="bg-white rounded-2xl p-4 shadow-sm" id="portfolio">
                <p className="font-bold text-[#1E2025] mb-3" style={{ fontFamily: 'Galey, sans-serif' }}>Portfolio</p>
                <PortfolioPub photos={pro.portfolio ?? []} />
                <div className="flex flex-wrap gap-3 mt-3 text-sm font-semibold" style={{ fontFamily: 'Galey, sans-serif' }}>
                  {prestations.length > 0 && <a href="#prestations" className="text-[#0C5C6C]">Voir les prestations</a>}
                  <button type="button" onClick={() => setShowContact(true)} className="text-[#0C5C6C]">Demander un devis</button>
                </div>
              </div>
            )}
            {pro.cat_pro !== 'photographe' && pro.photos_galerie && pro.photos_galerie.length > 0 && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-3" style={{ fontFamily: 'Galey, sans-serif' }}>Galerie</p>
                <GaleriePub photos={pro.photos_galerie} />
              </div>
            )}
            {prestations.length > 0 && (
              <div className="bg-white rounded-2xl p-4 shadow-sm scroll-mt-20" id="prestations">
                <p className="font-bold text-[#1E2025] mb-3" style={{ fontFamily: 'Galey, sans-serif' }}>Prestations</p>
                <div className="space-y-3">
                  {prestations.map(p => (
                    <div key={p.id} className="flex items-start justify-between gap-3">
                      <div className="min-w-0">
                        <p className="text-sm font-semibold text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>{p.nom}</p>
                        {p.description && <p className="text-xs text-gray-500">{p.description}</p>}
                        <p className="text-xs text-gray-400">{p.duree_minutes ?? 0} min</p>
                      </div>
                      <p className="text-sm font-bold whitespace-nowrap" style={{ color: CAT_COLORS[pro.cat_pro] ?? '#0C5C6C', fontFamily: 'Galey, sans-serif' }}>
                        {prestationPrixLabel(p, pro.cat_pro)}
                      </p>
                    </div>
                  ))}
                </div>
              </div>
            )}
            {pro.cat_pro === 'taxi_animalier' && pro.tarifs_taxi && Object.keys(pro.tarifs_taxi).length > 0 && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>Tarifs de course</p>
                <p className="text-sm text-gray-600 leading-relaxed" style={{ fontFamily: 'Galey, sans-serif' }}>
                  {(pro.tarifs_taxi.prise_en_charge ?? 0).toFixed(2)} € de prise en charge + {(pro.tarifs_taxi.prix_km ?? 0).toFixed(2)} €/km
                  {(pro.tarifs_taxi.minimum ?? 0) > 0 ? ` (minimum ${(pro.tarifs_taxi.minimum ?? 0).toFixed(2)} €)` : ''}
                </p>
              </div>
            )}
            {pro.cat_pro === 'pension' && pro.tarifs_pension?.afficher_public && (pro.tarifs_pension.especes ?? []).length > 0 && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>Tarifs — prix par nuit</p>
                <div className="space-y-1.5">
                  {[...PENSION_ESPECES, PENSION_ESPECE_FERME_LEGACY].map(sp => {
                    const t = (pro.tarifs_pension!.especes ?? []).find(e => e.espece === sp.key);
                    // Équidés : box / pré.
                    if (t && pensionTarifEquin(sp.key) && ((t.prix_box ?? 0) > 0 || (t.prix_pre ?? 0) > 0)) {
                      return (
                        <div key={sp.key} className="flex items-center gap-2 text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>
                          <span className="flex-1 text-[#1E2025] font-medium">{sp.label}</span>
                          <span className="font-bold text-[#0C5C6C]">
                            {[(t.prix_box ?? 0) > 0 ? `Box ${t.prix_box!.toFixed(0)} €` : '', (t.prix_pre ?? 0) > 0 ? `Pré ${t.prix_pre!.toFixed(0)} €` : ''].filter(Boolean).join(' · ')}
                          </span>
                        </div>
                      );
                    }
                    if (!t || !(t.prix_seul > 0)) return null;
                    const partage = t.prix_partage;
                    return (
                      <div key={sp.key} className="flex items-center gap-2 text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>
                        <span className="flex-1 text-[#1E2025] font-medium">{sp.label}</span>
                        <span className="font-bold text-[#0C5C6C]">
                          {t.prix_seul.toFixed(0)} €
                          {partage != null && partage > 0 && partage !== t.prix_seul ? ` · ${partage.toFixed(0)} € partagé` : ''}
                        </span>
                      </div>
                    );
                  })}
                </div>
              </div>
            )}
            {gardeTarifsMasques && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-1" style={{ fontFamily: 'Galey, sans-serif' }}>Tarifs</p>
                <p className="text-sm text-gray-600" style={{ fontFamily: 'Galey, sans-serif' }}>Tarifs sur demande. Le prix vous est indiqué au moment de réserver.</p>
              </div>
            )}
            {pro.cat_pro === 'garde' && gardeTarifs.length > 0 && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>Tarifs</p>
                <div className="space-y-1.5">
                  {gardeTarifs.map((t, i) => (
                    <div key={i} className="flex items-start justify-between gap-3 text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>
                      <span className="text-[#1E2025] font-medium">{t.label}</span>
                      <span className="text-[#0C5C6C] font-bold whitespace-nowrap">{t.prix}</span>
                    </div>
                  ))}
                </div>
              </div>
            )}
            {pro.cat_pro === 'sante' && santeTarifs.length > 0 && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>Tarifs</p>
                <div className="space-y-1.5">
                  {santeTarifs.map((t, i) => (
                    <div key={i} className="flex items-start justify-between gap-3 text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>
                      <span className="text-[#1E2025] font-medium">{t.label}</span>
                      <span className="text-[#0C5C6C] font-bold whitespace-nowrap">{t.prix}</span>
                    </div>
                  ))}
                </div>
              </div>
            )}
            {(educationTarifs.length > 0 || forfaitsPublics.length > 0) && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>Tarifs</p>
                <div className="space-y-1.5">
                  {educationTarifs.map((t, i) => (
                    <div key={i} className="flex items-start justify-between gap-3 text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>
                      <span className="text-[#1E2025] font-medium">{t.label}</span>
                      <span className="text-[#7B5EA7] font-bold whitespace-nowrap">{t.prix}</span>
                    </div>
                  ))}
                </div>
                {forfaitsPublics.length > 0 && (
                  <>
                    <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mt-3 mb-1.5" style={{ fontFamily: 'Galey, sans-serif' }}>Forfaits</p>
                    <div className="space-y-1.5">
                      {forfaitsPublics.map(f => (
                        <div key={f.id} className="flex items-center justify-between gap-3 text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>
                          <span className="text-[#1E2025] font-medium">{f.nom} · {f.nb_seances} séances</span>
                          <span className="text-[#7B5EA7] font-bold whitespace-nowrap">{f.prix} €</span>
                        </div>
                      ))}
                    </div>
                  </>
                )}
              </div>
            )}
            {pro.cat_pro === 'education' && (pro.education_bilan_description ?? '').trim() && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>Le bilan préalable</p>
                <p className="text-sm text-gray-600 leading-relaxed whitespace-pre-line" style={{ fontFamily: 'Galey, sans-serif' }}>{pro.education_bilan_description}</p>
              </div>
            )}
            {pro.tarifs && !['education', 'veterinaire', 'sante', 'garde', 'toilettage', 'pension'].includes(pro.cat_pro) && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>Tarifs</p>
                <p className="text-sm text-gray-600 leading-relaxed" style={{ fontFamily: 'Galey, sans-serif' }}>{pro.tarifs}</p>
              </div>
            )}
            {libelleMoyens(pro.moyens_paiement) && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>Moyens de paiement</p>
                <p className="text-sm text-gray-600" style={{ fontFamily: 'Galey, sans-serif' }}>{libelleMoyens(pro.moyens_paiement)}</p>
              </div>
            )}
            {pro.cat_pro === 'education' && coursCollectifs.length > 0 && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-3" style={{ fontFamily: 'Galey, sans-serif' }}>Cours collectifs disponibles</p>
                <div className="space-y-2">
                  {coursCollectifs.map(c => {
                    const inscrits = participantsCount[c.id] ?? 0;
                    const complet = inscrits >= c.capacite_max;
                    const moi = myParticipation[c.id];
                    return (
                      <div key={c.id} className="flex items-center gap-3 rounded-xl border border-[#7B5EA7]/25 bg-[#7B5EA7]/5 p-3">
                        <div className="flex-1 min-w-0">
                          <p className="text-sm font-bold text-[#1E2025] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>
                            {c.serie_id && '🔁 '}{c.titre}
                          </p>
                          <p className="text-xs text-gray-500">
                            {new Date(c.date_heure).toLocaleString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', hour: '2-digit', minute: '2-digit' })}
                          </p>
                          <p className={`text-xs font-semibold ${
                            moi?.statut === 'inscrit' ? 'text-[#6E9E57]' : (complet || moi?.statut === 'en_attente' || moi?.statut === 'demande') ? 'text-orange-600' : 'text-gray-400 font-normal'
                          }`}>
                            {moi?.statut === 'inscrit' ? 'Vous êtes inscrit·e ✓'
                              : moi?.statut === 'demande' ? 'En attente de confirmation du pro'
                              : moi?.statut === 'en_attente' ? 'Vous êtes en liste d\'attente'
                              : complet ? `Complet — ${inscrits} / ${c.capacite_max} places`
                              : `${inscrits} / ${c.capacite_max} places`}
                          </p>
                          {!!prixCoursCollectif(c) && (
                            <p className="text-xs font-bold" style={{ color: '#7B5EA7' }}>
                              {prixCoursCollectif(c)} € par participant
                            </p>
                          )}
                        </div>
                        {moi ? (
                          <button onClick={() => seDesinscrire(c)} disabled={inscrivant}
                            className="px-3.5 py-2 rounded-full text-xs font-semibold text-red-500 border border-red-200 disabled:opacity-50 flex-shrink-0">
                            Se désinscrire
                          </button>
                        ) : (
                          <button onClick={() => openInscription(c)}
                            className="px-3.5 py-2 rounded-full text-xs font-semibold text-white flex-shrink-0"
                            style={{ background: complet ? '#EA580C' : '#7B5EA7' }}>
                            {complet ? "File d'attente" : "S'inscrire"}
                          </button>
                        )}
                      </div>
                    );
                  })}
                </div>
              </div>
            )}
            {pro.certifications.length > 0 && (
              <div className="bg-white rounded-2xl p-4 shadow-sm">
                <p className="font-bold text-[#1E2025] mb-3" style={{ fontFamily: 'Galey, sans-serif' }}>Certifications</p>
                <div className="space-y-2">
                  {pro.certifications.map((c, i) => (
                    <div key={i} className="flex items-start gap-2">
                      <span style={{ color: catColor }}>✓</span>
                      <div>
                        <p className="text-sm font-semibold text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>{c.nom}</p>
                        {c.numero && <p className="text-xs text-gray-400">N° {c.numero}</p>}
                      </div>
                    </div>
                  ))}
                </div>
              </div>
            )}
            {['taxi_animalier', 'education', 'sante', 'garde', 'pension', 'toilettage', 'photographe', 'marechal_ferrant', 'veterinaire'].includes(pro.cat_pro) && (
              <AvisPro proUid={pro.uid} proProfileId={pro.profileTableId} clientUid={user?.uid ?? null} autoOpen={searchParams.get('avis') === '1'} />
            )}
          </>
        )}

        {inscriptionCours && (
          <div className="fixed inset-0 bg-black/50 z-50 flex items-center justify-center p-4" onClick={() => setInscriptionCours(null)}>
            <div className="bg-white rounded-2xl w-full max-w-sm p-6" onClick={e => e.stopPropagation()}>
              <h3 className="font-bold text-base mb-1" style={{ fontFamily: 'Galey, sans-serif', color: '#7B5EA7' }}>
                S&apos;inscrire — {inscriptionCours.titre}
              </h3>
              <p className="text-xs text-gray-500 mb-4">
                {new Date(inscriptionCours.date_heure).toLocaleString('fr-FR', { dateStyle: 'full', timeStyle: 'short' })}
              </p>
              <label className="text-xs font-semibold text-gray-500 uppercase tracking-wide block mb-1.5">Animal concerné</label>
              <select value={inscriptionAnimalId ?? ''} onChange={e => setInscriptionAnimalId(e.target.value ? Number(e.target.value) : null)}
                className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm mb-4">
                <option value="">Sélectionner un animal (optionnel)</option>
                {animaux.map(a => (
                  <option key={a.id} value={a.id}>{a.nom} ({a.espece})</option>
                ))}
              </select>
              {inscriptionCours.serie_id && (
                <label className="flex items-start gap-2 text-xs text-gray-600 mb-4">
                  <input type="checkbox" checked={inscriptionSerie} onChange={e => setInscriptionSerie(e.target.checked)} className="mt-0.5" />
                  <span>Ce cours est récurrent — s&apos;inscrire à toutes les prochaines séances plutôt qu&apos;à celle-ci seulement.</span>
                </label>
              )}
              <div className="flex gap-3">
                <button onClick={() => setInscriptionCours(null)}
                  className="flex-1 py-2.5 rounded-xl border border-gray-200 text-sm font-semibold text-gray-500">
                  Annuler
                </button>
                <button onClick={confirmInscription} disabled={inscrivant}
                  className="flex-1 py-2.5 rounded-xl text-sm font-semibold text-white disabled:opacity-50"
                  style={{ background: '#7B5EA7' }}>
                  {inscrivant ? '…' : 'Confirmer'}
                </button>
              </div>
            </div>
          </div>
        )}
        {tab === 'horaires' && (
          <div className="bg-white rounded-2xl p-4 shadow-sm">
            <p className="font-bold text-[#1E2025] mb-4" style={{ fontFamily: 'Galey, sans-serif' }}>Horaires d&apos;ouverture</p>
            {Object.keys(pro.horaires).length === 0 ? (
              <p className="text-sm text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>Non renseignés</p>
            ) : (
              <div className="space-y-2">
                {JOURS.map(j => (
                  <div key={j} className="flex items-center">
                    <span className="w-24 text-sm font-semibold text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>{j}</span>
                    <span className="text-sm" style={{ fontFamily: 'Galey, sans-serif', color: pro.horaires[j] ? '#444' : '#9CA3AF' }}>
                      {pro.horaires[j] || 'Fermé'}
                    </span>
                  </div>
                ))}
              </div>
            )}
          </div>
        )}
      </div>

      {/* ── Modal RDV ── */}
      {sejourInvite && pro.profileTableId && (
        <ReservationSejourInvite mode={sejourInvite} pensionProfileId={pro.profileTableId} pensionNom={pro.name} couleur={catColor}
          telephone={pro.phone || null} onClose={() => setSejourInvite(null)}
          suite={`/services/pro/${uid}?profileId=${encodeURIComponent(pro.profileTableId)}&sejour=reprise`} />
      )}
      {showSejour && pro.profileTableId && (
        <ReservationSejourModal pensionProfileId={pro.profileTableId} pensionNom={pro.name} couleur={catColor}
          onClose={() => setShowSejour(false)} onVisite={(ids, premiere) => { setShowSejour(false); openRdv(ids, premiere); }} />
      )}
      {showEducationReservation && (
        <EducationReservationModal
          proUid={pro.uid}
          proProfileId={pro.profileTableId ?? null}
          proName={pro.name}
          catColor={catColor}
          onClose={() => setShowEducationReservation(false)}
        />
      )}

      {showRdv && (
        <div className="fixed inset-0 bg-black/50 z-50 flex items-end sm:items-center justify-center"
          onClick={e => { if (e.target === e.currentTarget) setShowRdv(false); }}>
          <div className="bg-white w-full max-w-lg rounded-t-3xl sm:rounded-3xl max-h-[92vh] overflow-y-auto">

            <div className="flex justify-center pt-3 pb-1 sm:hidden">
              <div className="w-10 h-1 bg-gray-200 rounded-full" />
            </div>

            <div className="px-5 pt-4 pb-8">
              <div className="flex items-center justify-between mb-5">
                <h2 className="text-lg font-bold text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>
                  Prendre RDV — {pro.name}
                </h2>
                <button onClick={() => setShowRdv(false)} className="text-gray-400 hover:text-gray-600 text-xl w-8 h-8 flex items-center justify-center">✕</button>
              </div>

              {rdvSuccess ? (
                <div className="flex flex-col items-center gap-4 py-8 text-center">
                  <div className="w-16 h-16 rounded-full bg-green-100 flex items-center justify-center text-3xl">✅</div>
                  <p className="font-bold text-[#1E2025] text-lg" style={{ fontFamily: 'Galey, sans-serif' }}>
                    {rdvCount > 1 ? `${rdvCount} demandes envoyées !` : 'Demande envoyée !'}
                  </p>
                  <p className="text-sm text-gray-500" style={{ fontFamily: 'Galey, sans-serif' }}>
                    {pro.name} recevra {rdvCount > 1 ? 'vos demandes' : 'votre demande'} et vous confirmera {rdvCount > 1 ? 'les rendez-vous' : 'le rendez-vous'}.
                  </p>
                  {partageEchoue && (
                    <p className="text-sm text-amber-800 bg-amber-50 rounded-xl px-3 py-2" style={{ fontFamily: 'Galey, sans-serif' }}>
                      Le carnet de santé n’a pas pu être partagé avec le cabinet. Vous pourrez le partager depuis la fiche de l’animal.
                    </p>
                  )}
                  <button onClick={() => setShowRdv(false)}
                    className="mt-2 px-6 py-2.5 rounded-2xl text-white font-semibold text-sm"
                    style={{ backgroundColor: catColor, fontFamily: 'Galey, sans-serif' }}>
                    Fermer
                  </button>
                </div>
              ) : slotsLoading ? (
                <div className="flex justify-center py-12">
                  <div className="w-8 h-8 border-4 border-t-transparent rounded-full animate-spin"
                    style={{ borderColor: `${catColor} transparent transparent transparent` }} />
                </div>
              ) : pro.cat_pro === 'veterinaire' ? (() => {
                // Formulaire vétérinaire — briques communes components/rdv/RdvForm.tsx
                // (miroir appli : _buildVetForm, rdv_booking_page.dart).
                // Même vert-bleu que l'appli (catégorie « Santé » de l'annuaire).
                const catColor = CATEGORIES_ANNUAIRE.find(c => c.key === 'sante')?.color ?? '#2E7D5E';
                const dureeMotif = (k: string) => Number(dureesMotifsPro[k]) || (motifs.find(m => m.key === k)?.duree ?? 30);
                const fmtDuree = (min: number) => min < 60 ? `${min} min` : `${Math.floor(min / 60)}h${min % 60 ? String(min % 60).padStart(2, '0') : ''}`;
                const dureeSel = dureeMotif(motifKey || 'consultation') + dureeEnPlus;
                const dateSel = availableDates.includes(selectedDate) ? selectedDate : null;
                const slotsJour = dateSel ? [...(slotsByDate[dateSel] ?? [])].sort((a, b) => a.heureDebut.localeCompare(b.heureDebut)) : [];
                const heureSel = selectedSlot && selectedSlot.date === dateSel ? fmtTime(selectedSlot.heureDebut) : null;
                const choixVeto = praticiens.length > 1 && choixPraticienPermis;
                const praticienNom = selectedSlot && praticiens.length > 1
                  ? praticiens.find(p => (p.id ?? '') === (selectedSlot.praticien ?? ''))?.nom : undefined;
                const animalSel = animaux.find(a => a.id === selectedAnimalId);
                const dateLongue = (d: string) => new Date(d + 'T00:00:00').toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });
                let etape = 0;
                return (
                <div className="space-y-7">

                  <RdvSection etape={++etape} titre="Motif du rendez-vous" color={catColor}>
                    <RdvChoiceGrid color={catColor} selected={motifKey || null}
                      onSelect={k => { setMotifKey(k); setSelectedSlot(null); }}
                      options={motifs.map(m => ({
                        key: m.key, label: m.label,
                        icon: VET_MOTIF_UI[m.key]?.icon ?? 'more',
                        description: VET_MOTIF_UI[m.key]?.description,
                        badge: m.key === 'autre' ? undefined : fmtDuree(dureeMotif(m.key)),
                      }))} />
                    <p className="text-[12.5px] font-semibold mt-4 mb-2" style={{ fontFamily: 'Galey, sans-serif', color: '#6F767B' }}>
                      Est-ce votre première visite ? *
                    </p>
                    <RdvSegmented<boolean> color={catColor} selected={premiereVisite} onSelect={setPremiereVisite}
                      options={[{ value: true, label: 'Première visite' }, { value: false, label: 'Déjà patient·e' }]} />
                  </RdvSection>

                  {choixVeto && (
                    <RdvSection etape={++etape} titre="Vétérinaire" color={catColor}
                      sousTitre="Choisissez votre praticien, ou laissez-nous proposer le premier disponible.">
                      <RdvIntervenantList color={catColor} selected={choixPraticien}
                        onSelect={id => { setChoixPraticien(id); setSelectedSlot(null); }}
                        intervenants={[
                          { id: '*', nom: 'Peu importe', sousTitre: 'Créneaux de tous les vétérinaires' },
                          ...praticiens.map(p => ({ id: p.id ?? '', nom: p.nom, photoUrl: p.photo })),
                        ]} />
                    </RdvSection>
                  )}

                  <RdvSection etape={++etape} titre="Votre animal" color={catColor}>
                    {!user ? (
                      <input value={animalNomInvite} onChange={e => setAnimalNomInvite(e.target.value)}
                        placeholder="Nom de votre animal (ex. Rex, chien)"
                        className="w-full rounded-xl px-3 py-2.5 text-sm focus:outline-none border border-[#E4E7E2] focus:border-current"
                        style={{ fontFamily: 'Galey, sans-serif', color: '#1E2025' }} />
                    ) : animaux.length === 0 ? (
                      <p className="text-sm text-gray-500" style={{ fontFamily: 'Galey, sans-serif' }}>
                        Aucun animal enregistré —{' '}
                        <Link href="/mes-animaux" className="font-semibold underline" style={{ color: catColor }}>Ajouter un animal</Link>
                      </p>
                    ) : (
                      multiAnimaux ? (
                        // À cocher d'emblée (« Toute la portée » pour un éleveur) : le premier coché porte le motif.
                        <AnimalMultiPickerField animaux={animaux} accentColor={catColor}
                          selectedIds={selectedAnimalId ? [selectedAnimalId, ...animauxEnPlus] : []}
                          onChange={ids => { setSelectedAnimalId((ids[0] ?? null) as number | null); setAutresAnimaux(ids.slice(1)); setSelectedSlot(null); }} />
                      ) : (
                      <AnimalPickerField animaux={animaux} selectedId={selectedAnimalId}
                        onSelect={(id) => { setSelectedAnimalId(id as number | null); setSelectedSlot(null); }} accentColor={catColor} />
                      )
                    )}
                    {multiAnimaux && selectedAnimalId && (
                      <AutresAnimauxRdv animaux={animaux} principalId={selectedAnimalId} selectedIds={autresAnimaux}
                        onChange={ids => { setAutresAnimaux(ids); setSelectedSlot(null); }}
                        options={optionsAutres} motifDe={optionAutre}
                        onMotif={(id, k) => { setMotifsAutres(m => ({ ...m, [String(id)]: k })); setSelectedSlot(null); }}
                        dureeTotale={dureeSel} accentColor={catColor} />
                    )}
                    {user && animalSel && pro.profileTableId && (
                      <label className="mt-2.5 flex items-center gap-3 rounded-xl px-3 py-2.5 cursor-pointer"
                        style={{ fontFamily: 'Galey, sans-serif', background: `${catColor}0D`, border: `1px solid ${catColor}2E` }}>
                        <span className="text-lg">🩺</span>
                        <span className="flex-1 min-w-0">
                          <span className="block text-[13px] font-bold text-[#1E2025]">
                            {animauxEnPlus.length > 0 ? `Partager le carnet de santé de ces ${animauxEnPlus.length + 1} animaux` : `Partager le carnet de santé de ${animalSel.nom}`}
                          </span>
                          <span className="block text-[11.5px] text-[#6F767B]">Vaccins, traitements, antécédents — révocable à tout moment depuis sa fiche.</span>
                        </span>
                        <input type="checkbox" checked={partagerCarnet} onChange={e => setPartagerCarnet(e.target.checked)}
                          className="w-5 h-5 flex-shrink-0" style={{ accentColor: catColor }} />
                      </label>
                    )}
                  </RdvSection>

                  <RdvSection etape={++etape} titre="Date et horaire" color={catColor}
                    sousTitre={`Durée estimée : ${fmtDuree(dureeSel)}`}>
                    {availableDates.length === 0 ? (
                      <RdvVide titre="Aucun créneau disponible pour le moment" detail="Contactez directement la clinique." />
                    ) : (
                      <>
                        <RdvDateStrip color={catColor} dates={availableDates.slice(0, 60)} selected={dateSel}
                          disponible={d => (slotsByDate[d] ?? []).length > 0}
                          onSelect={d => { setSelectedDate(d); setSelectedSlot(null); }} />
                        <div className="mt-3.5">
                          {!dateSel ? (
                            <p className="text-[12.5px] text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>
                              Sélectionnez une date pour voir les horaires disponibles.
                            </p>
                          ) : (
                            <>
                              <p className="text-[13.5px] font-bold mb-2.5 first-letter:uppercase" style={{ fontFamily: 'Galey, sans-serif', color: '#1E2025' }}>
                                {dateLongue(dateSel)}
                              </p>
                              {slotsJour.length === 0 ? (
                                <p className="text-[12.5px] text-amber-700" style={{ fontFamily: 'Galey, sans-serif' }}>
                                  Plus de créneau libre ce jour pour cette durée.
                                </p>
                              ) : (
                                <RdvTimeGrid color={catColor} horaires={slotsJour.map(s => fmtTime(s.heureDebut))} selected={heureSel}
                                  onSelect={h => setSelectedSlot(slotsJour.find(s => fmtTime(s.heureDebut) === h) ?? null)} />
                              )}
                            </>
                          )}
                        </div>
                      </>
                    )}
                  </RdvSection>

                  <RdvSection etape={++etape} titre="Informations complémentaires" color={catColor}
                    sousTitre="Facultatif — symptômes, contexte, traitement en cours…">
                    <RdvTextArea color={catColor} value={notes} onChange={setNotes}
                      placeholder={motifKey === 'autre' ? 'Précisez le motif de la consultation…' : 'Ex. : il se gratte l’oreille gauche depuis 3 jours'} />
                  </RdvSection>

                  <div className="space-y-4">
                    {motifKey && selectedSlot && (
                      <RdvRecap color={catColor} lignes={[
                        { icon: 'stethoscope', label: 'Motif', valeur: `${motifLabelFor(motifKey, motifs.find(m => m.key === motifKey)?.label ?? '')}${premiereVisite === true ? ' · première visite' : ''}` },
                        ...(praticienNom ? [{ icon: 'user' as const, label: 'Vétérinaire', valeur: praticienNom }] : []),
                        ...((animalSel?.nom || (!user && animalNomInvite.trim())) ? [{ icon: 'paw' as const, label: 'Animal', valeur: animalSel?.nom ?? animalNomInvite.trim() }] : []),
                        { icon: 'calendar', label: 'Date', valeur: `${dateLongue(selectedSlot.date)} à ${fmtTime(selectedSlot.heureDebut)}` },
                        { icon: 'clock', label: 'Durée', valeur: fmtDuree(dureeSel) },
                      ]} />
                    )}

                    {etapeCompte && !user ? (
                      <div className="rounded-2xl border border-gray-200 p-4 space-y-3" style={{ fontFamily: 'Galey, sans-serif' }}>
                        <p className="font-bold text-[#1E2025]">Dernière étape : identifiez-vous</p>
                        <p className="text-xs text-gray-500">Votre créneau est mémorisé. Créez votre compte PetsMatch gratuit (1 minute) ou connectez-vous pour confirmer le rendez-vous.</p>
                        <Link href={`/inscription?suite=${encodeURIComponent(`/services/pro/${uid}?rdv=reprise`)}`}
                          className="block w-full text-center py-3 rounded-xl text-white font-bold text-sm" style={{ backgroundColor: catColor }}>
                          Créer mon compte
                        </Link>
                        <Link href={`/connexion?suite=${encodeURIComponent(`/services/pro/${uid}?rdv=reprise`)}`}
                          className="block w-full text-center py-3 rounded-xl border font-semibold text-sm" style={{ borderColor: catColor, color: catColor }}>
                          J&apos;ai déjà un compte
                        </Link>
                        {pro.phone && (
                          <p className="text-xs text-gray-500 text-center pt-1">
                            Vous préférez ne pas créer de compte ? Appelez directement{' '}
                            <a href={`tel:${pro.phone.replace(/[^0-9+]/g, '')}`} className="font-semibold underline" style={{ color: catColor }}>
                              le {pro.phone}
                            </a>.
                          </p>
                        )}
                      </div>
                    ) : (
                      <RdvPrimaryButton color={catColor} onClick={confirmRdv} disabled={!canConfirm} loading={saving}
                        label={user ? 'Confirmer le rendez-vous' : 'Continuer'} />
                    )}
                    <p className="text-xs text-center text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>
                      Le vétérinaire confirmera votre rendez-vous.
                    </p>
                  </div>
                </div>
                );
              })() : (
                <div className="space-y-6">

                  {/* Trajet (taxi uniquement) */}
                  {isTaxi && (
                    <div className="space-y-3">
                      <p className="text-xs font-bold text-gray-400 uppercase tracking-wide"
                        style={{ fontFamily: 'Galey, sans-serif' }}>Trajet</p>
                      <div className="relative">
                        <input value={adresseDepart} onChange={e => onDepartChange(e.target.value)}
                          placeholder="Adresse de départ" autoComplete="off"
                          className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none"
                          style={{ fontFamily: 'Galey, sans-serif' }} />
                        {departPredictions.length > 0 && (
                          <div className="absolute z-10 left-0 right-0 mt-1 bg-white border border-gray-200 rounded-xl shadow-lg overflow-hidden">
                            {departPredictions.map(p => (
                              <button key={p.place_id} type="button" onMouseDown={() => selectDepartPrediction(p)}
                                className="w-full text-left px-3 py-2 text-sm text-gray-700 hover:bg-gray-50 border-b border-gray-50 last:border-0">
                                {p.description}
                              </button>
                            ))}
                          </div>
                        )}
                      </div>
                      <div className="relative">
                        <input value={adresseArrivee} onChange={e => onArriveeChange(e.target.value)}
                          placeholder="Adresse d'arrivée" autoComplete="off"
                          className="w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none"
                          style={{ fontFamily: 'Galey, sans-serif' }} />
                        {arriveePredictions.length > 0 && (
                          <div className="absolute z-10 left-0 right-0 mt-1 bg-white border border-gray-200 rounded-xl shadow-lg overflow-hidden">
                            {arriveePredictions.map(p => (
                              <button key={p.place_id} type="button" onMouseDown={() => selectArriveePrediction(p)}
                                className="w-full text-left px-3 py-2 text-sm text-gray-700 hover:bg-gray-50 border-b border-gray-50 last:border-0">
                                {p.description}
                              </button>
                            ))}
                          </div>
                        )}
                      </div>
                      <div>
                        <p className="text-sm text-gray-600 mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>
                          Animaux transportés
                        </p>
                        {animaux.length === 0 ? (
                          <span className="text-gray-400 text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>Aucun animal enregistré</span>
                        ) : (
                          <div className="flex flex-wrap gap-2">
                            {animaux.map(a => {
                              const checked = animauxTaxiIds.includes(a.id);
                              return (
                                <button key={a.id}
                                  onClick={() => setAnimauxTaxiIds(ids => checked ? ids.filter(i => i !== a.id) : [...ids, a.id])}
                                  className="flex items-center gap-1.5 px-3 py-2 rounded-xl border text-sm font-semibold transition-all"
                                  style={{
                                    fontFamily: 'Galey, sans-serif',
                                    borderColor: checked ? catColor : '#E5E7EB',
                                    backgroundColor: checked ? `${catColor}15` : 'white',
                                    color: checked ? catColor : '#6B7280',
                                  }}>
                                  <span>{a.espece === 'chien' ? '🐶' : a.espece === 'chat' ? '🐱' : a.espece === 'cheval' ? '🐴' : '🐾'}</span>
                                  {a.nom}
                                </button>
                              );
                            })}
                          </div>
                        )}
                      </div>
                    </div>
                  )}

                  {/* Photographe : prestation du catalogue + lieu du shooting */}
                  {pro.cat_pro === 'photographe' && prestations.length > 0 && (
                    <div>
                      <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-1" style={{ fontFamily: 'Galey, sans-serif' }}>Prestation *</p>
                      <p className="text-xs text-gray-500 mb-2.5">Même tarif quel que soit le nombre d&apos;animaux : le forfait comprend un nombre de photos, les photos supplémentaires se choisissent ensuite dans votre galerie.</p>
                      <div className="space-y-2">
                        {prestations.map(p => (
                          <button key={p.id} type="button" onClick={() => { setPrestationPhotoId(p.id); setMotifKey('seance'); }}
                            className="w-full text-left px-3 py-2.5 rounded-xl border flex items-center gap-3"
                            style={{ borderColor: prestationPhotoId === p.id ? catColor : '#E5E7EB', backgroundColor: prestationPhotoId === p.id ? `${catColor}15` : 'white' }}>
                            <span className="flex-1 min-w-0" style={{ fontFamily: 'Galey, sans-serif' }}>
                              <span className="block text-sm font-bold text-[#1E2025]">{p.nom}</span>
                              <span className="block text-xs text-gray-500">
                                {[p.duree_minutes ? `${p.duree_minutes} min` : '', p.nb_photos ? `${p.nb_photos} photos incluses` : '', p.delai_livraison_jours ? `livraison ${p.delai_livraison_jours} j` : ''].filter(Boolean).join(' · ')}
                              </span>
                              {!!p.prix_photo_supp && <span className="block text-xs text-gray-500">Puis {p.prix_photo_supp} € par photo supplémentaire choisie</span>}
                            </span>
                            <span className="text-sm font-bold" style={{ color: catColor }}>{Math.round(p.prix ?? 0)} €</span>
                          </button>
                        ))}
                      </div>
                    </div>
                  )}
                  {pro.cat_pro === 'photographe' && (
                    <div>
                      <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5" style={{ fontFamily: 'Galey, sans-serif' }}>Lieu du shooting *</p>
                      <div className="grid grid-cols-2 gap-2">
                        {([['domicile', 'À domicile'], ['photographe', 'Lieu proposé par le photographe']] as const).map(([k, l]) => (
                          <button key={k} type="button" onClick={() => {
                            setLieuPhoto(k);
                            // À domicile : l'adresse du profil du client, modifiable.
                            if (k === 'domicile' && !adressePhoto.trim() && clientAdresseConnue) setAdressePhoto(clientAdresseConnue);
                          }}
                            className="px-3 py-2.5 rounded-xl border text-sm font-semibold"
                            style={{ fontFamily: 'Galey, sans-serif', borderColor: lieuPhoto === k ? catColor : '#E5E7EB', backgroundColor: lieuPhoto === k ? `${catColor}15` : 'white', color: lieuPhoto === k ? catColor : '#6B7280' }}>
                            {l}
                          </button>
                        ))}
                      </div>
                      {lieuPhoto === 'domicile' && (
                        <input value={adressePhoto} onChange={e => setAdressePhoto(e.target.value)} placeholder="Votre adresse"
                          className="mt-2 w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm" style={{ fontFamily: 'Galey, sans-serif' }} />
                      )}
                      {lieuPhoto === 'photographe' && (
                        <>
                          <p className="text-xs text-gray-500 mt-2">Plage, forêt, parc, studio… le photographe vous proposera le lieu de la séance.</p>
                          <input value={souhaitPhoto} onChange={e => setSouhaitPhoto(e.target.value)} placeholder="Une envie particulière ? (facultatif)"
                            className="mt-2 w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm" style={{ fontFamily: 'Galey, sans-serif' }} />
                        </>
                      )}
                    </div>
                  )}

                  {/* Motif */}
                  {!(pro.cat_pro === 'photographe' && prestations.length > 0) && (
                  <div>
                    <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5"
                      style={{ fontFamily: 'Galey, sans-serif' }}>Motif *</p>
                    {requiresBilanFirst && (
                      <p className="text-xs text-gray-500 mb-2.5">
                        Premier rendez-vous avec ce professionnel : un bilan est requis avant de réserver un cours.
                      </p>
                    )}
                    {pro.cat_pro === 'garde' && essaiClient.etat === 'non_concluant' && (
                      <p className="text-xs text-gray-600 bg-orange-50 rounded-lg px-3 py-2 mb-2.5">
                        Le pet-sitter n&apos;a pas validé la visite d&apos;essai{essaiClient.date ? ` du ${new Date(essaiClient.date).toLocaleDateString('fr-FR')}` : ''}.{essaiClient.motif ? ` Motif : ${essaiClient.motif}` : ''} Contactez-le pour en parler.
                      </p>
                    )}
                    {essaiBloque && essaiClient.etat === 'en_attente' && (
                      <p className="text-xs text-gray-600 bg-gray-50 rounded-lg px-3 py-2 mb-2.5">
                        Visite d&apos;essai{essaiClient.date ? ` du ${new Date(essaiClient.date).toLocaleDateString('fr-FR')}` : ''} : vous pourrez réserver vos gardes dès que le pet-sitter l&apos;aura validée.
                      </p>
                    )}
                    {!essaiBloque && essaiGarde && essaiClient.etat === 'nouveau' && (
                      <p className="text-xs text-gray-600 bg-[#EEF5EA] rounded-lg px-3 py-2 mb-2.5">
                        {essaiReg.obligatoire ? 'Première garde avec ce pet-sitter : une visite d\'essai est demandée d\'abord' : 'Première garde avec ce pet-sitter : une visite d\'essai est proposée'}
                        {' '}— il rencontre votre animal ({essaiReg.duree} min{essaiReg.prix > 0 ? `, ${essaiReg.prix} €` : ''}).
                      </p>
                    )}
                    <div className="grid grid-cols-2 gap-2">
                      {motifs.map(m => (
                        <button key={m.key} onClick={() => setMotifKey(m.key)}
                          className="flex items-center gap-2 px-3 py-2.5 rounded-xl border text-sm font-semibold transition-all text-left"
                          style={{
                            fontFamily: 'Galey, sans-serif',
                            borderColor: motifKey === m.key ? catColor : '#E5E7EB',
                            backgroundColor: motifKey === m.key ? `${catColor}15` : 'white',
                            color: motifKey === m.key ? catColor : '#6B7280',
                          }}>
                          <span className="flex-shrink-0">{m.icon}</span>
                          <span>{motifLabelFor(m.key, m.label)}</span>
                        </button>
                      ))}
                    </div>
                  </div>
                  )}

                  {/* Toiletteur : carte de séances (miroir appli _buildCartesToilettage) */}
                  {carteEnCoursToil && (
                    <p className="text-xs font-semibold rounded-xl px-3 py-2.5" style={{ fontFamily: 'Galey, sans-serif', background: '#E8F5EE', color: '#2E7D5E' }}>
                      {(() => {
                        const reste = Number(carteEnCoursToil.nb_seances_total) - Number(carteEnCoursToil.nb_seances_utilisees);
                        return `Votre carte « ${carteEnCoursToil.nom_snapshot ?? 'Carte'} » : ${reste} séance${reste > 1 ? 's' : ''} restante${reste > 1 ? 's' : ''}. Ce rendez-vous sera décompté de votre carte.`;
                      })()}
                    </p>
                  )}
                  {offresCartesToil.length > 0 && (
                    <div>
                      <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-1" style={{ fontFamily: 'Galey, sans-serif' }}>Carte de séances</p>
                      <p className="text-xs text-gray-500 mb-2.5">Payée d&apos;avance : vos prochains rendez-vous sont décomptés de la carte.</p>
                      <div className="flex flex-wrap gap-2">
                        {[{ id: '', label: 'Séance seule' }, ...offresCartesToil.map(f => ({ id: f.id, label: `${f.nom} — ${f.nb_seances} séances — ${Math.round(Number(f.prix) || 0)} €` }))].map(o => {
                          const actif = (forfaitId ?? '') === o.id;
                          return (
                            <button key={o.id || 'seule'} type="button" onClick={() => setForfaitId(o.id || null)}
                              className="px-3 py-2 rounded-xl border text-sm font-semibold"
                              style={{ fontFamily: 'Galey, sans-serif', borderColor: actif ? catColor : '#E5E7EB', backgroundColor: actif ? `${catColor}15` : 'white', color: actif ? catColor : '#6B7280' }}>
                              {o.label}
                            </button>
                          );
                        })}
                      </div>
                    </div>
                  )}

                  {/* Clinique : choix du vétérinaire (miroir appli) */}
                  {pro.cat_pro === 'veterinaire' && praticiens.length > 1 && choixPraticienPermis && (
                    <div>
                      <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5"
                        style={{ fontFamily: 'Galey, sans-serif' }}>Vétérinaire</p>
                      <div className="flex flex-wrap gap-2">
                        {[{ id: '*', nom: 'Peu importe' }, ...praticiens.map(p => ({ id: p.id ?? '', nom: p.nom }))].map(c => (
                          <button key={c.id} onClick={() => { setChoixPraticien(c.id); setSelectedSlot(null); }}
                            className="px-3 py-2 rounded-xl border text-sm font-semibold transition-all"
                            style={{
                              fontFamily: 'Galey, sans-serif',
                              borderColor: choixPraticien === c.id ? catColor : '#E5E7EB',
                              backgroundColor: choixPraticien === c.id ? `${catColor}15` : 'white',
                              color: choixPraticien === c.id ? catColor : '#6B7280',
                            }}>
                            {c.nom}
                          </button>
                        ))}
                      </div>
                    </div>
                  )}

                  {/* Lieu du rendez-vous (santé/ostéo, toiletteur) — à domicile sur les créneaux marqués */}
                  {domicilePossible(pro.cat_pro) && (
                    <div>
                      <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5"
                        style={{ fontFamily: 'Galey, sans-serif' }}>Lieu du rendez-vous</p>
                      <div className="flex gap-2">
                        <button onClick={() => { setDomicile(false); setSelectedSlot(null); }}
                          className="flex-1 py-2.5 rounded-xl border text-sm font-semibold transition-all"
                          style={{
                            fontFamily: 'Galey, sans-serif',
                            borderColor: catColor,
                            backgroundColor: !domicile ? catColor : 'white',
                            color: !domicile ? 'white' : catColor,
                          }}>
                          {pro.cat_pro === 'toilettage' ? 'Au salon' : 'Au cabinet'}
                        </button>
                        <button onClick={() => { setDomicile(true); setSelectedSlot(null); }}
                          className="flex-1 py-2.5 rounded-xl border text-sm font-semibold transition-all"
                          style={{
                            fontFamily: 'Galey, sans-serif',
                            borderColor: catColor,
                            backgroundColor: domicile ? catColor : 'white',
                            color: domicile ? 'white' : catColor,
                          }}>
                          À domicile
                        </button>
                      </div>
                      {domicile && (
                        <div className="mt-3">
                          <input value={adresseDomicile}
                            onChange={e => { setAdresseDomicile(e.target.value); if (domicileLatLng) setDomicileLatLng(null); }}
                            placeholder="Votre adresse"
                            className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm"
                            style={{ fontFamily: 'Galey, sans-serif' }} />
                          {clientAdresseConnue && adresseDomicile.trim() === clientAdresseConnue && (
                            <p className="text-xs text-gray-400 mt-1">
                              Adresse enregistrée sur votre profil — modifiable ci-dessus.
                            </p>
                          )}
                          {domicileLatLng ? (
                            <p className="text-xs text-gray-400 mt-2">
                              Créneaux compatibles avec le trajet du professionnel affichés ci-dessous.
                            </p>
                          ) : (
                            <button onClick={geocoderDomicile}
                              disabled={geocodingDomicile || !adresseDomicile.trim()}
                              className="mt-2 w-full py-2.5 rounded-xl border text-sm font-semibold disabled:opacity-40"
                              style={{ fontFamily: 'Galey, sans-serif', borderColor: catColor, color: catColor }}>
                              {geocodingDomicile ? 'Recherche…' : 'Voir les créneaux à domicile'}
                            </button>
                          )}
                        </div>
                      )}
                    </div>
                  )}

                  {/* Pet-sitting : où le pet-sitter prend l'animal en charge (miroir appli _buildGardeAdresseSection) */}
                  {gardeAvecAdresse && (() => {
                    const chezMoi = !gardePromenade || gardeRecupDomicile;
                    const bouton = (v: boolean, label: string) => (
                      <button type="button" onClick={() => setGardeRecupDomicile(v)}
                        className="flex-1 py-2.5 rounded-xl border text-sm font-semibold transition-all"
                        style={{ fontFamily: 'Galey, sans-serif', borderColor: catColor,
                          backgroundColor: gardeRecupDomicile === v ? catColor : 'white', color: gardeRecupDomicile === v ? 'white' : catColor }}>
                        {label}
                      </button>
                    );
                    return (
                      <div>
                        <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5" style={{ fontFamily: 'Galey, sans-serif' }}>
                          {gardePromenade ? "Prise en charge de l'animal *" : 'Adresse de la visite *'}
                        </p>
                        {gardePromenade && (
                          <div className="flex gap-2 mb-3">
                            {bouton(true, 'Récupérer à mon domicile')}
                            {bouton(false, 'Autre lieu de rendez-vous')}
                          </div>
                        )}
                        <input value={adresseDomicile}
                          onChange={e => { setAdresseDomicile(e.target.value); if (domicileLatLng) setDomicileLatLng(null); }}
                          placeholder={chezMoi ? 'Votre adresse' : 'Lieu de rendez-vous'}
                          className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm"
                          style={{ fontFamily: 'Galey, sans-serif' }} />
                        {chezMoi && clientAdresseConnue && adresseDomicile.trim() === clientAdresseConnue && (
                          <p className="text-xs text-gray-400 mt-1">Adresse enregistrée sur votre profil — modifiable ci-dessus.</p>
                        )}
                        {chezMoi && (
                          <div className="mt-4">
                            <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5" style={{ fontFamily: 'Galey, sans-serif' }}>
                              Accès au logement *
                            </p>
                            <div className="flex flex-wrap gap-2">
                              {ACCES_LOGEMENT.map(a => (
                                <button key={a.key} type="button" onClick={() => setAccesLogement(a.key)}
                                  className="px-3 py-1.5 rounded-full text-sm font-semibold border"
                                  style={{ fontFamily: 'Galey, sans-serif', borderColor: catColor,
                                    backgroundColor: accesLogement === a.key ? catColor : 'white', color: accesLogement === a.key ? 'white' : catColor }}>
                                  {a.label}
                                </button>
                              ))}
                            </div>
                            {accesLogement === 'boite_cles' && (
                              <p className="text-xs text-gray-500 mt-1.5">Ne notez pas le code ici : vous le transmettrez au pet-sitter une fois la demande acceptée.</p>
                            )}
                          </div>
                        )}
                      </div>
                    );
                  })()}

                  {/* Première fois ? (vétérinaire, ostéo, pension, garde) */}
                  {premiereRequise && motifKey && (
                    <div>
                      <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5"
                        style={{ fontFamily: 'Galey, sans-serif' }}>
                        {pro.cat_pro === 'garde' ? 'Première fois avec ce pet-sitter ? *' : pro.cat_pro === 'pension' ? 'Première fois dans cette pension ? *' : 'Première visite ? *'}
                      </p>
                      <div className="flex gap-3">
                        {[{ val: true, label: 'Oui, première fois' }, { val: false, label: 'Non, déjà client(e)' }].map(opt => (
                          <button key={String(opt.val)} onClick={() => setPremiereVisite(opt.val)}
                            className="flex-1 py-2.5 rounded-xl border text-sm font-semibold transition-all"
                            style={{
                              fontFamily: 'Galey, sans-serif',
                              borderColor: premiereVisite === opt.val ? catColor : '#E5E7EB',
                              backgroundColor: premiereVisite === opt.val ? `${catColor}15` : 'white',
                              color: premiereVisite === opt.val ? catColor : '#6B7280',
                            }}>
                            {opt.label}
                          </button>
                        ))}
                      </div>
                    </div>
                  )}

                  {/* Sélection animal — taxi utilise le multi-select ci-dessus */}
                  {!isTaxi && (
                  <div>
                    <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5"
                      style={{ fontFamily: 'Galey, sans-serif' }}>Pour quel animal ?</p>
                    {!user ? (
                      <input value={animalNomInvite} onChange={e => setAnimalNomInvite(e.target.value)}
                        placeholder="Nom de votre animal (ex. Rex, chien)"
                        className="w-full border border-gray-200 rounded-xl px-3 py-2.5 text-sm focus:outline-none"
                        style={{ fontFamily: 'Galey, sans-serif' }} />
                    ) : animaux.length === 0 ? (
                      <div className="flex items-center gap-2 bg-gray-50 rounded-xl px-4 py-3">
                        <span className="text-gray-400 text-sm" style={{ fontFamily: 'Galey, sans-serif' }}>
                          Aucun animal enregistré —{' '}
                        </span>
                        <Link href="/mes-animaux" className="text-sm font-semibold underline"
                          style={{ color: catColor, fontFamily: 'Galey, sans-serif' }}>
                          Ajouter un animal
                        </Link>
                      </div>
                    ) : pro.cat_pro === 'pension' ? (
                      // Comme la demande de séjour (ReservationSejourModal) : animaux à cocher.
                      <div className="border border-gray-200 rounded-xl divide-y divide-gray-100">
                        {animaux.map(a => {
                          const coche = animauxGarde.some(x => String(x) === String(a.id));
                          return (
                            <label key={a.id} className="flex items-center gap-3 px-3 py-2 cursor-pointer">
                              <input type="checkbox" checked={coche} className="w-4 h-4" style={{ accentColor: catColor }}
                                onChange={() => {
                                  const ids = coche ? animauxGarde.filter(x => String(x) !== String(a.id)) : [...animauxGarde, a.id];
                                  setAnimauxGarde(ids); setSelectedAnimalId((ids[0] ?? null) as number | null);
                                }} />
                              {a.photo_url
                                // eslint-disable-next-line @next/next/no-img-element
                                ? <img src={a.photo_url} alt="" className="w-9 h-9 rounded-lg object-cover flex-shrink-0" />
                                : <span className="w-9 h-9 rounded-lg bg-[#EEF5EA] flex-shrink-0" />}
                              <span className="flex-1 min-w-0">
                                <span className="block text-sm font-semibold text-[#1F2A2E] truncate">{a.nom ?? 'Animal'}</span>
                                <span className="block text-xs text-gray-500 truncate">{[a.espece, a.race].filter(Boolean).join(' · ')}</span>
                              </span>
                            </label>
                          );
                        })}
                      </div>
                    ) : pro.cat_pro === 'garde' || pro.cat_pro === 'photographe' ? (
                      <div>
                        <AnimalMultiPickerField animaux={animaux} selectedIds={animauxGarde} accentColor={catColor}
                          onChange={ids => { setAnimauxGarde(ids); setSelectedAnimalId((ids[0] ?? null) as number | null); if (pro.cat_pro === 'garde') setSelectedSlot(null); }} />
                        {animauxGarde.length > 1 && (
                          <p className="text-xs mt-1.5" style={{ color: catColor }}>{animauxGarde.length} animaux pour cette prestation.</p>
                        )}
                      </div>
                    ) : (
                      <>
                        {multiAnimaux ? (
                          <AnimalMultiPickerField animaux={animaux} accentColor={catColor}
                            selectedIds={selectedAnimalId ? [selectedAnimalId, ...animauxEnPlus] : []}
                            onChange={ids => { setSelectedAnimalId((ids[0] ?? null) as number | null); setAutresAnimaux(ids.slice(1)); setSelectedSlot(null); }} />
                        ) : (
                        <AnimalPickerField
                          animaux={animaux}
                          selectedId={selectedAnimalId}
                          onSelect={(id) => setSelectedAnimalId(id as number | null)}
                          accentColor={catColor}
                        />
                        )}
                        {multiAnimaux && selectedAnimalId && (
                          <AutresAnimauxRdv animaux={animaux} principalId={selectedAnimalId} selectedIds={autresAnimaux}
                            onChange={ids => { setAutresAnimaux(ids); setSelectedSlot(null); }}
                            options={optionsAutres} motifDe={optionAutre}
                            onMotif={(id, k) => { setMotifsAutres(m => ({ ...m, [String(id)]: k })); setSelectedSlot(null); }}
                            dureeTotale={dureeMotifCle(motifKey) + dureeEnPlus} accentColor={catColor} />
                        )}
                      </>
                    )}
                  </div>
                  )}

                  {/* Garde-journée : plage de dates */}
                  {isGardeJournee && (
                    <div>
                      <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5"
                        style={{ fontFamily: 'Galey, sans-serif' }}>Dates de garde *</p>
                      <div className="flex gap-3">
                        <label className="flex-1 text-xs text-gray-500" style={{ fontFamily: 'Galey, sans-serif' }}>
                          Du
                          <input type="date" value={gardeDebut} min={toDateStr(new Date())}
                            onChange={e => { setGardeDebut(e.target.value); if (!gardeFin || gardeFin < e.target.value) setGardeFin(e.target.value); }}
                            className="mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm text-[#1E2025]" />
                        </label>
                        <label className="flex-1 text-xs text-gray-500" style={{ fontFamily: 'Galey, sans-serif' }}>
                          Au
                          <input type="date" value={gardeFin} min={gardeDebut || toDateStr(new Date())}
                            onChange={e => setGardeFin(e.target.value)}
                            className="mt-1 w-full border border-gray-200 rounded-xl px-3 py-2 text-sm text-[#1E2025]" />
                        </label>
                      </div>
                      {gardeJourDays.length > 0 && (
                        <p className="text-xs mt-2" style={{ fontFamily: 'Galey, sans-serif', color: gardeJourOkDays.length === gardeJourDays.length ? '#6B7280' : '#B45309' }}>
                          {gardeJourOkDays.length === gardeJourDays.length
                            ? `${gardeJourDays.length} jour(s) de garde — toutes les dates sont disponibles.`
                            : `${gardeJourDays.length - gardeJourOkDays.length} date(s) complète(s) ou fermée(s) seront ignorées.`}
                        </p>
                      )}
                    </div>
                  )}

                  {/* Date */}
                  {isGardeJournee ? null : availableDates.length === 0 ? (
                    <div className="text-center py-6 bg-gray-50 rounded-2xl">
                      <span className="text-2xl block mb-2">📅</span>
                      <p className="text-sm text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>
                        Aucun créneau disponible pour le moment
                      </p>
                    </div>
                  ) : (
                    <>
                      <div>
                        <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5"
                          style={{ fontFamily: 'Galey, sans-serif' }}>Date *</p>
                        <div className="flex gap-2 overflow-x-auto pb-1 -mx-1 px-1">
                          {availableDates.slice(0, 14).map(d => {
                            const dt = new Date(d + 'T00:00:00');
                            return (
                              <button key={d} onClick={() => { setSelectedDate(d); setSelectedSlot(null); }}
                                className="flex-shrink-0 flex flex-col items-center px-3 py-2.5 rounded-xl border text-xs font-semibold transition-all min-w-[52px]"
                                style={{
                                  fontFamily: 'Galey, sans-serif',
                                  borderColor: selectedDate === d ? catColor : '#E5E7EB',
                                  backgroundColor: selectedDate === d ? `${catColor}15` : 'white',
                                  color: selectedDate === d ? catColor : '#6B7280',
                                }}>
                                <span className="text-[10px] uppercase">{dt.toLocaleDateString('fr-FR', { weekday: 'short' })}</span>
                                <span className="text-base font-bold leading-tight">{dt.getDate()}</span>
                                <span className="text-[10px]">{dt.toLocaleDateString('fr-FR', { month: 'short' })}</span>
                              </button>
                            );
                          })}
                        </div>
                      </div>

                      {selectedDate && (
                        <div>
                          <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2.5"
                            style={{ fontFamily: 'Galey, sans-serif' }}>Heure *</p>
                          <div className="flex flex-wrap gap-2">
                            {(slotsByDate[selectedDate] ?? [])
                              .sort((a, b) => a.heureDebut.localeCompare(b.heureDebut))
                              .map(s => (
                                <button
                                  key={`${s.date}_${s.heureDebut}`}
                                  onClick={() => setSelectedSlot(s)}
                                  className="px-4 py-2 rounded-xl border text-sm font-semibold transition-all"
                                  style={{
                                    fontFamily: 'Galey, sans-serif',
                                    borderColor: selectedSlot?.heureDebut === s.heureDebut ? catColor : '#E5E7EB',
                                    backgroundColor: selectedSlot?.heureDebut === s.heureDebut ? `${catColor}15` : 'white',
                                    color: selectedSlot?.heureDebut === s.heureDebut ? catColor : '#6B7280',
                                  }}>
                                  {fmtTime(s.heureDebut)}
                                </button>
                              ))}
                          </div>
                        </div>
                      )}
                    </>
                  )}

                  {/* Fréquence / horaires / forfait (garde) — miroir appli _buildFrequenceGardeSection */}
                  {pro.cat_pro === 'garde' && selectedSlot && !isGardeJournee && (() => {
                    const puce = (sel: boolean) => ({
                      className: 'px-3 py-1.5 rounded-full text-xs font-semibold border transition-all',
                      style: { fontFamily: 'Galey, sans-serif', borderColor: sel ? catColor : '#E5E7EB',
                        backgroundColor: sel ? catColor : 'white', color: sel ? 'white' : '#4B5563' },
                    });
                    const [y, mo, d] = selectedSlot.date.split('-').map(Number);
                    const jourBase = ((new Date(y, mo - 1, d).getDay() + 6) % 7) + 1;
                    const autresHeures = [...new Set((slotsByDate[selectedSlot.date] ?? [])
                      .map(x => x.heureDebut.slice(0, 5)).filter(h => h !== selectedSlot.heureDebut.slice(0, 5)))].sort();
                    const nb = occurrenceSlots().length;
                    return (
                      <div className="border border-gray-200 rounded-2xl p-4 space-y-3" style={{ fontFamily: 'Galey, sans-serif' }}>
                        <p className="text-sm font-semibold" style={{ color: catColor }}>🔁 Fréquence</p>
                        <div className="flex flex-wrap gap-2">
                          {([['une_fois', 'Une fois'], ['hebdo', 'Chaque semaine'], ['jours', 'Certains jours'], ['quotidien', 'Tous les jours']] as const).map(([k, l]) => (
                            <button key={k} type="button" onClick={() => setGardeFrequence(k)} {...puce(gardeFrequence === k)}>{l}</button>
                          ))}
                        </div>
                        {gardeFrequence === 'jours' && (
                          <div className="flex flex-wrap gap-1.5">
                            {['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'].map((n, i) => {
                              const j = i + 1; const sel = j === jourBase || gardeJours.includes(j);
                              return <button key={n} type="button" disabled={j === jourBase}
                                onClick={() => setGardeJours(g => g.includes(j) ? g.filter(x => x !== j) : [...g, j])} {...puce(sel)}>{n}</button>;
                            })}
                          </div>
                        )}
                        {gardeFrequence !== 'une_fois' && (
                          <div>
                            <p className="text-xs text-gray-500 mb-1.5">Pendant</p>
                            <div className="flex flex-wrap gap-2">
                              {[1, 2, 4, 8, 12].map(n => (
                                <button key={n} type="button" onClick={() => setOccurrences(n)} {...puce(occurrences === n)}>{n === 1 ? '1 semaine' : `${n} semaines`}</button>
                              ))}
                            </div>
                          </div>
                        )}
                        {autresHeures.length > 0 && (
                          <div>
                            <p className="text-xs text-gray-500 mb-1.5">Autres horaires dans la journée (ex. le soir)</p>
                            <div className="flex flex-wrap gap-2">
                              {autresHeures.map(h => (
                                <button key={h} type="button" {...puce(horairesSupp.includes(h))}
                                  onClick={() => setHorairesSupp(v => v.includes(h) ? v.filter(x => x !== h) : [...v, h])}>{h.replace(':', 'h')}</button>
                              ))}
                            </div>
                          </div>
                        )}
                        {forfaitsGarde.length > 0 && (
                          <div>
                            <p className="text-xs text-gray-500 mb-1.5">Forfait</p>
                            <div className="flex flex-wrap gap-2">
                              <button type="button" onClick={() => setForfaitId(null)} {...puce(forfaitId === null)}>Sans forfait</button>
                              {forfaitsGarde.map(f => (
                                <button key={f.id} type="button" onClick={() => setForfaitId(f.id)} {...puce(forfaitId === f.id)}>
                                  {f.nom} — {Number(f.prix).toFixed(0)} €
                                </button>
                              ))}
                            </div>
                          </div>
                        )}
                        {nb > 1 && <p className="text-xs font-semibold" style={{ color: catColor }}>{nb} passages prévus</p>}
                      </div>
                    );
                  })()}

                  {/* Toiletteur : consignes (facultatif) dès la demande. */}
                  {pro.cat_pro === 'toilettage' && (
                    <div className="space-y-2" style={{ fontFamily: 'Galey, sans-serif' }}>
                      <p className="text-xs font-bold text-gray-400 uppercase tracking-wide">Consignes pour le toiletteur (facultatif)</p>
                      {questionnaire('toilettage').map(q => (
                        <div key={q.cle}>
                          <label className="text-xs font-semibold text-gray-600 block mb-1">{q.label}</label>
                          {q.choix ? (
                            <div className="flex flex-wrap gap-1.5">
                              {q.choix.map(c => (
                                <button key={c} type="button"
                                  onClick={() => setConsignesResa(x => ({ ...x, [q.cle]: x[q.cle] === c ? '' : c }))}
                                  className="px-3 py-1 rounded-full text-xs font-semibold border"
                                  style={consignesResa[q.cle] === c ? { background: catColor, borderColor: catColor, color: 'white' } : { borderColor: '#D1D5DB', color: '#374151' }}>
                                  {c}
                                </button>
                              ))}
                            </div>
                          ) : (
                            <input value={consignesResa[q.cle] ?? ''} placeholder={q.aide ?? ''}
                              onChange={e => setConsignesResa(x => ({ ...x, [q.cle]: e.target.value }))}
                              className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none" />
                          )}
                        </div>
                      ))}
                    </div>
                  )}

                  {/* Notes */}
                  <div>
                    <p className="text-xs font-bold text-gray-400 uppercase tracking-wide mb-2"
                      style={{ fontFamily: 'Galey, sans-serif' }}>Notes (optionnel)</p>
                    <textarea
                      value={notes} onChange={e => setNotes(e.target.value)} rows={2}
                      placeholder="Informations complémentaires, symptômes, demandes spécifiques…"
                      className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:ring-2 resize-none"
                      style={{ fontFamily: 'Galey, sans-serif', focusRingColor: catColor } as React.CSSProperties}
                    />
                  </div>

                  {/* Récap + Confirmer */}
                  {((selectedSlot && motifKey) || (isGardeJournee && gardeJourOkDays.length > 0)) && (
                    <div className="bg-gray-50 rounded-2xl px-4 py-3 text-sm space-y-1">
                      <p className="font-bold text-[#1E2025]" style={{ fontFamily: 'Galey, sans-serif' }}>Récapitulatif</p>
                      <p className="text-gray-600" style={{ fontFamily: 'Galey, sans-serif' }}>
                        {isGardeJournee
                          ? `📅 ${gardeJourOkDays.length} jour(s) — du ${fmtDate(gardeJourOkDays[0].date)} au ${fmtDate(gardeJourOkDays[gardeJourOkDays.length - 1].date)}`
                          : `📅 ${fmtDate(selectedSlot!.date)} à ${fmtTime(selectedSlot!.heureDebut)}`}
                      </p>
                      <p className="text-gray-600" style={{ fontFamily: 'Galey, sans-serif' }}>
                        📋 {motifLabelFor(motifKey, motifs.find(m => m.key === motifKey)?.label ?? '')}
                        {premiereVisite === true ? ' — 1ère visite' : ''}
                      </p>
                      {selectedAnimalId && !isTaxi && pro.cat_pro !== 'garde' && pro.cat_pro !== 'pension' && (
                        <p className="text-gray-600" style={{ fontFamily: 'Galey, sans-serif' }}>
                          🐾 {[selectedAnimalId, ...animauxEnPlus].map(id => animaux.find(a => a.id === id)?.nom).filter(Boolean).join(' + ')}
                        </p>
                      )}
                      {isTaxi && animauxTaxiIds.length > 0 && (
                        <p className="text-gray-600" style={{ fontFamily: 'Galey, sans-serif' }}>
                          🐾 {animauxTaxiIds.map(id => animaux.find(a => a.id === id)?.nom).filter(Boolean).join(', ')}
                        </p>
                      )}
                      {pro.cat_pro === 'garde' && occurrenceSlots().length > 1 && (
                        <p className="text-gray-600" style={{ fontFamily: 'Galey, sans-serif' }}>
                          🔁 {occurrenceSlots().length} passages
                          {forfaitId ? ` · forfait de ${forfaitsGarde.find(f => f.id === forfaitId)?.nb_visites ?? '?'}` : ''}
                        </p>
                      )}
                      {(pro.cat_pro === 'garde' || pro.cat_pro === 'photographe' || pro.cat_pro === 'pension') && animauxGarde.length > 0 && (
                        <p className="text-gray-600" style={{ fontFamily: 'Galey, sans-serif' }}>
                          🐾 {animauxGarde.map(id => animaux.find(a => String(a.id) === String(id))?.nom).filter(Boolean).join(' + ')}
                        </p>
                      )}
                      {pro.cat_pro === 'toilettage' && domicile && (pro.supplement_domicile ?? 0) > 0 && (
                        <p className="text-gray-600" style={{ fontFamily: 'Galey, sans-serif' }}>
                          Supplément déplacement à domicile : {pro.supplement_domicile} €
                        </p>
                      )}
                      {libelleMoyens(pro.moyens_paiement) && (
                        <p className="text-gray-600" style={{ fontFamily: 'Galey, sans-serif' }}>
                          Paiement accepté : {libelleMoyens(pro.moyens_paiement)}
                        </p>
                      )}
                    </div>
                  )}

                  {etapeCompte && !user ? (
                    <div className="rounded-2xl border border-gray-200 p-4 space-y-3" style={{ fontFamily: 'Galey, sans-serif' }}>
                      <p className="font-bold text-[#1E2025]">Dernière étape : identifiez-vous</p>
                      <p className="text-xs text-gray-500">Votre créneau est mémorisé. Créez votre compte PetsMatch gratuit (1 minute) ou connectez-vous pour confirmer le rendez-vous.</p>
                      <Link href={`/inscription?suite=${encodeURIComponent(`/services/pro/${uid}?rdv=reprise`)}`}
                        className="block w-full text-center py-3 rounded-xl text-white font-bold text-sm" style={{ backgroundColor: catColor }}>
                        Créer mon compte
                      </Link>
                      <Link href={`/connexion?suite=${encodeURIComponent(`/services/pro/${uid}?rdv=reprise`)}`}
                        className="block w-full text-center py-3 rounded-xl border font-semibold text-sm" style={{ borderColor: catColor, color: catColor }}>
                        J&apos;ai déjà un compte
                      </Link>
                      {pro.phone && (
                        <p className="text-xs text-gray-500 text-center pt-1">
                          Vous préférez ne pas créer de compte ? Appelez directement{' '}
                          <a href={`tel:${pro.phone.replace(/[^0-9+]/g, '')}`} className="font-semibold underline" style={{ color: catColor }}>
                            le {pro.phone}
                          </a>.
                        </p>
                      )}
                    </div>
                  ) : (
                  <button
                    onClick={confirmRdv}
                    disabled={saving || !canConfirm}
                    className="w-full py-4 rounded-2xl text-white font-bold text-sm disabled:opacity-40 transition-opacity"
                    style={{ backgroundColor: catColor, fontFamily: 'Galey, sans-serif' }}>
                    {saving ? '…' : user ? 'Confirmer la demande de RDV' : 'Continuer'}
                  </button>
                  )}

                </div>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

export default function ProDetailPage() {
  return (
    <Suspense>
      <ProDetailContent />
    </Suspense>
  );
}

// ── Galerie publique : bande défilable + visionneuse plein écran ──────────────
/** Portfolio du photographe : filtres par catégorie, grille en colonnes
 *  aux proportions conservées, visionneuse avec titre et description. */
function PortfolioPub({ photos }: { photos: ItemPortfolio[] }) {
  const [cat, setCat] = useState('');
  const [open, setOpen] = useState<number | null>(null);
  const cats = [...new Set(photos.map(p => p.categorie ?? '').filter(Boolean))];
  const vues = cat ? photos.filter(p => p.categorie === cat) : photos;
  const show = (i: number) => setOpen(((i % vues.length) + vues.length) % vues.length);
  return (
    <>
      {cats.length > 1 && (
        <div className="flex flex-wrap gap-2 mb-3">
          {['', ...cats].map(c => (
            <button key={c || 'tout'} type="button" onClick={() => setCat(c)} className="px-3 py-1.5 rounded-full text-xs font-semibold border"
              style={cat === c ? { background: '#0C5C6C', color: '#fff', borderColor: '#0C5C6C' } : { borderColor: '#E5E7EB', color: '#374151' }}>
              {c || 'Tout'}
            </button>
          ))}
        </div>
      )}
      <div className="columns-2 md:columns-3 gap-3">
        {vues.map((p, i) => (
          <button key={p.url} type="button" onClick={() => setOpen(i)} className="block w-full mb-3 break-inside-avoid rounded-xl overflow-hidden bg-gray-100">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={p.url} alt={p.legende || 'Réalisation'} loading="lazy" className="w-full h-auto block" />
          </button>
        ))}
      </div>
      {open !== null && vues[open] && (
        <div className="fixed inset-0 z-[1000] bg-black/95 flex flex-col" onClick={() => setOpen(null)}>
          <button type="button" onClick={() => setOpen(null)} className="absolute top-3 right-4 text-white text-3xl leading-none z-10">×</button>
          <div className="flex-1 flex items-center justify-center relative" onClick={e => e.stopPropagation()}>
            {vues.length > 1 && <button type="button" onClick={() => show(open - 1)} className="absolute left-3 text-white text-4xl px-2">‹</button>}
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={vues[open].url} alt={vues[open].legende} className="max-h-[80vh] max-w-[92vw] object-contain" />
            {vues.length > 1 && <button type="button" onClick={() => show(open + 1)} className="absolute right-3 text-white text-4xl px-2">›</button>}
          </div>
          {(vues[open].legende || vues[open].description) && (
            <div className="text-center px-6 pb-6" onClick={e => e.stopPropagation()} style={{ fontFamily: 'Galey, sans-serif' }}>
              {vues[open].legende && <p className="text-white font-semibold">{vues[open].legende}</p>}
              {vues[open].description && <p className="text-white/70 text-sm mt-1">{vues[open].description}</p>}
            </div>
          )}
        </div>
      )}
    </>
  );
}

function GaleriePub({ photos }: { photos: { url: string; legende: string }[] }) {
  const [open, setOpen] = useState<number | null>(null);
  const stripRef = useRef<HTMLDivElement>(null);
  const show = (i: number) => setOpen(((i % photos.length) + photos.length) % photos.length);
  const scrollStrip = (dir: 1 | -1) => stripRef.current?.scrollBy({ left: dir * 280, behavior: 'smooth' });

  return (
    <>
      <div className="relative">
        <div ref={stripRef} className="flex gap-3 overflow-x-auto snap-x snap-mandatory -mx-1 px-1 pb-1"
          style={{ scrollbarWidth: 'thin' }}>
          {photos.map((p, i) => (
            <button key={i} type="button" onClick={() => setOpen(i)}
              className="snap-start shrink-0 w-64 max-w-[80%] text-left">
              <div className="relative w-full h-44 rounded-xl overflow-hidden bg-gray-100">
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img src={p.url} alt={p.legende || `Photo ${i + 1}`} className="w-full h-full object-cover" />
                {p.legende && (
                  <span className="absolute inset-x-0 bottom-0 px-3 py-2 text-xs font-semibold text-white"
                    style={{ fontFamily: 'Galey, sans-serif', background: 'linear-gradient(transparent, rgba(0,0,0,0.6))' }}>
                    {p.legende}
                  </span>
                )}
              </div>
            </button>
          ))}
        </div>
        {photos.length > 1 && (
          <>
            <button type="button" onClick={() => scrollStrip(-1)} aria-label="Précédent"
              className="absolute left-1 top-1/2 -translate-y-1/2 w-8 h-8 rounded-full bg-white shadow-md border border-gray-200 flex items-center justify-center text-lg text-[#1E2025] hover:bg-gray-50">‹</button>
            <button type="button" onClick={() => scrollStrip(1)} aria-label="Suivant"
              className="absolute right-1 top-1/2 -translate-y-1/2 w-8 h-8 rounded-full bg-white shadow-md border border-gray-200 flex items-center justify-center text-lg text-[#1E2025] hover:bg-gray-50">›</button>
          </>
        )}
      </div>

      {open !== null && (
        <div className="fixed inset-0 z-[1000] bg-black/95 flex flex-col" onClick={() => setOpen(null)}>
          <button type="button" onClick={() => setOpen(null)}
            className="absolute top-3 right-4 text-white text-3xl leading-none z-10">×</button>
          <div className="flex-1 flex items-center justify-center relative" onClick={e => e.stopPropagation()}>
            {photos.length > 1 && (
              <button type="button" onClick={() => show(open - 1)}
                className="absolute left-3 text-white text-4xl px-2">‹</button>
            )}
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={photos[open].url} alt={photos[open].legende} className="max-h-[85vh] max-w-[92vw] object-contain" />
            {photos.length > 1 && (
              <button type="button" onClick={() => show(open + 1)}
                className="absolute right-3 text-white text-4xl px-2">›</button>
            )}
          </div>
          {photos[open].legende && (
            <p className="text-white text-center text-sm pb-8 px-6" style={{ fontFamily: 'Galey, sans-serif' }}>
              {photos[open].legende}
            </p>
          )}
        </div>
      )}
    </>
  );
}
