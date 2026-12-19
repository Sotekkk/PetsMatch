import { NextRequest, NextResponse } from 'next/server';
import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'crypto';
import { requireUser, verifiedUid } from '@/lib/server-auth';
import { supabaseService } from '@/lib/annonce-modification';
import { analyserLienHelloAsso } from '@/lib/collectes';

// Collectes financières — intégration HelloAsso (serveur uniquement).
// Aucun paiement ne transite par PetsMatch : on LIT seulement le montant
// collecté par la campagne, avec l'autorisation de l'association (identifiants
// de son API HelloAsso, chiffrés en base dans helloasso_connexions, table
// illisible depuis l'appli et le site).
//
//   GET  ?profil=<id>                                     → { connecte, organisations }   (association)
//   POST { action: 'connecter', profileId, clientId, clientSecret }                        (association)
//   POST { action: 'deconnecter', profileId }                                              (association)
//   POST { action: 'synchroniser', collecteId }   → { jauge: boolean, montant? }           (tout visiteur, limité)
//
// Sans connexion valide, le montant reste vide : aucune jauge n'est affichée.

const API = 'https://api.helloasso.com';
const DELAI_PUBLIC_MS = 15 * 60 * 1000;   // une synchro au plus toutes les 15 min
const DELAI_ASSO_MS = 60 * 1000;          // « Actualiser » de l'association : 1 min

function cle(): Buffer | null {
  const base = process.env.HELLOASSO_CLE_CHIFFREMENT || process.env.SUPABASE_SERVICE_ROLE_KEY;
  return base ? createHash('sha256').update(`helloasso:${base}`).digest() : null;
}

function chiffrer(texte: string, k: Buffer): string {
  const iv = randomBytes(12);
  const c = createCipheriv('aes-256-gcm', k, iv);
  const corps = Buffer.concat([c.update(texte, 'utf8'), c.final()]);
  return [iv, c.getAuthTag(), corps].map(b => b.toString('base64')).join('.');
}

function dechiffrer(s: string, k: Buffer): string | null {
  try {
    const [iv, tag, corps] = s.split('.').map(p => Buffer.from(p, 'base64'));
    const d = createDecipheriv('aes-256-gcm', k, iv);
    d.setAuthTag(tag);
    return Buffer.concat([d.update(corps), d.final()]).toString('utf8');
  } catch { return null; }
}

async function jeton(clientId: string, clientSecret: string): Promise<string | null> {
  const r = await fetch(`${API}/oauth2/token`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: clientId, client_secret: clientSecret, grant_type: 'client_credentials' }),
    cache: 'no-store',
  });
  if (!r.ok) return null;
  const j = await r.json().catch(() => null) as { access_token?: string } | null;
  return j?.access_token ?? null;
}

/** Organisations accessibles avec ces identifiants (slugs). */
async function organisations(token: string): Promise<string[]> {
  const r = await fetch(`${API}/v5/users/me/organizations`, { headers: { Authorization: `Bearer ${token}` }, cache: 'no-store' });
  if (!r.ok) return [];
  const j = await r.json().catch(() => null) as unknown;
  const liste = Array.isArray(j) ? j : ((j as { data?: unknown[] } | null)?.data ?? []);
  return (liste as Record<string, unknown>[])
    .map(o => String(o.organizationSlug ?? o.slug ?? '').toLowerCase())
    .filter(Boolean);
}

/** Total des paiements autorisés de la campagne, en euros (null si illisible). */
async function montantCampagne(token: string, org: string, typeApi: string, formulaire: string): Promise<number | null> {
  let total = 0;
  for (let page = 1; page <= 50; page++) {
    const u = `${API}/v5/organizations/${encodeURIComponent(org)}/forms/${typeApi}/${encodeURIComponent(formulaire)}/payments`
      + `?pageIndex=${page}&pageSize=100&states=Authorized`;
    const r = await fetch(u, { headers: { Authorization: `Bearer ${token}` }, cache: 'no-store' });
    if (!r.ok) return null;
    const j = await r.json().catch(() => null) as { data?: { amount?: number }[]; pagination?: { totalPages?: number } } | null;
    if (!j) return null;
    for (const p of j.data ?? []) total += Number(p.amount ?? 0);
    if (page >= (j.pagination?.totalPages ?? 1)) break;
  }
  return total / 100; // centimes → euros
}

async function profilAssociation(profileId: string, uid: string): Promise<boolean> {
  const { data } = await supabaseService.from('user_profiles').select('id')
    .eq('id', profileId).eq('uid', uid).eq('profile_type', 'association').maybeSingle();
  return !!data;
}

export async function GET(req: NextRequest) {
  const auth = await requireUser(req);
  if (auth instanceof NextResponse) return auth;
  const profil = req.nextUrl.searchParams.get('profil') ?? '';
  if (!profil || !(await profilAssociation(profil, auth.uid))) {
    return NextResponse.json({ error: 'Profil non autorisé' }, { status: 403 });
  }
  const { data } = await supabaseService.from('helloasso_connexions').select('organisations')
    .eq('profile_id', profil).maybeSingle();
  return NextResponse.json({ connecte: !!data, organisations: data?.organisations ?? [] });
}

export async function POST(req: NextRequest) {
  const corps = await req.json().catch(() => ({})) as {
    action?: string; profileId?: string; clientId?: string; clientSecret?: string; collecteId?: string;
  };

  if (corps.action === 'synchroniser') return synchroniser(req, corps.collecteId ?? '');

  const auth = await requireUser(req);
  if (auth instanceof NextResponse) return auth;
  const profileId = corps.profileId ?? '';
  if (!profileId || !(await profilAssociation(profileId, auth.uid))) {
    return NextResponse.json({ error: 'Profil non autorisé' }, { status: 403 });
  }

  if (corps.action === 'deconnecter') {
    await supabaseService.from('helloasso_connexions').delete().eq('profile_id', profileId);
    // Plus de synchronisation : plus de jauge.
    await supabaseService.from('collectes').update({ montant_collecte: null, montant_synchro_at: null })
      .eq('profile_id', profileId);
    return NextResponse.json({ connecte: false });
  }

  if (corps.action === 'connecter') {
    const clientId = (corps.clientId ?? '').trim();
    const clientSecret = (corps.clientSecret ?? '').trim();
    if (!clientId || !clientSecret) return NextResponse.json({ error: 'Identifiants HelloAsso requis.' }, { status: 400 });
    const k = cle();
    if (!k) return NextResponse.json({ error: 'Connexion HelloAsso indisponible (configuration serveur).' }, { status: 503 });
    const token = await jeton(clientId, clientSecret);
    if (!token) return NextResponse.json({ error: 'Identifiants HelloAsso refusés : vérifiez le Client ID et le Client Secret.' }, { status: 400 });
    const orgs = await organisations(token);
    const { error } = await supabaseService.from('helloasso_connexions').upsert({
      profile_id: profileId, uid: auth.uid, client_id: clientId,
      client_secret_chiffre: chiffrer(clientSecret, k), organisations: orgs, updated_at: new Date().toISOString(),
    });
    if (error) return NextResponse.json({ error: error.message }, { status: 500 });
    return NextResponse.json({ connecte: true, organisations: orgs });
  }

  return NextResponse.json({ error: 'Action inconnue' }, { status: 400 });
}

async function synchroniser(req: NextRequest, collecteId: string) {
  if (!/^[0-9a-f-]{36}$/i.test(collecteId)) return NextResponse.json({ error: 'Collecte invalide' }, { status: 400 });
  const { data: c } = await supabaseService.from('collectes')
    .select('id, uid, profile_id, type_collecte, statut, helloasso_url, montant_collecte, montant_synchro_at')
    .eq('id', collecteId).maybeSingle();
  if (!c || c.type_collecte !== 'financiere' || c.statut === 'brouillon') {
    return NextResponse.json({ jauge: false });
  }
  const uid = await verifiedUid(req);
  const delai = uid && uid === c.uid ? DELAI_ASSO_MS : DELAI_PUBLIC_MS;
  if (c.montant_synchro_at && Date.now() - new Date(c.montant_synchro_at).getTime() < delai) {
    return NextResponse.json({ jauge: c.montant_collecte != null, montant: c.montant_collecte, recent: true });
  }

  const lien = analyserLienHelloAsso(c.helloasso_url);
  const { data: cx } = await supabaseService.from('helloasso_connexions')
    .select('client_id, client_secret_chiffre, organisations').eq('profile_id', c.profile_id).maybeSingle();
  const k = cle();
  const secret = cx && k ? dechiffrer(cx.client_secret_chiffre, k) : null;
  // La campagne doit appartenir à une organisation de l'association connectée.
  const orgOk = !!lien && !!cx && ((cx.organisations as string[] | null)?.length
    ? (cx.organisations as string[]).includes(lien.organisation) : true);
  const effacer = () => supabaseService.from('collectes')
    .update({ montant_collecte: null, montant_synchro_at: null }).eq('id', c.id);

  if (!lien || !cx || !secret || !orgOk) {
    if (c.montant_collecte != null) await effacer();
    return NextResponse.json({ jauge: false });
  }
  const token = await jeton(cx.client_id, secret);
  const montant = token ? await montantCampagne(token, lien.organisation, lien.typeApi, lien.formulaire) : null;
  if (montant == null) {
    // Échec ponctuel : le dernier montant reste affiché tant qu'il a moins de
    // 7 jours (jaugeFinanciere), puis la jauge disparaît d'elle-même.
    return NextResponse.json({ jauge: false });
  }
  await supabaseService.from('collectes')
    .update({ montant_collecte: montant, montant_synchro_at: new Date().toISOString() }).eq('id', c.id);
  return NextResponse.json({ jauge: true, montant });
}
