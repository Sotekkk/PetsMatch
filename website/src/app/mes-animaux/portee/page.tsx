'use client';

import { poidsKg } from '@/lib/poids';
import { resoudreEmployeur, type EmployeurContexte } from '@/lib/employeur-contexte';
import { useEffect, useState } from 'react';
import { useRouter } from 'next/navigation';
import { supabase } from '@/lib/supabase';
import { estReproducteurEligible } from '@/lib/reproducteurs';
import { triggerAutoProtocoles } from '@/lib/planning-service';
import { useAuth } from '@/lib/auth-context';
import { useActiveProfile } from '@/hooks/useActiveProfile';
import { loadBreeds } from '@/lib/breeds';
import { uploadBlob } from '@/lib/upload-media';
import ImageCropModal from '@/components/ImageCropModal';
import { preparerPorteeDepuisGestation, filiationAFaire, mentionFiliation, nomProvisoirePetit, type PorteeDepuisGestation } from '@/lib/portee-depuis-gestation';

// ─── Types ────────────────────────────────────────────────────────────────────

interface ExistingAnimal {
  id: string;
  nom?: string | null;
  sexe?: string | null;
  espece?: string | null;
  race?: string | null;
  identification?: string | null;
  date_naissance?: string | null;
  photo_url?: string | null;
  nom_pedigree?: string | null;
}

interface AnimalRow {
  nom: string;
  sexe: 'male' | 'femelle';
  identification: string;
  couleur: string;
  couleur_yeux: string;
  type_poil: string;
  taille: string;
  poids: string;
  sterilise: boolean;
  passeport_europeen: string;
  notes: string;
  photo_url: string;
}

// ─── Constantes ───────────────────────────────────────────────────────────────

const TYPES_POIL = ['Court', 'Mi-long', 'Long', 'Frisé', 'Fil de soie', 'Ras', 'Polaire', 'Fluffy', 'Woolly'];

const ESPECES = [
  { value: 'chien',  label: 'Chiens',  emoji: '🐕' },
  { value: 'chat',   label: 'Chats',   emoji: '🐈' },
  { value: 'cheval', label: 'Chevaux', emoji: '🐴' },
  { value: 'lapin',  label: 'Lapins',  emoji: '🐰' },
  { value: 'ovin',   label: 'Ovins',   emoji: '🐑' },
  { value: 'caprin', label: 'Caprins', emoji: '🐐' },
  { value: 'porcin', label: 'Porcins', emoji: '🐷' },
  { value: 'nac',    label: 'NAC',     emoji: '🦎' },
  { value: 'oiseau', label: 'Oiseaux', emoji: '🦜' },
  { value: 'autre',  label: 'Autres',  emoji: '🐾' },
];

function newRow(): AnimalRow {
  return { nom: '', sexe: 'male', identification: '', couleur: '', couleur_yeux: '', type_poil: '', taille: '', poids: '', sterilise: false, passeport_europeen: '', notes: '', photo_url: '' };
}

function tUrl(url: string) {
  if (!url.includes('/storage/v1/object/public/')) return url;
  const sep = url.includes('?') ? '&' : '?'; // URL déjà versionnée (?v=…)
  return url.replace('/storage/v1/object/', '/storage/v1/render/image/') + sep + 'width=80&quality=70&resize=contain';
}

// ─── Page ─────────────────────────────────────────────────────────────────────

export default function PorteePage() {
  const { user, userData } = useAuth();
  const activeProfileId = useActiveProfile();
  const router   = useRouter();

  // Vue employé : ?employeur=<eleveur_profile_id> — portée créée pour le
  // profil élevage de l'employeur (uid + profile_id), avec « Modifier les
  // animaux ». Lu via window (pas de useSearchParams : page sans Suspense).
  const [employeurParam, setEmployeurParam] = useState('');
  const [employeur, setEmployeur] = useState<EmployeurContexte | null>(null);
  useEffect(() => {
    const p = new URLSearchParams(window.location.search).get('employeur') ?? '';
    if (!p || !user) return;
    let annule = false;
    resoudreEmployeur(p, user.uid).then(c => { if (!annule) { setEmployeurParam(p); setEmployeur(c); } });
    return () => { annule = true; };
  }, [user]);
  // Portée créée depuis la gestation de la mère : ?gestation=<id>.
  const [depuisGestation, setDepuisGestation] = useState<PorteeDepuisGestation | null>(null);
  const [gestationId, setGestationId] = useState('');
  /** Propriétaire : élevage de la mère (portée depuis une gestation), de
   *  l'employeur (vue employé) ou profil actif. */
  const proprioUid = depuisGestation?.mere.uid_eleveur || employeur?.uid || user?.uid || '';
  const proprioProfileId = depuisGestation?.mere.profile_id || (employeur ? employeur.profileId : activeProfileId);

  // Champs communs
  const [espece,        setEspece]        = useState('chien');
  const [race,          setRace]          = useState('');
  const [dateNaissance, setDateNaissance] = useState('');
  const [description,   setDescription]  = useState('');
  const [breeds,        setBreeds]        = useState<string[]>([]);

  // Pedigree & registre
  const [pedigree,     setPedigree]     = useState(false);
  const [clubRegistre, setClubRegistre] = useState('');
  const [pedigreeLof,  setPedigreeLof]  = useState('');

  // Père
  const [pereSelected,  setPereSelected]  = useState<ExistingAnimal | null>(null);
  const [nomPere,        setNomPere]       = useState('');
  const [pucePere,       setPucePere]      = useState('');
  // Mêmes informations que sur la fiche animal (père et mère).
  const [nomPedigreePere, setNomPedigreePere] = useState('');
  const [racePere,        setRacePere]        = useState('');
  const [dateNaissancePere, setDateNaissancePere] = useState('');
  const [nomPedigreeMere, setNomPedigreeMere] = useState('');
  const [showPerePicker, setShowPerePicker] = useState(false);
  const [myMales,        setMyMales]        = useState<ExistingAnimal[]>([]);
  const [loadingMales,   setLoadingMales]   = useState(false);

  // Mère
  const [mereSelected,     setMereSelected]     = useState<ExistingAnimal | null>(null);
  const [nomMere,           setNomMere]           = useState('');
  const [puceMere,          setPuceMere]          = useState('');
  const [raceMere,          setRaceMere]          = useState('');
  const [dateNaissanceMere, setDateNaissanceMere] = useState('');
  const [showMerePicker,    setShowMerePicker]    = useState(false);
  const [myFemelles,        setMyFemelles]        = useState<ExistingAnimal[]>([]);
  const [loadingFemelles,   setLoadingFemelles]   = useState(false);

  // Animaux de la portée
  const [animaux, setAnimaux] = useState<AnimalRow[]>([newRow()]);

  const [saving, setSaving] = useState(false);
  const [error,  setError]  = useState('');

  // Photo crop
  const [cropSrc,    setCropSrc]    = useState<string | null>(null);
  const [cropRowIdx, setCropRowIdx] = useState<number | null>(null);
  const [photoUploading, setPhotoUploading] = useState<number | null>(null);

  useEffect(() => {
    loadBreeds(espece).then(list => setBreeds([...list, 'Autre']));
  }, [espece]);

  // Gestation : mère, père (ou alerte multi-saillie), race, date, petits.
  useEffect(() => {
    const gid = new URLSearchParams(window.location.search).get('gestation') ?? '';
    if (!gid || !user) return;
    let annule = false;
    preparerPorteeDepuisGestation(gid).then(p => {
      if (annule) return;
      if (!p) { setError("Saisissez d'abord la date de mise bas réelle et le nombre de nés dans la gestation."); return; }
      setGestationId(gid);
      setDepuisGestation(p);
      setEspece(p.espece);
      setRace(p.race);
      setDateNaissance(p.dateNaissance);
      const m = p.mere;
      setMereSelected(m); setNomMere(m.nom ?? ''); setPuceMere(m.identification ?? ''); setRaceMere(m.race ?? '');
      setNomPedigreeMere(m.nom_pedigree ?? ''); setDateNaissanceMere(m.date_naissance?.slice(0, 10) ?? '');
      if (p.pere) {
        const pe = p.pere;
        setPereSelected(pe); setNomPere(pe.nom ?? ''); setPucePere(pe.identification ?? ''); setRacePere(pe.race ?? '');
        setNomPedigreePere(pe.nom_pedigree ?? ''); setDateNaissancePere(pe.date_naissance?.slice(0, 10) ?? '');
      } else if (!filiationAFaire(p)) {
        setNomPere(p.pereNom); setPucePere(p.perePuce);
      }
      if (filiationAFaire(p)) setDescription(d => d || mentionFiliation(p));
      setAnimaux(Array.from({ length: p.nbNes }, (_, i) => ({
        ...newRow(), nom: nomProvisoirePetit(p.espece, i + 1), notes: filiationAFaire(p) ? mentionFiliation(p) : '',
      })));
    });
    return () => { annule = true; };
  }, [user]);

  function onEspeceChange(val: string) {
    setEspece(val);
    clearPere();
    clearMere();
  }

  async function loadMaleAnimals() {
    if (!user) return;
    setLoadingMales(true);
    let qm = supabase.from('animaux')
      .select('id, nom, nom_pedigree, sexe, espece, race, identification, date_naissance, photo_url, statut, reproducteur, is_retraite, destination, sterilise')
      .eq('uid_eleveur', proprioUid)
      .eq('espece', espece)
      .eq('sexe', 'male').eq('reproducteur', true)
      .or('statut.is.null,statut.eq.present');
    if (proprioProfileId) qm = qm.eq('profile_id', proprioProfileId) as typeof qm;
    const { data } = await qm.order('nom');
    // Reproducteurs actifs uniquement (lib/reproducteurs) — un parent extérieur se saisit
    setMyMales(((data ?? []) as (ExistingAnimal & Parameters<typeof estReproducteurEligible>[0])[]).filter(estReproducteurEligible));
    setLoadingMales(false);
  }

  async function loadFemelleAnimals() {
    if (!user) return;
    setLoadingFemelles(true);
    let qf = supabase.from('animaux')
      .select('id, nom, nom_pedigree, sexe, espece, race, identification, date_naissance, photo_url, statut, reproducteur, is_retraite, destination, sterilise')
      .eq('uid_eleveur', proprioUid)
      .eq('espece', espece)
      .eq('sexe', 'femelle').eq('reproducteur', true)
      .or('statut.is.null,statut.eq.present');
    if (proprioProfileId) qf = qf.eq('profile_id', proprioProfileId) as typeof qf;
    const { data } = await qf.order('nom');
    setMyFemelles(((data ?? []) as (ExistingAnimal & Parameters<typeof estReproducteurEligible>[0])[]).filter(estReproducteurEligible));
    setLoadingFemelles(false);
  }

  function selectPere(a: ExistingAnimal) {
    setPereSelected(a);
    setNomPere(a.nom ?? '');
    setPucePere(a.identification ?? '');
    setNomPedigreePere(a.nom_pedigree ?? '');
    setRacePere(a.race ?? '');
    setDateNaissancePere(a.date_naissance?.slice(0, 10) ?? '');
    setShowPerePicker(false);
  }

  function clearPere() {
    setPereSelected(null); setNomPere(''); setPucePere(''); setNomPedigreePere(''); setRacePere(''); setDateNaissancePere('');
    setShowPerePicker(false);
  }

  function selectMere(a: ExistingAnimal) {
    setMereSelected(a);
    setNomMere(a.nom ?? '');
    setPuceMere(a.identification ?? '');
    setRaceMere(a.race ?? '');
    setNomPedigreeMere(a.nom_pedigree ?? '');
    setDateNaissanceMere(a.date_naissance?.slice(0, 10) ?? '');
    if (!race && a.race) setRace(a.race);
    setShowMerePicker(false);
  }

  function clearMere() {
    setMereSelected(null); setNomMere(''); setPuceMere(''); setRaceMere(''); setDateNaissanceMere(''); setNomPedigreeMere('');
    setShowMerePicker(false);
  }

  function updateRow(i: number, field: keyof AnimalRow, value: string | boolean) {
    setAnimaux(prev => prev.map((r, idx) => idx === i ? { ...r, [field]: value } : r));
  }

  function addRow()       { setAnimaux(prev => [...prev, newRow()]); }
  function removeRow(i: number) {
    if (animaux.length <= 1) return;
    setAnimaux(prev => prev.filter((_, idx) => idx !== i));
  }

  function handlePhotoChange(e: React.ChangeEvent<HTMLInputElement>, idx: number) {
    const file = e.target.files?.[0];
    if (!file) return;
    setCropSrc(URL.createObjectURL(file));
    setCropRowIdx(idx);
    e.target.value = '';
  }

  async function handleCropConfirm(blob: Blob) {
    if (!user || cropRowIdx === null) return;
    const idx = cropRowIdx;
    setCropSrc(null); setCropRowIdx(null);
    setPhotoUploading(idx);
    try {
      const url = await uploadBlob(blob, `animaux/${user.uid}/${Date.now()}_${idx}.jpg`);
      updateRow(idx, 'photo_url', url);
    } catch { /* ignore */ }
    finally { setPhotoUploading(null); }
  }

  function handleCropCancel() {
    if (cropSrc) URL.revokeObjectURL(cropSrc);
    setCropSrc(null); setCropRowIdx(null);
  }

  async function handleSave() {
    if (!dateNaissance) { setError('La date de naissance est obligatoire'); return; }
    if (!user) return;
    setError('');
    if (employeurParam && !employeur?.perms.includes('write_animaux')) {
      setError("Vous n'avez pas l'autorisation d'ajouter des animaux pour cet élevage.");
      return;
    }
    setSaving(true);
    try {
      const porteeId = `portee_${Date.now()}`;
      const rows = animaux.map((a, i) => ({
        id:                  `${porteeId}_${i}`,
        uid_eleveur:         proprioUid,
        ...(proprioProfileId ? { profile_id: proprioProfileId } : {}),
        portee_id:           porteeId,
        espece,
        race,
        sexe:                a.sexe,
        nom:                 a.nom?.trim()                   || null,
        identification:      a.identification?.trim()        || null,
        couleur:             a.couleur?.trim()               || null,
        couleur_yeux:        a.couleur_yeux?.trim()          || null,
        type_poil:           a.type_poil?.trim()             || null,
        taille:              a.taille?.trim()                || null,
        poids:               poidsKg(a.poids),
        sterilise:           a.sterilise ?? false,
        passeport_europeen:  a.passeport_europeen?.trim()    || null,
        notes:               a.notes?.trim()                 || null,
        photo_url:           a.photo_url                    || null,
        date_naissance:      dateNaissance                  || null,
        date_entree:         dateNaissance            || null,
        provenance_qualite:  'naissance',
        provenance_nom:      employeur ? employeur.nom : (userData?.nameElevage || null),
        provenance_adresse:  employeur ? null : ([userData?.rueElevage, userData?.villeElevage].filter(Boolean).join(', ') || null),
        statut:              'present',
        description:         description.trim()      || null,
        pedigree,
        club_registre:       clubRegistre.trim()     || null,
        pedigree_lof:        pedigreeLof.trim()      || null,
        nom_pere:            nomPere.trim()           || null,
        puce_pere:           pucePere.trim()          || null,
        nom_pedigree_pere:   nomPedigreePere.trim()   || null,
        race_pere:           racePere.trim()          || null,
        date_naissance_pere: dateNaissancePere        || null,
        nom_pedigree_mere:   nomPedigreeMere.trim()   || null,
        nom_mere:            nomMere.trim()           || null,
        puce_mere:           puceMere.trim()          || null,
        race_mere:           raceMere.trim()          || null,
        date_naissance_mere: dateNaissanceMere        || null,
        updated_at:          new Date().toISOString(),
      }));

      const { error: err } = await supabase.from('animaux').upsert(rows);
      if (err) throw err;

      // Gestation d'origine : reliée à la portée (pas de seconde création).
      if (gestationId) await supabase.from('gestations').update({ portee_id: porteeId }).eq('id', gestationId);

      // Ligne de propriété (profil élevage) — sans elle la portée n'apparaît
      // pas dans « Mes animaux », filtré par animaux_proprietes.profile_id_proprio
      // (même pattern que mes-animaux/ajouter et l'appli portee_form_page).
      try {
        await supabase.from('animaux_proprietes').upsert(rows.map(r => ({
          animal_id:   r.id,
          uid_proprio: proprioUid,
          date_debut:  dateNaissance || new Date().toISOString().slice(0, 10),
          ...(proprioProfileId ? { profile_id_proprio: proprioProfileId } : {}),
        })), { onConflict: 'animal_id,uid_proprio' });
      } catch { /* ignore */ }

      // Protocoles automatiques pour chaque nouveau-né
      const dateNaissanceDate = new Date(dateNaissance);
      for (let i = 0; i < animaux.length; i++) {
        triggerAutoProtocoles({
          uid: proprioUid, declencheur: 'naissance',
          animalId: `${porteeId}_${i}`,
          dateEvenement: dateNaissanceDate, espece,
        }).catch(() => {});
      }

      router.push(employeurParam ? `/mes-animaux?employeur=${encodeURIComponent(employeurParam)}&portee=1` : '/mes-animaux?portee=1');
    } catch (e: unknown) {
      setError(e instanceof Error ? e.message : 'Erreur lors de la sauvegarde');
    } finally {
      setSaving(false);
    }
  }

  const iCls   = 'w-full border border-gray-200 rounded-xl px-4 py-2.5 text-sm focus:outline-none focus:border-[#0C5C6C] bg-white disabled:bg-gray-50 disabled:text-gray-400';
  const iSmCls = 'w-full border border-gray-200 rounded-xl px-3 py-2 text-sm focus:outline-none focus:border-[#0C5C6C] bg-white disabled:bg-gray-50 disabled:text-gray-400';
  const sCls   = 'border border-gray-100 rounded-xl p-4 space-y-3';

  return (
    <div className="max-w-2xl mx-auto px-4 py-10">

      {/* Header */}
      <div className="flex items-center gap-3 mb-6">
        <button type="button" onClick={() => router.back()}
          className="text-gray-400 hover:text-gray-600 transition-colors">
          <svg className="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24">
            <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M15 19l-7-7 7-7" />
          </svg>
        </button>
        <div>
          <h1 className="text-xl font-bold text-[#1F2A2E]" style={{ fontFamily: 'Galey, sans-serif' }}>
            {depuisGestation ? `Portée de ${depuisGestation.mere.nom ?? 'la mère'}` : '🐣 Nouvelle portée'}
          </h1>
          <p className="text-gray-400 text-sm">Créer plusieurs animaux d&apos;un coup</p>
        </div>
      </div>

      {depuisGestation && (
        <div className="space-y-2 mb-4">
          <div className="bg-green-50 border border-green-300 text-green-800 rounded-xl px-4 py-3 text-sm">
            Portée de {depuisGestation.mere.nom ?? 'la mère'} née le {new Date(depuisGestation.dateNaissance).toLocaleDateString('fr-FR')} :
            {' '}{depuisGestation.nbNes} petit{depuisGestation.nbNes > 1 ? 's' : ''} d&apos;après la gestation.
            Complétez les fiches (sexe, couleur, puce…) puis enregistrez.
          </div>
          {filiationAFaire(depuisGestation) && (
            <div className="bg-amber-50 border border-amber-300 text-amber-800 rounded-xl px-4 py-3 text-sm">
              Attention : plusieurs mâles ont sailli ({depuisGestation.malesMultiples.join(', ')}). Le père ne peut pas être rempli
              dans la fiche des petits : filiation à faire pour confirmer la parenté. La mention est ajoutée aux fiches et à la portée.
            </div>
          )}
          {depuisGestation.alerteRace && (
            <div className="bg-amber-50 border border-amber-300 text-amber-800 rounded-xl px-4 py-3 text-sm">{depuisGestation.alerteRace}</div>
          )}
        </div>
      )}

      {error && (
        <div className="mb-4 bg-red-50 border border-red-200 text-red-700 rounded-xl px-4 py-3 text-sm">
          {error}
        </div>
      )}

      <div className="bg-white rounded-2xl border border-gray-100 shadow-sm p-6 space-y-5">

        {/* ── Espèce ── */}
        <div>
          <label className="block text-sm font-semibold text-gray-700 mb-2">Espèce</label>
          <div className="flex flex-wrap gap-2">
            {ESPECES.map(sp => (
              <button key={sp.value} type="button" onClick={() => onEspeceChange(sp.value)}
                className={`flex items-center gap-1 px-3 py-1.5 rounded-full text-xs font-medium border transition-all ${
                  espece === sp.value
                    ? 'bg-[#0C5C6C] border-[#0C5C6C] text-white'
                    : 'border-gray-200 text-gray-600 hover:border-[#0C5C6C]'
                }`}>
                {sp.emoji} {sp.label}
              </button>
            ))}
          </div>
        </div>

        {/* ── Race + Date de naissance ── */}
        <div className="flex gap-3">
          <div className="flex-1">
            <label className="block text-sm font-medium text-gray-700 mb-1">Race</label>
            <input list="breeds-portee" className={iCls} value={race}
              onChange={e => setRace(e.target.value)}
              placeholder="Race commune à tous" />
            <datalist id="breeds-portee">{breeds.map(b => <option key={b} value={b} />)}</datalist>
          </div>
          <div className="flex-1">
            <label className="block text-sm font-medium text-gray-700 mb-1">
              Date de naissance <span className="text-red-400">*</span>
            </label>
            <input type="date" className={iCls} value={dateNaissance}
              onChange={e => setDateNaissance(e.target.value)}
              max={new Date().toISOString().slice(0, 10)} />
          </div>
        </div>

        {/* ── Description ── */}
        <div>
          <label className="block text-sm font-medium text-gray-700 mb-1">
            Description <span className="text-gray-400 font-normal">(optionnel)</span>
          </label>
          <textarea rows={3} className={`${iCls} resize-none`} value={description}
            onChange={e => setDescription(e.target.value)}
            placeholder="Caractère, particularités de la portée…" />
        </div>

        {/* ── Pedigree & Registre ── */}
        <div className={sCls}>
          <p className="text-sm font-semibold text-gray-700">🏅 Pedigree &amp; Registre</p>
          <div className="flex items-center justify-between py-1">
            <span className="text-sm text-gray-700">Inscrit au registre (LOF / LOOF…)</span>
            <button type="button" onClick={() => setPedigree(!pedigree)}
              className={`w-11 h-6 rounded-full transition-colors relative flex-shrink-0 ${pedigree ? 'bg-[#6E9E57]' : 'bg-gray-200'}`}>
              <div className={`w-5 h-5 bg-white rounded-full absolute top-0.5 transition-transform shadow-sm ${pedigree ? 'translate-x-5' : 'translate-x-0.5'}`} />
            </button>
          </div>
          <div>
            <label className="block text-xs font-medium text-gray-600 mb-1">
              Club de race / Association pedigree <span className="text-gray-400 font-normal">(optionnel)</span>
            </label>
            <input className={iSmCls} value={clubRegistre}
              onChange={e => setClubRegistre(e.target.value)}
              placeholder="Ex: SCC, Club du Berger Australien…" />
          </div>
          <div>
            <label className="block text-xs font-medium text-gray-600 mb-1">
              N° d&apos;inscription au registre <span className="text-gray-400 font-normal">(optionnel)</span>
            </label>
            <input className={iSmCls} value={pedigreeLof}
              onChange={e => setPedigreeLof(e.target.value)}
              placeholder="Ex: LOF 12345/00, LOOF 67890…" />
          </div>
        </div>

        {/* ── Père ── */}
        <div className={sCls}>
          <div className="flex items-center justify-between">
            <p className="text-sm font-semibold text-gray-700">
              ♂ Père <span className="text-gray-400 font-normal">(optionnel)</span>
            </p>
            {pereSelected && (
              <button type="button" onClick={clearPere}
                className="text-xs text-red-400 hover:text-red-600 font-medium">Effacer</button>
            )}
          </div>

          {pereSelected && <ParentChip animal={pereSelected} onClear={clearPere} />}

          <div className="relative">
            <button type="button"
              onClick={async () => {
                if (!showPerePicker) await loadMaleAnimals();
                setShowPerePicker(v => !v);
                setShowMerePicker(false);
              }}
              className="w-full flex items-center gap-2 px-3 py-2 border border-[#0C5C6C] text-[#0C5C6C] rounded-xl text-sm font-medium hover:bg-[#E8F4F6] transition-colors">
              <span>🔍</span>
              <span>{pereSelected ? "Changer d'animal" : 'Chercher parmi mes animaux'}</span>
            </button>
            {showPerePicker && (
              <AnimalPickerList animals={myMales} isLoading={loadingMales} onSelect={selectPere} />
            )}
          </div>

          <div className="flex gap-3">
            <div className="flex-1">
              <label className="block text-xs font-medium text-gray-600 mb-1">Nom du père</label>
              <input className={iSmCls} value={nomPere} disabled={!!pereSelected}
                onChange={e => setNomPere(e.target.value)} placeholder="Nom" />
            </div>
            <div className="flex-1">
              <label className="block text-xs font-medium text-gray-600 mb-1">N° identification</label>
              <input className={iSmCls} value={pucePere} disabled={!!pereSelected}
                inputMode={['chien', 'chat'].includes(espece) ? 'numeric' : undefined}
                onChange={e => setPucePere(['chien', 'chat'].includes(espece) ? e.target.value.replace(/\D/g, '') : e.target.value)}
                placeholder={['chien', 'chat'].includes(espece) ? 'I-CAD (15 chiffres)' : 'Puce / tatouage'} />
            </div>
          </div>
          <div>
            <label className="block text-xs font-medium text-gray-600 mb-1">Nom de pedigree (affixe)</label>
            <input className={iSmCls} value={nomPedigreePere} disabled={!!pereSelected}
              onChange={e => setNomPedigreePere(e.target.value)} placeholder="Ex : Nom du Domaine de…" />
          </div>
          <div className="flex gap-3">
            <div className="flex-1">
              <label className="block text-xs font-medium text-gray-600 mb-1">Race du père</label>
              <input list="breeds-pere" className={iSmCls} value={racePere} disabled={!!pereSelected}
                onChange={e => setRacePere(e.target.value)} placeholder="Race" />
              {!pereSelected && <datalist id="breeds-pere">{breeds.map(b => <option key={b} value={b} />)}</datalist>}
            </div>
            <div className="flex-1">
              <label className="block text-xs font-medium text-gray-600 mb-1">Date de naissance</label>
              <input type="date" className={iSmCls} value={dateNaissancePere} disabled={!!pereSelected}
                onChange={e => setDateNaissancePere(e.target.value)} max={new Date().toISOString().slice(0, 10)} />
            </div>
          </div>
        </div>

        {/* ── Mère ── */}
        <div className={sCls}>
          <div className="flex items-center justify-between">
            <p className="text-sm font-semibold text-gray-700">
              ♀ Mère <span className="text-gray-400 font-normal">(optionnel)</span>
            </p>
            {mereSelected && (
              <button type="button" onClick={clearMere}
                className="text-xs text-red-400 hover:text-red-600 font-medium">Effacer</button>
            )}
          </div>

          {mereSelected && <ParentChip animal={mereSelected} onClear={clearMere} />}

          <div className="relative">
            <button type="button"
              onClick={async () => {
                if (!showMerePicker) await loadFemelleAnimals();
                setShowMerePicker(v => !v);
                setShowPerePicker(false);
              }}
              className="w-full flex items-center gap-2 px-3 py-2 border border-[#0C5C6C] text-[#0C5C6C] rounded-xl text-sm font-medium hover:bg-[#E8F4F6] transition-colors">
              <span>🔍</span>
              <span>{mereSelected ? "Changer d'animal" : 'Chercher parmi mes animaux'}</span>
            </button>
            {showMerePicker && (
              <AnimalPickerList animals={myFemelles} isLoading={loadingFemelles} onSelect={selectMere} />
            )}
          </div>

          <div className="flex gap-3">
            <div className="flex-1">
              <label className="block text-xs font-medium text-gray-600 mb-1">Nom de la mère</label>
              <input className={iSmCls} value={nomMere} disabled={!!mereSelected}
                onChange={e => setNomMere(e.target.value)} placeholder="Nom" />
            </div>
            <div className="flex-1">
              <label className="block text-xs font-medium text-gray-600 mb-1">N° identification</label>
              <input className={iSmCls} value={puceMere} disabled={!!mereSelected}
                inputMode={['chien', 'chat'].includes(espece) ? 'numeric' : undefined}
                onChange={e => setPuceMere(['chien', 'chat'].includes(espece) ? e.target.value.replace(/\D/g, '') : e.target.value)}
                placeholder={['chien', 'chat'].includes(espece) ? 'I-CAD (15 chiffres)' : 'Puce / tatouage'} />
            </div>
          </div>
          <div>
            <label className="block text-xs font-medium text-gray-600 mb-1">Nom de pedigree (affixe)</label>
            <input className={iSmCls} value={nomPedigreeMere} disabled={!!mereSelected}
              onChange={e => setNomPedigreeMere(e.target.value)} placeholder="Ex : Nom du Domaine de…" />
          </div>
          <div className="flex gap-3">
            <div className="flex-1">
              <label className="block text-xs font-medium text-gray-600 mb-1">Race de la mère</label>
              <input list="breeds-mere" className={iSmCls} value={raceMere} disabled={!!mereSelected}
                onChange={e => setRaceMere(e.target.value)} placeholder="Race" />
              {!mereSelected && <datalist id="breeds-mere">{breeds.map(b => <option key={b} value={b} />)}</datalist>}
            </div>
            <div className="flex-1">
              <label className="block text-xs font-medium text-gray-600 mb-1">Date de naissance</label>
              <input type="date" className={iSmCls} value={dateNaissanceMere} disabled={!!mereSelected}
                onChange={e => setDateNaissanceMere(e.target.value)}
                max={new Date().toISOString().slice(0, 10)} />
            </div>
          </div>
        </div>

        {/* ── Animaux de la portée ── */}
        <div>
          <div className="flex items-center justify-between mb-3">
            <p className="text-sm font-semibold text-gray-700">Animaux de la portée</p>
            <span className="text-xs font-bold text-[#6E9E57] bg-[#6E9E57]/10 px-2.5 py-0.5 rounded-full">
              {animaux.length}
            </span>
          </div>

          <div className="space-y-3">
            {animaux.map((row, i) => (
              <div key={i} className="border border-gray-100 rounded-xl p-4 space-y-3">
                <div className="flex items-center gap-3">
                  {/* Photo */}
                  <label className="relative cursor-pointer flex-shrink-0">
                    <div className="w-14 h-14 rounded-xl overflow-hidden bg-[#EEF5EA] flex items-center justify-center">
                      {row.photo_url ? (
                        // eslint-disable-next-line @next/next/no-img-element
                        <img src={row.photo_url} alt="" className="w-full h-full object-cover" />
                      ) : (
                        <span className="text-2xl">📷</span>
                      )}
                      {photoUploading === i && (
                        <div className="absolute inset-0 bg-black/40 flex items-center justify-center rounded-xl">
                          <div className="w-5 h-5 border-2 border-white border-t-transparent rounded-full animate-spin" />
                        </div>
                      )}
                    </div>
                    <input type="file" accept="image/*" className="hidden"
                      onChange={e => handlePhotoChange(e, i)} disabled={photoUploading !== null} />
                  </label>
                  <div className="flex-1 flex items-center justify-between">
                    <div className="w-6 h-6 rounded-full bg-[#0C5C6C]/10 flex items-center justify-center">
                      <span className="text-xs font-bold text-[#0C5C6C]">{i + 1}</span>
                    </div>
                    {animaux.length > 1 && (
                      <button type="button" onClick={() => removeRow(i)}
                        className="text-gray-300 hover:text-red-400 transition-colors">
                        <svg className="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                          <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M6 18L18 6M6 6l12 12" />
                        </svg>
                      </button>
                    )}
                  </div>
                </div>
                {/* Nom + Identification */}
                <div className="grid grid-cols-2 gap-3">
                  <div>
                    <label className="block text-xs font-medium text-gray-600 mb-1">Nom (optionnel)</label>
                    <input className={iSmCls} value={row.nom}
                      onChange={e => updateRow(i, 'nom', e.target.value)} placeholder="Nom" />
                  </div>
                  <div>
                    <label className="block text-xs font-medium text-gray-600 mb-1">N° identification</label>
                    <input className={iSmCls} value={row.identification}
                      inputMode={['chien', 'chat'].includes(espece) ? 'numeric' : undefined}
                      onChange={e => updateRow(i, 'identification',
                        ['chien', 'chat'].includes(espece) ? e.target.value.replace(/\D/g, '') : e.target.value)}
                      placeholder={['chien', 'chat'].includes(espece) ? 'I-CAD (15 chiffres)' : 'Puce / tatouage'} />
                  </div>
                </div>
                {/* Sexe */}
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1.5">Sexe</label>
                  <div className="flex gap-2">
                    {([['male', '♂ Mâle'], ['femelle', '♀ Femelle']] as const).map(([v, l]) => (
                      <button key={v} type="button" onClick={() => updateRow(i, 'sexe', v)}
                        className={`flex-1 py-2 rounded-xl border-2 text-xs font-medium transition-colors ${row.sexe === v ? 'border-[#0C5C6C] bg-[#E8F4F6] text-[#0C5C6C]' : 'border-gray-200 text-gray-600 hover:border-gray-300'}`}>
                        {l}
                      </button>
                    ))}
                  </div>
                </div>
                {/* Couleur + Passeport */}
                <div className="grid grid-cols-2 gap-3">
                  <div>
                    <label className="block text-xs font-medium text-gray-600 mb-1">Couleur / Robe</label>
                    <input className={iSmCls} value={row.couleur}
                      onChange={e => updateRow(i, 'couleur', e.target.value)}
                      placeholder="Ex: Fauve, Tricolore…" />
                  </div>
                  <div>
                    <label className="block text-xs font-medium text-gray-600 mb-1">Couleur des yeux</label>
                    <input className={iSmCls} value={row.couleur_yeux}
                      onChange={e => updateRow(i, 'couleur_yeux', e.target.value)}
                      placeholder="Ex: marron, bleu…" />
                  </div>
                </div>
                {espece !== 'oiseau' && (
                  <div>
                    <label className="block text-xs font-medium text-gray-600 mb-1">Passeport européen</label>
                    <input className={iSmCls} value={row.passeport_europeen}
                      onChange={e => updateRow(i, 'passeport_europeen', e.target.value)}
                      placeholder="N° passeport" />
                  </div>
                )}
                {/* Type de poil (chien/chat) */}
                {['chien', 'chat'].includes(espece) && (
                  <div>
                    <label className="block text-xs font-medium text-gray-600 mb-1.5">Type de poil</label>
                    <div className="flex flex-wrap gap-1.5">
                      {[...TYPES_POIL, ...(espece === 'chien' ? ['Dur'] : [])].map(t => (
                        <button key={t} type="button" onClick={() => updateRow(i, 'type_poil', row.type_poil === t ? '' : t)}
                          className={`px-3 py-1 rounded-full text-xs font-medium border transition-colors ${row.type_poil === t ? 'bg-[#0C5C6C] border-[#0C5C6C] text-white' : 'border-gray-200 text-gray-600 hover:border-gray-300'}`}>
                          {t}
                        </button>
                      ))}
                    </div>
                  </div>
                )}
                {/* Taille + Poids */}
                <div className="grid grid-cols-2 gap-3">
                  {espece !== 'oiseau' && (
                    <div>
                      <label className="block text-xs font-medium text-gray-600 mb-1">
                        {espece === 'cheval' ? 'Taille au garrot (cm)' : 'Taille (cm)'}
                      </label>
                      <input type="number" className={iSmCls} value={row.taille ?? ''}
                        onChange={e => updateRow(i, 'taille', e.target.value)} placeholder="cm" />
                    </div>
                  )}
                  <div>
                    <label className="block text-xs font-medium text-gray-600 mb-1">Poids de naissance (kg)</label>
                    <input type="number" className={iSmCls} value={row.poids ?? ''}
                      onChange={e => updateRow(i, 'poids', e.target.value)} placeholder="kg" />
                  </div>
                </div>
                {/* Stérilisé */}
                <div className="flex items-center justify-between py-0.5">
                  <span className="text-xs font-medium text-gray-600">Stérilisé(e)</span>
                  <button type="button" onClick={() => updateRow(i, 'sterilise', !row.sterilise)}
                    className={`w-10 h-5 rounded-full transition-colors relative ${row.sterilise ? 'bg-[#6E9E57]' : 'bg-gray-400'}`}>
                    <div className={`w-4 h-4 bg-white rounded-full absolute top-0.5 transition-transform shadow-sm ${row.sterilise ? 'translate-x-5' : 'translate-x-0.5'}`} />
                  </button>
                </div>
                {/* Notes */}
                <div>
                  <label className="block text-xs font-medium text-gray-600 mb-1">Notes (optionnel)</label>
                  <textarea rows={2} className={`${iSmCls} resize-none`} value={row.notes}
                    onChange={e => updateRow(i, 'notes', e.target.value)}
                    placeholder="Particularités, remarques…" />
                </div>
              </div>
            ))}
          </div>

          <button type="button" onClick={addRow}
            className="mt-3 w-full py-3 border-2 border-dashed border-[#0C5C6C]/30 rounded-xl text-sm font-medium text-[#0C5C6C] hover:border-[#0C5C6C]/60 hover:bg-[#0C5C6C]/5 transition-all">
            + Ajouter un animal
          </button>
        </div>

        {/* ── Enregistrer ── */}
        <button type="button" onClick={handleSave} disabled={saving}
          className="w-full py-3 bg-[#0C5C6C] hover:bg-[#094F5D] disabled:opacity-60 text-white font-semibold rounded-xl transition-colors text-sm">
          {saving ? 'Création en cours…' : `Créer ${animaux.length} ${animaux.length > 1 ? 'animaux' : 'animal'}`}
        </button>

      </div>

      {cropSrc && (
        <ImageCropModal src={cropSrc} aspect={1} maxDim={800}
          onConfirm={handleCropConfirm} onCancel={handleCropCancel} />
      )}
    </div>
  );
}

// ─── Composants ───────────────────────────────────────────────────────────────

function AnimalPickerList({ animals, isLoading, onSelect }: {
  animals: ExistingAnimal[];
  isLoading: boolean;
  onSelect: (a: ExistingAnimal) => void;
}) {
  const [search, setSearch] = useState('');
  const q = search.trim().toLowerCase();
  const filtered = q
    ? animals.filter(a =>
        (a.nom ?? '').toLowerCase().includes(q) ||
        (a.race ?? '').toLowerCase().includes(q))
    : animals;

  return (
    <div className="absolute z-20 left-0 right-0 mt-1 bg-white border border-gray-200 rounded-xl shadow-lg overflow-hidden">
      <div className="p-2 border-b border-gray-100">
        <input
          type="text"
          autoFocus
          value={search}
          onChange={e => setSearch(e.target.value)}
          placeholder="Rechercher par nom…"
          className="w-full border border-gray-200 rounded-lg px-3 py-1.5 text-sm focus:outline-none focus:border-[#0C5C6C]"
        />
      </div>
      <div className="max-h-52 overflow-y-auto">
        {isLoading ? (
          <p className="text-sm text-gray-400 text-center py-4">Chargement…</p>
        ) : filtered.length === 0 ? (
          <p className="text-sm text-gray-400 text-center py-4">Aucun animal trouvé</p>
        ) : filtered.map(a => (
          <button key={a.id} type="button" onClick={() => onSelect(a)}
            className="w-full flex items-center gap-3 px-3 py-2.5 hover:bg-[#E8F4F6] text-left border-b border-gray-50 last:border-0 transition-colors">
            <div className="w-10 h-10 rounded-lg overflow-hidden flex-shrink-0 bg-gray-100 flex items-center justify-center">
              {a.photo_url ? (
                // eslint-disable-next-line @next/next/no-img-element
                <img src={tUrl(a.photo_url)} alt="" className="w-full h-full object-contain" />
              ) : (
                <span className="text-gray-300 text-lg">🐾</span>
              )}
            </div>
            <div className="min-w-0">
              <p className="text-sm font-semibold text-gray-800 truncate">{a.nom || 'Sans nom'}</p>
              {a.race && <p className="text-xs text-gray-400 truncate">{a.race}</p>}
            </div>
          </button>
        ))}
      </div>
    </div>
  );
}

function ParentChip({ animal, onClear }: { animal: ExistingAnimal; onClear: () => void }) {
  return (
    <div className="flex items-center gap-2 px-3 py-2 bg-[#0C5C6C]/10 rounded-xl border border-[#0C5C6C]/20">
      <span className="text-sm">🔗</span>
      <span className="text-sm font-semibold text-[#0C5C6C] flex-1 truncate">{animal.nom || 'Sans nom'}</span>
      {animal.race && <span className="text-xs text-[#0C5C6C]/60 truncate">{animal.race}</span>}
      <button type="button" onClick={onClear}
        className="text-[#0C5C6C]/50 hover:text-red-500 transition-colors ml-1 flex-shrink-0">
        <svg className="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
          <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M6 18L18 6M6 6l12 12" />
        </svg>
      </button>
    </div>
  );
}
