'use client';

import { conversationVisible, profilsPropres, type ProfilCompte } from '@/lib/conversations-profil';
import { useState, useRef, useEffect, useMemo } from 'react';
import Link from 'next/link';
import QuickSearchModal, { type QuickSearchItem } from '@/components/QuickSearchModal';
import Image from 'next/image';
import IconeMenu from '@/components/IconeMenu';
import { usePathname } from 'next/navigation';
import { useAuth } from '@/lib/auth-context';
import { signOut } from 'firebase/auth';
import { auth, db } from '@/lib/firebase';
import { useAvertissementsNonVus } from '@/lib/avertissements';
import { supabase } from '@/lib/supabase';
import { usePlan, usePensionPlan, usePlanGarde, useProfessionPlanCode, PROFESSION_TOP_TIER } from '@/lib/use-plan';
import { useRouter } from 'next/navigation';
import { ACTIVE_PROFILE_KEY, ACTIVE_PROFILE_TYPE_KEY, PROFILE_CHANGE_EVENT, useActiveProfile } from '@/hooks/useActiveProfile';
import { compterFacturesNonVues, FACTURES_VUES_EVENT } from '@/lib/factures-non-vues';
import { vetFormuleOk, VET_FORMULE_LABEL } from '@/lib/use-plan';
import { apiFetch } from '@/lib/api-fetch';
import { droitsAnnonces } from '@/lib/annonces-droits';

interface Notif {
  id: string;
  type: string;
  title: string;
  body: string;
  read: boolean;
  created_at: string | null;
  data?: Record<string, string>;
}

interface UserProfile {
  id: string;
  profile_type: string;
  is_main: boolean;
  profile_label: string | null;
  nom: string | null;
  avatar_url: string | null;
  name_elevage: string | null;
  cat_pro: string | null;
  _is_cogerance?: boolean;
  /** Clinique où l'on est employé (espace employé). */
  _is_employe_clinique?: boolean;
  _role_pro?: string | null;
}

// ── Navigation selon profil ───────────────────────────────────────────────────

// Nav publique (déconnecté) — scindée en un premier niveau court (visible
// en permanence) + un regroupement « Découvrir » pour ne pas surcharger la
// barre horizontale desktop (9 items à plat était trop chargé). `NAV_GUEST`
// reste la liste à plat, utilisée telle quelle pour le menu mobile (liste
// verticale, pas de contrainte de largeur).
const NAV_GUEST_PRIMARY = [
  { href: '/annonces',   label: 'Trouver un animal' },
  { href: '/services',   label: 'Annuaire' },
  { href: '/communaute', label: 'Communauté' },
  { href: '/tarifs',     label: 'Tarifs' },
];
const NAV_GUEST_MORE = [
  { href: '/annonces/objets', label: 'Matériel & équipements' },
  { href: '/annonces/collectes', label: 'Collectes & solidarité' },
  { href: '/animaux-perdus', label: 'Animaux perdus' },
];
const NAV_GUEST = [
  { href: '/annonces',       label: 'Trouver un animal' },
  { href: '/annonces/objets', label: 'Matériel & équipements' },
  { href: '/animaux-perdus', label: 'Animaux perdus' },
  { href: '/services',       label: 'Annuaire' },
  { href: '/communaute',     label: 'Communauté' },
  { href: '/tarifs',         label: 'Tarifs' },
];

const NAV_ELEVEUR = [
  { href: '/mes-animaux',             label: 'Mes Animaux' },
  { href: '/mes-annonces',            label: 'Mes Annonces' },
  { href: '/abonnement',              label: 'Abonnement' },
  { href: '/services',                label: 'Annuaire des professionnels' },
];

// NAV spécifique profils pro secondaires (pas d'élevage)
const NAV_PRO = [
  { href: '/',                     label: 'Accueil' },
  { href: '/communaute',           label: 'Communauté' },
];

// Accès rapides de l'éducateur / comportementaliste.
const NAV_EDUCATION = [
  { href: '/',                     label: 'Accueil' },
  { href: '/mes-rdv',              label: 'Agenda & RDV' },
  { href: '/mes-patients',         label: 'Animaux suivis' },
  { href: '/communaute',           label: 'Communauté' },
];

const NAV_PENSION = [
  { href: '/',                     label: 'Accueil' },
  { href: '/pension/registre',     label: 'Registre' },
  { href: '/pension/chenil',       label: 'Logements / Chenil' },
];

const NAV_VET = [
  { href: '/',                     label: 'Accueil' },
  { href: '/annonces',             label: 'Trouver un animal' },
  { href: '/agenda',               label: 'Agenda' },
  { href: '/mes-patients',         label: 'Patients' },
  { href: '/messages',             label: 'Messages' },
];

const NAV_PARTICULIER = [
  { href: '/',                     label: 'Accueil' },
  { href: '/mes-animaux',          label: 'Mes Animaux' },
  { href: '/annonces',             label: 'Trouver un animal' },
  { href: '/annonces/objets',      label: 'Matériel & équipements' },
  { href: '/animaux-perdus',       label: 'Animaux perdus' },
  { href: '/communaute',           label: 'Communauté' },
  { href: '/services',             label: 'Annuaire des professionnels' },
];

// Barre du particulier (refonte UX) : quatre rubriques courtes sur une ligne,
// les pages regroupées dans des menus déroulants. Mêmes destinations
// qu'avant, rien de supprimé (Mes Animaux passe dans le menu personnel).
type GroupeNav = { label: string; href?: string; liens?: { href: string; label: string }[] };
const NAV_PARTICULIER_GROUPES: GroupeNav[] = [
  { label: 'Découvrir', liens: [
    { href: '/',                 label: 'Accueil' },
    { href: '/balades-ludiques', label: 'Balades ludiques' },
    { href: '/promenades',       label: 'Promenades' },
    { href: '/lieux-naturels',   label: 'Lieux naturels' },
    { href: '/animal-friendly',  label: 'Lieux pet-friendly' },
    { href: '/animaux-perdus',   label: 'Animaux perdus et trouvés' },
  ] },
  { label: 'Annonces', liens: [
    { href: '/annonces',        label: 'Animaux' },
    { href: '/adoptions',       label: 'Adoptions' },
    { href: '/annonces/objets', label: 'Matériel et équipements' },
    { href: '/annonces/collectes', label: 'Collectes et solidarité' },
    { href: '/elevages',        label: 'Élevages' },
    { href: '/associations',    label: 'Associations' },
    { href: '/annonces/carte',  label: 'Carte des annonces' },
  ] },
  { label: 'Communauté', href: '/communaute' },
  { label: 'Services', liens: [
    { href: '/services',                     label: 'Tout l\'annuaire' },
    { href: '/services?metier=veterinaire',  label: 'Vétérinaires' },
    { href: '/services?metier=osteopathe',   label: 'Ostéopathes' },
    { href: '/services?metier=education',    label: 'Éducateurs et comportementalistes' },
    { href: '/services?metier=pension',      label: 'Pensions' },
    { href: '/services?metier=petsitter',    label: 'Pet-sitters' },
    { href: '/services?metier=toilettage',   label: 'Toiletteurs' },
    { href: '/services?metier=photographe',  label: 'Photographes' },
  ] },
];

// Barre de l'éleveur (refonte du tableau de bord) : espaces transversaux
// seulement. Le métier (animaux, annonces de l'élevage, agenda, contrats…)
// reste dans le menu latéral (MENU_ELEVEUR) et sur l'accueil « Mon espace pro ».
// Abonnement : pastille du plan sur l'accueil + « Tarifs et abonnement » du menu.
const NAV_ELEVEUR_GROUPES: GroupeNav[] = [
  { label: 'Mon espace pro', href: '/' },
  { label: 'Communauté', href: '/communaute' },
  { label: 'Annonces', liens: NAV_PARTICULIER_GROUPES.find(g => g.label === 'Annonces')!.liens },
  // Libellé court : la barre ne défile pas (menus déroulants), un libellé long
  // la faisait déborder sur le logo. Le menu s'ouvre sur « Tout l'annuaire ».
  { label: 'Annuaire', liens: NAV_PARTICULIER_GROUPES.find(g => g.label === 'Services')!.liens },
];

// Barre de l'association (refonte) : cinq accès. Annonces, animaux perdus et
// le reste du métier sont dans le menu latéral (MENU_ASSOCIATION).
const NAV_ASSOCIATION = [
  { href: '/association',              label: 'Accueil' },
  { href: '/association/animaux',      label: 'Animaux' },
  { href: '/association/agenda',       label: 'Agenda' },
  { href: '/services',                 label: 'Annuaire des professionnels' },
  { href: '/communaute',               label: 'Communauté' },
];

// ── Menu drawer items (miroir des drawers de l'app) ──────────────────────────

const MENU_ELEVEUR = [
  {
    section: 'Mon Élevage',
    icon: '🐾',
    items: [
      { href: '/mes-animaux',                    label: 'Mes Animaux',        icon: '🐾' },
      { href: '/elevage/agenda',                 label: 'Agenda',     icon: '🗓️' },
      { href: '/elevage/planning',               label: 'Protocoles',         icon: '📅' },
      { href: '/mes-taches',                     label: 'Mes tâches',         icon: '✅' },
      { href: '/elevage/registre-sanitaire',     label: 'Suivi sanitaire',    icon: '🏥', pro: true },
      { href: '/elevage/inventaire',              label: 'Inventaire',         icon: '📦' },
      { href: '/elevage/employes',                        label: 'Mes employés',       icon: '👥' },
      { href: '/elevage/cogerance',              label: 'Co-gérance',        icon: '🤝' },
      { href: '/elevage/registre-entree-sortie', label: 'Entrée - Sortie',  icon: '📂', pro: true },
      { href: '/elevage/import-icad',            label: 'Import I-CAD',     icon: '📥' },
      { href: '/mes-animaux/recuperations',      label: 'Demandes de récupération', icon: '🔁' },
      { href: '/mes-galeries',                   label: 'Mes galeries photo', icon: '🖼️' },
    ],
  },
  {
    section: 'Administratif',
    icon: '📁',
    items: [
      { href: '/elevage/contrat',               label: 'Mes Contrats',      icon: '📄', premium: true },
      { href: '/mes-contrats',                  label: 'Mes Contrats reçus', icon: '📄' },
      { href: '/mes-factures',                  label: 'Mes Factures reçues', icon: '🧾' },
      { href: '/elevage/facturation',            label: 'Facturation',        icon: '🧾', premium: true },
      { href: '/mes-achats', label: 'Achats & crédits', icon: '🛍️' },
    ],
  },
  {
    section: 'Annonces',
    icon: '📢',
    items: [
      { href: '/mes-annonces',   label: 'Mes Annonces',         icon: '📋' },
      { href: '/annonces/creer', label: 'Nouvelle annonce',     icon: '➕' },
      { href: '/annonces',       label: 'Trouver un compagnon', icon: '❤️' },
      { href: '/elevages',       label: 'Carte des élevages',   icon: '🗺️' },
    ],
  },
  {
    section: 'Animaux perdus / trouvés',
    icon: '🔍',
    items: [
      { href: '/mes-alertes',    label: 'Gérer mes alertes',       icon: '🔔' },
      { href: '/animaux-perdus', label: 'Voir les animaux perdus', icon: '🔍' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',    label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute',  label: 'Communauté',                  icon: '👥' },
    ],
  },
];

// Menu vétérinaire / santé animale
const MENU_VET = [
  {
    section: 'Mon Activité',
    icon: '🩺',
    items: [
      { href: '/agenda',        label: 'Mon agenda',      icon: '📅' },
      { href: '/mes-rdv',       label: 'Gérer mes RDV',   icon: '🗓️' },
      { href: '/pro/creneaux',  label: 'Mes créneaux',    icon: '⏰' },
      { href: '/mes-patients',  label: 'Mes patients',    icon: '🐾' },
    ],
  },
  {
    section: 'Administratif',
    icon: '🗂️',
    items: [
      { href: '/elevage/facturation', label: 'Facturation', icon: '🧾', premium: true },
      { href: '/mes-achats', label: 'Achats & crédits', icon: '🛍️' },
    ],
  },
  {
    section: 'Mon Profil',
    icon: '👤',
    items: [
      { href: '/profil',     label: 'Modifier mon profil', icon: '✏️' },
      { href: '/mes-taches', label: 'Mes tâches',          icon: '✅' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',    label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute',  label: 'Communauté',                  icon: '👥' },
    ],
  },
];

// Maréchal-ferrant tombait sur MENU_VET (générique, partagé avec
// véto/santé) — dédié comme les autres métiers, avec Devis/Contrats en plus
// (absents de MENU_VET). Pas de « Mes prestations »/tableau de bord : ce
// métier n'a pas de catalogue de prestations, comme le vétérinaire.
const MENU_MARECHAL = [
  {
    section: 'Mon activité maréchalerie',
    icon: '🐴',
    items: [
      { href: '/agenda',        label: 'Mon agenda',        icon: '📅' },
      { href: '/mes-rdv',       label: 'Gérer mes RDV',     icon: '🗓️' },
      { href: '/pro/creneaux',  label: 'Mes créneaux',      icon: '⏰' },
      { href: '/mes-patients',  label: 'Mes équidés suivis', icon: '🐾' },
    ],
  },
  {
    section: 'Administratif',
    icon: '🗂️',
    items: [
      { href: '/marechal-ferrant/devis',   label: 'Devis',        icon: '📝' },
      { href: '/marechal-ferrant/contrat', label: 'Mes contrats', icon: '✍️' },
      { href: '/elevage/facturation',      label: 'Facturation',  icon: '🧾', premium: true },
      { href: '/mes-achats', label: 'Achats & crédits', icon: '🛍️' },
    ],
  },
  {
    section: 'Mon Profil',
    icon: '👤',
    items: [
      { href: '/profil',     label: 'Modifier mon profil', icon: '✏️' },
      { href: '/mes-taches', label: 'Mes tâches',           icon: '✅' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',   label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute', label: 'Communauté',                  icon: '👥' },
    ],
  },
];

// Menu générique pour tous les pros sauf pension/vet
const MENU_PRO = [
  {
    section: 'Mon Activité',
    icon: '📅',
    items: [
      { href: '/agenda',       label: 'Mon agenda',      icon: '📅' },
      { href: '/mes-rdv',      label: 'Gérer mes RDV',   icon: '🗓️' },
      { href: '/pro/creneaux', label: 'Mes créneaux',    icon: '⏰' },
    ],
  },
  {
    section: 'Administratif',
    icon: '🗂️',
    items: [
      { href: '/elevage/facturation', label: 'Mes Factures', icon: '🧾', premium: true },
      { href: '/mes-achats', label: 'Achats & crédits', icon: '🛍️' },
    ],
  },
  {
    section: 'Mon Profil',
    icon: '👤',
    items: [
      { href: '/profil',     label: 'Modifier mon profil', icon: '✏️' },
      { href: '/elevage/employes',   label: 'Mes employés',        icon: '👥' },
      { href: '/mes-taches', label: 'Mes tâches',          icon: '✅' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',    label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute',  label: 'Communauté',                  icon: '👥' },
    ],
  },
];

const MENU_PENSION = [
  {
    section: 'Ma Pension',
    icon: '🏡',
    items: [
      { href: '/pension/sejours',   label: 'Demandes de séjour',   icon: '📨' },
      { href: '/pension/registre',  label: 'Nos pensionnaires',    icon: '📋' },
      { href: '/pension/demandes',  label: 'Accès fiche pensionnaire', icon: '🔑' },
      { href: '/elevage/planning?profilSource=pension', label: 'Protocoles', icon: '📋', pro: true },
      { href: '/elevage/registre-sanitaire?profilSource=pension', label: 'Suivi sanitaire', icon: '🏥', pro: true },
      { href: '/pension/chenil',    label: 'Logements',            icon: '🏘️' },
      { href: '/agenda',            label: 'Mon agenda',           icon: '📅' },
      { href: '/pension/planning',  label: 'Planning occupation',  icon: '📆', pro: true },
      { href: '/mes-rdv',           label: 'Gestion des RDV',      icon: '🗓️' },
      { href: '/pro/creneaux',      label: 'Mes créneaux',         icon: '⏰' },
      { href: '/pension/entree-sortie', label: 'Entrée - Sortie',  icon: '📂' },
      { href: '/mes-taches',        label: 'Mes tâches',           icon: '✅', pro: true },
      { href: '/pension/employes',   label: 'Mes employés',         icon: '👥', pro: true },
      { href: '/elevage/inventaire',label: 'Inventaire',           icon: '📦', pro: true },
    ],
  },
  {
    section: 'Administratif',
    icon: '📁',
    items: [
      { href: '/pension/contrat',    label: 'Contrats',      icon: '✍️', pro: true },
      { href: '/elevage/facturation', label: 'Facturation',  icon: '🧾', premium: true },
      { href: '/pension/tarifs',     label: 'Tarification',  icon: '💶' },
      { href: '/mes-achats', label: 'Achats & crédits', icon: '🛍️' },
    ],
  },
  {
    section: 'Animaux perdus / trouvés',
    icon: '🔍',
    items: [
      { href: '/mes-alertes',    label: 'Gérer mes alertes',       icon: '🔔' },
      { href: '/animaux-perdus', label: 'Voir les animaux perdus', icon: '🔍' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',   label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute', label: 'Communauté',                  icon: '👥' },
    ],
  },
  {
    section: 'Mon Profil',
    icon: '👤',
    items: [
      { href: '/profil',             label: 'Modifier mon profil', icon: '✏️' },
    ],
  },
];

// Section/regroupement identiques au drawer app (eleveur_nav.dart, bloc
// catPro == 'garde') : « Mon activité pet sitting » pour l'opérationnel,
// « Administratif » pour devis/contrats/tarifs/facturation. Un item de
// l'appli reste absent ici : « Ma tournée » (pas d'équivalent web).
// « Protocoles » (/elevage/planning?profilSource=garde) a été adapté au
// pet-sitting (type de protocole restreint, pas de cheptel/reproduction,
// déclenchement manuel uniquement) et branché sur le plan garde.
const MENU_GARDE = [
  {
    section: 'Mon activité pet sitting',
    icon: '🐕',
    items: [
      { href: '/agenda',              label: 'Mon agenda',           icon: '📅' },
      { href: '/mes-rdv',             label: 'Gérer mes RDV',        icon: '🗓️' },
      { href: '/pro/creneaux',        label: 'Mes créneaux',         icon: '⏰' },
      { href: '/garde/registre',      label: 'Registre des visites', icon: '📋' },
      { href: '/mes-patients',        label: 'Mes animaux en garde', icon: '🐾' },
      { href: '/garde/cles',          label: 'Gestion des clés',     icon: '🔑' },
      { href: '/elevage/planning?profilSource=garde', label: 'Protocoles', icon: '📋', pro: true },
      { href: '/elevage/inventaire',  label: 'Inventaire',           icon: '📦', pro: true },
      { href: '/mes-taches',          label: 'Mes tâches',           icon: '✅', pro: true },
      { href: '/garde/employes',      label: 'Mes Employés',         icon: '👥', pro: true },
    ],
  },
  {
    section: 'Administratif',
    icon: '🗂️',
    items: [
      { href: '/garde/devis',          label: 'Devis',          icon: '📝' },
      { href: '/garde/contrat',        label: 'Mes contrats',   icon: '✍️' },
      { href: '/garde/tarifs-clients', label: 'Tarifs & forfaits', icon: '🏷️' },
      { href: '/elevage/facturation',  label: 'Facturation',    icon: '🧾', premium: true },
      { href: '/mes-achats', label: 'Achats & crédits', icon: '🛍️' },
    ],
  },
  {
    section: 'Mon Profil',
    icon: '👤',
    items: [
      { href: '/profil', label: 'Modifier mon profil', icon: '✏️' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',   label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute', label: 'Communauté',                  icon: '👥' },
    ],
  },
];

// Agenda & RDV (/mes-rdv) regroupe l'agenda (RDV + cours collectifs, ex-
// Planning des cours), les demandes, à venir, historique et disponibilités
// (ex-Mes créneaux). Miroir appli : eleveur_nav.dart bloc catPro == 'education'.
const MENU_EDUCATION = [
  {
    section: 'Mon espace pro',
    icon: '💼',
    items: [
      { href: '/',                   label: 'Accueil',            icon: '🏠' },
      { href: '/mes-rdv',            label: 'Agenda & RDV',       icon: '🗓️' },
      { href: '/mes-patients',       label: 'Animaux suivis',     icon: '🐾' },
      { href: '/education/bibliotheque', label: 'Bibliothèque d\'exercices', icon: '🏋️' },
      { href: '/education/prestations', label: 'Prestations & tarifs', icon: '📖' },
      { href: '/elevage/employes',   label: 'Mon équipe',         icon: '👥' },
    ],
  },
  {
    section: 'Administratif',
    icon: '🗂️',
    items: [
      { href: '/education/devis',     label: 'Devis',        icon: '📋' },
      { href: '/elevage/facturation', label: 'Mes Factures', icon: '🧾', premium: true },
      { href: '/education/contrat',    label: 'Mes Contrats', icon: '📄' },
      { href: '/mes-achats', label: 'Achats & crédits', icon: '🛍️' },
    ],
  },
  {
    section: 'Mon Profil',
    icon: '👤',
    items: [
      { href: '/profil',     label: 'Modifier mon profil', icon: '✏️' },
      { href: '/mes-taches', label: 'Mes tâches',          icon: '✅' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',    label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute',  label: 'Communauté',                  icon: '👥' },
    ],
  },
];

// Calqué sur MENU_GARDE (mêmes sections que le drawer app, eleveur_nav.dart
// bloc catPro == 'photographe').
const MENU_PHOTOGRAPHE = [
  {
    section: 'Mon activité photographe',
    icon: '📷',
    items: [
      { href: '/agenda',              label: 'Mon agenda',       icon: '📅' },
      { href: '/mes-rdv',             label: 'Gérer mes RDV',    icon: '🗓️' },
      { href: '/pro/creneaux',        label: 'Mes créneaux',     icon: '⏰' },
      { href: '/photographe/galeries', label: 'Mes galeries clients', icon: '🖼️' },
      { href: '/photographe/portfolio', label: 'Mon portfolio',  icon: '🎞️' },
      { href: '/photographe/clients', label: 'Mes clients et suivi', icon: '👥' },
      { href: '/photographe/prestations', label: 'Mes prestations', icon: '📷' },
      { href: '/photographe/dashboard',   label: 'Statistiques',   icon: '📊' },
    ],
  },
  {
    section: 'Administratif',
    icon: '🗂️',
    items: [
      { href: '/photographe/devis',   label: 'Devis',        icon: '📝' },
      { href: '/photographe/contrat', label: 'Mes contrats', icon: '✍️' },
      { href: '/elevage/facturation', label: 'Facturation',  icon: '🧾', premium: true },
      { href: '/mes-achats', label: 'Achats & crédits', icon: '🛍️' },
    ],
  },
  {
    section: 'Mon Profil',
    icon: '👤',
    items: [
      { href: '/profil', label: 'Modifier mon profil', icon: '✏️' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',   label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute', label: 'Communauté',                  icon: '👥' },
    ],
  },
];

// Calqué sur MENU_PHOTOGRAPHE (mêmes sections que le drawer app,
// eleveur_nav.dart bloc catPro == 'toilettage').
const MENU_TOILETTAGE = [
  {
    section: 'Mon activité toilettage',
    icon: '✂️',
    items: [
      { href: '/agenda',              label: 'Mon agenda',       icon: '📅' },
      { href: '/mes-rdv',             label: 'Gérer mes RDV',    icon: '🗓️' },
      { href: '/pro/creneaux',        label: 'Mes créneaux',     icon: '⏰' },
      { href: '/mes-patients',        label: 'Mes clients',      icon: '🐾' },
      { href: '/toilettage/prestations', label: 'Mes prestations', icon: '✂️' },
      { href: '/toilettage/employes', label: 'Mes employés',     icon: '👥' },
      { href: '/toilettage/dashboard',   label: 'Tableau de bord', icon: '📊' },
    ],
  },
  {
    section: 'Administratif',
    icon: '🗂️',
    items: [
      { href: '/toilettage/devis',   label: 'Devis',        icon: '📝' },
      { href: '/toilettage/contrat', label: 'Mes contrats', icon: '✍️' },
      { href: '/elevage/facturation', label: 'Facturation', icon: '🧾', premium: true },
      { href: '/mes-achats', label: 'Achats & crédits', icon: '🛍️' },
    ],
  },
  {
    section: 'Mon Profil',
    icon: '👤',
    items: [
      { href: '/profil', label: 'Modifier mon profil', icon: '✏️' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',   label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute', label: 'Communauté',                  icon: '👥' },
    ],
  },
];

// Menu de l'association regroupé par usage (refonte) : mêmes entrées
// qu'avant, rien de supprimé, chaque lien vers la même page.
const MENU_ASSOCIATION = [
  {
    section: 'Gestion des animaux',
    icon: '🐾',
    items: [
      { href: '/association/animaux',                    label: 'Mes animaux',           icon: '🐾' },
      { href: '/association/familles-accueil',           label: "Familles d'accueil",   icon: '🏡' },
      { href: '/association/chenil',                     label: 'Affectation des hébergements', icon: '🗓️' },
      { href: '/association/registre-entree-sortie',     label: 'Entrées / Sorties',     icon: '📂' },
    ],
  },
  {
    section: 'Santé & protocoles',
    icon: '🏥',
    items: [
      { href: '/association/planning',                   label: 'Protocoles',            icon: '📅' },
      { href: '/association/registre-sanitaire',         label: 'Suivi sanitaire',       icon: '🏥' },
    ],
  },
  {
    section: 'Organisation',
    icon: '🗓️',
    items: [
      { href: '/association/agenda', label: 'Agenda',    icon: '🗓️' },
      // RDV de visite d'adoption pris sur les annonces (miroir appli).
      { href: '/mes-rdv',            label: 'Mon agenda RDV',   icon: '📅' },
      { href: '/pro/creneaux',       label: 'Mes créneaux de visite', icon: '⏰' },
      { href: '/mes-taches',         label: 'Mes tâches', icon: '✅' },
      { href: '/association/equipe', label: 'Mes employés et bénévoles', icon: '👥' },
      { href: '/association/inventaire', label: 'Inventaire', icon: '📦' },
    ],
  },
  {
    section: 'Annonces',
    icon: '📢',
    items: [
      { href: '/association/annonces',       label: 'Mes annonces',         icon: '📣' },
      { href: '/association/annonces/creer', label: 'Nouvelle annonce',     icon: '➕' },
      { href: '/annonces',                   label: 'Trouver un compagnon', icon: '❤️' },
    ],
  },
  {
    section: 'Administration',
    icon: '📁',
    items: [
      { href: '/association/contrat',               label: "Contrats d'adoption", icon: '📋' },
      { href: '/association/certificat-engagement', label: 'Certificats',           icon: '✍️' },
      { href: '/association/facturation',           label: 'Facturation',           icon: '🧾' },
      { href: '/mes-achats', label: 'Achats & crédits', icon: '🛍️' },
    ],
  },
  {
    section: 'Animaux perdus / trouvés',
    icon: '🔍',
    items: [
      { href: '/mes-alertes',    label: 'Gérer mes alertes',       icon: '🔔' },
      { href: '/animaux-perdus', label: 'Voir les animaux perdus', icon: '🔍' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',    label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute',  label: 'Communauté',                  icon: '👥' },
    ],
  },
];


const MENU_PARTICULIER = [
  {
    section: 'Mon Profil',
    icon: '👤',
    items: [
      { href: '/profil',              label: 'Mon Profil',         icon: '👤' },
      { href: '/mes-animaux',         label: 'Mes Animaux',        icon: '🐾' },
      { href: '/mes-animaux-acquis',  label: 'Mes Animaux Acquis', icon: '🤝' },
      { href: '/agenda',              label: 'Mon Agenda',         icon: '🗓️' },
      { href: '/mes-taches',          label: 'Mes tâches',         icon: '✅' },
      { href: '/mes-sejours',         label: 'Mes séjours en pension', icon: '🏡' },
      { href: '/mes-galeries',        label: 'Mes galeries photo', icon: '🖼️' },
      { href: '/demande-influenceur', label: 'Badge Influenceur',  icon: '⭐' },
    ],
  },
  {
    section: 'Administratif',
    icon: '📄',
    items: [
      { href: '/mes-contrats', label: 'Mes Contrats', icon: '📄' },
      { href: '/mes-factures', label: 'Mes Factures', icon: '🧾' },
      { href: '/mes-achats',   label: 'Abonnements & achats', icon: '⭐' },
    ],
  },
  {
    section: 'Animaux perdus / trouvés',
    icon: '🔍',
    items: [
      { href: '/mes-alertes',    label: 'Gérer mes alertes',       icon: '🔔' },
      { href: '/animaux-perdus', label: 'Voir les animaux perdus', icon: '🔍' },
    ],
  },
  {
    section: 'Annonces',
    icon: '📢',
    items: [
      { href: '/annonces',      label: 'Trouver un compagnon', icon: '❤️' },
      { href: '/adoptions',     label: 'Adoptions',            icon: '💚' },
      { href: '/elevages',      label: 'Élevages',             icon: '🏡' },
      { href: '/associations',  label: 'Associations',         icon: '🏠' },
    ],
  },
  {
    section: 'Annuaire & Communauté',
    icon: '🔎',
    items: [
      { href: '/services',   label: 'Annuaire des professionnels', icon: '🔎' },
      { href: '/communaute', label: 'Communauté',                  icon: '👥' },
    ],
  },
];

// ── Mots-clés de recherche rapide (loupe) — par href ────────────────────────
// Synonymes / termes courants pour retrouver une fonctionnalité sans fouiller
// le menu. Fusionnés à l'index au moment de la recherche.
const SEARCH_KEYWORDS: Record<string, string[]> = {
  '/elevage/import-icad': ['icad', 'i-cad', 'import', 'csv', 'puce', 'identification', 'fichier', 'mise a jour'],
  '/photographe/clients': ['clients', 'suivi', 'a traiter', 'travail', 'facture', 'contrat', 'devis', 'selection', 'retouche'],
  '/photographe/portfolio': ['portfolio', 'realisations', 'book', 'photos publiques', 'vitrine', 'couverture'],
  '/photographe/galeries': ['galerie', 'galeries', 'photos clients', 'livraison', 'selection', 'partage', 'album', 'apercus'],
  '/mes-sejours': ['pension', 'sejour', 'reservation', 'vacances', 'demande de sejour'],
  '/mes-galeries': ['galerie', 'photos', 'photographe', 'seance photo', 'album'],
  '/mes-animaux': ['carnet de sante', 'sante', 'vaccins', 'vaccination', 'vermifuge', 'antiparasitaire', 'poids', 'courbe de poids', 'fiche animal', 'mes betes', 'chiens', 'chats', 'chirurgie', 'hospitalisation', 'traitement', 'allergie', 'radio'],
  '/elevage/agenda': ['calendrier', 'rendez-vous', 'planning', 'agenda'],
  '/elevage/planning': ['protocoles', 'vermifuge', 'soins', 'calendrier sanitaire', 'rappels'],
  '/elevage/registre-sanitaire': ['suivi sanitaire', 'registre sanitaire'],
  '/elevage/inventaire': ['stock', 'materiel', 'croquettes', 'medicaments', 'inventaire'],
  '/elevage/employes': ['salaries', 'equipe', 'personnel', 'employes'],
  '/elevage/registre-entree-sortie': ['mouvements', 'cheptel', 'entree sortie', 'registre elevage'],
  '/elevage/contrat': ['contrat de vente', 'contrat de reservation', 'cession', 'contrats'],
  '/mes-contrats': ['contrats recus', 'mes contrats'],
  '/mes-factures': ['mes factures', 'factures recues', 'facture'],
  '/elevage/facturation': ['factures', 'devis', 'tva', 'comptabilite', 'facturation'],
  '/mes-annonces': ['mes annonces', 'portees', 'chiots a vendre'],
  '/annonces/collectes': ['collecte', 'collectes', 'solidarite', 'dons', 'don', 'helloasso', 'association', 'appel aux dons', 'croquettes', 'couvertures'],
  '/annonces/objets': ['materiel', 'equipements', 'objets', 'panier', 'grille de chenil', 'parc', 'caisse de transport', 'mise bas', 'cage', 'harnais', 'foin', 'fourrage', 'tracteur', 'remorque', 'location prairie', 'parcelle', 'petites annonces', 'accessoires'],
  '/annonces/publier': ['publier une annonce', 'deposer une annonce', 'nouvelle annonce', 'publier du materiel', 'vendre du materiel', 'vendre une cage', 'vendre un panier', 'nouvelle portee', 'vendre'],
  '/mes-annonces': ['mes annonces', 'mes annonces materiel', 'mes objets'],
  '/annonces/creer': ['publier une annonce', 'deposer une annonce', 'nouvelle portee', 'vendre', 'nouvelle annonce'],
  '/annonces': ['trouver un chien', 'adopter', 'acheter', 'chiot', 'chaton', 'compagnon', 'annonces'],
  '/elevages': ['carte des elevages', 'eleveurs'],
  '/adoptions': ['adoption', 'adopter', 'refuge', 'annonces adoption'],
  '/associations': ['associations', 'refuges'],
  '/animaux-perdus': ['perdu', 'trouve', 'chat perdu', 'chien perdu', 'disparu', 'animal perdu'],
  '/mes-alertes': ['alertes perdus', 'notifications perdus', 'gerer mes alertes'],
  '/services': ['annuaire', 'professionnels', 'veterinaire', 'toiletteur', 'educateur', 'pension', 'annuaire pro'],
  '/communaute': ['groupes', 'forum', 'forums', 'balades', 'balade ludique', 'balades ludiques', 'balade canine', 'evenements', 'lieux pet-friendly', 'lieux naturels', 'dogfriendly', 'dog friendly', 'petfriends', 'promenade', 'communaute'],
  '/mes-taches': ['taches', 'todo', 'rappels', 'mes taches'],
  '/profil': ['mon profil', 'parametres', 'compte', 'modifier profil'],
  '/favoris': ['favoris', 'likes', 'mes interactions'],
  '/messages': ['messagerie', 'chat', 'conversations', 'messages'],
  '/agenda': ['agenda', 'calendrier', 'rendez-vous', 'rdv'],
  '/mes-rdv': ['demandes de rdv', 'gerer rdv', 'mes rendez-vous', 'agenda', 'planning des cours', 'cours collectifs', 'seances', 'disponibilites'],
  '/pro/creneaux': ['disponibilites', 'horaires', 'creneaux'],
  '/mes-patients': ['patients', 'animaux suivis', 'clients', 'animaux en garde'],
  '/mes-animaux-acquis': ['animaux adoptes', 'animaux achetes', 'mes acquisitions'],
  '/mes-animaux-accueil': ['animaux en accueil', 'famille d accueil'],
  '/mes-employeurs': ['mes employeurs', 'mon travail'],
  '/mes-associations': ['benevolat', 'mes associations'],
  // Pension
  '/pension/registre': ['pensionnaires', 'reservations pension', 'sejours', 'nos pensionnaires'],
  '/pension/demandes': ['acces fiche', 'demandes acces pensionnaire'],
  '/pension/sejours': ['demandes de sejour', 'reservations', 'arrhes', 'essai', 'demandes pension'],
  '/pension/chenil': ['logements', 'boxes', 'chenil', 'chatterie'],
  '/pension/planning': ['occupation', 'planning pension', 'disponibilites pension'],
  '/pension/entree-sortie': ['arrivees', 'departs', 'check-in', 'check-out', 'entree sortie pension'],
  '/pension/contrat': ['contrat pension', 'contrat de garde'],
  '/pension/factures': ['factures pension', 'facturation pension', 'acompte'],
  '/pension/tarifs': ['tarifs', 'prix', 'tarification pension'],
  '/mes-achats': ['mes achats', 'achats', 'boost', 'crédits', 'pets social', 'paiement'],
  '/pension/abonnement': ['abonnement', 'formule', 'plan pension'],
  // Garde
  '/garde/registre': ['visites', 'passages', 'registre visites'],
  '/garde/devis': ['devis garde'],
  '/garde/contrat': ['contrat garde'],
  '/garde/cles': ['cles', 'trousseau', 'gestion des cles'],
  '/mon-abonnement': ['mon abonnement', 'resilier', 'résilier', 'pause abonnement', 'suspendre', 'carte bancaire', 'factures abonnement', 'renouvellement'],
  '/garde/tarifs-clients': ['tarifs et forfaits', 'tarifs clients', 'prix garde', 'forfaits', 'packs', 'visite essai'],
  '/garde/abonnement': ['abonnement garde', 'formule garde'],
  // Éducation
  '/education/prestations': ['mes cours', 'prestations', 'tarifs', 'prix', 'bilan', 'forfaits'],
  '/education/bibliotheque': ['bibliotheque exercices', 'exercices', 'catalogue exercices', 'fiches exercices'],
  '/education/devis': ['devis', 'nouveau devis'],
  '/education/contrat': ['contrats education', 'contrat signable', 'mes contrats educateur'],
  '/education/abonnement': ['abonnement educateur', 'formule', 'ma formule'],
  // Association
  '/association': ['mon association', 'refuge'],
  '/association/animaux': ['animaux association', 'pensionnaires refuge'],
  '/association/familles-accueil': ['familles d accueil', 'fa'],
  '/association/chenil': ['hebergements', 'boxes', 'affectation hebergements'],
  '/association/planning': ['protocoles', 'soins association'],
  '/association/registre-sanitaire': ['suivi sanitaire association'],
  '/association/inventaire': ['stock', 'materiel association'],
  '/association/equipe': ['benevoles', 'employes', 'equipe association'],
  '/association/registre-entree-sortie': ['mouvements', 'entrees sorties association'],
  '/association/agenda': ['agenda association', 'calendrier association'],
  '/association/contrat': ['contrat adoption'],
  '/association/certificat-engagement': ['certificat engagement', 'certificat'],
  '/elevage/certificat-engagement': ['certificat engagement', 'certificat', 'loi 2021'],
  '/association/facturation': ['dons', 'factures', 'recus fiscaux', 'facturation association'],
  '/association/annonces': ['annonces association'],
  '/association/annonces/creer': ['nouvelle annonce adoption'],
};

// ── Helpers types profil ──────────────────────────────────────────────────────

const PRO_TYPES = new Set(['veterinaire', 'sante', 'education', 'garde', 'pension', 'toilettage', 'photographe', 'marechal_ferrant', 'taxi_animalier']);

function typeLabel(type: string): string {
  return ({
    particulier:      'Particulier',
    association:      'Association',
    eleveur:          'Éleveur',
    veterinaire:      'Vétérinaire',
    sante:            'Santé',
    education:        'Éducation',
    garde:            'Garde',
    pension:          'Pension',
    toilettage:       'Toilettage',
    photographe:      'Photographe',
    marechal_ferrant: 'Maréchal-ferrant',
    taxi_animalier:   'Taxi animalier',
    restauration:     'Hébergement / Restauration',
    petfriendly:      'Lieu Pet-Friendly',
    partenaire:       'Partenaire',
  } as Record<string, string>)[type] ?? 'Profil';
}

function typeEmoji(type: string): string {
  return ({
    particulier:      '👤',
    association:      '🐾',
    eleveur:          '🐾',
    veterinaire:      '🏥',
    sante:            '💆',
    education:        '🧠',
    garde:            '🏠',
    pension:          '🏨',
    toilettage:       '✂️',
    photographe:      '📷',
    marechal_ferrant: '🔨',
    taxi_animalier:   '🚕',
    restauration:     '🍽️',
    petfriendly:      '📍',
    partenaire:       '🤝',
  } as Record<string, string>)[type] ?? '👤';
}

// ACTIVE_PROFILE_KEY et PROFILE_CHANGE_EVENT importés depuis useActiveProfile

// ── Navigation par type de notification ──────────────────────────────────────
// `proType` (profil actif du destinataire) route les cas où le lien dépend
// du métier (ex. devis : /garde/devis vs /education/devis) — sans lui,
// c'était toujours /education/devis en dur, même pour un pet-sitter.
function getNotifUrl(n: Notif, proType?: string): string | null {
  const d = n.data ?? {};
  // Saisie du vétérinaire dans le carnet (notifyOwnerVetEntry, « vet_<acte> »).
  if (n.type.startsWith('vet_') && !n.type.startsWith('vet_access')) {
    const id = (d as Record<string, unknown>).animal_id ?? d.animalId;
    return id ? `/mes-animaux/${id}?tab=sante` : '/mes-animaux';
  }
  // Compte rendu / ordonnance d'un pro → onglet Consultations, CR mis en avant.
  if (n.type === 'compte_rendu_recu') {
    const crId = (d as Record<string, unknown>).crId;
    return d.animalId ? `/mes-animaux/${d.animalId}?tab=consultations${crId ? `&cr=${crId}` : ''}` : '/mes-animaux';
  }
  const devisPath = proType === 'garde' ? '/garde/devis' : proType === 'photographe' ? '/photographe/devis' : proType === 'toilettage' ? '/toilettage/devis' : proType === 'marechal_ferrant' ? '/marechal-ferrant/devis' : '/education/devis';
  switch (n.type) {
    // Demande d'adhésion à un groupe (admins) / réponse à ma demande.
    // Lieu pet-friendly : publié / à compléter / refusé, correction, revendication.
    case 'lieu_moderation':
      return '/animal-friendly/mes-contributions';
    // Forum : réponse ou citation → la discussion ouverte directement.
    case 'forum_reponse':
    case 'forum_mention':
      return d.sujetId ? `/communaute/forum/${d.categorie ?? 'general'}?sujet=${d.sujetId}` : '/communaute/forum';
    // Avertissement, suspension, contenu retiré : Paramètres → Avertissements.
    case 'moderation':
      return '/profil/avertissements';
    case 'groupe_demande':
    case 'groupe_accepte':
    case 'groupe_refuse':
    case 'groupe_post_attente':
    case 'groupe_post_publie':
    case 'groupe_post_refuse':
    case 'groupe_signalement':
      return d.groupe_id ? `/communaute/groupes/${d.groupe_id}${d.post_id ? `#post-${d.post_id}` : ''}` : '/communaute/groupes';
    case 'like':
      return d.annonceId
        ? `/annonces/${d.annonceId}${d.bebeIndex != null && d.bebeIndex !== '' ? `?bebe=${d.bebeIndex}` : ''}`
        : '/mes-annonces';
    case 'social_like':
    case 'social_comment':
      // Pets Social n'a pas d'interface interactive sur le site (juste cette
      // page de prévisualisation partagée) — on y amène quand même, avec un
      // bouton "Ouvrir dans l'application" pour voir/répondre au commentaire.
      return d.post_id ? `/p/${d.post_id}` : null;
    case 'social_follow':
      return d.actor_uid ? `/profil/${d.actor_uid}` : null;
    case 'petfriend_request':
    case 'petfriend_accepted': {
      // Sans le profil précis (émetteur + destinataire), la page retombait
      // sur le profil is_main de l'émetteur et sur MON profil actif du
      // moment — ce qui pouvait afficher une tout autre relation (ex. ma
      // propre demande envoyée à un autre de ses profils).
      const myPid = (n as Notif & { profile_id?: string }).profile_id;
      const qs = new URLSearchParams();
      if (d.fromProfileId) qs.set('fromProfileId', String(d.fromProfileId));
      if (myPid) qs.set('myProfileId', myPid);
      const qsStr = qs.toString();
      return d.fromUid ? `/profil/${d.fromUid}${qsStr ? `?${qsStr}` : ''}` : '/petfriends';
    }
    case 'alerte_perdu':
      return '/animaux-perdus';
    case 'chaleur':
      // Ouvre directement la fiche, onglet Repro → sous-onglet Chaleurs (1re
      // position par défaut pour une femelle) — fonctionne aussi pour
      // l'employé à qui le suivi a été confié (isEmployeOfOwner sur la page).
      return d.animalId ? `/mes-animaux/${d.animalId}?tab=repro` : '/mes-animaux';
    case 'rappel_vaccin':
      return d.animalId ? `/mes-animaux/${d.animalId}` : '/mes-animaux';
    // Document de la fiche bientôt expiré → onglet Documents.
    case 'document_expiration':
      return d.animalId ? `/mes-animaux/${d.animalId}?tab=documents` : '/mes-animaux';
    case 'sante':
      return d.animalId
        ? `/mes-animaux/${d.animalId}?tab=sante${d.table ? `&cat=${d.table}` : ''}`
        : '/mes-animaux';
    case 'annonce_expiration':
      return null; // géré par dialog (renouvellement en un clic)
    case 'cession_signature_demandee':
      return d.signingUrl ?? (d.token ? `/signer-cession/${d.token}` : null);
    case 'cession_confirmee':
    case 'cession_animal':
      return d.animalId ? `/mes-animaux/${d.animalId}?readOnly=1` : '/mes-animaux-acquis';
    case 'cession_signee_acquereur':
    case 'cession_signe_acquereur':
      return d.animalId ? `/mes-animaux/${d.animalId}` : '/mes-animaux';
    case 'cession_revoquee':
      return null;
    case 'coproprio_invitation':
    case 'coproprio_invitation_acceptee':
    case 'coproprio_invitation_refusee':
    case 'coproprio_retire':
    case 'coproprio_quitte':
    case 'coproprio_transfert_propose':
    case 'coproprio_transfert_accepte': {
      const aid = d.animal_id ?? d.animalId;
      return aid ? `/mes-animaux/${aid}` : '/mes-animaux';
    }
    case 'sterilisation_declaree':
    case 'sterilisation_a_valider':
    case 'sterilisation_rappel':
      return d.tab === 'suivi_cessions' ? '/mes-animaux?tab=suivi' : (d.animalId ? `/mes-animaux/${d.animalId}` : '/mes-animaux?tab=suivi');
    // Anniversaire d'un animal cédé : fenêtre « Envoyer mes vœux » ouverte pour CET animal.
    case 'cession_anniversaire':
      return d.animalId ? `/mes-animaux?tab=suivi&voeux=${encodeURIComponent(String(d.animalId))}` : '/mes-animaux?tab=suivi';
    case 'sterilisation_validee':
    case 'sterilisation_relance':
      return d.animalId ? `/mes-animaux/${d.animalId}` : '/mes-animaux';
    case 'morpho_bilan':
      return d.suiviId ? `/sante/suivis/${d.suiviId}` : null;
    case 'influenceur_approuve':
    case 'influenceur_refuse':
    case 'influenceur_revoque':
      return '/demande-influenceur';
    // « Contrat signé » reçu par le pro émetteur → la page contrats de son métier.
    // Anciennes notifs sans `emetteur` : déduit du profil actif (hors élevage,
    // qui peut aussi être acquéreur).
    case 'contrat_signe_complet': {
      const em = (n.data as Record<string, unknown> | undefined)?.emetteur;
      const metier = (em === true ? (d.profileType as string | undefined) ?? proType : em === false ? null : proType) ?? '';
      const pageContrats: Record<string, string> = {
        education: '/education/contrat', garde: '/garde/contrat', pension: '/pension/contrat',
        photographe: '/photographe/contrat', toilettage: '/toilettage/contrat', marechal_ferrant: '/marechal-ferrant/contrat',
        sante: '/sante/contrat', veterinaire: '/sante/contrat', association: '/association/contrat',
      };
      if (em === true && metier === 'eleveur') return d.token ? `/elevage/contrat?doc=${d.token}` : '/elevage/contrat';
      if (pageContrats[metier]) return pageContrats[metier];
      return d.token ? `/mes-contrats?doc=${d.token}` : '/mes-contrats';
    }
    // Reçues par l'acquéreur → sa page « Mes contrats » (pas le lien de signature brut)
    case 'contrat_signe_eleveur':
    case 'contrat_invite':
    case 'contrat_a_signer':
      return d.token ? `/mes-contrats?doc=${d.token}` : '/mes-contrats';
    // Certificat d'engagement — à signer (acquéreur) OU signé (cédant)
    case 'certificat_a_signer':
    case 'certificat_signe':
      return d.url ?? (d.token ? `/certificat/${d.token}` : '/elevage/certificat-engagement');
    // Reçues par le vendeur / éleveur
    case 'contrat_saillie_invite':
      return d.url ?? d.signingUrl ?? (d.token ? `/signer-contrat/${d.token}` : '/elevage/contrat');
    case 'contrat_signe_acquereur':
      return d.token ? `/elevage/contrat?doc=${d.token}` : '/elevage/contrat';
    case 'contrat_refuse':
    case 'contrat_expire':
      return '/elevage/contrat';
    case 'pension_acces':
      return null; // géré par dialog
    case 'pension_acces_reponse':
      return d.approved === 'true' && d.animalId ? `/mes-animaux/${d.animalId}` : null;
    case 'pension_journal':
      return d.animalId ? `/mes-animaux/${d.animalId}` : '/mes-animaux';
    case 'pension_journal_reply':
      return d.animalId ? `/pension/fiche/${d.animalId}` : '/pension/registre';
    case 'facture_pension':
      return d.url ?? null;
    case 'education_rapport':
    case 'education_objectif_acquis':
    case 'education_exercice_assigne':
    case 'education_exercice_rappel':
    case 'education_bilan':
    case 'education_forfait_bas':
    case 'education_attestation':
      return d.url ?? (d.animalId ? `/mes-animaux/${d.animalId}?tab=education` : '/mes-animaux');
    case 'education_retour_exercice':
      return d.url ?? (d.animalId ? `/mes-patients/${d.animalId}` : '/mes-patients');
    case 'avis_demande':
      return d.url ?? (d.pro_uid ? `/services/pro/${d.pro_uid}?avis=1${d.pro_profile_id ? `&profileId=${d.pro_profile_id}` : ''}` : null);
    case 'new_avis_pro':
      // Nouvel avis / avis modifié (reçu par le pro) : ses avis, sur sa vitrine.
      return d.pro_uid ? `/services/pro/${d.pro_uid}?avis=1${d.pro_profile_id ? `&profileId=${d.pro_profile_id}` : ''}` : null;
    case 'cours_collectif_inscription':
      return d.coursId ? `/mes-rdv?onglet=agenda&coursId=${d.coursId}` : '/mes-rdv?onglet=agenda';
    case 'devis_recu':
      // Nouveau : le devis est un contrat signable (d.url = /signer-contrat/<token>)
      return d.url ?? (d.token ? `/devis/${d.token}` : devisPath);
    case 'devis_accepte':
    case 'devis_refuse':
      return devisPath;
    case 'rdv_demande':
      // Employé de clinique : la demande se traite depuis Mes Employeurs.
      return d.clinique_profile_id ? '/mes-employeurs' : '/mes-rdv';
    case 'rdv_contre_proposition':
    case 'rdv_annule_client':
      return '/mes-rdv';
    case 'rdv_consignes':
      return d.url ?? '/agenda';
    // Séjours en pension : la pension voit ses demandes sur son accueil ; le client sa liste.
    case 'pension_demande_sejour':
    case 'pension_demande_annulee':
      return '/';
    case 'pension_sejour_accepte':
    case 'pension_sejour_refuse':
    case 'pension_rappel_passage':
      return '/mes-sejours';
    // Sortie de pension en retard : le registre, pour enregistrer la sortie.
    case 'pension_sortie':
      return '/pension/registre';
    case 'rdv_consignes_recues':
      return d.rdv_id ? `/mes-rdv?onglet=a_venir&rdv=${d.rdv_id}` : '/mes-rdv';
    case 'rdv_confirme':
    case 'rdv_modifie':
    case 'rdv_refuse':
    case 'rdv_annule':
    case 'rdv_rappel':
    // Intervention : consignes, réveil, prêt, heure de récupération (agenda du client).
    case 'rdv_consignes_preop':
    case 'intervention_suivi':
      return '/agenda';
    case 'cours_collectif_rappel':
    case 'cours_collectif_place_liberee':
    case 'cours_collectif_confirme':
    case 'cours_collectif_refuse':
      return '/mes-rdv?onglet=agenda';
    case 'promenade_join':
    case 'promenade_accepte':
    case 'promenade_refuse':
    case 'promenade_annulee':
    case 'promenade_modifiee':
      return d.promenadeId ? `/promenades/${d.promenadeId}` : '/promenades';
    case 'cogerance_invitation':
    case 'cogerance_acceptee':
    case 'cogerance_refusee':
    case 'cogerance_resiliee':
      return '/elevage/cogerance';
    case 'employee_invite':
    case 'tache':
      return '/mes-employeurs';
    case 'tache_assignee':
      return '/mes-taches';
    // Toilettage terminé (prévenu par le salon) → fiche de l'animal.
    case 'toilettage_pret':
      return d.animalId ? `/mes-animaux/${d.animalId}` : null;
    // Galerie photo partagée par un photographe → galerie privée.
    // Récupération d'animal : demande reçue (élevage) / réponse / fiche récupérée.
    case 'animal_recuperation':
      return '/mes-animaux/recuperations';
    case 'animal_recuperation_reponse':
    case 'animal_recupere':
      return d.animalId ? `/mes-animaux/${d.animalId}` : '/mes-animaux';
    case 'galerie_disponible':
    case 'galerie_livree':
    case 'galerie_expiration':
      return d.albumId ? `/galerie/${d.albumId}` : '/mes-galeries';
    // Sélection confirmée par le client → gestion de la galerie (photographe).
    case 'galerie_selection_recue':
      return d.albumId ? `/photographe/galeries/${d.albumId}` : '/photographe/galeries';
    // Compte rendu de toilettage partagé → onglet Consultations de l'animal.
    case 'toilettage_cr':
      return d.animalId ? `/mes-animaux/${d.animalId}?tab=consultations` : null;
    // Fin d'abonnement / d'essai gratuit (functions/abonnements.js) → abonnement du métier.
    // Pause, résiliation, prélèvement refusé, rappel de renouvellement.
    case 'abonnement_gestion':
      return '/mon-abonnement';
    case 'abonnement_expiration': {
      const p = String(d.profilType ?? '');
      const routes: Record<string, string> = {
        garde: '/garde/abonnement', pension: '/pension/abonnement', education: '/education/abonnement',
        veterinaire: '/veterinaire/abonnement', sante: '/sante/abonnement', marechal_ferrant: '/marechal-ferrant/abonnement',
        toilettage: '/toilettage/abonnement', photographe: '/photographe/abonnement',
      };
      return routes[p] ?? '/abonnement';
    }
    case 'sante_vet':
      return d.animalId ? `/mes-animaux/${d.animalId}` : null;
    // Chirurgie prévue : le vétérinaire ouvre sa fiche patient, le propriétaire la santé de l'animal.
    case 'chirurgie_prevue':
      return d.animalId ? (proType === 'veterinaire' ? `/mes-patients/${d.animalId}` : `/mes-animaux/${d.animalId}?cat=chirurgies`) : null;
    case 'vet_access_reponse':
      return '/mes-patients';
    case 'profil_en_attente':
    case 'profil_valide':
      return '/profil';
    // Refus : Mes contributions (motif, « Modifier et renvoyer », « Supprimer »).
    case 'lieu_naturel_refuse':
    case 'lieu_naturel_retrait':
    case 'amenity_refuse':
    case 'photo_lieu_refusee':
      return '/lieux-naturels/mes-contributions';
    case 'lieu_naturel_valide':
    case 'amenity_valide':
    case 'photo_lieu_validee':
      return d.lieuId ? `/lieux-naturels/${d.lieuId}` : '/lieux-naturels';
    default:
      return null;
  }
}

// ── Composant Header ──────────────────────────────────────────────────────────

export default function Header() {
  const { user, userData, loading, availableProfiles: authProfiles, activeProfileId: authActiveId, setActiveProfileId: authSetActiveId } = useAuth();
  const [menuOpen, setMenuOpen] = useState(false);
  const [searchOpen, setSearchOpen] = useState(false);
  const [dropdownOpen, setDropdownOpen] = useState(false);
  const [guestMoreOpen, setGuestMoreOpen] = useState(false);
  // Rubrique ouverte de la barre du particulier (une seule à la fois).
  const [navGroupe, setNavGroupe] = useState<string | null>(null);
  const navGroupesRef = useRef<HTMLElement>(null);
  const guestMoreRef = useRef<HTMLDivElement>(null);
  const [bellOpen, setBellOpen] = useState(false);
  const [expandedSections, setExpandedSections] = useState<Record<string, boolean>>({});
  const [notifs, setNotifs] = useState<Notif[]>([]);
  const [unreadMessages, setUnreadMessages] = useState(0);
  const [unreadByProfile, setUnreadByProfile] = useState<Record<string, number>>({});
  const [pensionDialog, setPensionDialog] = useState<Notif | null>(null);
  const [renewDialog, setRenewDialog] = useState<Notif | null>(null);
  // Rappels regroupés (protocoles du jour, chaleurs de plusieurs femelles).
  const [groupeDialog, setGroupeDialog] = useState<Notif | null>(null);
  // Profile switching — utilise directement les profils chargés par AuthContext
  const profiles: UserProfile[] = authProfiles as unknown as UserProfile[];
  const [isFa, setIsFa] = useState(false);
  const [isEmploye, setIsEmploye] = useState(false);
  const [isBenevole, setIsBenevole] = useState(false);
  const activeProfileId = authActiveId;
  // Bulle rouge « nouvelle facture » (Administratif → Mes Factures) — même
  // profil que /mes-factures (useActiveProfile).
  const profilFactures = useActiveProfile();
  const [facturesNonVues, setFacturesNonVues] = useState(0);
  // Avertissement de modération pas encore vu : bulle rouge sur l'accès aux paramètres (/profil).
  const avertissementsNonVus = useAvertissementsNonVus(user?.uid);
  const pastilleAvertissements = avertissementsNonVus > 0 && (
    <span className="min-w-[18px] h-[18px] px-1 rounded-full bg-red-500 text-white text-[10px] font-bold flex items-center justify-center"
      aria-label="Nouvel avertissement de la modération">{avertissementsNonVus}</span>
  );
  useEffect(() => {
    if (!user?.uid) return;
    const uid = user.uid;
    let actif = true;
    const maj = () => { compterFacturesNonVues(uid, profilFactures).then(n => { if (actif) setFacturesNonVues(n); }); };
    maj();
    window.addEventListener(FACTURES_VUES_EVENT, maj);
    const t = setInterval(maj, 120000);
    return () => { actif = false; window.removeEventListener(FACTURES_VUES_EVENT, maj); clearInterval(t); };
  }, [user?.uid, profilFactures]);
  const cachedProfileType: string | null =
    typeof window !== 'undefined' ? (localStorage.getItem(ACTIVE_PROFILE_TYPE_KEY) ?? null) : null;
  const [profileSwitcherOpen, setProfileSwitcherOpen] = useState(false);
  const dropdownRef = useRef<HTMLDivElement>(null);
  const bellRef = useRef<HTMLDivElement>(null);
  // Sélecteur de profils et menu de navigation : deux menus indépendants
  // (ouvrir l'un ferme l'autre). Refs pour la fermeture au clic extérieur.
  const profilRef = useRef<HTMLDivElement>(null);
  const profilMobileRef = useRef<HTMLDivElement>(null);
  const panneauProfilMobileRef = useRef<HTMLDivElement>(null);
  const menuMobileBoutonRef = useRef<HTMLButtonElement>(null);
  const menuMobileRef = useRef<HTMLDivElement>(null);
  function basculerProfils() {
    const ouvrir = !profileSwitcherOpen;
    setDropdownOpen(false); setMenuOpen(false); setBellOpen(false);
    setProfileSwitcherOpen(ouvrir);
  }
  function basculerMenu() {
    const ouvrir = !dropdownOpen;
    setProfileSwitcherOpen(false); setBellOpen(false);
    setDropdownOpen(ouvrir);
  }
  function basculerMenuMobile() {
    const ouvrir = !menuOpen;
    setProfileSwitcherOpen(false);
    setMenuOpen(ouvrir);
  }
  const router = useRouter();
  const pathname = usePathname();
  const { plan: eleveurPlan } = usePlan();
  const { plan: pensionPlan } = usePensionPlan();
  const { plan: gardePlan } = usePlanGarde();

  // ── Effective profile data (primary or secondary) ─────────────────────────
  const activeProfile = profiles.find(p => p.id === activeProfileId) ?? null;

  // Si un profil secondaire est sélectionné (activeProfileId non vide) mais que les
  // profils ne sont pas encore chargés depuis Supabase, on utilise le type mis en cache
  // dans localStorage pour éviter de tomber sur les données du profil primaire.
  const resolvedProfileType: string | null =
    activeProfile?.profile_type ??
    (activeProfileId && !activeProfile ? cachedProfileType : null);

  const effectiveIsAssociation =
    (resolvedProfileType === 'association') ||
    (!resolvedProfileType && userData?.isAssociation === true);

  const effectiveType = resolvedProfileType ?? (
    userData?.isPro ? (userData?.catPro ?? 'sante')
    : userData?.isAssociation ? 'association'
    : (userData?.isElevage ? 'eleveur' : 'particulier')
  );
  const effectiveIsEleveur = resolvedProfileType
    ? (resolvedProfileType === 'eleveur' || PRO_TYPES.has(resolvedProfileType))
    : userData?.isElevage === true;
  const effectiveIsPension = resolvedProfileType
    ? resolvedProfileType === 'pension'
    : (userData?.isPro === true && userData?.catPro === 'pension');
  const effectiveIsEducation = resolvedProfileType
    ? resolvedProfileType === 'education'
    : (userData?.isPro === true && userData?.catPro === 'education');
  const effectiveIsGarde = resolvedProfileType
    ? resolvedProfileType === 'garde'
    : (userData?.isPro === true && userData?.catPro === 'garde');
  const effectiveIsPhotographe = resolvedProfileType
    ? resolvedProfileType === 'photographe'
    : (userData?.isPro === true && userData?.catPro === 'photographe');
  const effectiveIsToilettage = resolvedProfileType
    ? resolvedProfileType === 'toilettage'
    : (userData?.isPro === true && userData?.catPro === 'toilettage');
  const effectiveIsMarechal = resolvedProfileType
    ? resolvedProfileType === 'marechal_ferrant'
    : (userData?.isPro === true && userData?.catPro === 'marechal_ferrant');
  // Détection pro primaire (userData.isPro = true, aucun profil secondaire actif)
  const isPrimaryPro = !resolvedProfileType && userData?.isPro === true;
  const primaryCatPro = userData?.catPro ?? '';

  const effectiveIsVet = !!(resolvedProfileType === 'veterinaire' || resolvedProfileType === 'sante' || resolvedProfileType === 'marechal_ferrant' ||
    activeProfile?.cat_pro === 'veterinaire' || activeProfile?.cat_pro === 'sante' || activeProfile?.cat_pro === 'marechal_ferrant'
  ) || (isPrimaryPro && (primaryCatPro === 'veterinaire' || primaryCatPro === 'sante' || primaryCatPro === 'marechal_ferrant'));

  // Métiers sans variable de plan dédiée (véto/santé/toilettage/maréchal-
  // ferrant/photographe/éducateur) — un seul hook générique paramétré par le
  // métier réellement actif, plutôt que 6 hooks quasi identiques. Sans ça, le
  // badge Premium du drawer ne s'affichait jamais pour ces métiers (l'item
  // restait toujours cliquable, même sans abonnement payant).
  const otherProfilType = effectiveType in PROFESSION_TOP_TIER ? effectiveType : '';
  const { planCode: otherPlan } = useProfessionPlanCode(otherProfilType);

  const primaryDisplayName = userData?.nameElevage ?? userData?.firstname ?? user?.email ?? '';
  const primaryAvatar = userData?.profilePictureUrlElevage ?? userData?.profilePictureUrl ?? null;

  const effectiveDisplayName = activeProfile
    ? (activeProfile.nom ?? activeProfile.profile_label ?? activeProfile.name_elevage ?? primaryDisplayName)
    : primaryDisplayName;
  // Profil secondaire sans photo : vide, jamais la photo du profil principal.
  const effectiveAvatar = activeProfile && !activeProfile.is_main
    ? (activeProfile.avatar_url || null)
    : (activeProfile?.avatar_url || primaryAvatar);

  const effectiveIsPro = activeProfile
    ? PRO_TYPES.has(activeProfile.profile_type)
    : userData?.isPro === true;

  // Tout profil pro actif (secondaire ou primaire)
  const isSecondaryPro = !!(activeProfile && PRO_TYPES.has(activeProfile.profile_type));
  const isEffectivelyPro = isSecondaryPro || isPrimaryPro;
  const navLinks = loading || !user ? NAV_GUEST
    : isEffectivelyPro ? (effectiveIsVet ? NAV_VET : effectiveIsPension ? NAV_PENSION : effectiveIsEducation ? NAV_EDUCATION : NAV_PRO)
    : effectiveIsAssociation ? NAV_ASSOCIATION
    : effectiveIsEleveur ? NAV_ELEVEUR
    : NAV_PARTICULIER;
  const baseMenuParticulier = MENU_PARTICULIER.map(sec => {
    if (isFa && sec.section === 'Mon Profil') {
      return { ...sec, items: [...sec.items, { href: '/mes-animaux-accueil', label: 'Animaux en accueil', icon: '🏡' }] };
    }
    return sec;
  });
  const baseMenuSections = isEffectivelyPro
    ? (effectiveIsPension ? MENU_PENSION : effectiveIsMarechal ? MENU_MARECHAL : effectiveIsVet ? MENU_VET : effectiveIsEducation ? MENU_EDUCATION : effectiveIsGarde ? MENU_GARDE : effectiveIsPhotographe ? MENU_PHOTOGRAPHE : effectiveIsToilettage ? MENU_TOILETTAGE : MENU_PRO)
    : effectiveIsAssociation ? MENU_ASSOCIATION
    : effectiveIsEleveur ? MENU_ELEVEUR
    : baseMenuParticulier;
  // "Mes employeurs"/"Mes associations" ne concerne que le profil particulier
  // (on ne peut être employé/bénévole qu'en tant que particulier — jamais en
  // tant que profil pro/éleveur/association).
  const withEmployeurs = (effectiveType === 'particulier' && (isEmploye || isBenevole))
    ? baseMenuSections.map((sec, i) => i === 0
        ? {
            ...sec,
            items: [
              ...sec.items,
              ...(isEmploye ? [{ href: '/mes-employeurs', label: 'Mes employeurs', icon: '🏡' }] : []),
              ...(isBenevole ? [{ href: '/mes-associations', label: 'Mes associations', icon: '🏠' }] : []),
            ],
          }
        : sec)
    : baseMenuSections;
  // « Mon abonnement » pour les profils qui partagent un menu générique
  // (MENU_VET couvre véto/santé/maréchal-ferrant, MENU_PRO couvre
  // toilettage/photographe/taxi) — pension/garde/éducateur ont déjà leur
  // lien dans leur propre menu dédié. Le href dépend du sous-type réel,
  // pas du menu (trois profils différents partagent MENU_VET).
  const ABONNEMENT_HREF: Record<string, string> = {
    veterinaire: '/veterinaire/abonnement',
    sante: '/sante/abonnement',
    marechal_ferrant: '/marechal-ferrant/abonnement',
    toilettage: '/toilettage/abonnement',
    photographe: '/photographe/abonnement',
  };
  const effectiveSubCatPro = resolvedProfileType || (isPrimaryPro ? primaryCatPro : '');
  const abonnementHref = ABONNEMENT_HREF[effectiveSubCatPro];
  // Santé / vétérinaire : menu en MIROIR de l'appli (eleveur_nav.dart) —
  // « Mon activité santé / vétérinaire » (… Mes suivis pour santé, puis Mon
  // abonnement) puis « Administratif ».
  const isSanteOuVet = effectiveSubCatPro === 'sante' || effectiveSubCatPro === 'veterinaire';
  // « Mes suivis » (suivi morphologique — santé/ostéo·kiné uniquement,
  // dans "Mon Activité" comme côté appli, pas verrouillé par plan).
  const withSuivisAvantAbo = (effectiveSubCatPro === 'sante')
    ? withEmployeurs.map((sec, i) => i === 0
        ? { ...sec, items: [...sec.items, { href: '/sante/suivis', label: 'Mes consultations', icon: '🦴' }] }
        : sec)
    : withEmployeurs;
  // « Mon abonnement » est regroupé avec « Tarifs et abonnement » (section
  // « Mon Profil », voir tarifsHref) — miroir appli.
  const withAbonnement = withSuivisAvantAbo;
  const withSanteSuivis = isSanteOuVet
    ? withAbonnement.map((sec, i) => i === 0
        ? { ...sec, section: effectiveSubCatPro === 'sante' ? 'Mon activité santé' : 'Mon activité vétérinaire' }
        : sec)
    : withAbonnement;
  // « Mes Contrats » (santé/ostéo·kiné uniquement — MENU_VET est aussi
  // partagé par véto/maréchal-ferrant, qui n'ont pas cette fonctionnalité).
  const withSanteContrats = (effectiveSubCatPro === 'sante')
    ? withSanteSuivis.map((sec, i) => i === 1
        ? { ...sec, items: [...sec.items, { href: '/sante/contrat', label: 'Mes Contrats', icon: '📄', premium: true }] }
        : sec)
    : withSanteSuivis;
  // Vétérinaire (miroir appli) : équipe, CR à valider, salles, pharmacie.
  const withVetoClinique = (effectiveSubCatPro === 'veterinaire')
    ? withSanteContrats.map((sec, i) => i === 0
        ? { ...sec, items: [...sec.items,
            // formule : formule véto minimale (grisé + étiquette sinon).
            // Grille de tarifs : base des factures de consultation.
            { href: '/profil#tarifs', label: 'Mes tarifs', icon: '€' },
            { href: '/veterinaire/comptes-rendus', label: 'Comptes rendus à valider', icon: '📝', formule: 'avance' },
            { href: '/veterinaire/inventaire', label: 'Inventaire & pharmacie', icon: '💊', formule: 'avance' },
            { href: '/veterinaire/salles', label: 'Salles & motifs', icon: '🚪', formule: 'clinique' },
            { href: '/elevage/employes', label: 'Mon équipe', icon: '👥', formule: 'avance' },
          ] }
        : sec)
    : withSanteContrats;
  // « Achats & crédits » : la page renvoie vers « Mon abonnement » du profil
  // (miroir de l'appli, MesAchatsPage(abonnement: …)). Pas d'abonnement pour
  // une association. Attention : effectiveIsEleveur inclut pension/garde.
  const aboHrefAchats = effectiveIsAssociation ? null
    : effectiveIsPension ? '/pension/abonnement'
    : effectiveIsGarde ? '/garde/abonnement'
    : effectiveIsEducation ? '/education/abonnement'
    : abonnementHref ?? (effectiveIsEleveur ? '/abonnement' : null);
  // « Guide de démarrage » dans la section Mon Profil de chaque menu
  // (miroir appli : menu particulier + Paramètres) — rouvre l'onboarding.
  // « Tarifs et abonnement » : page des tarifs ouverte sur les offres du
  // profil actif (déplacée depuis « Annuaire & Communauté »). Miroir appli :
  // entrée du même nom dans « Mon Profil » (eleveur_nav.dart).
  // Regroupe l'ancien « Mon abonnement » : page d'abonnement du métier actif
  // (formules, tarifs et gestion de l'abonnement, inchangée). Association et
  // particulier n'ont pas d'abonnement : la page des tarifs filtrée sur leur
  // offre. Aucun autre profil n'a d'offre : pas d'entrée.
  const ABO_PAR_TYPE: Record<string, string> = {
    ...ABONNEMENT_HREF,
    eleveur: '/abonnement',
    restauration: '/abonnement',
    pension: '/pension/abonnement',
    garde: '/garde/abonnement',
    education: '/education/abonnement',
  };
  const tarifsHref: string | null = ABO_PAR_TYPE[effectiveType]
    ?? (effectiveType === 'association' || effectiveType === 'particulier' ? `/tarifs?metier=${effectiveType}` : null);
  const withGuide = withVetoClinique.map(sec => sec.section === 'Mon Profil'
    ? { ...sec, items: [...sec.items,
        ...(tarifsHref ? [{ href: tarifsHref, label: 'Tarifs et abonnement', icon: '💶' }] : []),
        { href: '/guide', label: 'Guide de démarrage', icon: '🚩' }] }
    : sec);
  const withAchats = withGuide.map(sec => ({
    ...sec,
    items: sec.items.map(it => it.href === '/mes-achats' && aboHrefAchats
      ? { ...it, href: `/mes-achats?abo=${encodeURIComponent(aboHrefAchats)}` }
      : it),
  }));
  // Menu « Annonces » unique — Mes annonces, Trouver un animal, Matériel &
  // équipements (miroir appli : menu_annonces.dart) — pour tous les profils : il remplace l'ancienne section « Annonces » du profil et
  // l'ancien bloc « Petites annonces (matériel) ». Les entrées propres à un
  // profil qui n'en font pas partie (ex. Adoptions, Associations) sont
  // conservées à la suite ; « Mes annonces » pointe vers la page du profil.
  // Pas d'entrée « Publier une annonce » : on publie depuis « Mes annonces »
  // (bouton unique, choix du type dont le matériel). Miroir appli : menu_annonces.dart.
  const droitsAnn = droitsAnnonces(effectiveType);
  const itemsAnnonces = [
    { href: droitsAnn.mesAnnonces, label: 'Mes annonces',           icon: '📋' },
    // Animaux, élevages et associations en onglets, avec Liste / Fil / Carte.
    { href: '/annonces',           label: 'Trouver un animal',      icon: '❤️' },
    // Consultation du matériel des autres ; le sien se gère dans Mes annonces.
    { href: '/annonces/objets',    label: 'Matériel & équipements', icon: '📦' },
    // Appels aux dons des associations (consultation et participation pour tous).
    { href: '/annonces/collectes', label: 'Collectes & solidarité', icon: '💚' },
  ];
  const REMPLACES = new Set(['/mes-annonces', '/annonces/publier', '/elevages', '/associations', '/adoptions', '/annonces/feed', '/annonces/carte', '/annonces/creer', '/annonces/creer-cheval', '/association/annonces', '/association/annonces/creer', '/mes-annonces-materiel', '/annonces/creer-objet']);
  const ancienneAnnonces = withAchats.find(sec => sec.section === 'Annonces');
  const sectionAnnonces = {
    section: 'Annonces',
    icon: '📢',
    items: [
      ...itemsAnnonces,
      ...((ancienneAnnonces?.items ?? []) as { href: string }[])
        .filter(it => !REMPLACES.has(it.href) && !itemsAnnonces.some(n => n.href === it.href)),
    ],
  };
  const sansAnnonces = withAchats.filter(sec => sec.section !== 'Annonces');
  const posAncienne = withAchats.findIndex(sec => sec.section === 'Annonces');
  const posAnnuaire = sansAnnonces.findIndex(sec => sec.section === 'Annuaire & Communauté');
  const posAnnonces = posAncienne >= 0 ? posAncienne : posAnnuaire >= 0 ? posAnnuaire : sansAnnonces.length;
  // Espace employé d'une clinique : ses RDV, ses patients, les comptes rendus
  // à valider — rien de la gestion de la clinique (équipe, salles, tarifs,
  // factures, abonnement, profil). Miroir appli : « Mon activité à la clinique ».
  const espaceClinique = (activeProfile as { _is_employe_clinique?: boolean } | undefined)?._is_employe_clinique === true;
  const menuSections = user && espaceClinique
    ? [
        { section: 'Mon activité à la clinique', icon: '🩺', items: [
          { href: '/mes-rdv',                   label: 'Gérer mes RDV',            icon: '🗓️' },
          { href: '/mes-patients',              label: 'Mes patients',             icon: '🐾' },
          { href: '/veterinaire/comptes-rendus', label: 'Comptes rendus à valider', icon: '📝' },
        ] },
        { section: 'Annuaire & Communauté', icon: '🔎', items: [
          { href: '/services',   label: 'Annuaire des professionnels', icon: '🔎' },
          { href: '/communaute', label: 'Communauté',                  icon: '👥' },
        ] },
      ]
    : user
    ? [...sansAnnonces.slice(0, posAnnonces), sectionAnnonces, ...sansAnnonces.slice(posAnnonces)]
    : withAchats;
  // Entrée active = la plus précise (ex. /annonces/objets plutôt que /annonces).
  const hrefsMenu = menuSections.flatMap(sec => (sec.items as { href: string }[]).map(i => i.href));
  const actifMenu = (href: string) => isActive(href)
    && !hrefsMenu.some(h => h !== href && h.length > href.length && h.startsWith(href) && isActive(h));

  // ── Index de recherche rapide (loupe) ────────────────────────────────────
  // À plat : tous les items du menu du profil actif + les liens de nav + les
  // raccourcis toujours dispo. Scopé au profil courant via `menuSections`.
  const searchItems: QuickSearchItem[] = useMemo(() => {
    const seen = new Set<string>();
    const out: QuickSearchItem[] = [];
    const add = (href: string, label: string, section: string, icon: string) => {
      const key = `${href}|${label}`;
      if (seen.has(key)) return;
      seen.add(key);
      out.push({ href, label, section, icon, keywords: SEARCH_KEYWORDS[href] });
    };
    for (const sec of menuSections) {
      for (const item of sec.items) {
        const it = item as { href: string; label: string; icon: string };
        add(it.href, it.label, sec.section, it.icon);
      }
    }
    for (const l of navLinks) {
      if (l.href === '/') continue;
      add(l.href, l.label.replace(/^[^\p{L}]+\s*/u, ''), 'Navigation', '🧭');
    }
    add('/annonces/publier', 'Publier une annonce', 'Annonces', '➕');
    add('/favoris', 'Mes interactions', 'Mon Profil', '❤️');
    add('/messages', 'Messages', 'Mon Profil', '💬');
    add('/mes-taches', 'Mes tâches', 'Mon Profil', '✅');
    add(effectiveIsEleveur ? '/elevage/profil/edit' : '/profil', 'Modifier mon profil', 'Mon Profil', '⚙️');
    return out;
  }, [menuSections, navLinks, effectiveIsEleveur]);

  // ── Détection famille d'accueil & employé/bénévole ───────────────────────
  useEffect(() => {
    if (!user) { setIsFa(false); setIsEmploye(false); return; }
    supabase.from('familles_accueil').select('id').eq('fa_uid', user.uid).eq('actif', true).limit(1)
      .then(({ data }) => setIsFa((data ?? []).length > 0));
    // Les relations employé/bénévole sont toujours rattachées au profil
    // particulier de la personne : on résout ce profile_id avant d'interroger
    // `employes`, pour éviter que le même employeur n'apparaisse dans tous
    // les profils du compte (association, pro…).
    supabase.from('user_profiles_complet').select('id').eq('uid', user.uid).eq('profile_type', 'particulier').maybeSingle()
      .then(({ data: particulierProfile }) => {
        const particulierProfileId = particulierProfile?.id as string | undefined;
        if (!particulierProfileId) { setIsEmploye(false); setIsBenevole(false); return; }
        supabase.from('employes').select('id, type').eq('employe_profile_id', particulierProfileId).eq('actif', true)
          .then(({ data }) => {
            const rows = data ?? [];
            setIsEmploye(rows.some((r: { type: string | null }) => r.type !== 'benevole'));
            setIsBenevole(rows.some((r: { type: string | null }) => r.type === 'benevole'));
          });
      });
  }, [user]);


  function switchProfile(id: string | null) {
    const newId = id ?? '';
    const targetProfile = profiles.find(p => p.id === newId) ?? profiles.find(p => p.is_main);
    const targetType = targetProfile?.profile_type ?? null;
    const finalId = newId || (targetProfile?.id ?? '');

    // Écriture localStorage en premier — garantit le changement même si AuthContext
    // n'a pas encore chargé availableProfiles (race condition sur pages hors accueil)
    if (finalId) {
      localStorage.setItem(ACTIVE_PROFILE_KEY, finalId);
      if (targetProfile?.profile_type) {
        localStorage.setItem(ACTIVE_PROFILE_TYPE_KEY, targetProfile.profile_type);
      }
      window.dispatchEvent(new Event(PROFILE_CHANGE_EVENT));
    } else {
      localStorage.removeItem(ACTIVE_PROFILE_KEY);
      localStorage.removeItem(ACTIVE_PROFILE_TYPE_KEY);
    }

    authSetActiveId(finalId || null);
    setProfileSwitcherOpen(false);
    setDropdownOpen(false);
    setMenuOpen(false);

    // Hard reload vers la bonne section — garantit un état propre
    const dest = targetType === 'association' ? '/association' : '/';
    window.location.href = dest;
  }

  // ── Messages non lus (Supabase) ───────────────────────────────────────────
  useEffect(() => {
    if (!user) return;
    let channel: ReturnType<typeof supabase.channel> | null = null;

    async function fetchUnread() {
      const { data } = await supabase
        .from('conversations')
        .select('unread_count, deleted_for, muted_for, pro_profile_id, consumer_profile_id')
        .filter('participants', 'cs', `["${user!.uid}"]`);
      if (!data) return;
      const now = Date.now();
      const total = (data as {
        unread_count: Record<string, number> | null;
        deleted_for: Record<string, boolean> | null;
        muted_for: Record<string, number> | null;
        pro_profile_id: string | null;
        consumer_profile_id: string | null;
      }[])
        // Mêmes exclusions que la liste de messagerie (messages/page.tsx) :
        // sans ça, une conversation supprimée/mise en sourdine ou d'un autre
        // profil continue de gonfler le badge alors qu'elle est invisible.
        .filter(c => !c.deleted_for?.[user!.uid])
        .filter(c => !((c.muted_for?.[user!.uid] ?? 0) > now))
        // Même règle que la liste (conversations-profil.ts).
        .filter(c => conversationVisible(c, activeProfileId, profilsPropres(profiles as unknown as ProfilCompte[], user?.uid)))
        .reduce((s, c) => s + (c.unread_count?.[user!.uid] ?? 0), 0);
      setUnreadMessages(total);
    }

    fetchUnread();

    channel = supabase
      .channel(`header_convs_${user.uid}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'conversations' }, () => fetchUnread())
      .subscribe();
    // Le temps réel ne remonte pas toujours (jeton Firebase) : relecture toutes
    // les 20 s (onglet visible), au retour sur l'onglet et dès qu'une conversation
    // est lue / un message envoyé depuis la messagerie (« pm-messages-maj »).
    const maj = () => { if (document.visibilityState === 'visible') fetchUnread(); };
    const t = setInterval(maj, 20000);
    document.addEventListener('visibilitychange', maj);
    window.addEventListener('pm-messages-maj', fetchUnread);
    return () => {
      channel?.unsubscribe(); clearInterval(t);
      document.removeEventListener('visibilitychange', maj); window.removeEventListener('pm-messages-maj', fetchUnread);
    };
  }, [user, activeProfileId, profiles]);

  // ── Notifications ─────────────────────────────────────────────────────────
  useEffect(() => {
    if (!user) return;
    let channel: ReturnType<typeof supabase.channel> | null = null;

    // Via API route (service role) pour contourner les RLS avec Firebase Auth
    const fetchNotifs = async () => {
      const qs = new URLSearchParams({ uid: user.uid });
      if (activeProfileId) qs.set('profileId', activeProfileId);
      const res = await apiFetch(`/api/notifications?${qs.toString()}`);
      if (res.ok) setNotifs(await res.json() as Notif[]);
    };

    fetchNotifs();
    // Le temps réel ne remonte pas toujours (jeton Firebase) : relecture
    // toutes les 30 s (onglet visible) et au retour sur l'onglet.
    const majNotifs = () => { if (document.visibilityState === 'visible') fetchNotifs(); };
    const tNotifs = setInterval(majNotifs, 30000);
    document.addEventListener('visibilitychange', majNotifs);
    window.addEventListener('focus', majNotifs);

    // Realtime Supabase : déclenche un re-fetch via l'API à chaque changement
    channel = supabase
      .channel(`header_notifs_${user.uid}`)
      .on('postgres_changes', {
        event: '*',
        schema: 'public',
        table: 'notifications',
        filter: `uid=eq.${user.uid}`,
      }, () => fetchNotifs())
      .subscribe();

    return () => {
      channel?.unsubscribe();
      clearInterval(tNotifs);
      document.removeEventListener('visibilitychange', majNotifs);
      window.removeEventListener('focus', majNotifs);
    };
    // activeProfileId doit être dans les deps : sans ça, fetchNotifs() gardait
    // le profil actif capturé au tout premier rendu (souvent le profil
    // principal) et ne se remettait jamais à jour après un switch de profil —
    // la cloche restait filtrée sur l'ancien profil indéfiniment.
  }, [user, activeProfileId]);

  // ── Badge non-lus par profil (sélecteur « Mes profils ») ─────────────────
  // Même logique de scoping que le bandeau app (profile_switcher_header.dart)
  // et l'API /api/notifications (profile_id en priorité, repli profile_type).
  useEffect(() => {
    if (!user) return;
    let channel: ReturnType<typeof supabase.channel> | null = null;

    async function fetchCounts() {
      const res = await apiFetch(`/api/notifications?uid=${user!.uid}&countsByProfile=1`);
      if (!res.ok) return;
      const rows = await res.json() as { profile_id: string | null; profile_type: string | null }[];
      const counts: Record<string, number> = {};
      for (const n of rows) {
        if (n.profile_id) {
          counts[n.profile_id] = (counts[n.profile_id] ?? 0) + 1;
        } else if (n.profile_type) {
          for (const p of profiles) {
            if (p.profile_type === n.profile_type) counts[p.id] = (counts[p.id] ?? 0) + 1;
          }
        }
      }
      setUnreadByProfile(counts);
    }

    fetchCounts();

    channel = supabase
      .channel(`header_profile_badges_${user.uid}`)
      .on('postgres_changes', {
        event: '*', schema: 'public', table: 'notifications', filter: `uid=eq.${user.uid}`,
      }, () => fetchCounts())
      .subscribe();

    return () => { channel?.unsubscribe(); };
  }, [user, profiles]);

  const totalBell = notifs.length + unreadMessages;

  async function markAllRead() {
    if (!user || notifs.length === 0) return;
    setNotifs([]); // optimistic
    await apiFetch('/api/notifications', {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ uid: user.uid, profileId: activeProfileId }),
    });
  }

  useEffect(() => {
    function handleClick(e: MouseEvent) {
      if (dropdownRef.current && !dropdownRef.current.contains(e.target as Node)) {
        setDropdownOpen(false);
      }
      if (bellRef.current && !bellRef.current.contains(e.target as Node)) {
        setBellOpen(false);
      }
      if (guestMoreRef.current && !guestMoreRef.current.contains(e.target as Node)) {
        setGuestMoreOpen(false);
      }
      if (navGroupesRef.current && !navGroupesRef.current.contains(e.target as Node)) {
        setNavGroupe(null);
      }
      const dans = (r: React.RefObject<HTMLElement | null>) => !!r.current && r.current.contains(e.target as Node);
      if (!dans(profilRef) && !dans(profilMobileRef) && !dans(panneauProfilMobileRef)) setProfileSwitcherOpen(false);
      if (!dans(menuMobileBoutonRef) && !dans(menuMobileRef)) setMenuOpen(false);
    }
    function handleKey(e: KeyboardEvent) {
      if (e.key !== 'Escape') return;
      setProfileSwitcherOpen(false); setDropdownOpen(false); setMenuOpen(false);
      setBellOpen(false); setGuestMoreOpen(false); setNavGroupe(null);
    }
    document.addEventListener('mousedown', handleClick);
    document.addEventListener('keydown', handleKey);
    return () => { document.removeEventListener('mousedown', handleClick); document.removeEventListener('keydown', handleKey); };
  }, []);

  async function handleSignOut() {
    localStorage.removeItem(ACTIVE_PROFILE_KEY);
    await signOut(auth);
    setDropdownOpen(false);
    setMenuOpen(false);
    router.push('/');
  }

  function toggleSection(section: string) {
    setExpandedSections(prev => ({ ...prev, [section]: !prev[section] }));
  }

  const isActive = (href: string) =>
    // Accueils (/ et /association) : actifs sur la page elle-même seulement.
    href === '/' || href === '/association' ? pathname === href : pathname.startsWith(href.split('?')[0]);

  // ── Menu professionnel : présentation commune (ordinateur + mobile) ───────
  // Purement visuel : mêmes sections, entrées, ordre, destinations et droits.
  type ItemMenu = { pro?: boolean; premium?: boolean; formule?: string; href: string; icon: string; label: string };
  function etatItem(it: ItemMenu) {
    const isProLocked = !!it.pro && (
      effectiveIsPension ? pensionPlan === 'free'
      : effectiveIsGarde ? gardePlan === 'free'
      : effectiveType === 'eleveur' ? eleveurPlan === 'free'
      : false
    );
    // Pension/garde : la facturation est incluse dès le premier plan payant ;
    // éleveur et les autres métiers exigent leur palier le plus haut.
    const isPremiumLocked = !!it.premium && (
      effectiveIsPension ? pensionPlan === 'free'
      : effectiveIsGarde ? gardePlan === 'free'
      : effectiveType === 'eleveur' ? eleveurPlan !== 'premium'
      // Photographe : Essentiel suffit pour la facturation ; Premium l'inclut.
      : otherProfilType === 'photographe' ? !['essentiel', 'premium'].includes(otherPlan)
      : otherProfilType ? otherPlan !== (PROFESSION_TOP_TIER[otherProfilType] ?? 'premium')
      : false
    );
    const isFormuleLocked = !!it.formule && !vetFormuleOk(otherPlan, it.formule);
    const isLocked = isProLocked || isPremiumLocked || isFormuleLocked;
    const badge = isFormuleLocked ? VET_FORMULE_LABEL[it.formule!] : isPremiumLocked ? 'Premium' : 'Pro';
    const abonnementHrefFor = effectiveIsPension ? '/pension/abonnement'
      : effectiveIsGarde ? '/garde/abonnement'
      : otherProfilType ? `/${otherProfilType === 'marechal_ferrant' ? 'marechal-ferrant' : otherProfilType}/abonnement`
      : '/abonnement';
    return { isLocked, badge, abonnementHrefFor };
  }

  function MenuPro({ onNavigate }: { onNavigate: () => void }) {
    const chevron = (ouvert: boolean) => (
      <svg className={`w-4 h-4 text-gray-400 transition-transform ${ouvert ? 'rotate-180' : ''}`} fill="none" stroke="currentColor" strokeWidth={2} viewBox="0 0 24 24" aria-hidden>
        <path strokeLinecap="round" strokeLinejoin="round" d="M19 9l-7 7-7-7" />
      </svg>
    );
    const pastilleFactures = facturesNonVues > 0 && (
      <span className="min-w-[18px] h-[18px] px-1 rounded-full bg-red-500 text-white text-[10px] font-bold flex items-center justify-center">{facturesNonVues}</span>
    );
    const ligne = 'flex items-center gap-3 px-3 min-h-[44px] rounded-lg text-[15px] transition-colors';
    return (
      <nav aria-label="Menu" className="py-2">
        <div className="px-2 space-y-0.5">
          {menuSections.map((sec) => {
            const items = sec.items as ItemMenu[];
            const ouvert = !!expandedSections[sec.section];
            const contientActif = items.some(i => actifMenu(i.href));
            return (
              <div key={sec.section}>
                <button type="button" onClick={() => toggleSection(sec.section)} aria-expanded={ouvert}
                  className={`w-full ${ligne} ${contientActif ? 'text-[#0C5C6C] font-semibold' : 'text-[#1F2A2E] font-medium'} hover:bg-gray-50`}>
                  <span className="text-[#0C5C6C]"><IconeMenu code={sec.icon} /></span>
                  <span className="flex-1 text-left">{sec.section}</span>
                  {items.some(i => i.href === '/mes-factures') && pastilleFactures}
                  {items.some(i => i.href === '/profil') && pastilleAvertissements}
                  {chevron(ouvert)}
                </button>
                {ouvert && (
                  <div className="ml-[22px] pl-[19px] border-l border-gray-200 my-1 space-y-0.5">
                    {items.map((it) => {
                      const { isLocked, badge, abonnementHrefFor } = etatItem(it);
                      const actif = !isLocked && actifMenu(it.href);
                      return isLocked ? (
                        <Link key={it.href} href={abonnementHrefFor} onClick={onNavigate}
                          className="flex items-center gap-2 px-3 min-h-[40px] rounded-md text-sm text-gray-400 hover:bg-gray-50">
                          <span className="flex-1">{it.label}</span>
                          <span className="text-[10px] font-semibold text-[#B45309] border border-[#B45309]/30 rounded px-1.5 py-0.5">{badge}</span>
                        </Link>
                      ) : (
                        <Link key={it.href} href={it.href} onClick={onNavigate} aria-current={actif ? 'page' : undefined}
                          className={`flex items-center gap-2 px-3 min-h-[40px] rounded-md text-sm transition-colors ${
                            actif ? 'bg-[#E8F4F6] text-[#0C5C6C] font-semibold' : 'text-gray-700 hover:bg-gray-50'}`}>
                          <span className="flex-1">{it.label}</span>
                          {it.href === '/mes-factures' && pastilleFactures}
                          {it.href === '/profil' && pastilleAvertissements}
                        </Link>
                      );
                    })}
                  </div>
                )}
              </div>
            );
          })}
        </div>

        <div className="border-t border-gray-200 my-2 mx-4" />
        <div className="px-2 space-y-0.5">
          {!menuSections.some((sec) => sec.section === 'Mon Profil') && (
            <Link href={effectiveIsEleveur ? '/elevage/profil/edit' : '/profil'} onClick={onNavigate}
              className={`${ligne} text-[#1F2A2E] font-medium hover:bg-gray-50`}>
              <span className="text-[#0C5C6C]"><IconeMenu code="👤" /></span> <span className="flex-1">Mon Profil</span>
              {!effectiveIsEleveur && pastilleAvertissements}
            </Link>
          )}
          {tarifsHref && !menuSections.some((sec) => sec.section === 'Mon Profil') && (
            <Link href={tarifsHref} onClick={onNavigate}
              className={`${ligne} text-[#1F2A2E] font-medium hover:bg-gray-50`}>
              <span className="text-[#0C5C6C]"><IconeMenu code="💶" /></span> Tarifs et abonnement
            </Link>
          )}
          {!effectiveIsEleveur && (
            <Link href="/mes-alertes" onClick={onNavigate} className={`${ligne} text-[#1F2A2E] font-medium hover:bg-gray-50`}>
              <span className="text-[#0C5C6C]"><IconeMenu code="🔔" /></span> Mes Alertes perdus
            </Link>
          )}
          <Link href="/favoris" onClick={onNavigate} className={`${ligne} text-[#1F2A2E] font-medium hover:bg-gray-50`}>
            <span className="text-[#0C5C6C]"><IconeMenu code="❤️" /></span> Mes interactions
          </Link>
        </div>

        <div className="border-t border-gray-200 my-2 mx-4" />
        <div className="px-2">
          <button type="button" onClick={handleSignOut} className={`w-full ${ligne} text-[#C0392B] font-medium hover:bg-red-50`}>
            <IconeMenu code="🚪" /> Déconnexion
          </button>
        </div>
      </nav>
    );
  }

  // ── Menu personnel du particulier (refonte UX) ────────────────────────────
  // Mêmes entrées que menuSections (rien de perdu), réparties en raccourcis +
  // trois sections. Une entrée non classée tombe dans « Mes activités » ; les
  // pages déjà dans la barre (annonces, annuaire, communauté…) n'y sont pas
  // répétées.
  const estParticulier = !!user && !isEffectivelyPro && !effectiveIsAssociation && !effectiveIsEleveur;
  // Éleveur (hors autres métiers pro, que effectiveIsEleveur inclut) : barre groupée.
  const estEleveurSeul = !!user && !isEffectivelyPro && !effectiveIsAssociation && effectiveIsEleveur;
  const groupesNav = estParticulier ? NAV_PARTICULIER_GROUPES : estEleveurSeul ? NAV_ELEVEUR_GROUPES : null;
  function MenuParticulier({ onNavigate }: { onNavigate: () => void }) {
    const tous = menuSections.flatMap(sec => sec.items as ItemMenu[]);
    const parHref = (h: string) => tous.find(i => i.href.split('?')[0] === h);
    const raccourcis = [
      { href: '/mes-animaux', label: 'Mes animaux', icon: '🐾' },
      { href: '/agenda', label: 'Mon agenda', icon: '🗓️' },
      { href: '/mes-taches', label: 'Mes tâches', icon: '✅' },
      { href: droitsAnn.mesAnnonces, label: 'Mes annonces', icon: '📋' },
    ];
    const DANS_LA_BARRE = new Set(NAV_PARTICULIER_GROUPES.flatMap(g => g.href ? [g.href] : (g.liens ?? []).map(l => l.href.split('?')[0])));
    const DOCUMENTS = ['/mes-contrats', '/mes-factures', '/mes-achats'];
    const PARAMETRES = ['/profil', '/tarifs', '/demande-influenceur', '/guide'];
    const pris = new Set([...raccourcis.map(r => r.href.split('?')[0]), ...DOCUMENTS, ...PARAMETRES]);
    const sections: { titre: string; items: { href: string; label: string }[] }[] = [
      { titre: 'Mes activités et services', items: [
        ...tous.filter(i => { const h = i.href.split('?')[0]; return !pris.has(h) && !DANS_LA_BARRE.has(h); })
          .map(i => ({ href: i.href, label: i.label })),
        { href: '/favoris', label: 'Mes interactions (favoris et j\'aime)' },
        { href: '/mes-alertes', label: 'Mes alertes animaux perdus' },
      ].filter((it, idx, arr) => arr.findIndex(x => x.href === it.href) === idx) },
      { titre: 'Documents et administratif', items: DOCUMENTS.map(parHref).filter(Boolean).map(i => ({ href: i!.href, label: i!.label })) },
      { titre: 'Paramètres et abonnement', items: [
        { href: '/profil', label: 'Mon profil et paramètres' },
        ...PARAMETRES.slice(1).map(parHref).filter(Boolean).map(i => ({ href: i!.href, label: i!.label })),
      ] },
    ];
    const chevron = (ouvert: boolean) => (
      <svg className={`w-4 h-4 text-gray-400 transition-transform ${ouvert ? 'rotate-180' : ''}`} fill="none" stroke="currentColor" strokeWidth={2} viewBox="0 0 24 24" aria-hidden>
        <path strokeLinecap="round" strokeLinejoin="round" d="M19 9l-7 7-7-7" />
      </svg>
    );
    return (
      <nav aria-label="Menu personnel" className="py-3">
        <div className="grid grid-cols-2 gap-2 px-3 pb-3">
          {raccourcis.map(r => (
            <Link key={r.href} href={r.href} onClick={onNavigate} aria-current={actifMenu(r.href) ? 'page' : undefined}
              className={`flex flex-col gap-2 p-3 rounded-xl text-[13px] font-bold transition-colors ${
                actifMenu(r.href) ? 'bg-[#E8F4F6] text-[#0C5C6C]' : 'bg-[#F1F6F5] text-[#1F2A2E] hover:bg-[#E8F4F6]'}`}>
              <span className="text-[#0C5C6C]"><IconeMenu code={r.icon} /></span>
              {r.label}
            </Link>
          ))}
        </div>
        <div className="border-t border-gray-200 px-2 pt-1 space-y-0.5">
          {sections.filter(sec => sec.items.length).map(sec => {
            const ouvert = !!expandedSections[sec.titre];
            const contientActif = sec.items.some(i => actifMenu(i.href));
            return (
              <div key={sec.titre}>
                <button type="button" onClick={() => toggleSection(sec.titre)} aria-expanded={ouvert}
                  className={`w-full flex items-center justify-between gap-3 px-3 min-h-[44px] rounded-lg text-[14px] font-bold hover:bg-gray-50 ${contientActif ? 'text-[#0C5C6C]' : 'text-[#1F2A2E]'}`}>
                  <span className="text-left">{sec.titre}</span>
                  {sec.items.some(i => i.href === '/mes-factures') && facturesNonVues > 0 && (
                    <span className="ml-auto min-w-[18px] h-[18px] px-1 rounded-full bg-red-500 text-white text-[10px] font-bold flex items-center justify-center">{facturesNonVues}</span>
                  )}
                  {sec.items.some(i => i.href === '/profil') && pastilleAvertissements}
                  {chevron(ouvert)}
                </button>
                {ouvert && (
                  <div className="pl-3 pb-1 space-y-0.5">
                    {sec.items.map(it => (
                      <Link key={it.href} href={it.href} onClick={onNavigate} aria-current={actifMenu(it.href) ? 'page' : undefined}
                        className={`flex items-center px-3 min-h-[38px] rounded-md text-sm transition-colors ${
                          actifMenu(it.href) ? 'bg-[#E8F4F6] text-[#0C5C6C] font-semibold' : 'text-gray-700 hover:bg-gray-50'}`}>
                        <span className="flex-1">{it.label}</span>
                        {it.href === '/profil' && pastilleAvertissements}
                      </Link>
                    ))}
                  </div>
                )}
              </div>
            );
          })}
        </div>
        <div className="border-t border-gray-200 mt-2 px-2 pt-2">
          <button type="button" onClick={handleSignOut}
            className="w-full flex items-center gap-3 px-3 min-h-[44px] rounded-lg text-[14px] font-bold text-[#B42318] hover:bg-red-50">
            <IconeMenu code="🚪" /> Se déconnecter
          </button>
        </div>
      </nav>
    );
  }

  /** Photo ou logo affiché en entier (jamais recadré), pastilles posées hors du cadre arrondi. */
  function AvatarProfil({ url, nom, taille, pastilles }: { url?: string | null; nom: string; taille: number; pastilles?: React.ReactNode }) {
    return (
      <span className="relative inline-flex flex-shrink-0" style={{ width: taille, height: taille }}>
        <span className="w-full h-full rounded-full overflow-hidden bg-white border border-gray-200 flex items-center justify-center">
          {url ? (
            <Image src={url} alt="" width={taille} height={taille} className="w-full h-full object-contain" />
          ) : (
            <span className="text-[#0C5C6C] font-bold" style={{ fontSize: Math.round(taille * 0.38) }}>{(nom[0] ?? '?').toUpperCase()}</span>
          )}
        </span>
        {pastilles}
      </span>
    );
  }

  /** Compteur rouge lisible (largeur variable : « 9+ » jamais coupé). */
  function Compteur({ n, className = '' }: { n: number; className?: string }) {
    return (
      <span className={`absolute min-w-[18px] h-[18px] px-1 rounded-full bg-red-500 text-white text-[10px] font-bold leading-none flex items-center justify-center ring-2 ring-white ${className}`}>
        {n > 9 ? '9+' : n}
      </span>
    );
  }

  /** En-tête du menu : photo ou logo du professionnel, nom lisible, type, changement de profil. */
  function EnteteMenu() {
    return (
      <div className="flex items-center gap-3 px-4 py-4 border-b border-gray-200">
        <AvatarProfil url={effectiveAvatar} nom={effectiveDisplayName} taille={48} />
        <div className="min-w-0 flex-1">
          <p className="text-[#1F2A2E] font-bold text-[15px] leading-snug line-clamp-2" style={{ fontFamily: 'Galey, sans-serif' }}>{effectiveDisplayName}</p>
          <p className="text-gray-500 text-sm">{estParticulier ? 'Profil Particulier' : typeLabel(effectiveType)}</p>
        </div>
        {estParticulier && (
          <Link href="/profil" aria-label="Paramètres du compte" title="Paramètres du compte"
            onClick={() => { setDropdownOpen(false); setMenuOpen(false); }}
            className="relative w-9 h-9 rounded-full flex items-center justify-center text-gray-500 hover:bg-gray-100 flex-shrink-0">
            {avertissementsNonVus > 0 && <span className="absolute top-1 right-1 w-2.5 h-2.5 rounded-full bg-red-500 ring-2 ring-white" aria-hidden />}
            <svg className="w-5 h-5" fill="none" stroke="currentColor" strokeWidth={2} viewBox="0 0 24 24" aria-hidden>
              <circle cx="12" cy="12" r="3" />
              <path strokeLinecap="round" strokeLinejoin="round" d="M19.4 15a1.7 1.7 0 00.3 1.8l.1.1a2 2 0 11-2.8 2.8l-.1-.1a1.7 1.7 0 00-1.8-.3 1.7 1.7 0 00-1 1.5V21a2 2 0 11-4 0v-.1a1.7 1.7 0 00-1.1-1.5 1.7 1.7 0 00-1.8.3l-.1.1a2 2 0 11-2.8-2.8l.1-.1a1.7 1.7 0 00.3-1.8 1.7 1.7 0 00-1.5-1H3a2 2 0 110-4h.1a1.7 1.7 0 001.5-1.1 1.7 1.7 0 00-.3-1.8l-.1-.1a2 2 0 112.8-2.8l.1.1a1.7 1.7 0 001.8.3H9a1.7 1.7 0 001-1.5V3a2 2 0 114 0v.1a1.7 1.7 0 001 1.5 1.7 1.7 0 001.8-.3l.1-.1a2 2 0 112.8 2.8l-.1.1a1.7 1.7 0 00-.3 1.8V9a1.7 1.7 0 001.5 1H21a2 2 0 110 4h-.1a1.7 1.7 0 00-1.5 1z" />
            </svg>
          </Link>
        )}
      </div>
    );
  }

  // ── Profile switcher panel (shared desktop + mobile) ─────────────────────
  function ProfileSwitcherPanel({ onClose }: { onClose: () => void }) {
    return (
      <div className="py-2">
        <div className="px-4 pt-1 pb-2">
          <span className="text-xs font-semibold text-gray-500 uppercase tracking-wide">Mes profils</span>
        </div>

        {/* Liste plate de tous les profils */}
        {profiles.map(p => {
          const isActive = activeProfileId === p.id || (!activeProfileId && p.is_main);
          const displayName = p.nom ?? p.profile_label ?? typeLabel(p.profile_type);
          const unread = unreadByProfile[p.id] ?? 0;
          return (
            <button
              key={p.id}
              onClick={() => { switchProfile(p.id); onClose(); }}
              aria-current={isActive ? 'true' : undefined}
              className={`w-full flex items-center gap-3 px-4 min-h-[56px] py-2 transition-colors text-left ${isActive ? 'bg-[#E8F4F6]' : 'hover:bg-gray-50'}`}>
              <AvatarProfil url={p.avatar_url} nom={displayName} taille={40}
                pastilles={unread > 0 ? <Compteur n={unread} className="-top-1.5 -right-2" /> : undefined} />
              <div className="min-w-0 flex-1">
                <div className="flex items-center gap-1.5">
                  <p className={`text-sm truncate ${isActive ? 'font-bold text-[#0C5C6C]' : 'font-medium text-[#1F2A2E]'}`}>
                    {displayName}
                  </p>
                  {p.is_main && (
                    <span className="text-[10px] text-[#4D7A3C] border border-[#4D7A3C]/30 px-1.5 py-0.5 rounded font-semibold flex-shrink-0">
                      Principal
                    </span>
                  )}
                  {p._is_cogerance === true && (
                    <span className="text-[10px] text-[#0C5C6C] border border-[#0C5C6C]/30 px-1.5 py-0.5 rounded font-semibold flex-shrink-0">
                      Cogérance
                    </span>
                  )}
                  {p._is_employe_clinique === true && (
                    <span className="text-[10px] text-[#0C5C6C] border border-[#0C5C6C]/30 px-1.5 py-0.5 rounded font-semibold flex-shrink-0">
                      {p._role_pro === 'asv' ? 'Employé · ASV' : 'Employé · vétérinaire'}
                    </span>
                  )}
                </div>
                <p className="text-xs text-gray-500">{typeLabel(p.profile_type)}{isActive ? ' · profil actif' : ''}</p>
              </div>
            </button>
          );
        })}

        {/* Ajouter un profil */}
        <Link href="/profil/ajouter"
          onClick={onClose}
          className="flex items-center gap-3 px-4 min-h-[52px] mt-1 border-t border-gray-200 text-[#0C5C6C] hover:bg-[#E8F4F6] transition-colors">
          <span className="w-10 h-10 rounded-full bg-[#E8F4F6] text-[#0C5C6C] flex items-center justify-center flex-shrink-0">
            <svg className="w-4 h-4" fill="none" stroke="currentColor" strokeWidth={2} viewBox="0 0 24 24" aria-hidden><path strokeLinecap="round" d="M12 5v14m7-7H5" /></svg>
          </span>
          <span className="text-sm font-semibold">Ajouter un profil</span>
        </Link>
      </div>
    );
  }

  return (
    <header className="bg-[#0C5C6C] shadow-md sticky top-0 z-50">
      <div className="max-w-6xl mx-auto px-4 h-16 flex items-center justify-between gap-4">

        {/* Logo */}
        <Link href="/" className="flex items-center gap-3 flex-shrink-0">
          <Image src="/Logo_petsmatch_fond_blanc.png" alt="PetsMatch" width={40} height={40} className="object-contain rounded-lg" />
          <span className="text-white font-semibold text-xl tracking-wide hidden sm:block" style={{ fontFamily: 'Galey, sans-serif' }}>
            PetsMatch
          </span>
        </Link>

        {/* Desktop nav */}
        {/* min-w-0 : la navigation ne repousse jamais la cloche ni le sélecteur
            hors de l'écran ; si elle manque de place, elle défile. */}
        <nav ref={navGroupesRef} className={`hidden md:flex items-center gap-1 flex-1 min-w-0 justify-center ${!loading && user && !groupesNav ? 'overflow-x-auto [scrollbar-width:none]' : ''}`}>
          {groupesNav ? (
            groupesNav.map(g => {
              const actif = g.href ? isActive(g.href) : (g.liens ?? []).some(l => l.href !== '/' && isActive(l.href.split('?')[0]));
              const ouvert = navGroupe === g.label;
              const cls = `px-3.5 py-1.5 rounded-full text-[15px] font-semibold whitespace-nowrap transition-colors flex items-center gap-1 ${
                actif || ouvert ? 'bg-white/20 text-white' : 'text-white/80 hover:text-white hover:bg-white/10'}`;
              return g.href ? (
                <Link key={g.label} href={g.href} className={cls} onClick={() => setNavGroupe(null)}>{g.label}</Link>
              ) : (
                <div key={g.label} className="relative">
                  <button type="button" className={cls} aria-expanded={ouvert} aria-haspopup="menu"
                    onClick={() => setNavGroupe(ouvert ? null : g.label)}>
                    {g.label}
                    <svg className={`w-3.5 h-3.5 transition-transform ${ouvert ? 'rotate-180' : ''}`} fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden>
                      <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M19 9l-7 7-7-7" />
                    </svg>
                  </button>
                  {ouvert && (
                    <div role="menu" className="absolute top-full left-1/2 -translate-x-1/2 mt-2 w-72 bg-white rounded-2xl shadow-xl border border-gray-100 p-2 z-50">
                      {(g.liens ?? []).map(l => (
                        <Link key={l.href} href={l.href} role="menuitem" onClick={() => setNavGroupe(null)}
                          className={`block px-3 py-2.5 rounded-xl text-sm font-semibold transition-colors ${
                            isActive(l.href.split('?')[0]) && l.href !== '/' && !l.href.includes('?') ? 'text-[#0C5C6C] bg-[#E8F4F6]' : 'text-[#1F2A2E] hover:bg-gray-50'}`}>
                          {l.label}
                        </Link>
                      ))}
                    </div>
                  )}
                </div>
              );
            })
          ) : (loading || !user) ? (
            <>
              {NAV_GUEST_PRIMARY.map((l) => (
                <Link key={l.href} href={l.href}
                  className={`px-3 py-1.5 rounded-full text-sm font-medium text-center transition-colors ${
                    isActive(l.href)
                      ? 'bg-white/20 text-white'
                      : 'text-white/75 hover:text-white hover:bg-white/10'
                  }`}>
                  {l.label}
                </Link>
              ))}
              {/* Regroupe les pages secondaires pour ne pas surcharger la barre
                  (9 items à plat était trop chargé visuellement). */}
              <div className="relative" ref={guestMoreRef}>
                <button onClick={() => setGuestMoreOpen(v => !v)}
                  className={`px-3 py-1.5 rounded-full text-sm font-medium text-center transition-colors flex items-center gap-1 ${
                    NAV_GUEST_MORE.some(l => isActive(l.href)) || guestMoreOpen
                      ? 'bg-white/20 text-white'
                      : 'text-white/75 hover:text-white hover:bg-white/10'
                  }`}>
                  Découvrir
                  <svg className={`w-3.5 h-3.5 transition-transform ${guestMoreOpen ? 'rotate-180' : ''}`} fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M19 9l-7 7-7-7" />
                  </svg>
                </button>
                {guestMoreOpen && (
                  <div className="absolute top-full left-1/2 -translate-x-1/2 mt-2 w-56 bg-white rounded-2xl shadow-lg border border-gray-100 py-2 z-50">
                    {NAV_GUEST_MORE.map((l) => (
                      <Link key={l.href} href={l.href} onClick={() => setGuestMoreOpen(false)}
                        className={`block px-4 py-2 text-sm transition-colors ${
                          isActive(l.href) ? 'text-[#0C5C6C] font-semibold bg-[#E8F4F6]' : 'text-[#1F2A2E] hover:bg-gray-50'
                        }`}>
                        {l.label}
                      </Link>
                    ))}
                  </div>
                )}
              </div>
            </>
          ) : (
            navLinks.map((l) => (
              <Link key={l.href} href={l.href}
                className={`px-3 py-1.5 rounded-full text-sm font-medium text-center transition-colors ${
                  isActive(l.href)
                    ? 'bg-white/20 text-white'
                    : 'text-white/75 hover:text-white hover:bg-white/10'
                }`}>
                {l.label}
              </Link>
            ))
          )}
        </nav>

        {/* Auth zone */}
        <div className="hidden md:flex items-center gap-3 flex-shrink-0">
          {loading ? null : user ? (
            <>
            {/* ── Loupe recherche rapide ── */}
            <button
              onClick={() => setSearchOpen(true)}
              title="Rechercher une fonctionnalité"
              className="w-9 h-9 rounded-full bg-white/10 hover:bg-white/20 flex items-center justify-center transition-colors">
              <svg className="w-5 h-5 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M21 21l-4.35-4.35M17 11a6 6 0 11-12 0 6 6 0 0112 0z" />
              </svg>
            </button>

            {/* ── Enveloppe messages ── */}
            <Link href="/messages"
              className="relative w-9 h-9 rounded-full bg-white/10 hover:bg-white/20 flex items-center justify-center transition-colors">
              <svg className="w-5 h-5 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M3 8l7.89 5.26a2 2 0 002.22 0L21 8M5 19h14a2 2 0 002-2V7a2 2 0 00-2-2H5a2 2 0 00-2 2v10a2 2 0 002 2z"/>
              </svg>
              {unreadMessages > 0 && (
                <span className="absolute -top-1 -right-1.5 min-w-[18px] h-[18px] px-1 bg-red-500 text-white text-[10px] font-bold leading-none rounded-full flex items-center justify-center ring-2 ring-[#0C5C6C]">
                  {unreadMessages > 9 ? '9+' : unreadMessages}
                </span>
              )}
            </Link>

            {/* ── Cloche notifications ── */}
            <div className="relative" ref={bellRef}>
              <button
                onClick={() => { setProfileSwitcherOpen(false); setDropdownOpen(false); setBellOpen(!bellOpen); }}
                className="relative w-9 h-9 rounded-full bg-white/10 hover:bg-white/20 flex items-center justify-center transition-colors">
                <svg className="w-5 h-5 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                  <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M15 17h5l-1.405-1.405A2.032 2.032 0 0118 14.158V11a6.002 6.002 0 00-4-5.659V5a2 2 0 10-4 0v.341C7.67 6.165 6 8.388 6 11v3.159c0 .538-.214 1.055-.595 1.436L4 17h5m6 0v1a3 3 0 11-6 0v-1m6 0H9"/>
                </svg>
                {totalBell > 0 && (
                  <span className="absolute -top-1 -right-1.5 min-w-[18px] h-[18px] px-1 bg-red-500 text-white text-[10px] font-bold leading-none rounded-full flex items-center justify-center ring-2 ring-[#0C5C6C]">
                    {totalBell > 9 ? '9+' : totalBell}
                  </span>
                )}
              </button>

              {bellOpen && (
                <div className="absolute right-0 top-full mt-2 w-80 bg-white rounded-2xl shadow-xl border border-gray-100 overflow-hidden z-50">
                  <div className="px-4 py-3 border-b border-gray-100 flex items-center justify-between">
                    <p className="font-semibold text-sm text-[#1F2A2E]">Notifications</p>
                    {notifs.length > 0 && (
                      <button onClick={markAllRead} className="text-xs text-[#0C5C6C] hover:underline">Tout marquer lu</button>
                    )}
                  </div>
                  <div className="max-h-80 overflow-y-auto">
                    {unreadMessages > 0 && (
                      <Link href="/messages" onClick={() => setBellOpen(false)}
                        className="flex items-center gap-3 px-4 py-3 hover:bg-gray-50 border-b border-gray-50">
                        <div className="w-9 h-9 rounded-full bg-[#0C5C6C]/10 flex items-center justify-center text-lg flex-shrink-0">💬</div>
                        <div>
                          <p className="text-sm font-semibold text-[#1F2A2E]">{unreadMessages} message{unreadMessages > 1 ? 's' : ''} non lu{unreadMessages > 1 ? 's' : ''}</p>
                          <p className="text-xs text-gray-400">Voir vos conversations</p>
                        </div>
                      </Link>
                    )}
                    {notifs.map(n => {
                      const notifProfileType = (n as Notif & { profile_type?: string }).profile_type;
                      const isDifferentProfile = notifProfileType && notifProfileType !== effectiveType;
                      const dest = getNotifUrl(n, effectiveType);
                      const isExternal = dest?.startsWith('http') ?? false;
                      // Rappel santé de plusieurs animaux : la liste, chacun → son carnet.
                      const estGroupe = n.type === 'protocoles_jour' || n.type === 'chaleurs_groupe'
                        || (n.type === 'sante' && ((n.data?.animalIds as unknown[] | undefined)?.length ?? 0) > 1);
                      const isActionable = isDifferentProfile || n.type === 'pension_acces' || n.type === 'annonce_expiration' || estGroupe || !!dest;

                      const handleClick = async () => {
                        if (isDifferentProfile) {
                          setBellOpen(false);
                          const matchedProfile = profiles.find(p => p.profile_type === notifProfileType);
                          switchProfile(matchedProfile?.id ?? null);
                          return;
                        }
                        // Marquer comme lu + retirer de la liste
                        setNotifs(prev => prev.filter(x => x.id !== n.id));
                        supabase.from('notifications').update({ read: true }).eq('id', n.id).then(() => {});
                        setBellOpen(false);
                        if (n.type === 'pension_acces') { setPensionDialog(n); return; }
                        if (n.type === 'annonce_expiration') { setRenewDialog(n); return; }
                        if (estGroupe) { setGroupeDialog(n); return; }
                        if (!dest) return;
                        if (isExternal) window.open(dest, '_blank', 'noopener noreferrer');
                        else router.push(dest);
                      };

                      return (
                        <div key={n.id}
                          className={`flex items-start gap-3 px-4 py-3 hover:bg-gray-50 border-b border-gray-50 ${isActionable ? 'cursor-pointer' : ''}`}
                          onClick={handleClick}>
                          <div className="w-9 h-9 rounded-full bg-amber-50 flex items-center justify-center text-lg flex-shrink-0">
                            {n.type === 'alerte_perdu' ? '🔍'
                              : n.type?.startsWith('coproprio_') ? '👥'
                              : n.type === 'like' ? '❤️'
                              : n.type === 'social_like' ? '❤️'
                              : n.type === 'social_comment' ? '💬'
                              : n.type === 'social_follow' ? '➕'
                              : n.type === 'chaleur' ? '🌸'
                              : n.type === 'rappel_vaccin' ? '💉'
                              : n.type === 'sante' ? (n.data?.table === 'vermifuges' ? '💊' : n.data?.table === 'antiparasitaires' ? '🛡️' : '💉')
                              : n.type === 'pension_acces' || n.type === 'pension_acces_reponse' ? '🏡'
                              : n.type === 'pension_journal' || n.type === 'pension_journal_reply' ? '📸'
                              : n.type === 'education_rapport' ? '🐾'
                              : n.type === 'education_objectif_acquis' ? '🎯'
                              : n.type === 'education_exercice_assigne' ? '🏋️'
                              : n.type === 'education_retour_exercice' ? '💬'
                              : n.type === 'education_exercice_rappel' ? '⏰'
                              : n.type === 'education_bilan' ? '📋'
                              : n.type === 'education_forfait_bas' ? '🎫'
                              : n.type === 'education_attestation' ? '🎓'
                              : n.type === 'avis_demande' || n.type === 'new_avis_pro' ? '⭐'
                              : n.type === 'cours_collectif_inscription' ? '👥'
                              : n.type === 'devis_recu' ? '📋'
                              : n.type === 'devis_accepte' ? '✅'
                              : n.type === 'devis_refuse' ? '❌'
                              : n.type === 'contrat_saillie_invite' ? '💞'
                              : n.type === 'contrat_signe_complet' ? '✅'
                              : n.type === 'contrat_signe_acquereur' || n.type === 'contrat_signe_eleveur' ? '✍️'
                              : n.type === 'contrat_refuse' ? '❌'
                              : n.type === 'contrat_expire' ? '⏰'
                              : n.type?.startsWith('contrat') || n.type?.startsWith('certificat') ? '📄'
                              : n.type === 'cession_signature_demandee' ? '✍️'
                              : n.type === 'cession_confirmee' || n.type === 'cession_animal' ? '🐾'
                              : n.type === 'cession_signee_acquereur' || n.type === 'cession_signe_acquereur' ? '🔔'
                              : n.type === 'cession_anniversaire' ? '🎂'
                              : n.type?.startsWith('sterilisation') ? '✂️'
                              : n.type?.startsWith('cession') ? '🤝'
                              : n.type === 'rdv_confirme' ? '✅'
                              : n.type === 'rdv_modifie' ? '✏️'
                              : n.type === 'rdv_rappel' || n.type === 'cours_collectif_rappel' ? '⏰'
                              : n.type === 'cours_collectif_place_liberee' || n.type === 'cours_collectif_confirme' ? '🎉'
                              : n.type === 'cours_collectif_refuse' ? '❌'
                              : n.type === 'rdv_refuse' || n.type?.includes('annule') ? '❌'
                              : n.type?.startsWith('rdv') ? '📅'
                              : n.type?.startsWith('cogerance') ? '🤝'
                              : n.type === 'employee_invite' ? '🤝'
                              : n.type === 'tache' || n.type === 'tache_assignee' ? '✅'
                              : n.type === 'profil_valide' ? '✅'
                              : n.type === 'profil_en_attente' ? '⏳'
                              : n.type === 'sante_vet' ? '🏥'
                              : n.type === 'annonce_expiration' ? '⚠️'
                              : '🔔'}
                          </div>
                          <div className="flex-1 min-w-0">
                            <p className="text-sm font-semibold text-[#1F2A2E]">{n.title}</p>
                            {/* @[Nom](id) → @Nom (mentions Pets Social) */}
                            <p className="text-xs text-gray-500 line-clamp-2">{n.body?.replace(/@\[([^\]]+)\]\([^)]+\)/g, '@$1')}</p>
                            <div className="flex items-center gap-2 mt-1">
                              {notifProfileType && (
                                <span className={`text-[10px] font-bold px-1.5 py-0.5 rounded-full ${isDifferentProfile ? 'bg-[#0C5C6C]/10 text-[#0C5C6C]' : 'bg-gray-100 text-gray-500'}`}>
                                  {typeEmoji(notifProfileType)} {typeLabel(notifProfileType)}
                                </span>
                              )}
                              {isDifferentProfile
                                ? <span className="text-[10px] text-[#0C5C6C] font-medium">↗ Basculer</span>
                                : isActionable && <span className="text-[10px] text-gray-400 ml-auto">→</span>}
                            </div>
                          </div>
                        </div>
                      );
                    })}
                    {totalBell === 0 && (
                      <div className="text-center py-8 text-gray-400 text-sm">
                        <p className="text-3xl mb-2">🔔</p>
                        <p>Aucune notification</p>
                      </div>
                    )}
                  </div>
                </div>
              )}
            </div>

            {/* ── Sélecteur de profils (liste des profils uniquement) ── */}
            <div className="relative" ref={profilRef}>
              <button type="button" onClick={basculerProfils}
                aria-haspopup="menu" aria-expanded={profileSwitcherOpen} title="Changer de profil"
                className="flex items-center gap-2 bg-white/10 hover:bg-white/20 rounded-full pl-1.5 pr-3 py-1 transition-colors">
                <AvatarProfil url={effectiveAvatar} nom={effectiveDisplayName} taille={30}
                  pastilles={activeProfileId
                    ? <span className="absolute -bottom-0.5 -right-0.5 w-3 h-3 bg-[#6E9E57] rounded-full ring-2 ring-[#0C5C6C]" aria-hidden />
                    : undefined} />
                <span className="text-white text-sm font-medium truncate max-w-[120px] hidden lg:block">{effectiveDisplayName}</span>
                <svg className={`w-4 h-4 text-white/70 transition-transform ${profileSwitcherOpen ? 'rotate-180' : ''}`} fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden>
                  <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M19 9l-7 7-7-7" />
                </svg>
              </button>
              {profileSwitcherOpen && (
                <div role="menu" className="absolute right-0 top-full mt-2 w-80 bg-white rounded-xl shadow-xl border border-gray-200 overflow-hidden">
                  <div className="max-h-[70vh] overflow-y-auto overscroll-contain">
                    <ProfileSwitcherPanel onClose={() => setProfileSwitcherOpen(false)} />
                  </div>
                </div>
              )}
            </div>

            {/* ── Menu de navigation (sans la liste des profils) ── */}
            <div className="relative" ref={dropdownRef}>
              <button type="button" onClick={basculerMenu}
                aria-haspopup="menu" aria-expanded={dropdownOpen} aria-label="Menu" title="Menu"
                className="w-9 h-9 rounded-full bg-white/10 hover:bg-white/20 flex items-center justify-center transition-colors">
                <svg className="w-5 h-5 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24" aria-hidden>
                  {dropdownOpen
                    ? <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M6 18L18 6M6 6l12 12" />
                    : <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M4 6h16M4 12h16M4 18h16" />}
                </svg>
              </button>
              {dropdownOpen && (
                <div className="absolute right-0 top-full mt-2 w-80 bg-white rounded-xl shadow-xl border border-gray-200 overflow-hidden">
                  <EnteteMenu />
                  <div className="max-h-[70vh] overflow-y-auto overscroll-contain">
                    {estParticulier
                      ? <MenuParticulier onNavigate={() => setDropdownOpen(false)} />
                      : <MenuPro onNavigate={() => setDropdownOpen(false)} />}
                  </div>
                </div>
              )}
            </div>
            </>
          ) : (
            <>
              <Link href="/connexion" className="text-sm text-white/80 hover:text-white font-medium transition-colors">
                Se connecter
              </Link>
              <Link href="/inscription"
                className="text-sm bg-[#6E9E57] hover:bg-[#5A8A45] text-white font-semibold px-4 py-2 rounded-full transition-colors">
                S'inscrire
              </Link>
            </>
          )}
        </div>

        {/* Mobile : loupe + cloche + hamburger */}
        <div className="md:hidden flex items-center gap-2">
          {user && (
            <button
              onClick={() => setSearchOpen(true)}
              title="Rechercher une fonctionnalité"
              className="w-9 h-9 rounded-full bg-white/10 flex items-center justify-center">
              <svg className="w-5 h-5 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M21 21l-4.35-4.35M17 11a6 6 0 11-12 0 6 6 0 0112 0z" />
              </svg>
            </button>
          )}
          {user && (
            <Link href="/messages" className="relative w-9 h-9 rounded-full bg-white/10 flex items-center justify-center">
              <svg className="w-5 h-5 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M15 17h5l-1.405-1.405A2.032 2.032 0 0118 14.158V11a6.002 6.002 0 00-4-5.659V5a2 2 0 10-4 0v.341C7.67 6.165 6 8.388 6 11v3.159c0 .538-.214 1.055-.595 1.436L4 17h5m6 0v1a3 3 0 11-6 0v-1m6 0H9"/>
              </svg>
              {totalBell > 0 && (
                <span className="absolute -top-1 -right-1.5 min-w-[18px] h-[18px] px-1 bg-red-500 text-white text-[10px] font-bold leading-none rounded-full flex items-center justify-center ring-2 ring-[#0C5C6C]">
                  {totalBell > 9 ? '9+' : totalBell}
                </span>
              )}
            </Link>
          )}
          {!loading && user && (
            <div ref={profilMobileRef}>
              <button type="button" onClick={basculerProfils}
                aria-haspopup="menu" aria-expanded={profileSwitcherOpen} aria-label="Changer de profil" title="Changer de profil"
                className="w-9 h-9 rounded-full flex items-center justify-center">
                <AvatarProfil url={effectiveAvatar} nom={effectiveDisplayName} taille={32} />
              </button>
            </div>
          )}
          <button ref={menuMobileBoutonRef} type="button" aria-label="Menu" aria-expanded={menuOpen}
            className="text-white w-9 h-9 flex items-center justify-center" onClick={basculerMenuMobile}>
            <svg className="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              {menuOpen
                ? <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M6 18L18 6M6 6l12 12" />
                : <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M4 6h16M4 12h16M4 18h16" />}
            </svg>
          </button>
        </div>
      </div>

      {/* Mobile menu */}
      {/* Sélecteur de profils mobile : liste des profils uniquement */}
      {profileSwitcherOpen && user && (
        <div ref={panneauProfilMobileRef} role="menu"
          className="md:hidden bg-white max-h-[calc(100dvh-4rem)] overflow-y-auto overscroll-contain shadow-lg" style={{ paddingBottom: 'env(safe-area-inset-bottom, 0px)' }}>
          <ProfileSwitcherPanel onClose={() => setProfileSwitcherOpen(false)} />
        </div>
      )}

      {menuOpen && (
        <div ref={menuMobileRef} className="md:hidden bg-[#094F5D] px-4 max-h-[calc(100dvh-4rem)] overflow-y-auto overscroll-contain" style={{ paddingBottom: 'env(safe-area-inset-bottom, 0px)' }}>
          {/* Nav links */}
          {groupesNav ? (
            <div className="pt-2">
              {groupesNav.map(g => (
                <div key={g.label} className="border-b border-white/10 py-2">
                  {g.href ? (
                    <Link href={g.href} onClick={() => setMenuOpen(false)} className="block py-1.5 text-sm font-bold text-white">{g.label}</Link>
                  ) : (
                    <>
                      <p className="py-1 text-xs font-bold uppercase tracking-wide text-white/60">{g.label}</p>
                      {(g.liens ?? []).map(l => (
                        <Link key={l.href} href={l.href} onClick={() => setMenuOpen(false)}
                          className="block py-1.5 pl-2 text-sm text-white/85 hover:text-white">{l.label}</Link>
                      ))}
                    </>
                  )}
                </div>
              ))}
            </div>
          ) : (
          <div className="space-y-0.5 pt-2">
            {navLinks.map((l) => (
              <Link key={l.href} href={l.href} onClick={() => setMenuOpen(false)}
                className={`block py-2.5 text-sm font-medium border-b border-white/10 ${
                  isActive(l.href) ? 'text-white' : 'text-white/75 hover:text-white'
                }`}>
                {l.label}
              </Link>
            ))}
          </div>
          )}

          {!loading && user ? (
            <div className="mt-3 -mx-4 bg-white">
              <EnteteMenu />
              {estParticulier
                ? <MenuParticulier onNavigate={() => setMenuOpen(false)} />
                : <MenuPro onNavigate={() => setMenuOpen(false)} />}
            </div>
          ) : !loading && (
            <div className="pt-3 flex gap-3">
              <Link href="/connexion" onClick={() => setMenuOpen(false)}
                className="flex-1 text-center text-sm text-white border border-white/30 rounded-full py-2 hover:bg-white/10">
                Se connecter
              </Link>
              <Link href="/inscription" onClick={() => setMenuOpen(false)}
                className="flex-1 text-center text-sm bg-[#6E9E57] text-white font-semibold rounded-full py-2 hover:bg-[#5A8A45]">
                S'inscrire
              </Link>
            </div>
          )}
        </div>
      )}

      {/* Dialog animal_access (pension) — accepter / refuser */}
      {pensionDialog && user && (
        <PensionAccesDialog
          notif={pensionDialog}
          ownerUid={user.uid}
          onClose={() => setPensionDialog(null)}
          onDone={async (approved: boolean) => {
            const d = pensionDialog.data ?? {};
            const pensionUid = d.pensionUid;
            const animalId   = d.animalId;
            const animalNom  = d.animalNom ?? 'cet animal';
            if (!pensionUid || !animalId) { setPensionDialog(null); return; }

            // Tous les profils du compte pension — la demande a pu être envoyée
            // depuis un profil secondaire (pas forcément is_main).
            const { data: proProfiles } = await supabase.from('user_profiles_complet')
              .select('id').eq('uid', pensionUid);
            const proProfileIds = (proProfiles ?? []).map(p => p.id);
            let requestingProfileId: string | null = null;
            if (proProfileIds.length > 0) {
              await supabase.from('animal_access').update({
                statut: approved ? 'active' : 'revoked',
                ...(approved ? { granted_at: new Date().toISOString() } : { revoked_at: new Date().toISOString() }),
              }).in('pro_profile_id', proProfileIds).eq('animal_id', animalId);
              // Le profil précis qui avait fait la demande — pas forcément is_main.
              const { data: accessRow } = await supabase.from('animal_access')
                .select('pro_profile_id').in('pro_profile_id', proProfileIds)
                .eq('animal_id', animalId).maybeSingle();
              requestingProfileId = accessRow?.pro_profile_id ?? null;
            }

            await supabase.from('notifications').insert({
              uid:   pensionUid,
              type:  'pension_acces_reponse',
              title: approved ? `Accès accordé pour ${animalNom}` : `Demande refusée pour ${animalNom}`,
              body:  approved
                ? `Le propriétaire vous a autorisé à consulter la fiche de ${animalNom}.`
                : `Le propriétaire a refusé votre demande pour ${animalNom}.`,
              ...(requestingProfileId ? { profile_id: requestingProfileId } : {}),
              data:  { animalId, animalNom, approved: String(approved) },
              read:  false,
            });

            await supabase.from('notifications').delete().eq('id', pensionDialog.id);
            setNotifs(prev => prev.filter(n => n.id !== pensionDialog.id));
            setPensionDialog(null);
          }}
        />
      )}

      {/* Dialog annonce_expiration — renouveler en un clic */}
      {renewDialog && (
        <AnnonceRenewDialog
          notif={renewDialog}
          onClose={() => setRenewDialog(null)}
        />
      )}

      {groupeDialog && <NotifGroupeDialog notif={groupeDialog} onClose={() => setGroupeDialog(null)} />}

      {/* Recherche rapide (loupe) */}
      <QuickSearchModal open={searchOpen} onClose={() => setSearchOpen(false)} items={searchItems} />
    </header>
  );
}

// ── Dialog Renouveler une annonce bientôt expirée ─────────────────────────────

// ── Rappel regroupé : la liste s'ouvre, on choisit l'animal ──────────────────
// (miroir appli : notifications_page.dart _ouvrirGroupe)
function NotifGroupeDialog({ notif, onClose }: { notif: Notif; onClose: () => void }) {
  const router = useRouter();
  const data = (notif.data ?? {}) as unknown as {
    sections?: { titre?: string; items?: { animalId?: string; nom?: string; detail?: string }[] }[];
    profil_source?: string;
    // Rappel santé regroupé (functions/sante.js)
    table?: string; produit?: string; animalIds?: string[];
    animaux?: { id: string; nom?: string; detail?: string }[];
  };
  const chaleurs = notif.type === 'chaleurs_groupe';
  const soin = notif.type === 'sante';
  // Anciennes notifs santé sans noms : lus sur les fiches.
  const [nomsLus, setNomsLus] = useState<Record<string, string>>({});
  useEffect(() => {
    if (!soin || (data.animaux?.length ?? 0) > 0 || !data.animalIds?.length) return;
    supabase.from('animaux').select('id, nom').in('id', data.animalIds).then(({ data: rows }) => {
      setNomsLus(Object.fromEntries(((rows ?? []) as { id: string; nom?: string }[]).map(r => [String(r.id), r.nom ?? 'Animal'])));
    });
  }, [soin, data.animaux, data.animalIds]);
  const sections = soin ? [{
    titre: data.produit,
    items: (data.animaux?.length ? data.animaux : (data.animalIds ?? []).map(id => ({ id, nom: nomsLus[id] ?? '…', detail: undefined })))
      .map(a => ({ animalId: a.id, nom: a.nom, detail: a.detail })),
  }] : (data.sections ?? []);
  const libSoin = data.table === 'vaccinations' ? 'vaccins' : data.table === 'vermifuges' ? 'vermifuges' : 'antiparasitaires';
  const lien = (id: string) => `/mes-animaux/${id}${chaleurs ? '?tab=repro' : soin ? `?tab=sante${data.table ? `&cat=${data.table}` : ''}` : ''}`;
  const source = data.profil_source ?? 'eleveur';
  const planning = chaleurs || soin ? null
    : source === 'pension' ? '/pension/taches'
    : source === 'eleveur' || source === 'association' ? '/elevage/planning' : null;
  const aller = (href: string) => { onClose(); router.push(href); };
  return (
    <div className="fixed inset-0 z-[60] flex items-end sm:items-center justify-center bg-black/40 px-4" onClick={onClose}>
      <div className="bg-white rounded-t-3xl sm:rounded-2xl w-full max-w-md p-5 max-h-[85vh] overflow-y-auto" onClick={e => e.stopPropagation()}
        style={{ fontFamily: 'Galey, sans-serif' }}>
        <p className="font-extrabold text-base text-[#0C5C6C]">{notif.title}</p>
        <p className="text-xs text-gray-500 mt-0.5">{chaleurs ? 'Cliquez sur une femelle pour ouvrir son suivi des chaleurs.'
          : soin ? `Cliquez sur un animal pour ouvrir ses ${libSoin} dans son carnet.`
          : 'Cliquez sur un animal pour ouvrir sa fiche.'}</p>
        {sections.map((s, i) => (
          <div key={i} className="mt-3">
            {s.titre && <p className="text-sm font-extrabold text-[#1F2A2E]">{s.titre}</p>}
            <div className="mt-1 divide-y divide-gray-100">
              {(s.items ?? []).map((it, j) => it.animalId ? (
                <button key={j} onClick={() => aller(lien(it.animalId!))}
                  className="w-full flex items-center justify-between py-2 text-left hover:bg-gray-50 rounded">
                  <span className="text-sm font-semibold text-gray-800">{it.nom}{it.detail ? <span className="font-normal text-gray-500"> — {it.detail}</span> : null}</span>
                  <span className="text-[#0C5C6C] text-sm">›</span>
                </button>
              ) : (
                <p key={j} className="py-2 text-sm text-gray-700">{it.nom}</p>
              ))}
            </div>
          </div>
        ))}
        <div className="flex gap-2 mt-4">
          <button onClick={onClose} className="flex-1 py-2.5 rounded-xl text-sm font-semibold border border-gray-200 text-gray-600">Fermer</button>
          {planning && (
            <button onClick={() => aller(planning)} className="flex-1 py-2.5 rounded-xl text-sm font-semibold text-white bg-[#0C5C6C]">{source === 'pension' ? 'Valider / attribuer' : 'Voir le planning'}</button>
          )}
        </div>
      </div>
    </div>
  );
}

function AnnonceRenewDialog({ notif, onClose }: { notif: Notif; onClose: () => void }) {
  const router = useRouter();
  const annonceId = notif.data?.annonceId;
  const [titre, setTitre] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [renewing, setRenewing] = useState(false);

  useEffect(() => {
    if (!annonceId) { setLoading(false); return; }
    supabase.from('annonces').select('titre').eq('id', annonceId).maybeSingle()
      .then(({ data }) => { setTitre((data as { titre?: string } | null)?.titre ?? null); setLoading(false); });
  }, [annonceId]);

  async function renew() {
    if (!annonceId) return;
    setRenewing(true);
    const newExpires = new Date();
    newExpires.setDate(newExpires.getDate() + 30);
    await supabase.from('annonces').update({
      statut: 'disponible', expires_at: newExpires.toISOString(),
    }).eq('id', annonceId);
    setRenewing(false);
    onClose();
  }

  return (
    <div className="fixed inset-0 bg-black/40 z-50 flex items-end sm:items-center justify-center p-4" onClick={onClose}>
      <div className="bg-white rounded-2xl w-full max-w-sm p-5" onClick={e => e.stopPropagation()}>
        <h3 className="font-bold text-[#1F2A2E] text-base mb-2" style={{ fontFamily: 'Galey, sans-serif' }}>
          Annonce bientôt expirée
        </h3>
        <p className="text-sm text-gray-600 mb-5">
          {loading ? '…' : (titre ?? 'Cette annonce')} va bientôt expirer. La renouveler pour 30 jours de plus ?
        </p>
        <div className="flex gap-2">
          <button
            onClick={() => { onClose(); if (annonceId) router.push(`/annonces/${annonceId}`); }}
            className="flex-1 py-2.5 rounded-xl border border-gray-200 text-gray-600 text-sm font-medium hover:bg-gray-50 transition-colors">
            Voir l&apos;annonce
          </button>
          <button
            onClick={renew}
            disabled={renewing || !annonceId}
            className="flex-1 py-2.5 rounded-xl bg-[#0C5C6C] hover:bg-[#094F5D] disabled:opacity-50 text-white text-sm font-semibold transition-colors">
            {renewing ? '…' : 'Renouveler'}
          </button>
        </div>
      </div>
    </div>
  );
}

// ── Dialog Autoriser / Refuser accès pension ──────────────────────────────────

function PensionAccesDialog({ notif, ownerUid: _ownerUid, onClose, onDone }: {
  notif: Notif;
  ownerUid: string;
  onClose: () => void;
  onDone: (approved: boolean) => Promise<void>;
}) {
  const [loading, setLoading] = useState(false);

  async function handle(approved: boolean) {
    setLoading(true);
    await onDone(approved);
    setLoading(false);
  }

  return (
    <div style={{
      position: 'fixed', inset: 0, background: 'rgba(0,0,0,0.5)',
      display: 'flex', alignItems: 'center', justifyContent: 'center',
      zIndex: 2000, padding: 16,
    }}>
      <div style={{
        background: 'white', borderRadius: 20, padding: 28,
        maxWidth: 440, width: '100%', boxShadow: '0 20px 60px rgba(0,0,0,0.2)',
      }}>
        <div style={{ textAlign: 'center', marginBottom: 20 }}>
          <div style={{ fontSize: 40, marginBottom: 12 }}>🏡</div>
          <h2 style={{ margin: '0 0 8px', fontFamily: 'Galey, sans-serif', fontWeight: 700, fontSize: 18, color: '#1F2A2E' }}>
            {notif.title}
          </h2>
          <p style={{ margin: 0, fontFamily: 'Galey, sans-serif', fontSize: 14, color: '#6F767B', lineHeight: 1.5 }}>
            {notif.body}
          </p>
        </div>

        <div style={{ display: 'flex', gap: 12 }}>
          <button disabled={loading} onClick={() => handle(false)} style={{
            flex: 1, padding: '12px 0', borderRadius: 10,
            border: '1px solid #d32f2f', background: 'transparent',
            color: '#d32f2f', fontFamily: 'Galey, sans-serif',
            fontWeight: 700, fontSize: 14, cursor: loading ? 'not-allowed' : 'pointer',
          }}>Révoquer l&apos;accès</button>

          <button disabled={loading} onClick={() => handle(true)} style={{
            flex: 1, padding: '12px 0', borderRadius: 10,
            border: 'none', background: '#0C5C6C', color: 'white',
            fontFamily: 'Galey, sans-serif', fontWeight: 700,
            fontSize: 14, cursor: loading ? 'not-allowed' : 'pointer',
            opacity: loading ? 0.7 : 1,
          }}>{loading ? '…' : 'OK'}</button>
        </div>

        <button onClick={onClose} style={{
          display: 'block', margin: '16px auto 0', background: 'none', border: 'none',
          color: '#9ca3af', fontFamily: 'Galey, sans-serif', fontSize: 13, cursor: 'pointer',
        }}>Annuler</button>
      </div>
    </div>
  );
}
