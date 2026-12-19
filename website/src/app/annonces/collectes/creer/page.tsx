'use client';
// Création / modification d'une collecte (association) : choix du type
// (don financier ou matériel), puis formulaire. Enregistrement en brouillon
// ou publication (réservée aux associations vérifiées, contrôlée aussi par la
// base). Miroir appli : lib/pages/annonces/collectes/creer_collecte_page.dart.

import { Suspense, useEffect, useState } from 'react';
import Link from 'next/link';
import { useRouter, useSearchParams } from 'next/navigation';
import {
  PageFormulaire, SectionFormulaire, Champ, Colonnes, GrillePhotos, classeChamp, styleChamp,
} from '@/components/annonces/FormulaireAnnonce';
import { Icone, BORDURE, OMBRE } from '@/components/dashboard/kit';
import { useAuth } from '@/lib/auth-context';
import { supabase } from '@/lib/supabase';
import { apiFetch } from '@/lib/api-fetch';
import { uploadPhoto, uploadRawFile } from '@/lib/upload-media';
import {
  MAX_PHOTOS_COLLECTE, MAX_VIDEOS_COLLECTE, MODALITES, SELECT_COLLECTE, TYPES_COLLECTE, UNITES_SUGGEREES,
  analyserLienHelloAsso, aujourdhui, besoinsTries, erreurFormulaire, messageErreurCollecte, montantSaisi, quantiteSaisie,
  type Collecte, type FormulaireCollecte, type ModaliteCollecte, type TypeCollecte,
} from '@/lib/collectes';

const VIOLET = '#6D3FC8';
const RETOUR = '/association/annonces?type=collectes';

interface BesoinSaisi { id?: string; designation: string; quantite: string; unite: string }

const apercus = new WeakMap<File, string>();
const apercuDe = (f: File) => { let u = apercus.get(f); if (!u) { u = URL.createObjectURL(f); apercus.set(f, u); } return u; };

function CreerCollecteInner() {
  const router = useRouter();
  const params = useSearchParams();
  const editId = params.get('edit');
  const { user, loading, activeProfileId } = useAuth();

  const [type, setType] = useState<TypeCollecte | null>(null);
  const [titre, setTitre] = useState('');
  const [description, setDescription] = useState('');
  const [objectif, setObjectif] = useState('');
  const [helloasso, setHelloasso] = useState('');
  const [dateFin, setDateFin] = useState('');
  const [besoins, setBesoins] = useState<BesoinSaisi[]>([{ designation: '', quantite: '', unite: '' }]);
  const [besoinsInitiaux, setBesoinsInitiaux] = useState<string[]>([]);
  const [modalites, setModalites] = useState<ModaliteCollecte[]>([]);
  const [modalitesDetails, setModalitesDetails] = useState('');
  const [photos, setPhotos] = useState<string[]>([]);
  const [videos, setVideos] = useState<string[]>([]);
  const [fichiers, setFichiers] = useState<File[]>([]);
  const [fichiersVideo, setFichiersVideo] = useState<File[]>([]);
  const [statutActuel, setStatutActuel] = useState<string>('brouillon');
  const [profil, setProfil] = useState<{ nom: string; ville: string; verifiee: boolean } | null>(null);
  const [saving, setSaving] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  // Connexion HelloAsso de l'association (lecture des montants collectés).
  const [ha, setHa] = useState<{ connecte: boolean; organisations: string[] } | null>(null);
  const [haOuvert, setHaOuvert] = useState(false);
  const [haId, setHaId] = useState('');
  const [haSecret, setHaSecret] = useState('');
  const [haBusy, setHaBusy] = useState(false);
  const [haErr, setHaErr] = useState<string | null>(null);

  useEffect(() => { if (!loading && !user) router.push('/connexion'); }, [loading, user, router]);

  useEffect(() => {
    const t = params.get('type');
    if (t === 'financiere' || t === 'materielle') setType(t);
  }, [params]);

  // Profil association actif : nom, ville, vérification.
  useEffect(() => {
    if (!activeProfileId) return;
    supabase.from('user_profiles_complet').select('nom, profile_label, ville, profile_type, statut_pro')
      .eq('id', activeProfileId).maybeSingle().then(({ data }) => {
        const p = data as { nom?: string; profile_label?: string; ville?: string; profile_type?: string; statut_pro?: string } | null;
        setProfil({
          nom: p?.nom?.trim() || p?.profile_label?.trim() || 'Association',
          ville: p?.ville?.trim() ?? '',
          verifiee: p?.profile_type === 'association' && ['actif', 'validated'].includes(p?.statut_pro ?? ''),
        });
      });
    apiFetch(`/api/collectes/helloasso?profil=${activeProfileId}`).then(r => r.ok ? r.json() : null)
      .then(j => setHa(j ? { connecte: !!j.connecte, organisations: j.organisations ?? [] } : { connecte: false, organisations: [] }))
      .catch(() => setHa({ connecte: false, organisations: [] }));
  }, [activeProfileId]);

  // Modification : collecte existante.
  useEffect(() => {
    if (!editId || !user) return;
    supabase.from('collectes').select(SELECT_COLLECTE).eq('id', editId).maybeSingle().then(({ data }) => {
      const c = data as Collecte | null;
      if (!c || c.uid !== user.uid) { setErr('Collecte introuvable.'); return; }
      setType(c.type_collecte);
      setTitre(c.titre);
      setDescription(c.description ?? '');
      setObjectif(c.objectif_montant ? String(c.objectif_montant) : '');
      setHelloasso(c.helloasso_url ?? '');
      setDateFin(c.date_fin ?? '');
      const bs = besoinsTries(c);
      setBesoins(bs.length ? bs.map(b => ({ id: b.id, designation: b.designation, quantite: String(b.quantite_recherchee), unite: b.unite ?? '' }))
        : [{ designation: '', quantite: '', unite: '' }]);
      setBesoinsInitiaux(bs.map(b => b.id!).filter(Boolean));
      setModalites((c.modalites ?? []) as ModaliteCollecte[]);
      setModalitesDetails(c.modalites_details ?? '');
      setPhotos(c.photos ?? []);
      setVideos(c.videos ?? []);
      setStatutActuel(c.statut);
    });
  }, [editId, user]);

  function ajouterPhotos(liste: FileList | null) {
    if (!liste) return;
    const place = MAX_PHOTOS_COLLECTE - photos.length - fichiers.length;
    setFichiers(f => [...f, ...Array.from(liste).filter(x => x.type.startsWith('image/')).slice(0, Math.max(0, place))]);
  }
  function ajouterVideos(liste: FileList | null) {
    if (!liste) return;
    const place = MAX_VIDEOS_COLLECTE - videos.length - fichiersVideo.length;
    const ok = Array.from(liste).filter(x => x.type.startsWith('video/') && x.size <= 100 * 1024 * 1024);
    if (ok.length < liste.length) setErr('Vidéos : 100 Mo maximum par fichier.');
    setFichiersVideo(f => [...f, ...ok.slice(0, Math.max(0, place))]);
  }

  async function connecterHelloAsso() {
    if (!activeProfileId) return;
    setHaBusy(true); setHaErr(null);
    try {
      const r = await apiFetch('/api/collectes/helloasso', {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ action: 'connecter', profileId: activeProfileId, clientId: haId, clientSecret: haSecret }),
      });
      const j = await r.json().catch(() => ({}));
      if (!r.ok) { setHaErr(j.error ?? 'Connexion impossible.'); return; }
      setHa({ connecte: true, organisations: j.organisations ?? [] });
      setHaOuvert(false); setHaId(''); setHaSecret('');
    } finally { setHaBusy(false); }
  }
  async function deconnecterHelloAsso() {
    if (!activeProfileId || !confirm('Déconnecter HelloAsso ? Les montants collectés ne seront plus affichés.')) return;
    setHaBusy(true);
    await apiFetch('/api/collectes/helloasso', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action: 'deconnecter', profileId: activeProfileId }),
    }).catch(() => null);
    setHa({ connecte: false, organisations: [] });
    setHaBusy(false);
  }

  async function enregistrer(publier: boolean) {
    if (!user || !activeProfileId || !type) return;
    const form: FormulaireCollecte = {
      type, titre, description, objectif, helloasso, dateFin,
      besoins, modalites, modalitesDetails, nbPhotos: photos.length + fichiers.length,
    };
    const e = erreurFormulaire(form, { brouillon: !publier });
    if (e) { setErr(e); window.scrollTo({ top: 0, behavior: 'smooth' }); return; }
    if (publier && profil && !profil.verifiee) {
      setErr(messageErreurCollecte('COLLECTE_ASSOCIATION_NON_VERIFIEE'));
      window.scrollTo({ top: 0, behavior: 'smooth' });
      return;
    }
    setSaving(true); setErr(null);
    try {
      const base = `collectes/${user.uid}/${Date.now()}`;
      const nouvellesPhotos: string[] = [];
      for (const [i, f] of fichiers.entries()) nouvellesPhotos.push(await uploadPhoto(f, `${base}_${i}.jpg`));
      const nouvellesVideos: string[] = [];
      for (const [i, f] of fichiersVideo.entries()) {
        const ext = (f.name.split('.').pop() || 'mp4').toLowerCase().replace(/[^a-z0-9]/g, '');
        nouvellesVideos.push(await uploadRawFile(f, `${base}_video_${i}.${ext}`));
      }
      const lien = analyserLienHelloAsso(helloasso);
      // Une collecte suspendue reste suspendue tant qu'on ne la reprend pas.
      const statut = publier ? (statutActuel === 'suspendue' ? 'suspendue' : 'publiee') : (editId ? statutActuel : 'brouillon');
      const ligne = {
        uid: user.uid,
        profile_id: activeProfileId,
        nom_association: profil?.nom ?? null,
        ville: profil?.ville || null,
        type_collecte: type,
        titre: titre.trim(),
        description: description.trim() || null,
        photos: [...photos, ...nouvellesPhotos],
        videos: [...videos, ...nouvellesVideos],
        objectif_montant: type === 'financiere' ? montantSaisi(objectif) : null,
        helloasso_url: type === 'financiere' ? (lien?.url ?? null) : null,
        modalites: type === 'materielle' ? modalites : [],
        modalites_details: type === 'materielle' ? (modalitesDetails.trim() || null) : null,
        date_fin: dateFin || null,
        statut,
      };
      let id = editId;
      if (editId) {
        const { error } = await supabase.from('collectes').update(ligne).eq('id', editId);
        if (error) throw new Error(messageErreurCollecte(error.message));
      } else {
        const { data, error } = await supabase.from('collectes').insert(ligne).select('id').single();
        if (error || !data) throw new Error(messageErreurCollecte(error?.message));
        id = String(data.id);
      }
      if (type === 'materielle' && id) {
        const saisis = besoins.filter(b => b.designation.trim());
        // Besoins retirés (leurs participations partent avec eux).
        const gardes = new Set(saisis.map(b => b.id).filter(Boolean));
        const retires = besoinsInitiaux.filter(x => !gardes.has(x));
        if (retires.length) await supabase.from('collecte_besoins').delete().in('id', retires);
        for (const [ordre, b] of saisis.entries()) {
          const champs = { designation: b.designation.trim(), quantite_recherchee: quantiteSaisie(b.quantite) ?? 1, unite: b.unite.trim() || null, ordre };
          const { error } = b.id
            ? await supabase.from('collecte_besoins').update(champs).eq('id', b.id)
            : await supabase.from('collecte_besoins').insert({ ...champs, collecte_id: id });
          if (error) throw new Error(error.message);
        }
      }
      router.push(publier && id ? `/annonces/collectes/${id}` : RETOUR);
    } catch (e) {
      setSaving(false);
      setErr(e instanceof Error ? e.message : 'Erreur lors de l’enregistrement.');
      window.scrollTo({ top: 0, behavior: 'smooth' });
    }
  }

  if (loading || !user) return <div className="py-32 text-center text-gray-400">Chargement…</div>;

  // ── Étape 1 : type de collecte ───────────────────────────────────────────
  if (!type) {
    return (
      <div className="bg-[#F6F7F5] min-h-[70vh]" style={{ fontFamily: 'Galey, sans-serif' }}>
        <div className="max-w-2xl mx-auto px-4 py-8">
          <Link href="/annonces/publier" className="text-sm text-[#0C5C6C] hover:underline">← Publier une annonce</Link>
          <h1 className="text-2xl font-bold text-[#1E2025] mt-2">Collecte & solidarité</h1>
          <p className="text-sm text-gray-600 mb-6">Quel type de collecte souhaitez-vous créer ?</p>
          <div className="grid gap-3">
            {(Object.keys(TYPES_COLLECTE) as TypeCollecte[]).map(t => (
              <button key={t} type="button" onClick={() => setType(t)}
                className={`group bg-white rounded-2xl p-5 flex items-start gap-4 text-left hover:shadow-md transition-shadow ${OMBRE}`}
                style={{ border: `1px solid ${BORDURE}` }}>
                <span className="w-11 h-11 rounded-full bg-[#F1ECFB] flex items-center justify-center flex-shrink-0" style={{ color: VIOLET }}>
                  <Icone nom={t === 'financiere' ? 'euro' : 'caisse'} />
                </span>
                <span className="flex-1 min-w-0">
                  <span className="block font-bold text-[#1E2025]">{TYPES_COLLECTE[t].libelle}</span>
                  <span className="block text-sm text-gray-600 mt-0.5">{TYPES_COLLECTE[t].detail}</span>
                </span>
                <Icone nom="fleche" taille={18} className="text-gray-400 self-center" />
              </button>
            ))}
          </div>
          <p className="text-xs text-gray-500 mt-6">Fonctionnalité gratuite. PetsMatch ne prélève aucune commission et n’encaisse aucun don.</p>
        </div>
      </div>
    );
  }

  const financiere = type === 'financiere';
  const lienValide = !helloasso.trim() || !!analyserLienHelloAsso(helloasso);
  const lienOrg = analyserLienHelloAsso(helloasso)?.organisation;
  const orgNonAutorisee = !!ha?.connecte && !!lienOrg && ha.organisations.length > 0 && !ha.organisations.includes(lienOrg);
  const publiee = editId && statutActuel !== 'brouillon';
  const choix = (actif: boolean) => `min-h-10 px-3.5 rounded-xl text-sm font-semibold border transition-colors ${actif ? 'bg-[#0C5C6C] text-white border-[#0C5C6C]' : 'bg-white text-gray-700 hover:border-[#0C5C6C]/50'}`;

  return (
    <PageFormulaire retourHref={editId ? RETOUR : '/annonces/publier'} retourLabel={editId ? 'Retour à mes annonces' : 'Publier une annonce'}
      titre={editId ? 'Modifier la collecte' : `Créer une collecte – ${TYPES_COLLECTE[type].libelle}`}
      sousTitre={financiere
        ? 'Les dons se font sur HelloAsso : aucun paiement ne transite par PetsMatch, aucune commission.'
        : 'Listez vos besoins : les donateurs indiquent ce qu’ils apportent, vous confirmez la réception.'}
      erreur={err} onSubmit={ev => { ev.preventDefault(); enregistrer(true); }} annulerHref={editId ? RETOUR : '/annonces/publier'}
      enregistrement={saving}
      libelleEnregistrer={publiee ? 'Enregistrer les modifications' : 'Publier la collecte'}
      actionSecondaire={publiee ? undefined : { label: 'Enregistrer en brouillon', onClick: () => enregistrer(false) }}>

      {profil && !profil.verifiee && (
        <div className="rounded-xl px-4 py-3 text-sm text-[#92400E] bg-[#FFFBEB]" style={{ border: '1px solid #FDE68A' }}>
          La publication est réservée aux associations vérifiées. Votre dossier est en cours de vérification : vous pouvez préparer la collecte et l’enregistrer en brouillon.
        </div>
      )}

      <SectionFormulaire titre="La collecte">
        <Champ label="Titre de la collecte" requis htmlFor="titre">
          <input id="titre" value={titre} onChange={e => setTitre(e.target.value)} maxLength={120}
            placeholder={financiere ? 'Ex : Aidez-nous à financer les soins de Louna' : 'Ex : Collecte de matériel pour l’hiver'}
            className={classeChamp} style={styleChamp} />
        </Champ>
        <Champ label={financiere ? 'Description et motif' : 'Description'} requis htmlFor="description" aide={`${description.length} / 2000`}>
          <textarea id="description" value={description} onChange={e => setDescription(e.target.value.slice(0, 2000))} rows={5}
            placeholder={financiere ? 'Pourquoi cette collecte ? À quoi serviront les dons ?' : 'Pour quels animaux ? Pourquoi ces besoins ?'}
            className={`${classeChamp} resize-y`} style={styleChamp} />
        </Champ>
        <Colonnes>
          <Champ label="Date de fin" htmlFor="dateFin" aide="Facultative : la collecte passe ensuite dans les collectes terminées.">
            <input id="dateFin" type="date" value={dateFin} min={aujourdhui()} onChange={e => setDateFin(e.target.value)}
              className={classeChamp} style={styleChamp} />
          </Champ>
        </Colonnes>
      </SectionFormulaire>

      <SectionFormulaire titre="Photos et vidéos">
        <Champ label="Photos" aide={`Jusqu’à ${MAX_PHOTOS_COLLECTE} photos ; la première est la photo principale.`}>
          <GrillePhotos max={MAX_PHOTOS_COLLECTE}
            photos={[...photos.map((u, i) => ({ url: u, cle: `e${i}${u}` })), ...fichiers.map((f, i) => ({ url: apercuDe(f), cle: `n${i}` }))]}
            onAjouter={e => { ajouterPhotos(e.target.files); e.target.value = ''; }}
            onRetirer={i => i < photos.length
              ? setPhotos(p => p.filter((_, j) => j !== i))
              : setFichiers(p => p.filter((_, j) => j !== i - photos.length))} />
        </Champ>
        <Champ label="Vidéos" aide={`Jusqu’à ${MAX_VIDEOS_COLLECTE} vidéos, 100 Mo maximum chacune.`}>
          <div className="space-y-2">
            {[...videos.map((u, i) => ({ nom: `Vidéo ${i + 1}`, retirer: () => setVideos(v => v.filter((_, j) => j !== i)) })),
              ...fichiersVideo.map((f, i) => ({ nom: f.name, retirer: () => setFichiersVideo(v => v.filter((_, j) => j !== i)) }))].map((v, i) => (
              <div key={`${v.nom}${i}`} className="flex items-center gap-3 rounded-xl px-3.5 py-2.5 bg-[#F6F7F5]" style={{ border: `1px solid ${BORDURE}` }}>
                <Icone nom="lecture" taille={16} /><span className="flex-1 min-w-0 truncate text-sm">{v.nom}</span>
                <button type="button" onClick={v.retirer} className="text-[#B91C1C]" aria-label={`Retirer ${v.nom}`}><Icone nom="corbeille" taille={16} /></button>
              </div>
            ))}
            {videos.length + fichiersVideo.length < MAX_VIDEOS_COLLECTE && (
              <label className="inline-flex items-center gap-2 min-h-11 px-4 rounded-xl text-sm font-semibold text-[#0C5C6C] bg-white cursor-pointer hover:bg-[#E8F4F6]"
                style={{ border: '1px solid rgba(12,92,108,0.4)' }}>
                <Icone nom="plus" taille={16} /> Ajouter une vidéo
                <input type="file" accept="video/*" className="hidden" onChange={e => { ajouterVideos(e.target.files); e.target.value = ''; }} />
              </label>
            )}
          </div>
        </Champ>
      </SectionFormulaire>

      {financiere ? (
        <SectionFormulaire titre="Objectif et lien HelloAsso">
          <Colonnes>
            <Champ label="Objectif de collecte (€)" requis htmlFor="objectif">
              <input id="objectif" value={objectif} onChange={e => setObjectif(e.target.value.replace(/[^0-9.,\s]/g, ''))} inputMode="decimal"
                placeholder="2 000" className={classeChamp} style={styleChamp} />
            </Champ>
          </Colonnes>
          <Champ label="Lien de la collecte (HelloAsso)" requis htmlFor="helloasso"
            erreur={!lienValide ? 'Adresse non reconnue : copiez le lien de la campagne depuis HelloAsso (https://www.helloasso.com/associations/…).' : null}
            aide="Le bouton « Faire un don sur HelloAsso » ouvrira directement cette campagne.">
            <input id="helloasso" value={helloasso} onChange={e => setHelloasso(e.target.value)} inputMode="url"
              placeholder="https://www.helloasso.com/associations/…" className={classeChamp} style={styleChamp} />
          </Champ>

          {/* Montant collecté : lecture automatique via l'API HelloAsso, avec l'autorisation de l'association. */}
          <div className="rounded-xl p-4 bg-[#F6F7F5]" style={{ border: `1px solid ${BORDURE}` }}>
            <p className="text-sm font-semibold text-[#1E2025]">Progression automatique</p>
            {ha === null ? (
              <p className="text-sm text-gray-500 mt-1">Vérification…</p>
            ) : ha.connecte ? (
              <>
                <p className="text-sm text-gray-600 mt-1">
                  HelloAsso est connecté{ha.organisations.length ? ` (${ha.organisations.join(', ')})` : ''} : le montant collecté est lu automatiquement et la jauge s’affiche sur la collecte.
                </p>
                {orgNonAutorisee && <p className="text-xs font-semibold text-[#B45309] mt-2">Cette campagne n’appartient pas à l’association connectée : la jauge ne sera pas affichée.</p>}
                <button type="button" onClick={deconnecterHelloAsso} disabled={haBusy} className="mt-2 text-sm font-semibold text-[#B91C1C] hover:underline">Déconnecter HelloAsso</button>
              </>
            ) : (
              <>
                <p className="text-sm text-gray-600 mt-1">
                  Sans connexion, la collecte est publiée avec son objectif et le bouton de don, sans jauge. Pour afficher le montant collecté, autorisez PetsMatch à lire vos campagnes avec les identifiants de l’API HelloAsso (espace HelloAsso, rubrique « Intégrations et API »). Ils sont chiffrés et gardés sur nos serveurs.
                </p>
                {!haOuvert ? (
                  <button type="button" onClick={() => setHaOuvert(true)} className="mt-2 text-sm font-semibold text-[#0C5C6C] hover:underline">Connecter HelloAsso</button>
                ) : (
                  <div className="mt-3 space-y-3">
                    <Colonnes>
                      <Champ label="Client ID" htmlFor="haId">
                        <input id="haId" value={haId} onChange={e => setHaId(e.target.value)} autoComplete="off" className={classeChamp} style={styleChamp} />
                      </Champ>
                      <Champ label="Client Secret" htmlFor="haSecret">
                        <input id="haSecret" type="password" value={haSecret} onChange={e => setHaSecret(e.target.value)} autoComplete="new-password" className={classeChamp} style={styleChamp} />
                      </Champ>
                    </Colonnes>
                    {haErr && <p className="text-xs font-semibold text-[#B91C1C]">{haErr}</p>}
                    <div className="flex gap-2">
                      <button type="button" onClick={connecterHelloAsso} disabled={haBusy || !haId.trim() || !haSecret.trim()}
                        className="min-h-10 px-4 rounded-xl text-sm font-semibold text-white bg-[#0C5C6C] hover:bg-[#094F5D] disabled:opacity-60">
                        {haBusy ? 'Vérification…' : 'Connecter'}
                      </button>
                      <button type="button" onClick={() => { setHaOuvert(false); setHaErr(null); }}
                        className="min-h-10 px-4 rounded-xl text-sm font-semibold text-[#1E2025] bg-white" style={{ border: `1px solid ${BORDURE}` }}>Annuler</button>
                    </div>
                  </div>
                )}
              </>
            )}
          </div>
        </SectionFormulaire>
      ) : (
        <>
          <SectionFormulaire titre="Besoins" description="Ajoutez chaque article recherché avec la quantité souhaitée. Les quantités promises et reçues se mettent à jour automatiquement.">
            {besoins.map((b, i) => (
              <div key={b.id ?? `n${i}`} className="grid grid-cols-1 sm:grid-cols-[minmax(0,1fr)_8rem_9rem_auto] gap-2 sm:items-end">
                <Champ label={i === 0 ? 'Désignation' : `Désignation ${i + 1}`} requis={i === 0} htmlFor={`d${i}`}>
                  <input id={`d${i}`} value={b.designation} placeholder="Croquettes, couvertures, caisses de transport…"
                    onChange={e => setBesoins(l => l.map((x, j) => j === i ? { ...x, designation: e.target.value } : x))}
                    className={classeChamp} style={styleChamp} />
                </Champ>
                <Champ label="Quantité" htmlFor={`q${i}`}>
                  <input id={`q${i}`} value={b.quantite} inputMode="decimal" placeholder="20"
                    onChange={e => setBesoins(l => l.map((x, j) => j === i ? { ...x, quantite: e.target.value.replace(/[^0-9.,]/g, '') } : x))}
                    className={classeChamp} style={styleChamp} />
                </Champ>
                <Champ label="Unité" htmlFor={`u${i}`}>
                  <input id={`u${i}`} value={b.unite} list="unites" placeholder="kg, sacs…"
                    onChange={e => setBesoins(l => l.map((x, j) => j === i ? { ...x, unite: e.target.value } : x))}
                    className={classeChamp} style={styleChamp} />
                </Champ>
                <button type="button" onClick={() => setBesoins(l => l.length > 1 ? l.filter((_, j) => j !== i) : [{ designation: '', quantite: '', unite: '' }])}
                  aria-label={`Retirer le besoin ${i + 1}`}
                  className="min-h-11 w-11 inline-flex items-center justify-center rounded-xl bg-white text-[#B91C1C]" style={{ border: `1px solid ${BORDURE}` }}>
                  <Icone nom="corbeille" taille={16} />
                </button>
              </div>
            ))}
            <datalist id="unites">{UNITES_SUGGEREES.map(u => <option key={u} value={u} />)}</datalist>
            <button type="button" onClick={() => setBesoins(l => [...l, { designation: '', quantite: '', unite: '' }])}
              className="inline-flex items-center gap-2 min-h-11 px-4 rounded-xl text-sm font-semibold text-[#0C5C6C] bg-white hover:bg-[#E8F4F6]"
              style={{ border: '1px solid rgba(12,92,108,0.4)' }}>
              <Icone nom="plus" taille={16} /> Ajouter un besoin
            </button>
          </SectionFormulaire>

          <SectionFormulaire titre="Modalités" description="Comment les donateurs peuvent-ils vous faire parvenir leurs dons ?">
            <div className="flex flex-wrap gap-2">
              {MODALITES.map(m => {
                const actif = modalites.includes(m.k);
                return (
                  <button key={m.k} type="button" aria-pressed={actif} className={choix(actif)} style={actif ? undefined : styleChamp}
                    onClick={() => setModalites(l => actif ? l.filter(x => x !== m.k) : [...l, m.k])}>{m.libelle}</button>
                );
              })}
            </div>
            <Champ label="Précisions" htmlFor="modalitesDetails" aide="Adresse et horaires de dépôt, zone de livraison, adresse d’envoi…">
              <textarea id="modalitesDetails" value={modalitesDetails} onChange={e => setModalitesDetails(e.target.value)} rows={3}
                className={`${classeChamp} resize-y`} style={styleChamp} />
            </Champ>
          </SectionFormulaire>
        </>
      )}

      <p className="text-xs text-gray-500 px-1">Fonctionnalité gratuite : aucune commission PetsMatch, aucun don encaissé par PetsMatch.</p>
    </PageFormulaire>
  );
}

export default function CreerCollectePage() {
  return (
    <Suspense fallback={<div className="py-32 text-center text-gray-400">Chargement…</div>}>
      <CreerCollecteInner />
    </Suspense>
  );
}
