'use client';

// Tableau de bord d'une portée : vue d'ensemble, pesées, soins, alimentation,
// planning et observations, depuis une seule page. Les pesées et les soins
// sont ceux du carnet de chaque chiot (aucune copie), les échéances celles
// des protocoles, tâches et agenda de l'élevage.
// Employé : /mes-animaux/portee/<pid>?employeur=<profil élevage>.
// Miroir appli : lib/pages/eleveur/animaux/portee_dashboard_page.dart.
import { Suspense, useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import Link from 'next/link';
import { useParams, useRouter, useSearchParams } from 'next/navigation';
import { supabase } from '@/lib/supabase';
import { useAuth } from '@/lib/auth-context';
import { thumbUrl } from '@/lib/upload-media';
import { resoudreEmployeur, type EmployeurContexte } from '@/lib/employeur-contexte';
import { chargerPortee, naissancePortee, type ChiotDetail, type DonneesPortee, type ObservationPortee, type ParentPortee } from '@/lib/portee-donnees';
import {
  ageJours, compteurs, construireEcheances, couleursChiots, estFemelle, estMale, estPresent, fmtDate, grouperSoins, situationChiot,
  libelleAge, libelleCategorieObs, libelleConcernes, libelleJ, libelleModeAlim, pointsVigilance, poidsLabel, signe, suiviPoids,
  COULEUR_NIVEAU, LIBELLE_CATEGORIE, LIBELLE_STATUT, CATEGORIES_OBSERVATION,
  type Echeance, type PointVigilance, type SuiviPoids,
} from '@/lib/portee-suivi';
import Icone from '@/components/portee/Icone';
import ContactAcquereurButton from '@/components/animaux/ContactAcquereurButton';
import CourbesPortee from '@/components/portee/CourbesPortee';
import PeseeCollectiveModal from '@/components/portee/PeseeCollectiveModal';
import { AlimentationModal, ObservationModal, ReglagesPorteeModal } from '@/components/portee/PorteeFormulaires';
import PorteeSoinModal from '@/components/animaux/PorteeSoinModal';
import EditPorteeModal, { type PorteeAnimal } from '@/components/animaux/EditPorteeModal';
import { AddTacheModal, loadMembres, type MembreOption } from '@/components/agenda/AddTacheModal';

type Onglet = 'tableau' | 'chiots' | 'poids' | 'sante' | 'alimentation' | 'planning' | 'observations';
const ONGLETS: { v: Onglet; label: string; icone: string }[] = [
  { v: 'tableau', label: 'Tableau de bord', icone: 'accueil' },
  { v: 'chiots', label: 'Chiots', icone: 'patte' },
  { v: 'poids', label: 'Courbes de poids', icone: 'courbe' },
  { v: 'sante', label: 'Soins et santé', icone: 'soin' },
  { v: 'alimentation', label: 'Alimentation', icone: 'repas' },
  { v: 'planning', label: 'Planning', icone: 'calendrier' },
  { v: 'observations', label: 'Observations', icone: 'note' },
];

type Fenetre = null | 'pesee' | 'soin' | 'rdv' | 'observation' | 'alimentation' | 'reglages' | 'tache' | 'modifier';

// ── Petits éléments ──────────────────────────────────────────────────────────

function Bloc({ titre, icone, action, children, className = '' }: { titre: string; icone: string; action?: ReactNode; children: ReactNode; className?: string }) {
  return (
    <section className={`bg-white border border-gray-200 rounded-xl p-4 sm:p-5 min-w-0 ${className}`}>
      <div className="flex items-center gap-2 mb-3">
        <Icone nom={icone} className="w-[18px] h-[18px] text-[#0C5C6C] shrink-0" />
        <h2 className="flex-1 text-[15px] font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>{titre}</h2>
        {action}
      </div>
      {children}
    </section>
  );
}

function LienBloc({ onClick, children }: { onClick: () => void; children: ReactNode }) {
  return (
    <button type="button" onClick={onClick} className="text-xs font-semibold text-[#0C5C6C] hover:underline inline-flex items-center gap-1 shrink-0">
      {children}<Icone nom="fleche" className="w-3.5 h-3.5" />
    </button>
  );
}

function Vide({ children }: { children: ReactNode }) {
  return <p className="text-sm text-gray-500 py-4">{children}</p>;
}

function Sexe({ s }: { s?: string | null }) {
  if (estMale(s)) return <Icone nom="male" className="w-3.5 h-3.5 text-[#2F7F8F] shrink-0" titre="Mâle" />;
  if (estFemelle(s)) return <Icone nom="femelle" className="w-3.5 h-3.5 text-[#C0567A] shrink-0" titre="Femelle" />;
  return null;
}

function Pastille({ couleur }: { couleur?: string }) {
  return <span className="w-2.5 h-2.5 rounded-full shrink-0" style={{ background: couleur ?? '#B8BEC6' }} />;
}

function Evolution({ s }: { s: SuiviPoids }) {
  const c = COULEUR_NIVEAU[s.niveau];
  if (s.variationPct == null) return <span className="text-xs text-gray-400">—</span>;
  return (
    <span className="inline-flex items-center gap-1 text-xs font-semibold px-1.5 py-0.5 rounded" style={{ color: c.fg, background: c.bg }} title={c.label}>
      <Icone nom={s.niveau === 'perte' ? 'baisse' : s.niveau === 'stagnation' ? 'stable' : 'hausse'} className="w-3 h-3" />
      {signe(s.variationG ?? 0)} g · {signe(s.variationPct, 1)} %
    </span>
  );
}

function Menu({ libelle, icone, primaire, items }: { libelle: string; icone: string; primaire?: boolean; items: { label: string; icone: string; onClick?: () => void; href?: string }[] }) {
  const [ouvert, setOuvert] = useState(false);
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!ouvert) return;
    const f = (e: MouseEvent) => { if (ref.current && !ref.current.contains(e.target as Node)) setOuvert(false); };
    const k = (e: KeyboardEvent) => { if (e.key === 'Escape') setOuvert(false); };
    document.addEventListener('mousedown', f); document.addEventListener('keydown', k);
    return () => { document.removeEventListener('mousedown', f); document.removeEventListener('keydown', k); };
  }, [ouvert]);
  if (!items.length) return null;
  return (
    <div className="relative" ref={ref}>
      <button type="button" onClick={() => setOuvert(v => !v)} aria-expanded={ouvert} aria-haspopup="menu"
        className={`h-10 px-3.5 rounded-lg text-sm font-semibold inline-flex items-center gap-2 ${primaire ? 'bg-[#0C5C6C] hover:bg-[#094F5D] text-white' : 'bg-white border border-gray-300 text-[#1F2A2E] hover:bg-gray-50'}`}>
        <Icone nom={icone} />{libelle}<Icone nom="bas" className={`w-3.5 h-3.5 transition-transform ${ouvert ? 'rotate-180' : ''}`} />
      </button>
      {ouvert && (
        <div role="menu" className="absolute right-0 top-full mt-2 w-64 bg-white rounded-lg shadow-lg border border-gray-200 py-1 z-30">
          {items.map(it => it.href ? (
            <Link key={it.label} href={it.href} role="menuitem" className="flex items-center gap-2.5 px-4 py-2.5 text-sm text-[#1F2A2E] hover:bg-gray-50">
              <Icone nom={it.icone} className="w-4 h-4 text-[#0C5C6C]" />{it.label}
            </Link>
          ) : (
            <button key={it.label} type="button" role="menuitem" onClick={() => { setOuvert(false); it.onClick?.(); }}
              className="w-full flex items-center gap-2.5 px-4 py-2.5 text-sm text-left text-[#1F2A2E] hover:bg-gray-50">
              <Icone nom={it.icone} className="w-4 h-4 text-[#0C5C6C]" />{it.label}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

const STYLE_STATUT: Record<Echeance['statut'], string> = {
  en_retard: 'text-[#B3261E] bg-[#FBEAEA]',
  aujourdhui: 'text-[#A3610B] bg-[#FDF3E4]',
  a_venir: 'text-[#0C5C6C] bg-[#E8F4F6]',
  fait: 'text-[#3F7A2E] bg-[#EEF5EA]',
};

// ── Page ─────────────────────────────────────────────────────────────────────

function PorteeTableauDeBord() {
  const { pid: pidBrut } = useParams<{ pid: string }>();
  const pid = decodeURIComponent(pidBrut ?? '');
  const router = useRouter();
  const searchParams = useSearchParams();
  const { user, loading, activeProfileId } = useAuth();

  const employeurParam = searchParams.get('employeur') ?? '';
  const estEmploye = !!employeurParam;
  const qsEmployeur = estEmploye ? `?employeur=${encodeURIComponent(employeurParam)}` : '';
  const ongletParam = searchParams.get('onglet') as Onglet | null;
  const [onglet, setOngletState] = useState<Onglet>(ONGLETS.some(o => o.v === ongletParam) ? ongletParam! : 'tableau');
  const setOnglet = (o: Onglet) => {
    setOngletState(o);
    const p = new URLSearchParams(searchParams.toString());
    if (o === 'tableau') p.delete('onglet'); else p.set('onglet', o);
    router.replace(`/mes-animaux/portee/${encodeURIComponent(pid)}${p.toString() ? `?${p}` : ''}`, { scroll: false });
  };

  const [employeur, setEmployeur] = useState<EmployeurContexte | null>(null);
  const [cogerant, setCogerant] = useState(false);
  const [d, setD] = useState<DonneesPortee | null>(null);
  const [chargement, setChargement] = useState(true);
  const [fenetre, setFenetre] = useState<Fenetre>(null);
  const [obsEdit, setObsEdit] = useState<ObservationPortee | null>(null);
  const [membres, setMembres] = useState<MembreOption[]>([]);
  const [chiotsComplets, setChiotsComplets] = useState<PorteeAnimal[] | null>(null);

  useEffect(() => { if (!loading && !user) router.push('/connexion'); }, [loading, user, router]);

  const charger = useCallback(async () => {
    if (!pid) return;
    const r = await chargerPortee(pid);
    setD(r);
    setChargement(false);
  }, [pid]);
  useEffect(() => { if (user) charger(); }, [user, charger]);

  useEffect(() => {
    if (!user || !employeurParam) return;
    resoudreEmployeur(employeurParam, user.uid).then(setEmployeur).catch(() => setEmployeur(null));
  }, [user, employeurParam]);

  const uidElevage = d?.chiots[0]?.uid_eleveur ?? null;
  useEffect(() => {
    if (!user || !uidElevage || uidElevage === user.uid || estEmploye) return;
    supabase.from('elevage_cogerants').select('id').eq('uid_gerant', uidElevage).eq('uid_cogerant', user.uid)
      .eq('statut', 'actif').is('date_fin', null).limit(1)
      .then(({ data }) => setCogerant((data ?? []).length > 0));
  }, [user, uidElevage, estEmploye]);

  const titulaire = !!user && !!uidElevage && (uidElevage === user.uid || cogerant);
  const perms = employeur?.perms ?? [];
  const peutSante = titulaire || (estEmploye && (perms.includes('write_sante') || perms.includes('write_animaux')));
  const peutRepro = titulaire || (estEmploye && perms.includes('write_repro'));
  const profilElevage = d?.chiots[0]?.profile_id ?? (estEmploye ? employeur?.profileId ?? null : activeProfileId || null);

  // ── Calculs ────────────────────────────────────────────────────────────────
  const chiots = useMemo(() => d?.chiots ?? [], [d]);
  const presents = useMemo(() => chiots.filter(estPresent), [chiots]);
  const naissance = useMemo(() => naissancePortee(chiots), [chiots]);
  const age = ageJours(naissance);
  const couleurs = useMemo(() => couleursChiots(chiots), [chiots]);
  const cpt = useMemo(() => compteurs(chiots), [chiots]);
  const suivis = useMemo(() => {
    const m: Record<string, SuiviPoids> = {};
    for (const c of chiots) m[c.id] = suiviPoids((d?.pesees ?? []).filter(p => p.animal_id === c.id), d?.reglages);
    return m;
  }, [chiots, d]);
  const soins = useMemo(() => grouperSoins(d?.soins ?? []), [d]);
  const echeances = useMemo(() => construireEcheances(d?.echeances ?? []), [d]);
  const alimActuelle = d?.alimentation[0] ?? null;
  const vigilance = useMemo<PointVigilance[]>(() => d ? pointsVigilance({
    chiots, suivis, echeances, reglages: d.reglages, naissance, aDesSoins: soins.length > 0, aAlimentation: !!alimActuelle,
  }) : [], [d, chiots, suivis, echeances, naissance, soins.length, alimActuelle]);

  const mere = d?.mere ?? null;
  const titre = mere?.nom ? `Portée de ${mere.nom}` : 'Portée';
  const race = chiots.find(c => c.race)?.race ?? '';
  const photo = d?.photoUrl ?? chiots.find(c => c.photo_url)?.photo_url ?? mere?.photo_url ?? null;
  const lienFiche = (id: string, tab?: string) => `/mes-animaux/${id}${tab ? `?tab=${tab}` : ''}`;
  const lienAgenda = estEmploye ? '/mes-taches' : '/elevage/agenda';
  const nomChiot = (id: string) => chiots.find(c => c.id === id)?.nom?.trim() || 'Sans nom';

  async function ouvrir(f: Fenetre) {
    if (f === 'tache' && !membres.length && uidElevage && user) setMembres(await loadMembres(uidElevage, 'eleveur', user.uid).catch(() => []));
    if (f === 'modifier' && !chiotsComplets) {
      const { data } = await supabase.from('animaux').select('*').eq('portee_id', pid).order('nom');
      setChiotsComplets((data ?? []) as PorteeAnimal[]);
    }
    setFenetre(f);
  }
  const fermerEtRecharger = () => { setFenetre(null); setObsEdit(null); charger(); };

  async function supprimerObservation(o: ObservationPortee) {
    if (!confirm('Supprimer cette observation ?')) return;
    const { error } = await supabase.from('portee_observations').delete().eq('id', o.id);
    if (error) alert(`Suppression impossible : ${error.message}`); else charger();
  }
  async function supprimerAlimentation(id: string) {
    if (!confirm("Supprimer cette ligne de l'historique ?")) return;
    const { error } = await supabase.from('portee_alimentation').delete().eq('id', id);
    if (error) alert(`Suppression impossible : ${error.message}`); else charger();
  }

  // ── États de chargement ────────────────────────────────────────────────────
  if (loading || (chargement && user)) {
    return <div className="flex justify-center py-24"><div className="w-8 h-8 border-2 border-[#0C5C6C] border-t-transparent rounded-full animate-spin" /></div>;
  }
  if (!d) {
    return (
      <div className="max-w-xl mx-auto px-4 py-16 text-center">
        <p className="text-lg font-semibold text-[#1F2A2E]">Portée introuvable</p>
        <p className="text-sm text-gray-500 mt-1">Elle a peut-être été supprimée, ou vous n&apos;y avez pas accès.</p>
        <Link href={`/mes-animaux${qsEmployeur}`} className="inline-block mt-4 text-sm font-semibold text-[#0C5C6C] hover:underline">Retour à mes animaux</Link>
      </div>
    );
  }

  const actionsRapides = peutSante ? [
    { label: 'Pesée collective', icone: 'balance', onClick: () => ouvrir('pesee') },
    { label: 'Soin collectif', icone: 'soin', onClick: () => ouvrir('soin') },
    { label: 'Observation de portée', icone: 'note', onClick: () => ouvrir('observation') },
  ] : [];
  const menuActions = [
    ...actionsRapides,
    ...(peutSante ? [{ label: "Modifier l'alimentation", icone: 'repas', onClick: () => ouvrir('alimentation') }] : []),
    ...(peutRepro ? [{ label: 'Modifier les informations', icone: 'crayon', onClick: () => ouvrir('modifier') }] : []),
    ...(peutSante ? [{ label: 'Photo et seuils de vigilance', icone: 'reglages', onClick: () => ouvrir('reglages') }] : []),
    ...(titulaire && !estEmploye ? [{ label: 'Créer une annonce', icone: 'plus', href: `/annonces/creer?portee_id=${encodeURIComponent(pid)}` }] : []),
  ];
  const menuAjouter = peutSante ? [
    { label: 'Pesée', icone: 'balance', onClick: () => ouvrir('pesee') },
    { label: 'Soin', icone: 'soin', onClick: () => ouvrir('soin') },
    { label: 'Rendez-vous vétérinaire', icone: 'sante', onClick: () => ouvrir('rdv') },
    { label: 'Observation', icone: 'note', onClick: () => ouvrir('observation') },
    { label: 'Tâche au planning', icone: 'calendrier', onClick: () => ouvrir('tache') },
  ] : [];

  const prochaines = echeances.filter(e => e.statut !== 'fait');
  const enRetardEtProchaines = [...prochaines.filter(e => e.statut === 'en_retard'), ...prochaines.filter(e => e.statut !== 'en_retard')];

  // ── Blocs ──────────────────────────────────────────────────────────────────
  const blocVueEnsemble = (
    <Bloc titre="Vue d'ensemble" icone="calendrier">
      <div className="flex flex-col md:flex-row gap-4 md:items-center">
        <div className="flex gap-3">
          {[d.pere, d.mere].map((p, i) => <CarteParent key={i} p={p} role={i === 0 ? 'Père' : 'Mère'} lien={p?.id ? lienFiche(p.id) : null} />)}
        </div>
        <ul className="space-y-1.5 text-sm text-[#1F2A2E] md:min-w-[180px]">
          <li className="flex items-center gap-2"><Icone nom="calendrier" className="w-4 h-4 text-gray-500" />Naissance : {fmtDate(naissance)}</li>
          <li className="flex items-center gap-2"><Icone nom="sablier" className="w-4 h-4 text-gray-500" />Âge : {libelleAge(age)}</li>
          <li className="flex items-center gap-2"><Icone nom="groupe" className="w-4 h-4 text-gray-500" />
            {cpt.nes} né{cpt.nes > 1 ? 's' : ''} · {cpt.males} M · {cpt.femelles} F{cpt.nes - cpt.males - cpt.femelles > 0 ? ` · ${cpt.nes - cpt.males - cpt.femelles} ?` : ''}
          </li>
        </ul>
        <EffectifsPortee cpt={cpt} onVoir={() => setOnglet('chiots')} />
      </div>
    </Bloc>
  );

  const blocActions = actionsRapides.length > 0 && (
    <Bloc titre="Actions rapides" icone="eclair">
      <div className="grid grid-cols-3 gap-2">
        {actionsRapides.map(a => (
          <button key={a.label} type="button" onClick={a.onClick}
            className="rounded-lg border border-[#CFE0E3] bg-[#F4F9FA] hover:bg-[#E8F4F6] hover:border-[#0C5C6C] px-2 py-3.5 flex flex-col items-center gap-1.5 text-center transition-colors">
            <Icone nom={a.icone} className="w-6 h-6 text-[#0C5C6C]" />
            <span className="text-[12.5px] font-semibold text-[#1F2A2E] leading-tight">{a.label}</span>
          </button>
        ))}
      </div>
    </Bloc>
  );

  const tableauPesees = (limite?: number) => {
    const lignes = (limite ? presents : chiots).slice(0, limite);
    return lignes.length === 0 ? <Vide>Aucun chiot à l&apos;élevage.</Vide> : (
      <div className="overflow-x-auto -mx-1">
        <table className="w-full text-sm">
          <thead>
            <tr className="text-[11px] uppercase tracking-wide text-gray-500 border-b border-gray-100">
              <th className="text-left font-semibold py-2 px-1">Chiot</th>
              <th className="text-right font-semibold py-2 px-1">Poids</th>
              <th className="text-right font-semibold py-2 px-1">Évolution</th>
              <th className="text-right font-semibold py-2 px-1" title="Variation ramenée à 7 jours">7 j</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-gray-50">
            {lignes.map(c => {
              const s = suivis[c.id];
              const present = estPresent(c);
              return (
                <tr key={c.id} className={present ? '' : 'text-gray-500 bg-gray-50/60'}>
                  <td className="py-2 px-1">
                    <Link href={lienFiche(c.id, 'sante')} className="flex items-center gap-1.5 font-semibold text-[#1F2A2E] hover:text-[#0C5C6C]">
                      <Pastille couleur={couleurs[c.id]} /><span className="truncate max-w-[110px]">{c.nom?.trim() || 'Sans nom'}</span><Sexe s={c.sexe} />
                    </Link>
                  </td>
                  <td className="py-2 px-1 text-right whitespace-nowrap">
                    {s.derniere ? <><span className="font-semibold">{poidsLabel(s.derniere.kg)}</span><span className="block text-[11px] text-gray-500">{fmtDate(s.derniere.date)}</span></> : <span className="text-xs text-gray-400">Jamais pesé</span>}
                  </td>
                  <td className="py-2 px-1 text-right">{present ? <Evolution s={s} /> : <span className="text-xs">{situationChiot(c).label}</span>}</td>
                  <td className="py-2 px-1 text-right text-xs whitespace-nowrap" style={{ color: !present || s.tendance7jPct == null ? '#9AA0A4' : s.tendance7jPct < 0 ? '#B3261E' : '#3F7A2E' }}>
                    {!present || s.tendance7jPct == null ? <span title={present ? 'Pas assez de pesées sur 7 jours' : undefined}>—</span> : `${signe(s.tendance7jPct, 0)} %`}
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    );
  };

  const listeEcheances = (liste: Echeance[]) => (
    <ol className="relative">
      {liste.map((e, i) => (
        <li key={e.cle} className="flex gap-3 pb-3 last:pb-0">
          <div className="flex flex-col items-center pt-1">
            <span className={`w-2.5 h-2.5 rounded-full border-2 ${e.statut === 'en_retard' ? 'border-[#B3261E]' : 'border-[#0C5C6C]'} bg-white`} />
            {i < liste.length - 1 && <span className="flex-1 w-px bg-gray-200 mt-1" />}
          </div>
          <div className="flex-1 min-w-0">
            <div className="flex flex-wrap items-center gap-x-2 gap-y-0.5">
              <span className="text-sm font-semibold text-[#1F2A2E]">{libelleJ(ageJours(naissance, e.date))} <span className="font-normal text-gray-500">({fmtDate(e.date)})</span></span>
              <span className={`text-[11px] font-semibold px-1.5 py-0.5 rounded ${STYLE_STATUT[e.statut]}`}>{LIBELLE_STATUT[e.statut]}</span>
            </div>
            <p className="text-sm text-[#1F2A2E] truncate" title={e.titre}><span className="text-gray-500">{LIBELLE_CATEGORIE[e.categorie]} · </span>{e.titre}</p>
            <p className="text-[11px] text-gray-500 truncate">{libelleConcernes(e.animalIds, chiots.filter(c => estPresent(c) || e.animalIds.includes(c.id)))}</p>
          </div>
        </li>
      ))}
    </ol>
  );

  const tableauSoins = (limite?: number) => {
    const liste = limite ? soins.slice(0, limite) : soins;
    return liste.length === 0 ? <Vide>Aucun soin enregistré dans le carnet des chiots.</Vide> : (
      <div className="overflow-x-auto -mx-1">
        <table className="w-full text-sm min-w-[520px]">
          <thead>
            <tr className="text-[11px] uppercase tracking-wide text-gray-500 border-b border-gray-100">
              <th className="text-left font-semibold py-2 px-1">Date</th>
              <th className="text-left font-semibold py-2 px-1">Type</th>
              <th className="text-left font-semibold py-2 px-1">Produit / détail</th>
              <th className="text-left font-semibold py-2 px-1">Dosage</th>
              <th className="text-left font-semibold py-2 px-1">Chiots</th>
              <th className="text-left font-semibold py-2 px-1">Par</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-gray-50">
            {liste.map(s => (
              <tr key={s.cle}>
                <td className="py-2 px-1 whitespace-nowrap">{fmtDate(s.date)}<span className="block text-[11px] text-gray-500">{libelleJ(ageJours(naissance, s.date))}</span></td>
                <td className="py-2 px-1 font-semibold whitespace-nowrap">{s.type}</td>
                <td className="py-2 px-1">{s.produit || '—'}</td>
                <td className="py-2 px-1 text-gray-600">{s.dosage || '—'}</td>
                <td className="py-2 px-1 text-gray-600">{libelleConcernes(s.animalIds, chiots.filter(c => estPresent(c) || s.animalIds.includes(c.id)))}</td>
                <td className="py-2 px-1 text-gray-600">{s.intervenant || '—'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    );
  };

  const ficheAlimentation = alimActuelle ? (
    <dl className="grid grid-cols-1 sm:grid-cols-2 gap-x-6 gap-y-2 text-sm">
      {[
        ['Mode actuel', libelleModeAlim(alimActuelle.mode)],
        ['Début du sevrage', alimActuelle.date_debut_sevrage ? `${fmtDate(alimActuelle.date_debut_sevrage)} (${libelleJ(ageJours(naissance, alimActuelle.date_debut_sevrage))})` : null],
        ['Aliment', alimActuelle.aliment],
        ['Repas', alimActuelle.frequence],
        ['Quantités', alimActuelle.quantites],
        ['Compléments', alimActuelle.complements],
        ['Observations digestives', alimActuelle.observations_digestives],
      ].map(([k, v]) => (
        <div key={k as string} className="min-w-0">
          <dt className="text-[11px] uppercase tracking-wide text-gray-500">{k}</dt>
          <dd className="text-[#1F2A2E]">{v || '—'}</dd>
        </div>
      ))}
      <p className="sm:col-span-2 text-[11px] text-gray-500">Depuis le {fmtDate(alimActuelle.date_effet)}{alimActuelle.auteur_nom ? ` · ${alimActuelle.auteur_nom}` : ''}</p>
    </dl>
  ) : <Vide>Alimentation non renseignée.{peutSante && ' Indiquez le mode d’alimentation et, le moment venu, le sevrage.'}</Vide>;

  const journal = (liste: ObservationPortee[], complet: boolean) => liste.length === 0 ? <Vide>Aucune observation pour l&apos;instant.</Vide> : (
    <ul className="divide-y divide-gray-100">
      {liste.map(o => {
        const auteur = o.auteur_uid === user?.uid;
        return (
          <li key={o.id} className="py-2.5 flex gap-3">
            <div className="w-24 shrink-0 text-sm">
              <p className="font-semibold text-[#1F2A2E]">{libelleJ(ageJours(naissance, o.date))}</p>
              <p className="text-[11px] text-gray-500">{fmtDate(o.date)}</p>
            </div>
            <div className="flex-1 min-w-0">
              <p className="text-[11px] font-semibold uppercase tracking-wide text-gray-500">{libelleCategorieObs(o.categorie)}
                {o.animaux_ids.length > 0 && <span className="normal-case tracking-normal font-normal"> · {o.animaux_ids.map(nomChiot).join(', ')}</span>}
              </p>
              <p className={`text-sm text-[#1F2A2E] ${complet ? '' : 'line-clamp-2'}`}>{o.commentaire}</p>
              {complet && o.photos.length > 0 && (
                <div className="flex flex-wrap gap-1.5 mt-1.5">
                  {o.photos.map(u => (
                    <a key={u} href={u} target="_blank" rel="noreferrer" className="block w-16 h-16 rounded-lg overflow-hidden bg-gray-100">
                      {/* eslint-disable-next-line @next/next/no-img-element */}
                      <img src={thumbUrl(u, 160)} alt="Photo de l'observation" className="w-full h-full object-cover" />
                    </a>
                  ))}
                </div>
              )}
              <p className="text-[11px] text-gray-500 mt-0.5">
                {o.auteur_nom || 'Auteur inconnu'}{!complet && o.photos.length > 0 ? ` · ${o.photos.length} photo${o.photos.length > 1 ? 's' : ''}` : ''}
              </p>
            </div>
            {complet && peutSante && (auteur || titulaire) && (
              <div className="flex items-start gap-1">
                {auteur && <button type="button" onClick={() => { setObsEdit(o); setFenetre('observation'); }} className="p-1.5 rounded text-gray-400 hover:text-[#0C5C6C] hover:bg-gray-50" aria-label="Modifier"><Icone nom="crayon" /></button>}
                <button type="button" onClick={() => supprimerObservation(o)} className="p-1.5 rounded text-gray-400 hover:text-red-600 hover:bg-gray-50" aria-label="Supprimer"><Icone nom="corbeille" /></button>
              </div>
            )}
          </li>
        );
      })}
    </ul>
  );

  const blocSynthese = (
    <Bloc titre="Synthèse et points de vigilance" icone={vigilance.some(v => v.niveau === 'alerte') ? 'alerte' : 'ok'}>
      {vigilance.length === 0 ? (
        presents.length === 0 ? <Vide>Plus aucun chiot à l&apos;élevage : rien à surveiller.</Vide> : (
          <p className="text-sm text-[#3F7A2E] flex items-start gap-2">
            <Icone nom="ok" className="w-4 h-4 mt-0.5 shrink-0" />Aucun point de vigilance d&apos;après les pesées, soins et échéances enregistrés.
          </p>
        )
      ) : (
        <ul className="space-y-2">
          {vigilance.map((v, i) => (
            <li key={i} className="flex items-start gap-2 text-sm">
              <Icone nom={v.niveau === 'info' ? 'info' : 'alerte'} className={`w-4 h-4 mt-0.5 shrink-0 ${v.niveau === 'alerte' ? 'text-[#B3261E]' : v.niveau === 'attention' ? 'text-[#A3610B]' : 'text-[#0C5C6C]'}`} />
              <span className="flex-1 text-[#1F2A2E]">{v.texte}</span>
              {v.onglet && <button type="button" onClick={() => setOnglet(v.onglet as Onglet)} className="text-xs font-semibold text-[#0C5C6C] hover:underline shrink-0">Voir</button>}
            </li>
          ))}
        </ul>
      )}
      <p className="text-[11px] text-gray-500 mt-3">Indications calculées à partir des données saisies, sans valeur de diagnostic.</p>
    </Bloc>
  );

  // ── Rendu ──────────────────────────────────────────────────────────────────
  return (
    <div className="max-w-7xl mx-auto px-4 py-6">
      <nav aria-label="Fil d'Ariane" className="flex items-center gap-1.5 text-sm text-gray-500 mb-4 min-w-0">
        <Link href={`/mes-animaux${qsEmployeur}`} className="hover:text-[#0C5C6C] shrink-0">Mes animaux</Link>
        <Icone nom="droite" className="w-3.5 h-3.5 shrink-0" />
        <Link href={`/mes-animaux${qsEmployeur ? `${qsEmployeur}&` : '?'}sub=bebes`} className="hover:text-[#0C5C6C] shrink-0">Portées</Link>
        <Icone nom="droite" className="w-3.5 h-3.5 shrink-0" />
        <span className="text-[#1F2A2E] font-medium truncate">{titre}</span>
      </nav>

      {d.tablesAbsentes && (
        <p className="mb-4 text-sm text-[#A3610B] bg-[#FDF3E4] border border-[#F2D7AE] rounded-lg px-3 py-2">
          Observations, alimentation et réglages de la portée indisponibles : la mise à jour de la base de données n&apos;est pas encore installée.
        </p>
      )}

      <header className="flex flex-col sm:flex-row sm:items-center gap-4 mb-5">
        <div className="flex items-center gap-4 min-w-0 flex-1">
          <div className="w-20 h-20 sm:w-24 sm:h-20 rounded-xl overflow-hidden bg-[#EDF2F2] shrink-0 flex items-center justify-center text-[#8B9FA1]">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            {photo ? <img src={thumbUrl(photo, 300)} alt="" className="w-full h-full object-cover" /> : <Icone nom="patte" className="w-8 h-8" />}
          </div>
          <div className="min-w-0">
            <h1 className="text-2xl font-bold text-[#1F2A2E] truncate" style={{ fontFamily: 'Galey, sans-serif' }}>{titre}</h1>
            <p className="text-sm text-gray-600 mt-1">
              {[race, `${cpt.nes} chiot${cpt.nes > 1 ? 's' : ''}`, cpt.presents !== cpt.nes ? `${cpt.presents} à l'élevage` : null, naissance ? `Nés le ${fmtDate(naissance)}` : null].filter(Boolean).join(' · ')}
              {age != null && age >= 0 && <span className="text-gray-500"> · {libelleJ(age)} ({Math.floor(age / 7)} sem.)</span>}
            </p>
            {estEmploye && employeur && <p className="text-xs text-gray-500 mt-0.5">{employeur.nom}</p>}
          </div>
        </div>
        <div className="flex gap-2 shrink-0">
          <Menu libelle="Actions rapides" icone="eclair" items={menuActions} />
          <Menu libelle="Ajouter" icone="plus" primaire items={menuAjouter} />
        </div>
      </header>

      <div className="border-b border-gray-200 mb-5 -mx-4 px-4 overflow-x-auto">
        <div role="tablist" className="flex gap-1 min-w-max">
          {ONGLETS.map(o => (
            <button key={o.v} type="button" role="tab" aria-selected={onglet === o.v} onClick={() => setOnglet(o.v)}
              className={`inline-flex items-center gap-2 px-3 py-2.5 text-sm font-semibold border-b-2 -mb-px whitespace-nowrap ${onglet === o.v ? 'border-[#0C5C6C] text-[#0C5C6C]' : 'border-transparent text-gray-600 hover:text-[#1F2A2E]'}`}>
              <Icone nom={o.icone} />{o.label}{o.v === 'chiots' ? ` (${cpt.nes})` : ''}
            </button>
          ))}
        </div>
      </div>

      {onglet === 'tableau' && (
        <div className="grid gap-4 grid-cols-1 lg:grid-cols-12">
          <div className="order-2 lg:order-none lg:col-span-8">{blocVueEnsemble}</div>
          {blocActions && <div className="order-1 lg:order-none lg:col-span-4">{blocActions}</div>}
          <div className="order-5 lg:order-none lg:col-span-7 xl:col-span-5">
            <Bloc titre="Courbes de poids" icone="courbe" action={<LienBloc onClick={() => setOnglet('poids')}>Voir le détail</LienBloc>}>
              <CourbesPortee chiots={chiots} pesees={d.pesees} couleurs={couleurs} naissance={naissance} reglages={d.reglages} hauteur={230} compact lienFiche={id => lienFiche(id, 'sante')} />
            </Bloc>
          </div>
          <div className="order-4 lg:order-none lg:col-span-5 xl:col-span-4">
            <Bloc titre="Dernières pesées" icone="balance" action={peutSante && presents.length > 0 ? <LienBloc onClick={() => ouvrir('pesee')}>Peser</LienBloc> : undefined}>
              {tableauPesees(8)}
            </Bloc>
          </div>
          <div className="order-6 lg:order-none lg:col-span-12 xl:col-span-3">
            <Bloc titre="Prochaines échéances" icone="calendrier" action={<LienBloc onClick={() => setOnglet('planning')}>Planning</LienBloc>}>
              {enRetardEtProchaines.length === 0 ? <Vide>Aucune échéance programmée.</Vide> : listeEcheances(enRetardEtProchaines.slice(0, 5))}
            </Bloc>
          </div>
          <div className="order-7 lg:order-none lg:col-span-7">
            <Bloc titre="Suivi sanitaire" icone="soin" action={<LienBloc onClick={() => setOnglet('sante')}>Historique</LienBloc>}>
              {tableauSoins(4)}
            </Bloc>
          </div>
          <div className="order-8 lg:order-none lg:col-span-5">
            <Bloc titre="Alimentation et sevrage" icone="repas" action={peutSante && !d.tablesAbsentes ? (
              <button type="button" onClick={() => ouvrir('alimentation')} className="h-8 px-2.5 rounded-lg border border-gray-200 text-xs font-semibold text-[#1F2A2E] hover:bg-gray-50 inline-flex items-center gap-1.5">
                <Icone nom="crayon" className="w-3.5 h-3.5" />Modifier
              </button>) : undefined}>
              {ficheAlimentation}
            </Bloc>
          </div>
          <div className="order-9 lg:order-none lg:col-span-7">
            <Bloc titre="Observations" icone="note" action={<LienBloc onClick={() => setOnglet('observations')}>Journal</LienBloc>}>
              {journal(d.observations.slice(0, 4), false)}
              {peutSante && !d.tablesAbsentes && (
                <button type="button" onClick={() => ouvrir('observation')} className="mt-2 h-9 px-3 rounded-lg border border-gray-200 text-sm font-semibold text-[#0C5C6C] hover:bg-gray-50 inline-flex items-center gap-1.5">
                  <Icone nom="plus" />Ajouter une observation
                </button>
              )}
            </Bloc>
          </div>
          <div className="order-3 lg:order-none lg:col-span-5">{blocSynthese}</div>
        </div>
      )}

      {onglet === 'chiots' && (
        chiots.length === 0 ? <Vide>Aucun chiot.</Vide> : (
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-4">
            {[...presents, ...chiots.filter(c => !estPresent(c))].map(c => {
              return <CarteChiot key={c.id} c={c} s={suivis[c.id]} couleur={couleurs[c.id]} href={lienFiche(c.id)} />;
            })}
          </div>
        )
      )}

      {onglet === 'poids' && (
        <div className="space-y-4">
          <Bloc titre="Courbes de poids" icone="courbe" action={peutSante && presents.length > 0 ? (
            <button type="button" onClick={() => ouvrir('pesee')} className="h-9 px-3 rounded-lg bg-[#0C5C6C] text-white text-sm font-semibold inline-flex items-center gap-1.5"><Icone nom="balance" />Pesée collective</button>
          ) : undefined}>
            <CourbesPortee chiots={chiots} pesees={d.pesees} couleurs={couleurs} naissance={naissance} reglages={d.reglages} hauteur={300} lienFiche={id => lienFiche(id, 'sante')} />
          </Bloc>
          <Bloc titre="Dernières pesées" icone="balance">{tableauPesees()}</Bloc>
          <HistoriquePesees d={d} couleurs={couleurs} naissance={naissance} />
        </div>
      )}

      {onglet === 'sante' && (
        <Bloc titre="Suivi sanitaire de la portée" icone="soin" action={peutSante && presents.length > 0 ? (
          <button type="button" onClick={() => ouvrir('soin')} className="h-9 px-3 rounded-lg bg-[#0C5C6C] text-white text-sm font-semibold inline-flex items-center gap-1.5"><Icone nom="plus" />Soin collectif</button>
        ) : undefined}>
          <p className="text-xs text-gray-500 mb-2">Soins inscrits au carnet de chaque chiot. Un soin donné à plusieurs chiots le même jour n&apos;apparaît qu&apos;une fois.</p>
          {tableauSoins()}
        </Bloc>
      )}

      {onglet === 'alimentation' && (
        <div className="grid gap-4 lg:grid-cols-2">
          <Bloc titre="Alimentation actuelle" icone="repas" action={peutSante && !d.tablesAbsentes ? (
            <button type="button" onClick={() => ouvrir('alimentation')} className="h-9 px-3 rounded-lg bg-[#0C5C6C] text-white text-sm font-semibold inline-flex items-center gap-1.5"><Icone nom="crayon" />Modifier</button>
          ) : undefined}>{ficheAlimentation}</Bloc>
          <Bloc titre="Historique des changements" icone="calendrier">
            {d.alimentation.length < 2 ? <Vide>Aucun changement antérieur.</Vide> : (
              <ul className="divide-y divide-gray-100">
                {d.alimentation.slice(1).map(a => (
                  <li key={a.id} className="py-2.5 flex gap-3 text-sm">
                    <div className="w-24 shrink-0"><p className="font-semibold">{fmtDate(a.date_effet)}</p><p className="text-[11px] text-gray-500">{libelleJ(ageJours(naissance, a.date_effet))}</p></div>
                    <div className="flex-1 min-w-0">
                      <p className="font-semibold text-[#1F2A2E]">{libelleModeAlim(a.mode)}</p>
                      <p className="text-gray-600">{[a.aliment, a.frequence, a.quantites, a.complements && `Compléments : ${a.complements}`].filter(Boolean).join(' · ') || '—'}</p>
                      {a.observations_digestives && <p className="text-gray-600">Digestion : {a.observations_digestives}</p>}
                      <p className="text-[11px] text-gray-500">{a.auteur_nom || 'Auteur inconnu'}</p>
                    </div>
                    {(a.auteur_uid === user?.uid || titulaire) && peutSante && (
                      <button type="button" onClick={() => supprimerAlimentation(a.id)} className="p-1.5 rounded text-gray-400 hover:text-red-600 self-start" aria-label="Supprimer"><Icone nom="corbeille" /></button>
                    )}
                  </li>
                ))}
              </ul>
            )}
          </Bloc>
        </div>
      )}

      {onglet === 'planning' && (
        <Bloc titre="Planning de la portée" icone="calendrier" action={
          <div className="flex items-center gap-2">
            <Link href={lienAgenda} className="text-xs font-semibold text-[#0C5C6C] hover:underline">Ouvrir l&apos;agenda</Link>
            {peutSante && <button type="button" onClick={() => ouvrir('tache')} className="h-9 px-3 rounded-lg bg-[#0C5C6C] text-white text-sm font-semibold inline-flex items-center gap-1.5"><Icone nom="plus" />Tâche</button>}
          </div>
        }>
          <p className="text-xs text-gray-500 mb-3">Protocoles, tâches et rendez-vous de l&apos;agenda de l&apos;élevage qui concernent les chiots. Les tâches se valident depuis l&apos;agenda.</p>
          {echeances.length === 0 ? <Vide>Aucune échéance programmée pour cette portée.</Vide> : (
            <div className="grid gap-6 md:grid-cols-2">
              <div>
                <h3 className="text-xs font-semibold uppercase tracking-wide text-gray-500 mb-2">À faire</h3>
                {enRetardEtProchaines.length ? listeEcheances(enRetardEtProchaines) : <Vide>Rien à faire.</Vide>}
              </div>
              <div>
                <h3 className="text-xs font-semibold uppercase tracking-wide text-gray-500 mb-2">Réalisé</h3>
                {echeances.some(e => e.statut === 'fait') ? listeEcheances(echeances.filter(e => e.statut === 'fait').reverse()) : <Vide>Rien pour l&apos;instant.</Vide>}
              </div>
            </div>
          )}
        </Bloc>
      )}

      {onglet === 'observations' && (
        <JournalObservations observations={d.observations} rendu={l => journal(l, true)}
          ajouter={peutSante && !d.tablesAbsentes ? () => ouvrir('observation') : undefined} />
      )}

      {/* ── Fenêtres ─────────────────────────────────────────────────────── */}
      {fenetre === 'pesee' && <PeseeCollectiveModal chiots={presents} pesees={d.pesees} onClose={() => setFenetre(null)} onSaved={fermerEtRecharger} />}
      {(fenetre === 'soin' || fenetre === 'rdv') && uidElevage && (
        <PorteeSoinModal animals={presents} uid={uidElevage} activeProfileId={profilElevage} titre={fenetre === 'rdv' ? 'Rendez-vous vétérinaire' : 'Soin collectif'}
          initial={fenetre === 'rdv' ? { typeActe: 'rdv_veto' } : undefined}
          onClose={fermerEtRecharger} onSaved={() => charger()} />
      )}
      {fenetre === 'observation' && <ObservationModal pid={pid} chiots={presents.length ? presents : chiots} initial={obsEdit} onClose={() => { setFenetre(null); setObsEdit(null); }} onSaved={fermerEtRecharger} />}
      {fenetre === 'alimentation' && <AlimentationModal pid={pid} actuelle={alimActuelle} onClose={() => setFenetre(null)} onSaved={fermerEtRecharger} />}
      {fenetre === 'reglages' && <ReglagesPorteeModal pid={pid} photoUrl={d.photoUrl} reglages={d.reglages} onClose={() => setFenetre(null)} onSaved={fermerEtRecharger} />}
      {fenetre === 'tache' && uidElevage && user && (
        <AddTacheModal uid={uidElevage} myUid={user.uid} profileId={profilElevage} profilSource="eleveur" membres={membres}
          porteeInitiale={{ id: pid, membres: presents.map(c => ({ id: c.id, nom: c.nom ?? 'Sans nom', espece: d.chiots[0]?.espece, portee_id: pid, nom_mere: mere?.nom ?? null, date_naissance: c.date_naissance })) }}
          onClose={() => setFenetre(null)} onSaved={fermerEtRecharger}
          onEmployeCreated={() => uidElevage && loadMembres(uidElevage, 'eleveur', user.uid).then(setMembres)} />
      )}
      {fenetre === 'modifier' && chiotsComplets && chiotsComplets.length > 0 && uidElevage && (
        <EditPorteeModal pid={pid} members={chiotsComplets} uid={uidElevage} activeProfileId={profilElevage}
          onClose={() => setFenetre(null)} onSaved={() => { setChiotsComplets(null); fermerEtRecharger(); }} />
      )}
    </div>
  );
}

function EffectifsPortee({ cpt, onVoir }: { cpt: ReturnType<typeof compteurs>; onVoir: () => void }) {
  // Présents = disponibles + réservés + conservés ; nés = présents + cédés + décédés.
  const tuile = (n: number, l: string, fort = false) => (
    <div className={`rounded-lg px-2 py-2 text-center ${fort ? 'bg-[#E8F4F6]' : 'bg-[#F4F7F7]'}`}>
      <span className="block text-lg font-bold text-[#1F2A2E] leading-none">{n}</span>
      <span className="block text-[10.5px] text-gray-600 mt-1 leading-tight">{l}</span>
    </div>
  );
  return (
    <button type="button" onClick={onVoir} className="md:ml-auto flex-1 md:max-w-md text-left rounded-lg hover:bg-gray-50 p-1 -m-1" title="Voir les chiots">
      <div className="grid grid-cols-3 gap-1.5">
        {tuile(cpt.nes, 'Nés', true)}
        {tuile(cpt.presents, 'Présents', true)}
        <div className="grid grid-cols-2 gap-1.5">{tuile(cpt.cedes, 'Cédés')}{tuile(cpt.decedes, 'Décédés')}</div>
      </div>
      <p className="text-[11px] text-gray-500 mt-2 mb-1">Dont présents :</p>
      <div className="grid grid-cols-3 gap-1.5">
        {tuile(cpt.disponibles, 'Disponibles')}
        {tuile(cpt.reserves, 'Réservés')}
        {tuile(cpt.conserves, 'Conservés')}
      </div>
    </button>
  );
}

function CarteChiot({ c, s, couleur, href }: { c: ChiotDetail; s: SuiviPoids; couleur?: string; href: string }) {
  const sit = situationChiot(c);
  const sorti = sit.ton === 'sorti' || sit.ton === 'decede';
  const tonTexte = sit.ton === 'decede' ? 'text-gray-500' : sit.ton === 'sorti' ? 'text-[#4B5A60]' : sit.ton === 'reserve' ? 'text-[#A3610B]' : sit.ton === 'conserve' ? 'text-[#0C5C6C]' : 'text-[#3F7A2E]';
  return (
    <div className={`rounded-xl overflow-hidden border transition-colors flex flex-col ${sit.ton === 'decede' ? 'bg-gray-50 border-gray-200 grayscale opacity-75' : sit.ton === 'sorti' ? 'bg-[#FAFBFB] border-dashed border-gray-300' : 'bg-white border-gray-200 hover:border-[#0C5C6C]'}`}>
    <Link href={href} className="flex-1 flex flex-col">
      <div className="relative aspect-[4/3] bg-[#EDF2F2] flex items-center justify-center text-[#8B9FA1]">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        {c.photo_url ? <img src={thumbUrl(c.photo_url, 480)} alt="" className="w-full h-full object-cover" /> : <Icone nom="patte" className="w-10 h-10" />}
        {/* Couleur de la courbe du chiot (identification), distincte des couleurs de statut. */}
        <span className="absolute left-0 top-0 bottom-0 w-1.5" style={{ background: couleur ?? '#B8BEC6' }} aria-hidden />
      </div>
      <div className="p-3 flex-1 flex flex-col gap-1">
        <p className="font-semibold text-[#1F2A2E] flex items-center gap-1.5 text-[15px]">
          <Pastille couleur={couleur} /><span className="truncate">{c.nom?.trim() || 'Sans nom'}</span><Sexe s={c.sexe} />
        </p>
        <p className={`text-xs font-semibold ${tonTexte}`}>{sit.label}</p>
        <div className="mt-auto pt-2 border-t border-gray-100 flex items-end justify-between gap-2">
          {s.derniere ? (
            <div>
              <p className="text-sm font-bold text-[#1F2A2E]">{poidsLabel(s.derniere.kg)}</p>
              <p className="text-[11px] text-gray-500">Pesé le {fmtDate(s.derniere.date)}</p>
            </div>
          ) : <p className="text-xs text-gray-500">Aucune pesée enregistrée</p>}
          {/* Évolution : chiots présents seulement (jamais d'indicateur de prise de poids sur un chiot sorti). */}
          {!sorti && <Evolution s={s} />}
        </div>
      </div>
    </Link>
    {/* Coordonnées du client : futur propriétaire (réservé) ou propriétaire (cédé). */}
    {(c.statut === 'reserve' || c.statut === 'sorti') && (
      <div className="px-2 pb-2 -mt-1 flex justify-end">
        <ContactAcquereurButton animal={{ ...c, nom: c.nom ?? undefined }} variante="bouton" />
      </div>
    )}
    </div>
  );
}

function CarteParent({ p, role, lien }: { p: ParentPortee | null; role: string; lien: string | null }) {
  const contenu = (
    <>
      <div className="w-24 h-[68px] rounded-lg overflow-hidden bg-[#EDF2F2] flex items-center justify-center text-[#8B9FA1]">
        {/* eslint-disable-next-line @next/next/no-img-element */}
        {p?.photo_url ? <img src={thumbUrl(p.photo_url, 240)} alt="" className="w-full h-full object-cover" /> : <Icone nom="patte" className="w-6 h-6" />}
      </div>
      <p className="mt-1 text-[13px] font-semibold text-[#1F2A2E] flex items-center justify-center gap-1 max-w-24">
        <span className="truncate">{p?.nom || 'Non renseigné'}</span>{p && <Sexe s={p.sexe} />}
      </p>
      <p className="text-[11px] text-gray-500 truncate max-w-24">{role}{p?.race ? ` · ${p.race}` : ''}</p>
    </>
  );
  return lien
    ? <Link href={lien} className="text-center rounded-lg hover:bg-gray-50 p-1" title={`Fiche ${role === 'Père' ? 'du père' : 'de la mère'}`}>{contenu}</Link>
    : <div className="text-center p-1">{contenu}</div>;
}

function HistoriquePesees({ d, couleurs, naissance }: { d: DonneesPortee; couleurs: Record<string, string>; naissance: string | null }) {
  // Une ligne par jour de pesée, une colonne par chiot (dernière pesée du jour).
  const jours = [...new Set(d.pesees.map(p => p.date.slice(0, 10)))].sort().reverse();
  const val = (id: string, jour: string) => d.pesees.filter(p => p.animal_id === id && p.date.startsWith(jour)).sort((a, b) => a.date.localeCompare(b.date)).pop();
  const chiots = d.chiots.filter(c => d.pesees.some(p => p.animal_id === c.id));
  if (!jours.length) return null;
  return (
    <section className="bg-white border border-gray-200 rounded-xl p-4 sm:p-5">
      <h2 className="text-[15px] font-bold text-[#1F2A2E] mb-3" style={{ fontFamily: 'Galey, sans-serif' }}>Historique des pesées</h2>
      <div className="overflow-x-auto">
        <table className="text-sm min-w-full">
          <thead>
            <tr className="text-[11px] uppercase tracking-wide text-gray-500 border-b border-gray-100">
              <th className="text-left font-semibold py-2 pr-3 sticky left-0 bg-white">Date</th>
              {chiots.map(c => <th key={c.id} className="text-right font-semibold py-2 px-2 whitespace-nowrap"><span className="inline-flex items-center gap-1"><Pastille couleur={couleurs[c.id]} />{c.nom?.trim() || 'Sans nom'}</span></th>)}
            </tr>
          </thead>
          <tbody className="divide-y divide-gray-50">
            {jours.map(j => (
              <tr key={j}>
                <td className="py-1.5 pr-3 whitespace-nowrap sticky left-0 bg-white">{fmtDate(j)} <span className="text-[11px] text-gray-500">{libelleJ(ageJours(naissance, j))}</span></td>
                {chiots.map(c => { const p = val(c.id, j); return <td key={c.id} className="py-1.5 px-2 text-right whitespace-nowrap" title={p?.notes ?? undefined}>{p ? poidsLabel(p.kg) : <span className="text-gray-300">—</span>}</td>; })}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  );
}

function JournalObservations({ observations, rendu, ajouter }: { observations: ObservationPortee[]; rendu: (l: ObservationPortee[]) => ReactNode; ajouter?: () => void }) {
  const [filtre, setFiltre] = useState('');
  const liste = filtre ? observations.filter(o => o.categorie === filtre) : observations;
  return (
    <Bloc titre="Journal des observations" icone="note" action={ajouter ? (
      <button type="button" onClick={ajouter} className="h-9 px-3 rounded-lg bg-[#0C5C6C] text-white text-sm font-semibold inline-flex items-center gap-1.5"><Icone nom="plus" />Observation</button>
    ) : undefined}>
      <select value={filtre} onChange={e => setFiltre(e.target.value)} aria-label="Catégorie" className="mb-2 h-9 border border-gray-200 rounded-lg px-2 text-sm bg-white">
        <option value="">Toutes les catégories</option>
        {CATEGORIES_OBSERVATION.map(c => <option key={c.value} value={c.value}>{c.label}</option>)}
      </select>
      {rendu(liste)}
    </Bloc>
  );
}

export default function PorteePage() {
  return (
    <Suspense fallback={null}>
      <PorteeTableauDeBord />
    </Suspense>
  );
}
