'use client';
// Fiche d'une collecte : association, photos et vidéos, titre et description,
// type, objectif et progression (quand les données sont disponibles),
// participation (don HelloAsso ou « Je participe »), partage, favori,
// signalement. L'association y gère sa collecte (statut, réception des dons).
// Miroir appli : lib/pages/annonces/collectes/collecte_detail_page.dart.

import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import { supabase } from '@/lib/supabase';
import { apiFetch } from '@/lib/api-fetch';
import { useAuth } from '@/lib/auth-context';
import { useFavorisCollectes } from '@/lib/collectes-favoris';
import { Icone, BORDURE } from '@/components/dashboard/kit';
import { TEINTES_STATUT } from '@/components/annonces/GestionAnnonces';
import { Barre, BoutonDonHelloAsso, PuceTypeCollecte, VIOLET, VERT_COLLECTE } from '@/components/collectes/CarteCollecte';
import {
  MODALITES, RAISONS_SIGNALEMENT, SELECT_COLLECTE, besoinsTries, estEnCours, estTerminee, euros, jaugeFinanciere,
  libelleStatut, messageErreurCollecte, nombre, progressionBesoin, quantiteAvecUnite, quantiteSaisie, resteAPromettre,
  teinteStatut, type BesoinCollecte, type Collecte, type StatutCollecte,
} from '@/lib/collectes';

interface Participation {
  id: string;
  besoin_id: string;
  donateur_uid: string;
  donateur_nom: string | null;
  donateur_contact: string | null;
  quantite: number;
  quantite_recue: number;
  message: string | null;
  statut: 'promise' | 'recue' | 'annulee';
  created_at: string;
  recue_at: string | null;
}

const carte = 'bg-white rounded-2xl p-5';

export default function CollecteDetailPage() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const { user, userData, availableProfiles, activeProfileId } = useAuth();
  const { favoris, basculer } = useFavorisCollectes();
  const [c, setC] = useState<Collecte | null>(null);
  const [introuvable, setIntrouvable] = useState(false);
  const [participations, setParticipations] = useState<Participation[]>([]);
  const [media, setMedia] = useState(0);
  const [msg, setMsg] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  // Participation (matériel).
  const [quantites, setQuantites] = useState<Record<string, string>>({});
  const [nom, setNom] = useState('');
  const [contact, setContact] = useState('');
  const [message, setMessage] = useState('');
  const [merci, setMerci] = useState(false);
  // Réception hors PetsMatch (association).
  const [horsBesoin, setHorsBesoin] = useState('');
  const [horsQte, setHorsQte] = useState('');
  const [horsNom, setHorsNom] = useState('');
  // Signalement.
  const [sigOuvert, setSigOuvert] = useState(false);
  const [sigRaison, setSigRaison] = useState(RAISONS_SIGNALEMENT[0].key);
  const [sigDesc, setSigDesc] = useState('');
  const [sigEnvoye, setSigEnvoye] = useState(false);

  const charger = useCallback(async () => {
    const { data } = await supabase.from('collectes').select(SELECT_COLLECTE).eq('id', id).maybeSingle();
    if (!data) { setIntrouvable(true); return; }
    setC(data as Collecte);
    if (user) {
      const { data: p } = await supabase.from('collecte_participations').select('*').eq('collecte_id', id)
        .order('created_at', { ascending: false });
      setParticipations((p ?? []) as Participation[]);
    }
  }, [id, user]);

  useEffect(() => { charger(); }, [charger]);

  // Vue comptée et montant HelloAsso actualisé (serveur, limité dans le temps).
  useEffect(() => {
    if (!id) return;
    supabase.rpc('pm_collecte_vue', { p_id: id }).then(() => {});
    apiFetch('/api/collectes/helloasso', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action: 'synchroniser', collecteId: id }),
    }).then(r => r.ok ? r.json() : null).then(j => { if (j && !j.recent) charger(); }).catch(() => {});
  }, [id, charger]);

  // Nom du donateur pré-rempli (profil actif, sinon compte).
  useEffect(() => {
    const p = availableProfiles.find(x => x.id === activeProfileId);
    const n = p?.nom?.trim() || [p?.firstname ?? userData?.firstname, p?.lastname ?? userData?.lastname].filter(Boolean).join(' ').trim();
    if (n) setNom(v => v || n);
    if (user?.email) setContact(v => v || user.email!);
  }, [availableProfiles, activeProfileId, userData, user]);

  if (introuvable) return <div className="py-32 text-center text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>Collecte introuvable.</div>;
  if (!c) return <div className="py-32 text-center text-gray-400" style={{ fontFamily: 'Galey, sans-serif' }}>Chargement…</div>;

  const proprio = !!user && user.uid === c.uid;
  const enCours = estEnCours(c);
  const terminee = estTerminee(c);
  const jauge = jaugeFinanciere(c);
  const besoins = besoinsTries(c);
  const medias = [...(c.photos ?? []).map(u => ({ u, video: false })), ...(c.videos ?? []).map(u => ({ u, video: true }))];
  const courant = medias[Math.min(media, Math.max(0, medias.length - 1))];
  const t = TEINTES_STATUT[teinteStatut(c)];
  const mesParticipations = participations.filter(p => p.donateur_uid === user?.uid && !proprio);
  const besoinDe = (bid: string) => besoins.find(b => b.id === bid);

  async function partager() {
    const url = window.location.href;
    try {
      if (navigator.share) { await navigator.share({ title: c!.titre, text: `${c!.titre}${c!.nom_association ? ` — ${c!.nom_association}` : ''}`, url }); return; }
      await navigator.clipboard.writeText(url);
      setMsg('Lien copié : vous pouvez le partager.');
    } catch { /* partage annulé */ }
  }

  async function changerStatut(s: StatutCollecte, confirmation?: string) {
    if (confirmation && !confirm(confirmation)) return;
    setBusy(true);
    const { error } = await supabase.from('collectes').update({ statut: s }).eq('id', c!.id);
    setBusy(false);
    if (error) { setMsg(messageErreurCollecte(error.message)); return; }
    charger();
  }

  async function actualiserMontant() {
    setBusy(true);
    const r = await apiFetch('/api/collectes/helloasso', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action: 'synchroniser', collecteId: c!.id }),
    }).then(x => x.json()).catch(() => null);
    setBusy(false);
    setMsg(r?.jauge ? 'Montant actualisé depuis HelloAsso.' : 'Montant non disponible : connectez HelloAsso depuis « Modifier » (identifiants de l’API) pour afficher la progression.');
    charger();
  }

  async function participer() {
    if (!user) { router.push('/connexion'); return; }
    const lignes = besoins
      .map(b => ({ b, q: quantiteSaisie(quantites[b.id!] ?? '') }))
      .filter((x): x is { b: BesoinCollecte; q: number } => x.q != null);
    if (lignes.length === 0) { setMsg('Indiquez la quantité que vous souhaitez apporter pour au moins un article.'); return; }
    const trop = lignes.find(x => x.q > resteAPromettre(x.b));
    if (trop) { setMsg(`« ${trop.b.designation} » : il reste ${quantiteAvecUnite(resteAPromettre(trop.b), trop.b.unite)} à trouver.`); return; }
    setBusy(true); setMsg(null);
    const { error } = await supabase.from('collecte_participations').insert(lignes.map(x => ({
      collecte_id: c!.id, besoin_id: x.b.id, donateur_uid: user.uid, donateur_profile_id: activeProfileId || null,
      donateur_nom: nom.trim() || null, donateur_contact: contact.trim() || null, message: message.trim() || null, quantite: x.q,
    })));
    setBusy(false);
    if (error) { setMsg(messageErreurCollecte(error.message)); charger(); return; }
    setQuantites({}); setMessage(''); setMerci(true);
    charger();
  }

  async function annulerParticipation(p: Participation) {
    if (!confirm('Annuler cette participation ?')) return;
    const { error } = await supabase.from('collecte_participations').update({ statut: 'annulee' }).eq('id', p.id);
    if (error) setMsg(messageErreurCollecte(error.message));
    charger();
  }

  async function confirmerReception(p: Participation) {
    const saisie = prompt(`Quantité reçue (promise : ${nombre(p.quantite)})`, String(p.quantite));
    if (saisie === null) return;
    const q = quantiteSaisie(saisie);
    if (q == null) { setMsg('Quantité reçue invalide.'); return; }
    const { error } = await supabase.from('collecte_participations').update({ statut: 'recue', quantite_recue: q }).eq('id', p.id);
    if (error) setMsg(messageErreurCollecte(error.message));
    charger();
  }

  async function annulerReception(p: Participation) {
    if (!confirm('Annuler la réception de ce don ?')) return;
    // Don saisi par l'association elle-même (hors PetsMatch) : retiré ;
    // sinon la promesse du donateur redevient « promise ».
    const { error } = p.donateur_uid === c!.uid
      ? await supabase.from('collecte_participations').delete().eq('id', p.id)
      : await supabase.from('collecte_participations').update({ statut: 'promise' }).eq('id', p.id);
    if (error) setMsg(messageErreurCollecte(error.message));
    charger();
  }

  async function ajouterHorsPetsMatch() {
    const q = quantiteSaisie(horsQte);
    if (!horsBesoin || q == null) { setMsg('Choisissez l’article et la quantité reçue.'); return; }
    setBusy(true);
    const { error } = await supabase.from('collecte_participations').insert({
      collecte_id: c!.id, besoin_id: horsBesoin, donateur_uid: user!.uid, donateur_profile_id: activeProfileId || null,
      donateur_nom: horsNom.trim() || 'Don reçu hors PetsMatch', quantite: q, quantite_recue: q, statut: 'recue',
    });
    setBusy(false);
    if (error) { setMsg(messageErreurCollecte(error.message)); return; }
    setHorsQte(''); setHorsNom(''); charger();
  }

  async function signaler() {
    if (!user) { router.push('/connexion'); return; }
    const { error } = await supabase.from('signalements').insert({
      reporter_uid: user.uid, target_type: 'collecte', target_id: c!.id, raison: sigRaison, description: sigDesc.trim() || null,
    });
    if (error?.code === '23505') { setMsg('Vous avez déjà signalé cette collecte.'); setSigOuvert(false); return; }
    if (error) { setMsg(error.message); return; }
    setSigEnvoye(true);
    setTimeout(() => { setSigOuvert(false); setSigEnvoye(false); setSigDesc(''); }, 1500);
  }

  const bouton = 'min-h-11 inline-flex items-center justify-center gap-2 rounded-xl text-sm font-semibold transition-colors px-4';
  const contour = `${bouton} bg-white text-[#1E2025] hover:bg-gray-50`;
  const champ = 'w-full min-h-11 border rounded-xl px-3.5 py-2.5 text-[15px] text-[#1E2025] bg-white focus:outline-none focus:border-[#0C5C6C]';

  return (
    <div className="min-h-screen bg-[#F6F7F5]" style={{ fontFamily: 'Galey, sans-serif' }}>
      <div className="max-w-6xl mx-auto px-4 sm:px-6 py-5 sm:py-8">
        <Link href={proprio ? '/association/annonces?type=collectes' : '/annonces/collectes'} className="inline-flex items-center gap-1.5 text-sm font-semibold text-[#0C5C6C] hover:underline mb-4">
          <span className="rotate-180 inline-flex"><Icone nom="fleche" taille={16} /></span> {proprio ? 'Mes annonces' : 'Collectes & solidarité'}
        </Link>

        {msg && (
          <div role="status" className="mb-4 rounded-xl px-4 py-3 text-sm bg-white flex items-start gap-3" style={{ border: `1px solid ${BORDURE}` }}>
            <span className="flex-1">{msg}</span>
            <button type="button" onClick={() => setMsg(null)} className="text-gray-400 hover:text-gray-600" aria-label="Fermer">×</button>
          </div>
        )}

        <div className="grid grid-cols-1 lg:grid-cols-[minmax(0,1.1fr)_minmax(0,1fr)] gap-5 lg:gap-8 items-start">
          {/* Photos et vidéos */}
          <div className="min-w-0">
            {courant ? (
              <div className="aspect-[4/3] bg-[#EEF1EF] rounded-2xl overflow-hidden">
                {courant.video
                  ? <video src={courant.u} controls playsInline className="w-full h-full object-contain bg-black" />
                  // eslint-disable-next-line @next/next/no-img-element
                  : <img src={courant.u} alt={c.titre} className="w-full h-full object-contain" />}
              </div>
            ) : (
              <div className="aspect-[4/3] bg-[#F1ECFB] rounded-2xl flex items-center justify-center" style={{ color: VIOLET }}><Icone nom="solidarite" taille={64} /></div>
            )}
            {medias.length > 1 && (
              <div className="grid grid-cols-4 sm:grid-cols-5 gap-2 mt-3">
                {medias.map((m, i) => (
                  <button key={m.u} onClick={() => setMedia(i)} aria-label={m.video ? `Vidéo ${i + 1}` : `Photo ${i + 1}`}
                    className={`aspect-[4/3] rounded-xl overflow-hidden bg-[#EEF1EF] flex items-center justify-center ${i === media ? 'ring-2 ring-[#0C5C6C] ring-offset-2' : 'opacity-80 hover:opacity-100'}`}>
                    {m.video
                      ? <span className="text-[#0C5C6C]"><Icone nom="lecture" taille={24} /></span>
                      // eslint-disable-next-line @next/next/no-img-element
                      : <img src={m.u} alt="" className="w-full h-full object-cover" />}
                  </button>
                ))}
              </div>
            )}
          </div>

          {/* Résumé et participation */}
          <div className="min-w-0 space-y-4">
            <div>
              <div className="flex flex-wrap items-center gap-2">
                <PuceTypeCollecte type={c.type_collecte} />
                <span className="inline-flex items-center gap-1.5 text-xs font-semibold px-2.5 py-1 rounded-full" style={{ color: t.fg, background: t.bg }}>
                  <span className="w-1.5 h-1.5 rounded-full" style={{ background: t.fg }} />{libelleStatut(c)}
                </span>
                {c.masquee_moderation && <span className="text-xs font-semibold px-2.5 py-1 rounded-full bg-[#FEF2F2] text-[#B91C1C]">Masquée après signalements</span>}
              </div>
              <h1 className="text-[26px] sm:text-4xl font-bold text-[#1E2025] leading-tight break-words mt-2">{c.titre}</h1>
              <Link href={`/associations/${c.profile_id}`} className="inline-block mt-1 text-base font-semibold text-[#0C5C6C] hover:underline">
                {c.nom_association ?? 'Association'}
              </Link>
              {c.ville && <span className="text-gray-500"> · {c.ville}</span>}
              {c.date_fin && <p className="text-sm text-gray-500 mt-1">{terminee ? 'Terminée le' : 'Jusqu’au'} {new Date(c.date_fin).toLocaleDateString('fr-FR')}</p>}
            </div>

            <div className="flex flex-wrap gap-2">
              <button type="button" onClick={() => basculer(c.id)} aria-pressed={favoris.has(c.id)} className={contour} style={{ border: `1px solid ${BORDURE}`, color: favoris.has(c.id) ? '#E11D48' : undefined }}>
                <Icone nom="coeur" taille={17} /> {favoris.has(c.id) ? 'Dans mes favoris' : 'Ajouter aux favoris'}
              </button>
              <button type="button" onClick={partager} className={contour} style={{ border: `1px solid ${BORDURE}` }}>
                <Icone nom="partage" taille={17} /> Partager
              </button>
              {!proprio && (
                <button type="button" onClick={() => user ? setSigOuvert(true) : router.push('/connexion')} className={contour} style={{ border: `1px solid ${BORDURE}` }}>
                  <Icone nom="drapeau" taille={17} /> Signaler
                </button>
              )}
            </div>

            {/* Collecte financière */}
            {c.type_collecte === 'financiere' && (
              <section className={carte} style={{ border: `1px solid ${BORDURE}` }}>
                {jauge ? (
                  <>
                    <div className="flex items-baseline justify-between gap-2 mb-2">
                      <span className="text-2xl font-bold text-[#1E2025] tabular-nums">{euros(jauge.collecte)} <span className="text-base font-normal text-gray-500">sur {euros(jauge.objectif)}</span></span>
                      <span className="text-lg font-bold tabular-nums" style={{ color: VIOLET }}>{jauge.pourcentage} %</span>
                    </div>
                    <Barre pct={jauge.pourcentage} couleur={VIOLET} />
                    <p className="text-xs text-gray-500 mt-2">Montant lu sur HelloAsso le {new Date(jauge.synchroAt).toLocaleString('fr-FR', { dateStyle: 'short', timeStyle: 'short' })}.</p>
                  </>
                ) : c.objectif_montant ? (
                  <p className="text-[#1E2025]">Objectif de collecte : <b className="text-xl tabular-nums">{euros(c.objectif_montant)}</b></p>
                ) : null}
                {enCours && c.helloasso_url && <div className="mt-4"><BoutonDonHelloAsso url={c.helloasso_url} /></div>}
                <p className="text-xs text-gray-500 mt-3">Le don se fait sur HelloAsso, directement auprès de l’association. Aucun paiement ne transite par PetsMatch, aucune commission n’est prélevée.</p>
                {proprio && c.statut !== 'brouillon' && (
                  <button type="button" onClick={actualiserMontant} disabled={busy} className="mt-3 text-sm font-semibold text-[#0C5C6C] hover:underline">Actualiser le montant</button>
                )}
              </section>
            )}

            {/* Collecte matérielle : besoins */}
            {c.type_collecte === 'materielle' && (
              <section className={carte} style={{ border: `1px solid ${BORDURE}` }}>
                <h2 className="font-bold text-lg text-[#1E2025] mb-3">Besoins</h2>
                <div className="space-y-3">
                  {besoins.map(b => {
                    const p = progressionBesoin(b);
                    return (
                      <div key={b.id}>
                        <div className="flex items-baseline justify-between gap-3 text-sm">
                          <span className="font-semibold text-[#1E2025] min-w-0 truncate">{b.designation}</span>
                          <span className="tabular-nums text-gray-600 flex-shrink-0">{nombre(b.quantite_recue)} / {quantiteAvecUnite(b.quantite_recherchee, b.unite)} reçus</span>
                        </div>
                        <div className="mt-1.5"><Barre pct={p.recu} promis={p.promis} couleur={VERT_COLLECTE} /></div>
                        <p className="text-xs text-gray-500 mt-1">
                          {nombre(b.quantite_promise)} promis · reste à trouver {quantiteAvecUnite(resteAPromettre(b), b.unite)}
                        </p>
                      </div>
                    );
                  })}
                </div>
                {(c.modalites?.length || c.modalites_details) && (
                  <div className="mt-4 pt-4" style={{ borderTop: `1px solid ${BORDURE}` }}>
                    <p className="text-sm font-semibold text-[#1E2025]">Modalités</p>
                    {!!c.modalites?.length && <p className="text-sm text-gray-600 mt-0.5">{MODALITES.filter(m => c.modalites!.includes(m.k)).map(m => m.libelle).join(' · ')}</p>}
                    {c.modalites_details && <p className="text-sm text-gray-600 mt-1 whitespace-pre-line">{c.modalites_details}</p>}
                  </div>
                )}
              </section>
            )}
          </div>
        </div>

        {c.description && (
          <section className="bg-white rounded-2xl p-5 sm:p-6 mt-6" style={{ border: `1px solid ${BORDURE}` }}>
            <h2 className="font-bold text-lg sm:text-xl text-[#1E2025] mb-3">Description</h2>
            <p className="text-[15px] text-[#41525A] leading-relaxed whitespace-pre-line">{c.description}</p>
          </section>
        )}

        {/* « Je participe » : choix des articles et quantités */}
        {c.type_collecte === 'materielle' && enCours && !proprio && (
          <section id="participer" className="bg-white rounded-2xl p-5 sm:p-6 mt-6 scroll-mt-24" style={{ border: `1px solid ${BORDURE}` }}>
            <h2 className="font-bold text-lg sm:text-xl text-[#1E2025]">Je participe</h2>
            <p className="text-sm text-gray-500 mt-0.5">Indiquez ce que vous apportez : l’association est prévenue et confirmera la réception.</p>
            {merci && (
              <div className="mt-4 rounded-xl px-4 py-3 text-sm bg-[#EAF5EC] text-[#2F7D3A]" style={{ border: '1px solid #CFE6D4' }}>
                Merci ! Votre participation est enregistrée. Organisez le dépôt ou l’envoi selon les modalités indiquées.
              </div>
            )}
            {!user ? (
              <Link href="/connexion" className={`${bouton} mt-4 text-white bg-[#0C5C6C] hover:bg-[#094F5D]`}>Se connecter pour participer</Link>
            ) : (
              <div className="mt-4 space-y-3">
                {besoins.map(b => {
                  const reste = resteAPromettre(b);
                  return (
                    <div key={b.id} className="grid grid-cols-[minmax(0,1fr)_7.5rem] items-center gap-3">
                      <div className="min-w-0">
                        <p className="font-semibold text-[#1E2025] truncate">{b.designation}</p>
                        <p className="text-xs text-gray-500">{reste > 0 ? `Reste à trouver : ${quantiteAvecUnite(reste, b.unite)}` : 'Besoin couvert'}</p>
                      </div>
                      <input value={quantites[b.id!] ?? ''} disabled={reste <= 0} inputMode="decimal" placeholder={b.unite?.trim() || 'Quantité'}
                        aria-label={`Quantité pour ${b.designation}`}
                        onChange={e => setQuantites(q => ({ ...q, [b.id!]: e.target.value.replace(/[^0-9.,]/g, '') }))}
                        className={`${champ} disabled:bg-gray-50`} style={{ borderColor: BORDURE }} />
                    </div>
                  );
                })}
                <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 pt-2">
                  <input value={nom} onChange={e => setNom(e.target.value)} placeholder="Votre nom" aria-label="Votre nom" className={champ} style={{ borderColor: BORDURE }} />
                  <input value={contact} onChange={e => setContact(e.target.value)} placeholder="E-mail ou téléphone" aria-label="Contact" className={champ} style={{ borderColor: BORDURE }} />
                </div>
                <textarea value={message} onChange={e => setMessage(e.target.value)} rows={2} placeholder="Message pour l’association (facultatif)"
                  aria-label="Message" className={`${champ} resize-y`} style={{ borderColor: BORDURE }} />
                <button type="button" onClick={participer} disabled={busy}
                  className={`${bouton} w-full sm:w-auto px-6`} style={{ color: '#fff', background: VERT_COLLECTE }}>
                  <Icone nom="valide" taille={17} /> {busy ? 'Envoi…' : 'Je participe'}
                </button>
              </div>
            )}
          </section>
        )}

        {/* Mes participations à cette collecte */}
        {mesParticipations.length > 0 && (
          <section className="bg-white rounded-2xl p-5 sm:p-6 mt-6" style={{ border: `1px solid ${BORDURE}` }}>
            <h2 className="font-bold text-lg text-[#1E2025] mb-3">Mes participations</h2>
            <ul className="divide-y" style={{ borderColor: BORDURE }}>
              {mesParticipations.map(p => {
                const b = besoinDe(p.besoin_id);
                return (
                  <li key={p.id} className="py-2.5 flex flex-wrap items-center gap-3 text-sm">
                    <span className="flex-1 min-w-0">{quantiteAvecUnite(p.quantite, b?.unite)} · {b?.designation ?? 'Article'}</span>
                    <span className="text-xs font-semibold px-2.5 py-1 rounded-full" style={p.statut === 'recue' ? { color: '#2F7D3A', background: '#EAF5EC' } : p.statut === 'annulee' ? { color: '#6B7280', background: '#F3F4F6' } : { color: '#B45309', background: '#FEF3C7' }}>
                      {p.statut === 'recue' ? 'Reçu par l’association' : p.statut === 'annulee' ? 'Annulée' : 'Promis'}
                    </span>
                    {p.statut === 'promise' && <button type="button" onClick={() => annulerParticipation(p)} className="text-sm font-semibold text-[#B91C1C] hover:underline">Annuler</button>}
                  </li>
                );
              })}
            </ul>
          </section>
        )}

        {/* Gestion par l'association */}
        {proprio && (
          <section className="bg-white rounded-2xl p-5 sm:p-6 mt-6" style={{ border: `1px solid ${BORDURE}` }}>
            <h2 className="font-bold text-lg sm:text-xl text-[#1E2025]">Gérer la collecte</h2>
            <div className="flex flex-wrap gap-2 mt-3">
              {!terminee && <Link href={`/annonces/collectes/creer?edit=${c.id}`} className={`${bouton} text-white bg-[#0C5C6C] hover:bg-[#094F5D]`}><Icone nom="crayon" taille={16} /> Modifier</Link>}
              {c.statut === 'brouillon' && <button type="button" disabled={busy} onClick={() => changerStatut('publiee')} className={contour} style={{ border: `1px solid ${BORDURE}` }}><Icone nom="lecture" taille={16} /> Publier</button>}
              {c.statut === 'publiee' && <button type="button" disabled={busy} onClick={() => changerStatut('suspendue')} className={contour} style={{ border: `1px solid ${BORDURE}` }}><Icone nom="pause" taille={16} /> Suspendre</button>}
              {c.statut === 'suspendue' && <button type="button" disabled={busy} onClick={() => changerStatut('publiee')} className={contour} style={{ border: `1px solid ${BORDURE}` }}><Icone nom="lecture" taille={16} /> Reprendre la collecte</button>}
              {(c.statut === 'publiee' || c.statut === 'suspendue') && (
                <button type="button" disabled={busy} className={contour} style={{ border: `1px solid ${BORDURE}` }}
                  onClick={() => changerStatut('cloturee', 'Clôturer cette collecte ? Elle passera dans l’historique des collectes terminées et ne pourra plus recevoir de dons.')}>
                  <Icone nom="valide" taille={16} /> Clôturer
                </button>
              )}
            </div>

            {c.type_collecte === 'materielle' && (
              <>
                <h3 className="font-bold text-[#1E2025] mt-6 mb-2">Participations</h3>
                {participations.length === 0 ? (
                  <p className="text-sm text-gray-500">Aucune participation pour le moment.</p>
                ) : (
                  <ul className="divide-y" style={{ borderColor: BORDURE }}>
                    {participations.map(p => {
                      const b = besoinDe(p.besoin_id);
                      return (
                        <li key={p.id} className="py-3 flex flex-wrap items-start gap-3 text-sm">
                          <div className="flex-1 min-w-0">
                            <p className="font-semibold text-[#1E2025]">{quantiteAvecUnite(p.quantite, b?.unite)} · {b?.designation ?? 'Article'}</p>
                            <p className="text-gray-600">{p.donateur_nom ?? 'Donateur'}{p.donateur_contact ? ` · ${p.donateur_contact}` : ''} · {new Date(p.created_at).toLocaleDateString('fr-FR')}</p>
                            {p.message && <p className="text-gray-500 mt-0.5 whitespace-pre-line">« {p.message} »</p>}
                            {p.statut === 'recue' && <p className="text-[#2F7D3A] mt-0.5">Reçu : {quantiteAvecUnite(p.quantite_recue, b?.unite)}{p.recue_at ? ` le ${new Date(p.recue_at).toLocaleDateString('fr-FR')}` : ''}</p>}
                          </div>
                          {p.statut === 'promise' && <button type="button" onClick={() => confirmerReception(p)} className={`${bouton} min-h-10 text-white`} style={{ background: VERT_COLLECTE }}>Confirmer la réception</button>}
                          {p.statut === 'recue' && <button type="button" onClick={() => annulerReception(p)} className="text-sm font-semibold text-gray-500 hover:underline">Annuler la réception</button>}
                          {p.statut === 'annulee' && <span className="text-xs font-semibold px-2.5 py-1 rounded-full bg-[#F3F4F6] text-[#6B7280]">Annulée par le donateur</span>}
                        </li>
                      );
                    })}
                  </ul>
                )}

                {!terminee && (
                  <div className="mt-5 rounded-xl p-4 bg-[#F6F7F5]" style={{ border: `1px solid ${BORDURE}` }}>
                    <p className="text-sm font-semibold text-[#1E2025]">Don reçu hors PetsMatch</p>
                    <p className="text-xs text-gray-500 mb-3">Ajoutez un don déposé directement pour tenir la progression à jour.</p>
                    <div className="grid grid-cols-1 sm:grid-cols-[minmax(0,1fr)_7rem_minmax(0,1fr)_auto] gap-2">
                      <select value={horsBesoin} onChange={e => setHorsBesoin(e.target.value)} className={champ} style={{ borderColor: BORDURE }} aria-label="Article">
                        <option value="">Article</option>
                        {besoins.map(b => <option key={b.id} value={b.id}>{b.designation}</option>)}
                      </select>
                      <input value={horsQte} onChange={e => setHorsQte(e.target.value.replace(/[^0-9.,]/g, ''))} inputMode="decimal" placeholder="Quantité"
                        aria-label="Quantité reçue" className={champ} style={{ borderColor: BORDURE }} />
                      <input value={horsNom} onChange={e => setHorsNom(e.target.value)} placeholder="Donateur (facultatif)" aria-label="Donateur" className={champ} style={{ borderColor: BORDURE }} />
                      <button type="button" onClick={ajouterHorsPetsMatch} disabled={busy} className={`${bouton} text-white bg-[#0C5C6C] hover:bg-[#094F5D]`}>Ajouter</button>
                    </div>
                  </div>
                )}
              </>
            )}
          </section>
        )}
      </div>

      {sigOuvert && (
        <div className="fixed inset-0 z-50 bg-black/40 flex items-end sm:items-center justify-center p-4" onClick={() => setSigOuvert(false)}>
          <div className="bg-white rounded-2xl w-full max-w-md p-5" onClick={e => e.stopPropagation()} role="dialog" aria-modal="true" aria-label="Signaler la collecte">
            <h2 className="font-bold text-lg text-[#1E2025]">Signaler la collecte</h2>
            {sigEnvoye ? (
              <p className="text-sm text-[#2F7D3A] mt-3">Merci, votre signalement a été transmis à l’équipe PetsMatch.</p>
            ) : (
              <>
                <div className="mt-3 space-y-1">
                  {RAISONS_SIGNALEMENT.map(r => (
                    <label key={r.key} className="flex items-center gap-2.5 min-h-10 text-[15px] cursor-pointer">
                      <input type="radio" name="raison" checked={sigRaison === r.key} onChange={() => setSigRaison(r.key)} className="accent-[#0C5C6C]" />{r.label}
                    </label>
                  ))}
                </div>
                <textarea value={sigDesc} onChange={e => setSigDesc(e.target.value)} rows={3} placeholder="Précisions (facultatif)"
                  className={`${champ} mt-2 resize-y`} style={{ borderColor: BORDURE }} />
                <div className="flex justify-end gap-2 mt-4">
                  <button type="button" onClick={() => setSigOuvert(false)} className={contour} style={{ border: `1px solid ${BORDURE}` }}>Annuler</button>
                  <button type="button" onClick={signaler} className={`${bouton} text-white bg-[#B91C1C] hover:bg-[#991B1B]`}>Envoyer</button>
                </div>
              </>
            )}
          </div>
        </div>
      )}
    </div>
  );
}
