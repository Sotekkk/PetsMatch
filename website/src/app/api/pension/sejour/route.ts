import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@supabase/supabase-js';
import { requireUser } from '@/lib/server-auth';
import { PENSION_ESPECES, cleEspecePension, logementAccepteEspece } from '@/lib/pension-especes';
import { creneauxLibres, dureePassage, heureValide, lireHoraires, type HorairesPension, type Passage } from '@/lib/pension-horaires';

// Pension — réservation de séjour par le client (demande à accepter).
// Plusieurs animaux : une demande (pension_demandes) par animal, mêmes dates,
// même client — la pension les voit regroupées et les accepte en une fois.
//  GET  ?pensionProfileId=&animalId= | &animalIds=a,b (client) → infos pension
//       (essai exigé, tarifs publics, espèces acceptées), premier séjour de
//       chaque animal chez elle ; avec &arrivee=&depart=&nb= (ou &especes=chien,chat
//       pour un visiteur sans compte) → places libres (`dispo`). Sans animal,
//       pas besoin d'être connecté.
//  POST { pensionProfileId, animalIds | animalId, dateArrivee, dateDepart,
//         dejaVenus?: { [animalId]: bool } | dejaVenu?, essaiDate?, message?, profileId? }
//       (client) → une demande par animal + accès à la fiche pour la pension.
//       Sans historique chez cette pension, le client dit si l'animal est déjà
//       venu ; l'essai n'est exigé que pour un nouveau pensionnaire. 409
//       { complet } si les hébergements n'ont plus assez de places pour le
//       nombre d'animaux.
//  POST { action: 'decider', demandeIds | demandeId, accepter, motif?, forcer?, logements? }
//       (pension) → séjours (+ essais) créés dans pension_entrees, ou refus ;
//       client prévenu une fois. Sans `forcer`, 409 { complet, jours } si un
//       jour du séjour dépasse la capacité des hébergements (enclos_chenil).
//  POST { action: 'essai', demandeIds, concluant, motif? } (pension) → résultat
//       de l'essai ; non concluant = séjour annulé (place libérée), client prévenu.
//  POST { action: 'annuler', demandeId } (client) → demande annulée.
const admin = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL!, process.env.SUPABASE_SERVICE_ROLE_KEY ?? '', { auth: { persistSession: false } });
const JOUR = /^\d{4}-\d{2}-\d{2}$/;
const fr = (d: string) => new Date(`${d}T12:00:00`).toLocaleDateString('fr-FR', { day: 'numeric', month: 'long' });
const liste = (noms: string[]) => noms.length <= 1 ? (noms[0] ?? '') : `${noms.slice(0, -1).join(', ')} et ${noms[noms.length - 1]}`;

/** Date (AAAA-MM-JJ) + heure (HH:MM) à Paris → ISO UTC. */
function isoParis(jour: string, heure: string): string {
  const brut = new Date(`${jour}T${heure}:00Z`);
  const vu = (tz: string) => new Date(brut.toLocaleString('en-US', { timeZone: tz })).getTime();
  return new Date(brut.getTime() - (vu('Europe/Paris') - vu('UTC'))).toISOString();
}

type PassageClient = { type: 'arrivee' | 'depart' | 'essai'; jour: string; heure: string; duree: number | null; entreeId: string; animalId: string; nom: string };

/** Rendez-vous d'arrivée / de départ / d'essai dans l'agenda du client (un par
 *  passage, tous les animaux ensemble), rappel la veille et 30 min avant
 *  (Cloud Function sendAgendaRappels). Écrit en service_role : la RLS refuse à
 *  la pension d'écrire dans l'agenda du client. Suivi des annulations et des
 *  changements d'heure : trigger trg_pension_agenda_client_sync
 *  (migration_pension_agenda_client.sql). Jamais bloquant. */
async function poserAgendaClient(d0: Demande, passages: PassageClient[]) {
  if (!d0.client_uid || !passages.length) return;
  try {
    const p = await pension(d0.pro_profile_id ?? '');
    const nomPension = (p?.nom ?? '').trim() || 'la pension';
    const groupes = new Map<string, PassageClient[]>();
    for (const x of passages) {
      const cle = `${x.type}|${x.jour}|${x.heure}`;
      groupes.set(cle, [...(groupes.get(cle) ?? []), x]);
    }
    for (const g of groupes.values()) {
      const x = g[0];
      const noms = liste([...new Set(g.map(y => y.nom))]);
      const titre = x.type === 'arrivee' ? `Déposer ${noms} à la pension — ${nomPension}`
        : x.type === 'depart' ? `Récupérer ${noms} à la pension — ${nomPension}`
        : `Essai de ${noms} à la pension — ${nomPension}`;
      const base = {
        uid: d0.client_uid, titre, type: 'rdv', date_debut: isoParis(x.jour, x.heure),
        ...(x.duree ? { duree_minutes: x.duree } : {}),
        animal_id: x.animalId, animaux_ids: [...new Set(g.map(y => y.animalId))],
        ...(d0.client_profile_id ? { pro_profile_id: d0.client_profile_id } : {}),
      };
      const { error } = await admin.from('agenda_events').insert({
        ...base, pension_entree_ids: g.map(y => y.entreeId), pension_passage: x.type, rappels_auto: true,
      });
      // Colonnes absentes (migration_pension_agenda_client.sql) : sans rappels.
      if (error) await admin.from('agenda_events').insert(base);
    }
  } catch { /* le séjour reste accepté */ }
}

async function pension(pid: string) {
  const { data } = await admin.from('user_profiles').select('id, uid, nom, profile_type, pension_essai_requis, pension_essai_info, tarifs_pension, especes_acceptees').eq('id', pid).maybeSingle();
  const p = data as { id: string; uid: string; nom: string | null; profile_type: string | null; pension_essai_requis?: boolean; pension_essai_info?: string | null; tarifs_pension?: Record<string, unknown> | null; especes_acceptees?: string[] | null } | null;
  return p && p.profile_type === 'pension' ? p : null;
}

/** Horaires d'arrivée / départ de la pension (null = pas d'horaires ; colonne
 *  absente tant que migration_pension_horaires.sql n'est pas passée). */
async function horairesDe(pid: string): Promise<HorairesPension | null> {
  const { data, error } = await admin.from('user_profiles').select('pension_horaires').eq('id', pid).maybeSingle();
  if (error) return null;
  return lireHoraires((data as { pension_horaires?: unknown } | null)?.pension_horaires);
}

/** Arrivées et départs déjà prévus un jour donné (séjours acceptés + demandes
 *  en attente), un client compté une fois par heure. `sauf` : demandes à
 *  ignorer (celles qu'on est en train de décider). */
async function passagesDuJour(proUid: string, proProfileId: string, jour: string, h: HorairesPension, sauf: string[] = []) {
  const arrivees: Passage[] = [], departs: Passage[] = [];
  const { data: en, error } = await admin.from('pension_entrees')
    .select('id, date_entree, date_sortie_prevue, heure_arrivee_prevue, heure_depart_prevue, duree_arrivee_min, duree_depart_min, proprietaire_email, proprietaire_nom, pro_profile_id, arrivee_reelle_le')
    .eq('pro_uid', proUid).eq('statut', 'en_pension').or(`date_entree.eq.${jour},date_sortie_prevue.eq.${jour}`);
  if (error) return { arrivees, departs };
  for (const e of (en ?? []) as Record<string, string | number | null>[]) {
    if (e.pro_profile_id && e.pro_profile_id !== proProfileId) continue;
    const client = String(e.proprietaire_email || e.proprietaire_nom || e.id);
    if (e.date_entree === jour && heureValide(e.heure_arrivee_prevue as string) && !e.arrivee_reelle_le) {
      arrivees.push({ heure: e.heure_arrivee_prevue as string, duree: Number(e.duree_arrivee_min) || h.duree_arrivee_habitue, client });
    }
    if (e.date_sortie_prevue === jour && heureValide(e.heure_depart_prevue as string)) {
      departs.push({ heure: e.heure_depart_prevue as string, duree: Number(e.duree_depart_min) || h.duree_depart, client });
    }
  }
  const { data: dm } = await admin.from('pension_demandes')
    .select('id, client_uid, date_arrivee, date_depart, heure_arrivee, heure_depart, nouveau_pensionnaire')
    .eq('pro_profile_id', proProfileId).eq('statut', 'demande').or(`date_arrivee.eq.${jour},date_depart.eq.${jour}`);
  const groupes = new Map<string, { type: 'arrivee' | 'depart'; heure: string; client: string; nb: number; nouveau: boolean }>();
  for (const d of (dm ?? []) as Record<string, string | boolean | null>[]) {
    if (sauf.includes(String(d.id))) continue;
    for (const [type, date, heure] of [['arrivee', d.date_arrivee, d.heure_arrivee], ['depart', d.date_depart, d.heure_depart]] as const) {
      if (date !== jour || !heureValide(heure as string)) continue;
      const cle = `${type}|${heure}|${d.client_uid}`;
      const g = groupes.get(cle) ?? { type, heure: heure as string, client: `d:${d.client_uid}`, nb: 0, nouveau: false };
      g.nb += 1; g.nouveau = g.nouveau || d.nouveau_pensionnaire === true;
      groupes.set(cle, g);
    }
  }
  for (const g of groupes.values()) {
    (g.type === 'arrivee' ? arrivees : departs).push({ heure: g.heure, duree: dureePassage(h, g.type, g.nb, g.nouveau), client: g.client });
  }
  return { arrivees, departs };
}

/** Heures d'arrivée (jour d'arrivée) et de départ (jour de départ) encore libres. */
async function heuresLibres(proUid: string, proProfileId: string, h: HorairesPension, arrivee: string, depart: string, nb: number, nouveau: boolean, sauf: string[] = []) {
  const dA = dureePassage(h, 'arrivee', nb, nouveau), dD = dureePassage(h, 'depart', nb, false);
  const pA = await passagesDuJour(proUid, proProfileId, arrivee, h, sauf);
  const pD = depart === arrivee ? pA : await passagesDuJour(proUid, proProfileId, depart, h, sauf);
  return {
    arrivee: creneauxLibres(h, 'arrivee', dA, [...pA.arrivees, ...pA.departs]),
    depart: creneauxLibres(h, 'depart', dD, [...pD.arrivees, ...pD.departs]),
    duree_arrivee: dA, duree_depart: dD,
  };
}

/** Arrhes prévues au règlement de la pension (Tarifs), en %, ou null. */
async function arrhesDe(pid: string): Promise<number | null> {
  if (!pid) return null;
  const { data } = await admin.from('user_profiles').select('tarifs_pension').eq('id', pid).maybeSingle();
  const a = Number((data as { tarifs_pension?: { reglement?: { arrhes_pct?: number | null } } } | null)?.tarifs_pension?.reglement?.arrhes_pct);
  return Number.isFinite(a) && a > 0 ? a : null;
}

async function premierSejour(proUid: string, animalId: string) {
  const { count } = await admin.from('pension_entrees').select('id', { count: 'exact', head: true }).eq('pro_uid', proUid).eq('animal_id', animalId);
  return !count;
}

async function estProprio(uid: string, animalId: string) {
  const { data } = await admin.from('animaux_proprietes').select('id').eq('animal_id', animalId).eq('uid_proprio', uid).is('date_fin', null).limit(1);
  if ((data ?? []).length) return true;
  const { data: a } = await admin.from('animaux').select('uid_proprietaire').eq('id', animalId).maybeSingle();
  return (a as { uid_proprietaire?: string | null } | null)?.uid_proprietaire === uid;
}

/** Clé d'espèce commune (animal, hébergement, séjour) ; '' = espèce inconnue
 *  (acceptée partout). */
const cleEsp = cleEspecePension;
/** Un hébergement accepte l'espèce : aucune espèce cochée = toutes ; « NAC »
 *  accepte un lapin, « Équidés » un âne (pensionGroupe). */
const accepte = (especesLogement: string[], k: string) => logementAccepteEspece(especesLogement, k);
// Pluriels irréguliers (« chevaux », pas « chevals »).
const PLURIELS: Record<string, string> = { cheval: 'chevaux', ane: 'ânes', oiseau: 'oiseaux', nac: 'NAC', volaille: 'volailles', lapin: 'lapins', chien: 'chiens', chat: 'chats' };
function libelleEspeces(cles: string[]) {
  return cles.map(k => {
    if (PLURIELS[k]) return PLURIELS[k];
    const l = (PENSION_ESPECES.find(e => e.key === k)?.label ?? k).toLowerCase();
    if (/[sx]$/.test(l)) return l;
    return /(al|au|eau)$/.test(l) ? l.replace(/al$/, 'aux').replace(/(e?au)$/, '$1x') : `${l}s`;
  }).join(' et ');
}

type Complet = { jour: string; occupes: number; restantes: number; especes: string[] };

/** Jours (nuits) du séjour où les hébergements ne peuvent pas accueillir les
 *  nouveaux animaux, espèce par espèce : un animal ne compte que sur les
 *  hébergements qui acceptent son espèce (chatterie, box chiens…), un
 *  hébergement sans espèce cochée accepte tout. Contrôle exact (condition de
 *  Hall) : pour chaque groupe d'espèces, animaux ≤ places des hébergements qui
 *  en acceptent au moins une. Un jour n'est « complet » que si les nouveaux
 *  animaux aggravent un manque (une surréservation déjà acceptée par la
 *  pension ne bloque pas une autre espèce).
 *  `besoin(jour)` = espèces des nouveaux animaux ce jour-là ('' = inconnue).
 *  Sans hébergement configuré (pension familiale), aucune limite connue. */
/** Jours de désinfection d'un logement entre deux séjours (Tarifs). */
async function joursDesinfection(proProfileId: string | null | undefined): Promise<number> {
  if (!proProfileId) return 0;
  const { data } = await admin.from('user_profiles').select('tarifs_pension').eq('id', proProfileId).maybeSingle();
  const n = Number(((data as { tarifs_pension?: { desinfection_jours?: number } } | null)?.tarifs_pension)?.desinfection_jours);
  return Number.isFinite(n) && n > 0 ? Math.min(7, Math.round(n)) : 0;
}
/** Date + n jours (AAAA-MM-JJ). */
const plusJours = (iso: string, n: number) => { const d = new Date(`${iso.slice(0, 10)}T12:00:00`); d.setDate(d.getDate() + n); return d.toISOString().slice(0, 10); };

async function joursComplets(proUid: string, proProfileId: string | null, jours: string[], besoin: (jour: string) => string[]) {
  const desinf = await joursDesinfection(proProfileId);
  const { data: lg } = await admin.from('enclos_chenil').select('capacite, especes').eq('uid_eleveur', proUid);
  const logements = ((lg ?? []) as { capacite: number | null; especes: string[] | null }[])
    .map(l => ({ cap: l.capacite ?? 1, especes: Array.isArray(l.especes) ? l.especes : [] }));
  if (!logements.length || !jours.length) return { capacite: 0, complets: [] as Complet[] };
  const capacite = logements.reduce((t, l) => t + l.cap, 0);
  const tri = [...new Set(jours)].sort();
  const { data: en } = await admin.from('pension_entrees').select('date_entree, date_sortie_prevue, pro_profile_id, espece')
    .eq('pro_uid', proUid).eq('statut', 'en_pension').lte('date_entree', tri[tri.length - 1]);
  const entrees = ((en ?? []) as { date_entree: string; date_sortie_prevue: string | null; pro_profile_id: string | null; espece: string | null }[])
    .filter(e => !proProfileId || !e.pro_profile_id || e.pro_profile_id === proProfileId);
  // Place occupée jusqu'au départ, plus le temps de désinfection réglé par la pension.
  const occupe = (e: { date_entree: string; date_sortie_prevue: string | null }, j: string) =>
    e.date_entree <= j && (!e.date_sortie_prevue || plusJours(e.date_sortie_prevue, desinf) > j || (e.date_sortie_prevue === e.date_entree && j <= plusJours(e.date_entree, desinf)));
  const complets: Complet[] = [];
  for (const j of tri) {
    const avant = new Map<string, number>();
    for (const e of entrees) if (occupe(e, j)) { const k = cleEsp(e.espece); avant.set(k, (avant.get(k) ?? 0) + 1); }
    const nouveaux = new Map<string, number>();
    for (const k of besoin(j)) nouveaux.set(k, (nouveaux.get(k) ?? 0) + 1);
    if (!nouveaux.size) continue;
    const cles = [...new Set([...avant.keys(), ...nouveaux.keys()])].slice(0, 12);
    let pire: Complet | null = null;
    // Groupes d'espèces contenant au moins un nouvel animal, du plus petit au plus grand.
    const groupes: string[][] = [];
    for (let m = 1; m < (1 << cles.length); m++) {
      const g = cles.filter((_, i) => m & (1 << i));
      if (g.some(k => nouveaux.has(k))) groupes.push(g);
    }
    groupes.sort((x, y) => x.length - y.length);
    for (const g of groupes) {
      const cap = logements.filter(l => g.some(k => accepte(l.especes, k))).reduce((t, l) => t + l.cap, 0);
      const sans = g.reduce((t, k) => t + (avant.get(k) ?? 0), 0);
      const avec = sans + g.reduce((t, k) => t + (nouveaux.get(k) ?? 0), 0);
      if (Math.max(0, avec - cap) > Math.max(0, sans - cap)) {
        // Groupe couvrant tous les hébergements : manque global (pas lié à l'espèce).
        const global = cap === capacite;
        pire = { jour: j, occupes: sans, restantes: Math.max(0, cap - sans), especes: global ? [] : g.filter(k => k) };
        break;
      }
    }
    if (pire) complets.push(pire);
  }
  return { capacite, complets };
}

/** Message « complet » lisible (client comme pension). */
function texteComplet(capacite: number, complets: Complet[], nb: number) {
  const jours = complets.slice(0, 5).map(c => fr(c.jour)).join(', ') + (complets.length > 5 ? '…' : '');
  const le = complets.length > 1 ? 'les' : 'le';
  const reste = Math.min(...complets.map(c => c.restantes));
  const especes = complets.find(c => c.especes.length)?.especes ?? [];
  if (especes.length) {
    return `Plus assez de places pour les ${libelleEspeces(especes)} ${le} ${jours} : ${reste > 0 ? `${reste} place${reste > 1 ? 's' : ''} libre${reste > 1 ? 's' : ''} pour eux` : 'aucune place libre pour eux'}.`;
  }
  if (nb > 1 && reste > 0) {
    return `Plus assez de places pour ${nb} animaux ${le} ${jours} : ${reste} place${reste > 1 ? 's' : ''} libre${reste > 1 ? 's' : ''} (${capacite} au total).`;
  }
  return `Complet ${le} ${jours} (${capacite} place${capacite > 1 ? 's' : ''}).`;
}

/** Nuits du séjour (le jour du départ n'est pas compté ; séjour d'un jour = ce jour). */
function nuitsDuSejour(arrivee: string, depart: string) {
  const out: string[] = [];
  const d = new Date(`${arrivee}T12:00:00Z`);
  const fin = new Date(`${depart}T12:00:00Z`);
  while (d < fin && out.length < 400) { out.push(d.toISOString().slice(0, 10)); d.setUTCDate(d.getUTCDate() + 1); }
  return out.length ? out : [arrivee];
}

/** Chevauchement : un animal a déjà, dans cette pension, une demande en
 *  attente, un séjour accepté ou un séjour en cours sur ces dates (le jour du
 *  départ de l'un peut être l'arrivée de l'autre). `sauf` : demandes ignorées
 *  (celle qu'on remplace, celle qu'on prolonge). Essais exclus. */
async function chevauchements(proUid: string, proProfileId: string | null, animalIds: string[], arrivee: string, depart: string, sauf: string[] = []) {
  if (!animalIds.length) return [] as { animalId: string; nom: string; du: string; au: string }[];
  let qd = admin.from('pension_demandes').select('id, animal_id, animal_nom, date_arrivee, date_depart, entree_id, statut')
    .in('animal_id', animalIds).in('statut', ['demande', 'acceptee']).lt('date_arrivee', depart).gt('date_depart', arrivee);
  qd = proProfileId ? qd.eq('pro_profile_id', proProfileId) : qd.eq('pro_uid', proUid);
  const { data: ds } = await qd;
  const demandes = ((ds ?? []) as Record<string, string | null>[]).filter(d => !sauf.includes(String(d.id)));
  // Entrées liées aux demandes ignorées (séjour qu'on prolonge) : ignorées aussi.
  const { data: ign } = sauf.length ? await admin.from('pension_demandes').select('entree_id').in('id', sauf) : { data: [] };
  const entreesIgnorees = new Set(((ign ?? []) as { entree_id: string | null }[]).map(x => String(x.entree_id ?? '')).filter(Boolean));
  const { data: es } = await admin.from('pension_entrees').select('id, animal_id, animal_nom, date_entree, date_sortie_prevue, essai')
    .eq('pro_uid', proUid).eq('statut', 'en_pension').in('animal_id', animalIds).lt('date_entree', depart);
  const entrees = ((es ?? []) as Record<string, unknown>[]).filter(e => e.essai !== true && !entreesIgnorees.has(String(e.id))
    && (!e.date_sortie_prevue || String(e.date_sortie_prevue) > arrivee));
  const out = new Map<string, { animalId: string; nom: string; du: string; au: string }>();
  for (const d of demandes) out.set(`${d.animal_id}|${d.date_arrivee}`, { animalId: String(d.animal_id), nom: d.animal_nom ?? 'Animal', du: String(d.date_arrivee), au: String(d.date_depart) });
  for (const e of entrees) out.set(`${e.animal_id}|${e.date_entree}`, { animalId: String(e.animal_id), nom: String(e.animal_nom ?? 'Animal'), du: String(e.date_entree), au: String(e.date_sortie_prevue ?? '') });
  return [...out.values()];
}

/** « Venicia et Wolfy ont déjà un séjour du 7 décembre au 24 décembre. » */
function texteChevauchement(c: { nom: string; du: string; au: string }[]) {
  const noms = [...new Set(c.map(x => x.nom))];
  const p = c[0];
  return `${liste(noms)} ${noms.length > 1 ? 'ont' : 'a'} déjà un séjour du ${fr(p.du)}${p.au ? ` au ${fr(p.au)}` : ''} dans cette pension.`;
}

async function estGestionnaire(proUid: string, uid: string) {
  if (proUid === uid) return true;
  const { data } = await admin.from('elevage_cogerants').select('id').eq('uid_gerant', proUid).eq('uid_cogerant', uid).eq('statut', 'actif').is('date_fin', null).limit(1);
  return (data ?? []).length > 0;
}

export async function GET(req: NextRequest) {
  const sp = req.nextUrl.searchParams;
  const animalId = sp.get('animalId');
  const animalIds = [...new Set((sp.get('animalIds') ?? '').split(',').map(s => s.trim()).filter(Boolean))].slice(0, 20);
  // Visiteur sans compte : infos publiques seulement (espèces acceptées,
  // essai, tarifs publics, places libres pour `especes`). Les animaux d'un
  // compte exigent la connexion.
  if (animalId || animalIds.length) {
    const auth = await requireUser(req);
    if (auth instanceof NextResponse) return auth;
  }
  const p = await pension(sp.get('pensionProfileId') ?? '');
  if (!p) return NextResponse.json({ error: 'Pension introuvable' }, { status: 404 });
  const tarifs = p.tarifs_pension && (p.tarifs_pension as { afficher_public?: boolean }).afficher_public ? p.tarifs_pension : null;
  const premiers: Record<string, boolean> = {};
  for (const id of animalIds) premiers[id] = await premierSejour(p.uid, id);
  // Places libres pour le nombre d'animaux choisis, aux dates demandées.
  const arrivee = sp.get('arrivee') ?? '', depart = sp.get('depart') ?? '';
  let dispo: { capacite: number; complets: { jour: string; restantes: number }[]; message: string | null } | null = null;
  if (JOUR.test(arrivee) && JOUR.test(depart) && depart >= arrivee) {
    const nb = Math.max(1, Math.min(20, Number(sp.get('nb')) || 1));
    // Espèces des animaux choisis (places comptées par espèce).
    let especes: string[] = Array(nb).fill('');
    const especesParam = (sp.get('especes') ?? '').split(',').map(x => x.trim()).filter(Boolean).slice(0, 20);
    if (especesParam.length) especes = especesParam.map(cleEsp);
    if (animalIds.length) {
      const { data: an } = await admin.from('animaux').select('id, espece').in('id', animalIds);
      especes = ((an ?? []) as { espece: string | null }[]).map(a => cleEsp(a.espece));
    }
    const { capacite, complets } = await joursComplets(p.uid, p.id, nuitsDuSejour(arrivee, depart), () => especes);
    dispo = { capacite, complets: complets.map(c => ({ jour: c.jour, restantes: c.restantes })), message: complets.length ? texteComplet(capacite, complets, nb) : null };
  }
  // Horaires de la pension : heures d'arrivée / de départ encore libres pour
  // ce nombre d'animaux (premier séjour : arrivée plus longue).
  const horaires = await horairesDe(p.id);
  let creneaux: Awaited<ReturnType<typeof heuresLibres>> | null = null;
  if (horaires && JOUR.test(arrivee) && JOUR.test(depart) && depart >= arrivee) {
    const nb = Math.max(1, Math.min(20, Number(sp.get('nb')) || 1));
    creneaux = await heuresLibres(p.uid, p.id, horaires, arrivee, depart, nb, sp.get('nouveau') === '1');
  }
  // Essai : heures d'arrivée libres le jour de l'essai (durée d'un premier séjour).
  let creneauxEssai: string[] | null = null;
  const jourEssai = sp.get('essai') ?? '';
  if (horaires && horaires.arrivees.length && JOUR.test(jourEssai)) {
    const nb = Math.max(1, Math.min(20, Number(sp.get('nbEssai')) || 1));
    const pE = await passagesDuJour(p.uid, p.id, jourEssai, horaires);
    creneauxEssai = creneauxLibres(horaires, 'arrivee', dureePassage(horaires, 'arrivee', nb, true), [...pE.arrivees, ...pE.departs]);
  }
  return NextResponse.json({
    // Espèces acceptées (vide = toutes) : le client ne voit que ses animaux concernés.
    pension: { nom: p.nom ?? 'Pension', essai_requis: !!p.pension_essai_requis, essai_info: p.pension_essai_info ?? null, tarifs,
      especes: Array.isArray(p.especes_acceptees) ? p.especes_acceptees : [] },
    premier_sejour: animalId ? await premierSejour(p.uid, animalId) : null,
    premiers, dispo, horaires: !!horaires, creneaux, creneaux_essai: creneauxEssai,
  }, { headers: { 'Cache-Control': 'private, no-store' } });
}

type Demande = Record<string, string | null>;

export async function POST(req: NextRequest) {
  const auth = await requireUser(req);
  if (auth instanceof NextResponse) return auth;
  const b = await req.json().catch(() => ({})) as {
    action?: string; pensionProfileId?: string; animalId?: string; animalIds?: string[]; dateArrivee?: string; dateDepart?: string; essaiDate?: string | null;
    dejaVenu?: boolean | null; dejaVenus?: Record<string, boolean> | null; hebergement?: string | null;
    /** Équidés : hébergement souhaité par animal ('box' | 'pre'). */ hebergements?: Record<string, string> | null;
    message?: string; profileId?: string | null; demandeId?: string; demandeIds?: string[]; accepter?: boolean; motif?: string; forcer?: boolean;
    /** Acceptation : logement attribué à chaque demande ({ demandeId: logementId }). */ logements?: Record<string, string> | null;
    /** Demande : heures choisies par le client ('HH:MM'). */ heureArrivee?: string | null; heureDepart?: string | null; heureEssai?: string | null;
    /** Essai : résultat donné par la pension. */ concluant?: boolean;
    /** Nouvelle demande qui remplace des demandes en attente du client (« Modifier les dates »). */ remplaceIds?: string[] | null;
    /** Acceptation : heures et durées prévues, ajustées par la pension. */
    heures?: { arrivee?: string | null; depart?: string | null; dureeArrivee?: number | null; dureeDepart?: number | null } | null;
  };
  const maintenant = new Date().toISOString();

  // ── Décision de la pension (une demande ou un groupe : mêmes dates, même client) ──
  if (b.action === 'decider') {
    const ids = [...new Set([...(Array.isArray(b.demandeIds) ? b.demandeIds : []), ...(b.demandeId ? [b.demandeId] : [])].map(String))].slice(0, 20);
    if (!ids.length) return NextResponse.json({ error: 'Demande introuvable' }, { status: 404 });
    const { data } = await admin.from('pension_demandes').select('*').in('id', ids);
    const toutes = (data ?? []) as Demande[];
    if (!toutes.length) return NextResponse.json({ error: 'Demande introuvable' }, { status: 404 });
    const d0 = toutes[0];
    // Un seul client, une seule pension par décision groupée.
    if (toutes.some(d => d.pro_uid !== d0.pro_uid || d.client_uid !== d0.client_uid)) {
      return NextResponse.json({ error: 'Demandes de clients différents' }, { status: 400 });
    }
    if (!(await estGestionnaire(d0.pro_uid as string, auth.uid))) return NextResponse.json({ error: 'Réservé à la pension' }, { status: 403 });
    const ouvertes = toutes.filter(d => d.statut === 'demande');
    if (!ouvertes.length) return NextResponse.json({ error: 'Demande déjà traitée' }, { status: 409 });
    const noms = ouvertes.map(d => d.animal_nom ?? 'Animal');
    const notifClient = async (type: string, title: string, body: string) => admin.from('notifications').insert({
      uid: d0.client_uid, type, title, body, ...(d0.client_profile_id ? { profile_id: d0.client_profile_id } : {}),
      data: { demande_id: ouvertes[0].id, demande_ids: ouvertes.map(d => d.id), animalId: ouvertes[0].animal_id }, read: false,
    });
    const periode = (d: Demande) => `${fr(d.date_arrivee as string)} → ${fr(d.date_depart as string)}`;
    if (!b.accepter) {
      const motif = (b.motif ?? '').trim().slice(0, 500) || null;
      await admin.from('pension_demandes').update({ statut: 'refusee', motif_refus: motif, decide_le: maintenant })
        .in('id', ouvertes.map(d => d.id as string)).eq('statut', 'demande');
      await notifClient('pension_sejour_refuse', 'Séjour non accepté',
        `Votre demande de séjour pour ${liste(noms) || 'votre animal'} (${periode(ouvertes[0])}) n'a pas pu être acceptée.${motif ? ` ${motif}` : ''}`);
      return NextResponse.json({ ok: true });
    }
    // Prolongation acceptée : le séjour existant est repoussé (pas de second séjour).
    if (ouvertes.every(d => d.type_demande === 'prolongation')) {
      if (!b.forcer) {
        const parJour = new Map<string, string[]>();
        for (const d of ouvertes) for (const j of nuitsDuSejour(d.date_arrivee as string, d.date_depart as string)) parJour.set(j, [...(parJour.get(j) ?? []), cleEsp(d.espece)]);
        const { capacite, complets } = await joursComplets(d0.pro_uid as string, d0.pro_profile_id, [...parJour.keys()], j => parJour.get(j) ?? []);
        if (complets.length) return NextResponse.json({ error: texteComplet(capacite, complets, ouvertes.length), complet: true, capacite, jours: complets }, { status: 409 });
      }
      const { data: verrouP } = await admin.from('pension_demandes').update({ statut: 'acceptee', decide_le: maintenant })
        .in('id', ouvertes.map(d => d.id as string)).eq('statut', 'demande').select('id');
      const okIds = new Set(((verrouP ?? []) as { id: string }[]).map(v => String(v.id)));
      for (const d of ouvertes.filter(x => okIds.has(String(x.id)))) {
        const { data: par } = await admin.from('pension_demandes').select('id, entree_id').eq('id', d.prolonge_demande_id as string).maybeSingle();
        const parent = par as { id: string; entree_id: string | null } | null;
        if (!parent) continue;
        const hD = heureValide(b.heures?.depart) ? b.heures!.depart! : heureValide(d.heure_depart) ? d.heure_depart : null;
        await admin.from('pension_demandes').update({ date_depart: d.date_depart, ...(hD ? { heure_depart: hD } : {}) }).eq('id', parent.id);
        if (parent.entree_id) {
          let { error: eMaj } = await admin.from('pension_entrees').update({ date_sortie_prevue: d.date_depart, ...(hD ? { heure_depart_prevue: hD } : {}) }).eq('id', parent.entree_id);
          if (eMaj && hD) ({ error: eMaj } = await admin.from('pension_entrees').update({ date_sortie_prevue: d.date_depart }).eq('id', parent.entree_id));
        }
      }
      await notifClient('pension_sejour_accepte', 'Prolongation acceptée',
        `Le séjour de ${liste(noms)} est prolongé jusqu'au ${fr(ouvertes[0].date_depart as string)}.`);
      return NextResponse.json({ ok: true, acceptees: okIds.size, prolongation: true });
    }
    // Chevauchement avec un autre séjour du même animal : jamais deux séjours en même temps.
    for (const d of ouvertes) {
      const ch = await chevauchements(d0.pro_uid as string, d0.pro_profile_id, [String(d.animal_id)], d.date_arrivee as string, d.date_depart as string, ouvertes.map(x => String(x.id)));
      if (ch.length) {
        return NextResponse.json({ error: `${texteChevauchement(ch)} Refusez cette demande : le client peut prolonger ou modifier son séjour.`, chevauchement: true }, { status: 409 });
      }
    }
    // Places libres pour tous les animaux du groupe : la pension peut accepter
    // quand même (surbooking assumé).
    if (!b.forcer) {
      // Espèces des animaux du groupe présents chaque jour (séjour + essai).
      const parJour = new Map<string, string[]>();
      for (const d of ouvertes) {
        for (const j of new Set([...nuitsDuSejour(d.date_arrivee as string, d.date_depart as string), ...(d.essai_date ? [d.essai_date] : [])])) {
          parJour.set(j, [...(parJour.get(j) ?? []), cleEsp(d.espece)]);
        }
      }
      const { capacite, complets } = await joursComplets(d0.pro_uid as string, d0.pro_profile_id, [...parJour.keys()], j => parJour.get(j) ?? []);
      if (complets.length) {
        return NextResponse.json({ error: texteComplet(capacite, complets, ouvertes.length), complet: true, capacite, jours: complets }, { status: 409 });
      }
    }
    // Logements attribués : à la pension, acceptant l'espèce de l'animal, et
    // (sans `forcer`) avec de la place sur toute la période.
    const choixLogement = new Map<string, string>();
    for (const d of ouvertes) { const l = b.logements?.[d.id as string]; if (l) choixLogement.set(d.id as string, String(l)); }
    if (choixLogement.size) {
      const { data: lgs } = await admin.from('enclos_chenil').select('id, nom, capacite, especes').eq('uid_eleveur', d0.pro_uid as string).in('id', [...new Set(choixLogement.values())]);
      const parId = new Map(((lgs ?? []) as { id: string; nom: string; capacite: number | null; especes: string[] | null }[]).map(l => [String(l.id), l]));
      for (const d of ouvertes) {
        const lid = choixLogement.get(d.id as string);
        if (!lid) continue;
        const l = parId.get(lid);
        if (!l) return NextResponse.json({ error: 'Logement introuvable.' }, { status: 400 });
        if (!logementAccepteEspece(l.especes, d.espece)) {
          return NextResponse.json({ error: `${l.nom} n'accueille pas l'espèce de ${d.animal_nom ?? 'cet animal'}.` }, { status: 400 });
        }
      }
      if (!b.forcer) {
        const tousJours = [...new Set(ouvertes.flatMap(d => nuitsDuSejour(d.date_arrivee as string, d.date_depart as string)))].sort();
        const { data: occ } = await admin.from('pension_entrees').select('date_entree, date_sortie_prevue, logement_id')
          .eq('pro_uid', d0.pro_uid as string).eq('statut', 'en_pension').in('logement_id', [...parId.keys()]).lte('date_entree', tousJours[tousJours.length - 1]);
        const occupations = (occ ?? []) as { date_entree: string; date_sortie_prevue: string | null; logement_id: string }[];
        const desinf = await joursDesinfection(d0.pro_profile_id as string | null);
        const occupeJour = (e: { date_entree: string; date_sortie_prevue: string | null }, j: string) =>
          e.date_entree <= j && (!e.date_sortie_prevue || plusJours(e.date_sortie_prevue, desinf) > j || (e.date_sortie_prevue === e.date_entree && j <= plusJours(e.date_entree, desinf)));
        for (const [lid, l] of parId) {
          const demandesIci = ouvertes.filter(d => choixLogement.get(d.id as string) === lid);
          for (const j of tousJours) {
            const ici = demandesIci.filter(d => nuitsDuSejour(d.date_arrivee as string, d.date_depart as string).includes(j)).length;
            if (!ici) continue;
            const deja = occupations.filter(o => String(o.logement_id) === lid && occupeJour(o, j)).length;
            if (deja + ici > (l.capacite ?? 1)) {
              return NextResponse.json({ error: `${l.nom} est complet le ${fr(j)} (${l.capacite ?? 1} place${(l.capacite ?? 1) > 1 ? 's' : ''}).`, complet: true }, { status: 409 });
            }
          }
        }
      }
    }
    // Verrou : un seul « Accepter » passe (double clic, deux appareils).
    const { data: verrou } = await admin.from('pension_demandes').update({ statut: 'acceptee', decide_le: maintenant })
      .in('id', ouvertes.map(d => d.id as string)).eq('statut', 'demande').select('id');
    const verrouillees = new Set(((verrou ?? []) as { id: string }[]).map(v => String(v.id)));
    const aTraiter = ouvertes.filter(d => verrouillees.has(String(d.id)));
    if (!aTraiter.length) return NextResponse.json({ error: 'Demande déjà traitée' }, { status: 409 });
    const { data: cp } = d0.client_profile_id
      ? await admin.from('user_profiles').select('firstname, lastname, nom, phone_number, email_contact, rue, code_postal, ville').eq('id', d0.client_profile_id).maybeSingle()
      : { data: null };
    const c = cp as Record<string, string | null> | null;
    const acceptes: Demande[] = [];
    const horairesDecision = await horairesDe(d0.pro_profile_id ?? '');
    let erreur: string | null = null;
    // Arrivées / départs / essais acceptés → rendez-vous dans l'agenda du client.
    const passages: PassageClient[] = [];
    for (const d of aTraiter) {
      // Séjour (et essai) dans le registre, avec la fiche et les coordonnées du client.
      const { data: an } = await admin.from('animaux').select('nom, espece, race, identification, photo_url').eq('id', d.animal_id as string).maybeSingle();
      const a = an as { nom?: string | null; espece?: string | null; race?: string | null; identification?: string | null; photo_url?: string | null } | null;
      const logementId = choixLogement.get(d.id as string) ?? null;
      const base = {
        pro_uid: d.pro_uid, pro_profile_id: d.pro_profile_id, animal_id: d.animal_id,
        animal_nom: a?.nom ?? d.animal_nom ?? 'Animal', espece: a?.espece ?? d.espece, race: a?.race ?? null, puce: a?.identification ?? null,
        photo_url: a?.photo_url ?? null,
        proprietaire_nom: (`${c?.firstname ?? ''} ${c?.lastname ?? ''}`.trim() || c?.nom) ?? null,
        proprietaire_contact: c?.phone_number ?? null, proprietaire_email: c?.email_contact ?? null,
        proprietaire_adresse: [c?.rue, c?.code_postal, c?.ville].filter(Boolean).join(' ') || null,
        statut: 'en_pension',
        ...(logementId ? { logement_id: logementId } : {}),
      };
      // Heures prévues : celles ajustées par la pension, sinon celles du client.
      const hA = heureValide(b.heures?.arrivee) ? b.heures!.arrivee! : heureValide(d.heure_arrivee) ? d.heure_arrivee : null;
      const hD = heureValide(b.heures?.depart) ? b.heures!.depart! : heureValide(d.heure_depart) ? d.heure_depart : null;
      const planning = {
        ...(hA ? { heure_arrivee_prevue: hA, duree_arrivee_min: Number(b.heures?.dureeArrivee) || (horairesDecision ? dureePassage(horairesDecision, 'arrivee', aTraiter.length, aTraiter.some(x => String(x.nouveau_pensionnaire) === 'true')) : null) } : {}),
        ...(hD ? { heure_depart_prevue: hD, duree_depart_min: Number(b.heures?.dureeDepart) || (horairesDecision ? dureePassage(horairesDecision, 'depart', aTraiter.length, false) : null) } : {}),
      };
      const ligne = {
        ...base, date_entree: d.date_arrivee, date_sortie_prevue: d.date_depart,
        // Consignes du client (traitement, habitudes…) → consignes du séjour.
        ...(d.message ? { consignes_sejour: d.message } : {}),
        notes: [d.hebergement ? `Hébergement souhaité : ${d.hebergement === 'pre' ? 'pré' : 'box'}` : '', d.message ? `Message du client : ${d.message}` : ''].filter(Boolean).join('\n') || null,
      };
      let { data: ent, error } = await admin.from('pension_entrees').insert({ ...ligne, ...planning }).select('id').single();
      // Colonnes du planning absentes (migration_pension_horaires.sql) : séjour sans heures.
      if (error && Object.keys(planning).length) ({ data: ent, error } = await admin.from('pension_entrees').insert(ligne).select('id').single());
      if (error) {
        await admin.from('pension_demandes').update({ statut: 'demande', decide_le: null }).eq('id', d.id as string);
        erreur = error.message;
        continue;
      }
      let essaiId: string | null = null;
      if (d.essai_date) {
        const ligneEssai = { ...base, date_entree: d.essai_date, date_sortie_prevue: d.essai_date, notes: 'Essai avant le premier séjour', essai: true };
        // Heure de l'essai choisie par le client → arrivée prévue de l'essai.
        const planEssai = heureValide(d.heure_essai) ? { heure_arrivee_prevue: d.heure_essai,
          ...(horairesDecision ? { duree_arrivee_min: dureePassage(horairesDecision, 'arrivee', 1, true) } : {}) } : {};
        let { data: es, error: errEs } = await admin.from('pension_entrees').insert({ ...ligneEssai, ...planEssai }).select('id').single();
        if (errEs && Object.keys(planEssai).length) ({ data: es, error: errEs } = await admin.from('pension_entrees').insert(ligneEssai).select('id').single());
        essaiId = (es as { id?: string } | null)?.id ?? null;
      }
      await admin.from('pension_demandes').update({ entree_id: (ent as { id: string }).id, essai_entree_id: essaiId }).eq('id', d.id as string);
      acceptes.push(d);
      const nomA = a?.nom ?? d.animal_nom ?? 'Animal';
      const animalId = String(d.animal_id);
      const entreeId = String((ent as { id: string }).id);
      if (hA) passages.push({ type: 'arrivee', jour: d.date_arrivee as string, heure: hA, duree: Number(planning.duree_arrivee_min) || null, entreeId, animalId, nom: nomA });
      if (hD && d.date_depart) passages.push({ type: 'depart', jour: d.date_depart as string, heure: hD, duree: Number(planning.duree_depart_min) || null, entreeId, animalId, nom: nomA });
      if (essaiId && d.essai_date && heureValide(d.heure_essai)) passages.push({ type: 'essai', jour: d.essai_date as string, heure: d.heure_essai as string, duree: null, entreeId: essaiId, animalId, nom: nomA });
    }
    if (!acceptes.length) return NextResponse.json({ error: erreur ?? 'Acceptation impossible' }, { status: 500 });
    await poserAgendaClient(d0, passages);
    const n = acceptes.map(d => d.animal_nom ?? 'Votre animal');
    const essais = [...new Set(acceptes.map(d => d.essai_date).filter(Boolean) as string[])];
    // Arrhes prévues au règlement : sans essai, le séjour est confirmé à leur
    // réception ; avec essai, après l'essai (les arrhes sont demandées ensuite).
    const arrhesPct = await arrhesDe(d0.pro_profile_id ?? '');
    const suite = essais.length
      ? ` Essai le ${essais.map(fr).join(', ')} : le séjour sera confirmé après l'essai.`
      : arrhesPct ? ` Le séjour sera confirmé à réception des arrhes (${arrhesPct} %), la facture vous est envoyée.` : '';
    await notifClient('pension_sejour_accepte', essais.length || arrhesPct ? 'Séjour accepté' : 'Séjour confirmé',
      `${liste(n)} ${n.length > 1 ? 'sont attendus' : 'est attendu'} du ${fr(acceptes[0].date_arrivee as string)} au ${fr(acceptes[0].date_depart as string)}.${suite}`);
    return NextResponse.json({ ok: true, acceptees: acceptes.length, ...(erreur ? { erreur } : {}) });
  }

  // ── Essai validé par la pension (concluant / non concluant) ──
  // Non concluant : le séjour réservé est annulé (place libérée), demande
  // « annulee », client prévenu. Concluant : client prévenu, séjour maintenu.
  if (b.action === 'essai') {
    const ids = [...new Set([...(Array.isArray(b.demandeIds) ? b.demandeIds : []), ...(b.demandeId ? [b.demandeId] : [])].map(String))].slice(0, 20);
    const { data } = await admin.from('pension_demandes').select('*').in('id', ids);
    const ds = (data ?? []) as Demande[];
    if (!ds.length) return NextResponse.json({ error: 'Demande introuvable' }, { status: 404 });
    const d0 = ds[0];
    if (!(await estGestionnaire(d0.pro_uid as string, auth.uid))) return NextResponse.json({ error: 'Réservé à la pension' }, { status: 403 });
    const concluant = b.concluant === true;
    const motif = (b.motif ?? '').trim().slice(0, 500) || null;
    const { error: errR } = await admin.from('pension_demandes').update({ essai_resultat: concluant ? 'concluant' : 'non_concluant', essai_valide_le: maintenant })
      .in('id', ds.map(d => d.id as string));
    if (errR) return NextResponse.json({ error: "Résultat de l'essai non enregistré (migration_pension_essai_resultat.sql à passer)." }, { status: 500 });
    const noms = liste(ds.map(d => d.animal_nom ?? 'Animal'));
    const arrhesEssai = concluant ? await arrhesDe(d0.pro_profile_id ?? '') : null;
    if (!concluant) {
      const sejours = ds.map(d => d.entree_id).filter(Boolean) as string[];
      if (sejours.length) {
        await admin.from('pension_entrees').update({ statut: 'annule' }).in('id', sejours).is('arrivee_reelle_le', null);
        // Protocoles du séjour : tâches non faites retirées.
        await admin.from('plan_taches').delete().in('pension_entree_id', sejours).neq('statut', 'fait');
      }
      await admin.from('pension_demandes').update({ statut: 'annulee', motif_refus: motif ?? 'Essai non concluant', decide_le: maintenant }).in('id', ds.map(d => d.id as string));
    }
    await admin.from('notifications').insert({
      uid: d0.client_uid, ...(d0.client_profile_id ? { profile_id: d0.client_profile_id } : {}),
      type: concluant ? 'pension_sejour_accepte' : 'pension_sejour_refuse',
      title: concluant ? 'Essai concluant' : "Séjour annulé après l'essai",
      body: concluant
        ? `L'essai de ${noms} s'est bien passé : le séjour du ${fr(d0.date_arrivee as string)} au ${fr(d0.date_depart as string)} ${arrhesEssai ? `sera confirmé à réception des arrhes (${arrhesEssai} %), la facture vous est envoyée.` : 'est confirmé.'}`
        : `Après l'essai, la pension ne peut pas accueillir ${noms} pour le séjour du ${fr(d0.date_arrivee as string)} au ${fr(d0.date_depart as string)}.${motif ? ` ${motif}` : ''}`,
      data: { demande_id: d0.id, demande_ids: ds.map(d => d.id) }, read: false,
    });
    return NextResponse.json({ ok: true });
  }

  // ── Modifier les dates d'une demande encore en attente (client) : mêmes
  //    animaux, mêmes heures ; contrôles : chevauchement, places, essai. ──
  if (b.action === 'modifier') {
    const ids = [...new Set([...(Array.isArray(b.demandeIds) ? b.demandeIds : []), ...(b.demandeId ? [b.demandeId] : [])].map(String))].slice(0, 20);
    const { data } = ids.length ? await admin.from('pension_demandes').select('*').in('id', ids) : { data: [] };
    const ds = ((data ?? []) as Demande[]).filter(d => d.client_uid === auth.uid && d.statut === 'demande' && d.type_demande !== 'prolongation');
    if (!ds.length) return NextResponse.json({ error: 'Demande déjà traitée : contactez la pension.' }, { status: 409 });
    const arr = b.dateArrivee ?? '', dep = b.dateDepart ?? '';
    if (!JOUR.test(arr) || !JOUR.test(dep) || dep < arr || arr < maintenant.slice(0, 10)) {
      return NextResponse.json({ error: 'Dates de séjour invalides.' }, { status: 400 });
    }
    if (ds.some(d => d.essai_date && String(d.essai_date) >= arr)) {
      return NextResponse.json({ error: 'L\'essai doit avoir lieu avant l\'arrivée : annulez cette demande et refaites-la avec une nouvelle date d\'essai.' }, { status: 400 });
    }
    const d0 = ds[0];
    const ch = await chevauchements(String(d0.pro_uid), d0.pro_profile_id, ds.map(d => String(d.animal_id)), arr, dep, ds.map(d => String(d.id)));
    if (ch.length) return NextResponse.json({ error: texteChevauchement(ch), chevauchement: true }, { status: 409 });
    const { capacite, complets } = await joursComplets(String(d0.pro_uid), d0.pro_profile_id, nuitsDuSejour(arr, dep), () => ds.map(d => cleEsp(d.espece)));
    if (complets.length) return NextResponse.json({ error: `${texteComplet(capacite, complets, ds.length)} Choisissez d'autres dates.`, complet: true }, { status: 409 });
    await admin.from('pension_demandes').update({ date_arrivee: arr, date_depart: dep }).in('id', ds.map(d => d.id as string)).eq('statut', 'demande');
    await admin.from('notifications').insert({
      uid: d0.pro_uid, ...(d0.pro_profile_id ? { profile_id: d0.pro_profile_id } : {}), type: 'pension_demande_sejour',
      title: 'Demande de séjour modifiée',
      body: `${liste(ds.map(d => d.animal_nom ?? 'Animal'))} : nouvelles dates du ${fr(arr)} au ${fr(dep)} (au lieu du ${fr(String(d0.date_arrivee))} au ${fr(String(d0.date_depart))}).`,
      data: { demande_ids: ds.map(d => d.id) }, read: false,
    });
    return NextResponse.json({ ok: true });
  }

  // ── Prolongation d'un séjour accepté (client) : une demande de type
  //    'prolongation' par animal, du départ prévu à la nouvelle date. ──
  if (b.action === 'prolonger') {
    const ids = [...new Set([...(Array.isArray(b.demandeIds) ? b.demandeIds : []), ...(b.demandeId ? [b.demandeId] : [])].map(String))].slice(0, 20);
    const { data } = ids.length ? await admin.from('pension_demandes').select('*').in('id', ids) : { data: [] };
    const parents = ((data ?? []) as Demande[]).filter(d => d.client_uid === auth.uid && d.statut === 'acceptee' && d.type_demande !== 'prolongation');
    if (!parents.length) return NextResponse.json({ error: 'Séjour introuvable.' }, { status: 404 });
    const nouveau = b.dateDepart ?? '';
    if (!JOUR.test(nouveau) || parents.some(d => nouveau <= String(d.date_depart))) {
      return NextResponse.json({ error: 'Choisissez une nouvelle date de départ après le départ prévu.' }, { status: 400 });
    }
    const p0 = parents[0];
    // Déjà une prolongation en attente : pas de seconde.
    const { data: enCours } = await admin.from('pension_demandes').select('id').in('prolonge_demande_id', parents.map(d => d.id as string)).eq('statut', 'demande').limit(1);
    if ((enCours ?? []).length) return NextResponse.json({ error: 'Une prolongation est déjà en attente de réponse de la pension.' }, { status: 409 });
    // Les jours ajoutés ne doivent pas chevaucher un autre séjour.
    for (const d of parents) {
      const ch = await chevauchements(String(d.pro_uid), d.pro_profile_id, [String(d.animal_id)], String(d.date_depart), nouveau, [String(d.id)]);
      if (ch.length) return NextResponse.json({ error: `${texteChevauchement(ch)}` }, { status: 409 });
    }
    const lignes = parents.map(d => ({
      pro_uid: d.pro_uid, pro_profile_id: d.pro_profile_id, client_uid: d.client_uid, client_profile_id: d.client_profile_id,
      animal_id: d.animal_id, animal_nom: d.animal_nom, espece: d.espece, date_arrivee: d.date_depart, date_depart: nouveau,
      nouveau_pensionnaire: false, hebergement: d.hebergement, message: (b.message ?? '').trim().slice(0, 1000) || null,
      type_demande: 'prolongation', prolonge_demande_id: d.id,
      ...(heureValide(b.heureDepart) ? { heure_depart: b.heureDepart } : {}),
    }));
    const { error } = await admin.from('pension_demandes').insert(lignes);
    if (error) {
      return NextResponse.json({ error: /type_demande|prolonge_demande_id/.test(error.message) ? 'Prolongation pas encore disponible (migration_pension_prolongation.sql à passer).' : error.message }, { status: 500 });
    }
    await admin.from('notifications').insert({
      uid: p0.pro_uid, ...(p0.pro_profile_id ? { profile_id: p0.pro_profile_id } : {}), type: 'pension_demande_sejour',
      title: 'Demande de prolongation',
      body: `${liste(parents.map(d => d.animal_nom ?? 'Animal'))} : prolongation du séjour jusqu'au ${fr(nouveau)} (départ prévu le ${fr(String(p0.date_depart))}).`,
      data: { demande_ids: parents.map(d => d.id) }, read: false,
    });
    return NextResponse.json({ ok: true });
  }

  // ── Annulation par le client ──
  if (b.action === 'annuler') {
    const { data } = await admin.from('pension_demandes').select('id, client_uid, statut, pro_uid, pro_profile_id, animal_nom').eq('id', b.demandeId ?? '').maybeSingle();
    const d = data as { id: string; client_uid: string; statut: string; pro_uid: string; pro_profile_id: string | null; animal_nom: string | null } | null;
    if (!d || d.client_uid !== auth.uid) return NextResponse.json({ error: 'Demande introuvable' }, { status: 404 });
    if (d.statut !== 'demande') return NextResponse.json({ error: 'Demande déjà traitée : contactez la pension.' }, { status: 409 });
    await admin.from('pension_demandes').update({ statut: 'annulee', decide_le: maintenant }).eq('id', d.id);
    await admin.from('notifications').insert({ uid: d.pro_uid, ...(d.pro_profile_id ? { profile_id: d.pro_profile_id } : {}), type: 'pension_demande_annulee',
      title: 'Demande de séjour annulée', body: `Le client a annulé sa demande de séjour pour ${d.animal_nom ?? 'son animal'}.`, data: { demande_id: d.id }, read: false });
    return NextResponse.json({ ok: true });
  }

  // ── Nouvelle demande du client (un ou plusieurs animaux) ──
  const p = await pension(b.pensionProfileId ?? '');
  if (!p) return NextResponse.json({ error: 'Pension introuvable' }, { status: 404 });
  const animalIds = [...new Set([...(Array.isArray(b.animalIds) ? b.animalIds : []), ...(b.animalId ? [b.animalId] : [])].map(String))].slice(0, 20);
  if (!animalIds.length) return NextResponse.json({ error: 'Choisissez un de vos animaux.' }, { status: 400 });
  for (const id of animalIds) {
    if (!(await estProprio(auth.uid, id))) return NextResponse.json({ error: 'Choisissez un de vos animaux.' }, { status: 400 });
  }
  if (!JOUR.test(b.dateArrivee ?? '') || !JOUR.test(b.dateDepart ?? '') || (b.dateDepart as string) < (b.dateArrivee as string)) {
    return NextResponse.json({ error: 'Dates de séjour invalides.' }, { status: 400 });
  }
  const aujourdhui = maintenant.slice(0, 10);
  if ((b.dateArrivee as string) < aujourdhui) return NextResponse.json({ error: 'La date d\'arrivée est passée.' }, { status: 400 });
  // Dates aberrantes (année mal saisie…).
  const ecart = (a: string, z: string) => Math.round((Date.parse(`${z}T12:00:00Z`) - Date.parse(`${a}T12:00:00Z`)) / 86400000);
  if (ecart(aujourdhui, b.dateArrivee as string) > 366) return NextResponse.json({ error: 'La date d\'arrivée est à plus d\'un an : vérifiez l\'année.' }, { status: 400 });
  if (ecart(b.dateArrivee as string, b.dateDepart as string) > 180) return NextResponse.json({ error: 'Séjour de plus de 6 mois : vérifiez les dates ou contactez directement la pension.' }, { status: 400 });
  const { data: ans } = await admin.from('animaux').select('id, nom, espece').in('id', animalIds);
  const infosAnimal = new Map(((ans ?? []) as { id: string; nom: string | null; espece: string | null }[]).map(a => [String(a.id), a]));
  // Espèces acceptées par la pension (vide = toutes).
  const especesPension = Array.isArray(p.especes_acceptees) ? p.especes_acceptees : [];
  const refuse = animalIds.map(id => infosAnimal.get(id)).find(a => a && !accepte(especesPension, cleEsp(a.espece)));
  if (refuse) {
    return NextResponse.json({ error: `Cette pension n'accueille pas les animaux de l'espèce de ${refuse.nom ?? 'votre animal'} (${refuse.espece ?? 'espèce inconnue'}).` }, { status: 400 });
  }
  // Nouveau pensionnaire ? (null = historique connu chez la pension)
  const nouveaux = new Map<string, boolean | null>();
  for (const id of animalIds) {
    if (!(await premierSejour(p.uid, id))) { nouveaux.set(id, null); continue; }
    const v = b.dejaVenus && typeof b.dejaVenus[id] === 'boolean' ? b.dejaVenus[id] : b.dejaVenu;
    if (typeof v !== 'boolean') {
      return NextResponse.json({ error: `Indiquez si ${infosAnimal.get(id)?.nom ?? 'votre animal'} est déjà venu dans cette pension.` }, { status: 400 });
    }
    nouveaux.set(id, !v);
  }
  const avecEssai = !!p.pension_essai_requis && [...nouveaux.values()].some(v => v === true);
  let essai: string | null = null;
  if (avecEssai) {
    if (!JOUR.test(b.essaiDate ?? '') || (b.essaiDate as string) >= (b.dateArrivee as string) || (b.essaiDate as string) < aujourdhui) {
      return NextResponse.json({ error: 'Cette pension demande un essai avant le premier séjour : choisissez une date d\'essai avant l\'arrivée.' }, { status: 400 });
    }
    essai = b.essaiDate as string;
  }
  // « Modifier les dates » : demandes en attente du client remplacées par celle-ci.
  let remplacees: string[] = [];
  if (Array.isArray(b.remplaceIds) && b.remplaceIds.length) {
    const { data: rs } = await admin.from('pension_demandes').select('id, client_uid, statut').in('id', b.remplaceIds.map(String).slice(0, 20));
    remplacees = ((rs ?? []) as { id: string; client_uid: string; statut: string }[])
      .filter(r => r.client_uid === auth.uid && r.statut === 'demande').map(r => String(r.id));
  }
  // Jamais deux séjours en même temps pour un animal dans cette pension.
  const ch = await chevauchements(p.uid, p.id, animalIds, b.dateArrivee as string, b.dateDepart as string, remplacees);
  if (ch.length) {
    return NextResponse.json({ error: `${texteChevauchement(ch)} Pour changer les dates, modifiez ou prolongez ce séjour depuis vos demandes.`, chevauchement: true }, { status: 409 });
  }
  // Places libres pour tous les animaux (la pension tranche ensuite).
  const especesDemande = animalIds.map(id => cleEsp(infosAnimal.get(id)?.espece));
  const { capacite, complets } = await joursComplets(p.uid, p.id, nuitsDuSejour(b.dateArrivee as string, b.dateDepart as string), () => especesDemande);
  if (complets.length) {
    return NextResponse.json({ error: `${texteComplet(capacite, complets, animalIds.length)} Choisissez d'autres dates${animalIds.length > 1 ? ' ou moins d\'animaux' : ''}.`, complet: true, jours: complets }, { status: 409 });
  }
  // Horaires de la pension : heures d'arrivée / de départ choisies parmi les libres.
  const horaires = await horairesDe(p.id);
  let heureArrivee: string | null = null, heureDepart: string | null = null;
  if (horaires) {
    const libres = await heuresLibres(p.uid, p.id, horaires, b.dateArrivee as string, b.dateDepart as string, animalIds.length, [...nouveaux.values()].some(v => v === true));
    if (horaires.arrivees.length) {
      if (!heureValide(b.heureArrivee) || !libres.arrivee.includes(b.heureArrivee as string)) {
        return NextResponse.json({ error: libres.arrivee.length ? 'Choisissez une heure d\'arrivée parmi celles proposées.' : 'Plus d\'heure d\'arrivée libre ce jour-là : choisissez une autre date.' }, { status: 400 });
      }
      heureArrivee = b.heureArrivee as string;
    }
    if (horaires.departs.length) {
      if (!heureValide(b.heureDepart) || !libres.depart.includes(b.heureDepart as string)) {
        return NextResponse.json({ error: libres.depart.length ? 'Choisissez une heure de départ parmi celles proposées.' : 'Plus d\'heure de départ libre ce jour-là : choisissez une autre date.' }, { status: 400 });
      }
      heureDepart = b.heureDepart as string;
    }
  }
  // Heure de l'essai (horaires d'arrivée de la pension, jour de l'essai).
  let heureEssai: string | null = null;
  if (horaires && horaires.arrivees.length && essai) {
    const nbE = [...nouveaux.values()].filter(v => v === true).length || 1;
    const pE = await passagesDuJour(p.uid, p.id, essai, horaires);
    const libresE = creneauxLibres(horaires, 'arrivee', dureePassage(horaires, 'arrivee', nbE, true), [...pE.arrivees, ...pE.departs]);
    if (!heureValide(b.heureEssai) || !libresE.includes(b.heureEssai as string)) {
      return NextResponse.json({ error: libresE.length ? 'Choisissez l\'heure de l\'essai parmi celles proposées.' : 'Plus d\'heure libre le jour de l\'essai : choisissez une autre date.' }, { status: 400 });
    }
    heureEssai = b.heureEssai as string;
  }
  let profil: string | null = null;
  if (b.profileId) {
    const { data } = await admin.from('user_profiles').select('id').eq('id', b.profileId).eq('uid', auth.uid).maybeSingle();
    profil = (data as { id?: string } | null)?.id ?? null;
  }
  const message = (b.message ?? '').trim().slice(0, 1000) || null;
  const lignesDemande = (avecEssai: boolean) => animalIds.map(id => ({
    pro_uid: p.uid, pro_profile_id: p.id, client_uid: auth.uid, client_profile_id: profil, animal_id: id,
    animal_nom: infosAnimal.get(id)?.nom ?? null, espece: infosAnimal.get(id)?.espece ?? null, date_arrivee: b.dateArrivee, date_depart: b.dateDepart,
    essai_date: nouveaux.get(id) === true ? essai : null, nouveau_pensionnaire: nouveaux.get(id) ?? null,
    hebergement: (() => { const h = b.hebergements?.[id] ?? b.hebergement; return h === 'box' || h === 'pre' ? h : null; })(), message,
    ...(heureArrivee ? { heure_arrivee: heureArrivee } : {}), ...(heureDepart ? { heure_depart: heureDepart } : {}),
    ...(avecEssai && heureEssai && nouveaux.get(id) === true ? { heure_essai: heureEssai } : {}),
  }));
  let { data: dems, error } = await admin.from('pension_demandes').insert(lignesDemande(true)).select('id');
  // Colonne heure_essai absente (migration_pension_heure_essai.sql) : demande sans l'heure de l'essai.
  if (error && heureEssai) ({ data: dems, error } = await admin.from('pension_demandes').insert(lignesDemande(false)).select('id'));
  if (error) return NextResponse.json({ error: error.message }, { status: 500 });
  const demandeIds = ((dems ?? []) as { id: string }[]).map(d => d.id);
  // Anciennes demandes remplacées : annulées (la pension voit la nouvelle).
  if (remplacees.length) {
    await admin.from('pension_demandes').update({ statut: 'annulee', motif_refus: 'Remplacée par une nouvelle demande (dates modifiées)', decide_le: maintenant })
      .in('id', remplacees).eq('statut', 'demande');
  }
  // La pension consulte la fiche de chaque animal (santé, alimentation) pour préparer le séjour.
  const permissions = ['read_basic', 'read_alimentation', 'read_health', 'write_notes'];
  for (const id of animalIds) {
    const { data: acc } = await admin.from('animal_access').select('id, statut').eq('animal_id', id).eq('pro_profile_id', p.id).maybeSingle();
    const accRow = acc as { id: string; statut: string } | null;
    if (!accRow) {
      await admin.from('animal_access').insert({ animal_id: id, pro_profile_id: p.id, granted_by_profile_id: profil, permissions, statut: 'active', granted_at: maintenant });
    } else if (accRow.statut !== 'active') {
      await admin.from('animal_access').update({ statut: 'active', permissions, granted_at: maintenant }).eq('id', accRow.id);
    }
  }
  const nom = (id: string) => {
    const n = infosAnimal.get(id)?.nom ?? 'Un animal';
    const v = nouveaux.get(id);
    return `${n}${v === true ? ' (nouveau pensionnaire)' : v === false ? ' (déjà venu selon le client)' : ''}`;
  };
  await admin.from('notifications').insert({
    uid: p.uid, profile_id: p.id, type: 'pension_demande_sejour',
    title: remplacees.length ? 'Demande de séjour modifiée' : animalIds.length > 1 ? `Nouvelle demande de séjour · ${animalIds.length} animaux` : 'Nouvelle demande de séjour',
    body: `${liste(animalIds.map(nom))} : du ${fr(b.dateArrivee as string)}${heureArrivee ? ` (${heureArrivee.replace(':', 'h')})` : ''} au ${fr(b.dateDepart as string)}${heureDepart ? ` (${heureDepart.replace(':', 'h')})` : ''}${essai ? `, essai proposé le ${fr(essai)}${heureEssai ? ` à ${heureEssai.replace(':', 'h')}` : ''}` : ''}.`,
    data: { demande_id: demandeIds[0], demande_ids: demandeIds }, read: false,
  });
  return NextResponse.json({ ok: true, demandeId: demandeIds[0], demandeIds, essai_requis: !!essai });
}
