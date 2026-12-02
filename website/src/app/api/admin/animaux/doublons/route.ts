// Administration — doublons de fiches animaux (migration_admin_doublons_animaux.sql).
// GET  : groupes (même identification, ou même nom + date de naissance sur le
//        même compte), chaque fiche avec propriétaire et éléments rattachés.
// POST : { action: 'fusionner', garder, supprimer } — tout passe sur la fiche
//        gardée, le doublon est supprimé (tout ou rien) ;
//        { action: 'prevenir', ids } — notification aux propriétaires.
import { NextRequest, NextResponse } from 'next/server';
import { supabaseAdmin, requireAdmin } from '../../_lib/guard';

const t = (v: unknown) => (v == null ? '' : String(v).trim());

async function proprietaire(animalId: string, a: Record<string, unknown>) {
  const { data } = await supabaseAdmin.from('animaux_proprietes')
    .select('uid_proprio, profile_id_proprio, role_proprio, date_fin').eq('animal_id', animalId).is('date_fin', null);
  const l = ((data ?? []) as Record<string, unknown>[])
    .sort((x, y) => (x.role_proprio === 'principal' ? 0 : 1) - (y.role_proprio === 'principal' ? 0 : 1));
  const uid = t(l[0]?.uid_proprio) || t(a.uid_proprietaire) || t(a.uid_eleveur);
  const pid = t(l[0]?.profile_id_proprio) || t(a.profile_id);
  let nom = '—', type: string | null = null;
  if (pid || uid) {
    const q = supabaseAdmin.from('user_profiles').select('id, nom, firstname, lastname, profile_type');
    const { data: p } = await (pid ? q.eq('id', pid) : q.eq('uid', uid).eq('is_main', true)).maybeSingle();
    const pr = p as Record<string, unknown> | null;
    nom = t(pr?.nom) || `${t(pr?.firstname)} ${t(pr?.lastname)}`.trim() || '—';
    type = (pr?.profile_type as string) ?? null;
  }
  return { uid: uid || null, profileId: pid || null, nom, type };
}

export async function GET(req: NextRequest) {
  const auth = await requireAdmin(req);
  if (auth instanceof NextResponse) return auth;
  const { data: groupes, error } = await supabaseAdmin.rpc('pm_admin_doublons_animaux');
  if (error) {
    return NextResponse.json({ error: /does not exist|Could not find/i.test(error.message)
      ? 'Migration migration_admin_doublons_animaux.sql à passer.' : error.message }, { status: 500 });
  }
  const gs = (groupes ?? []) as { cle: string; motif: string; ids: string[] }[];
  const ids = [...new Set(gs.flatMap(g => g.ids))];
  const fiches = new Map<string, Record<string, unknown>>();
  for (let i = 0; i < ids.length; i += 150) {
    const { data } = await supabaseAdmin.from('animaux')
      .select('id, nom, espece, race, sexe, identification, date_naissance, statut, photo_url, created_at, uid_eleveur, uid_proprietaire, profile_id')
      .in('id', ids.slice(i, i + 150));
    for (const a of (data ?? []) as Record<string, unknown>[]) fiches.set(String(a.id), a);
  }
  const out = [];
  for (const g of gs) {
    const lignes = [];
    for (const id of g.ids) {
      const a = fiches.get(id);
      if (!a) continue;
      const [prop, { data: refs }] = await Promise.all([
        proprietaire(id, a), supabaseAdmin.rpc('pm_admin_refs_animal', { p_id: id }),
      ]);
      lignes.push({ ...a, proprietaire: prop, refs: (refs ?? []) as { tbl: string; col: string; nb: number }[] });
    }
    if (lignes.length > 1) out.push({ cle: g.cle, motif: g.motif, fiches: lignes });
  }
  return NextResponse.json({ groupes: out });
}

export async function POST(req: NextRequest) {
  const auth = await requireAdmin(req);
  if (auth instanceof NextResponse) return auth;
  const body = await req.json().catch(() => ({})) as { action?: string; garder?: string; supprimer?: string; ids?: string[] };

  if (body.action === 'fusionner') {
    if (!body.garder || !body.supprimer) return NextResponse.json({ error: 'Fiches manquantes.' }, { status: 400 });
    const { data, error } = await supabaseAdmin.rpc('pm_admin_fusionner_animaux', { p_garder: body.garder, p_supprimer: body.supprimer });
    if (error) return NextResponse.json({ error: error.message }, { status: 400 });
    return NextResponse.json({ ok: true, bilan: data });
  }

  if (body.action === 'prevenir') {
    const ids = (body.ids ?? []).filter(Boolean);
    if (ids.length < 2) return NextResponse.json({ error: 'Groupe incomplet.' }, { status: 400 });
    const { data } = await supabaseAdmin.from('animaux').select('id, nom, uid_eleveur, uid_proprietaire, profile_id').in('id', ids);
    const animaux = (data ?? []) as Record<string, unknown>[];
    const nom = t(animaux[0]?.nom) || 'votre animal';
    const dests = new Map<string, { uid: string; profileId: string | null }>();
    for (const a of animaux) {
      const p = await proprietaire(String(a.id), a);
      if (p.uid) dests.set(`${p.uid}|${p.profileId ?? ''}`, { uid: p.uid, profileId: p.profileId });
    }
    const lignes = [...dests.values()].map(d => ({
      uid: d.uid, ...(d.profileId ? { profile_id: d.profileId } : {}), type: 'doublon_animal', read: false,
      title: `Fiches en double — ${nom}`,
      body: `${ids.length} fiches existent pour ${nom} sur PetsMatch. Gardez-en une seule (même animal, même puce) ou contactez le support pour les fusionner.`,
      data: { animalIds: ids },
    }));
    if (lignes.length) {
      const { error } = await supabaseAdmin.from('notifications').insert(lignes);
      if (error) return NextResponse.json({ error: error.message }, { status: 400 });
    }
    return NextResponse.json({ ok: true, prevenus: lignes.length });
  }

  return NextResponse.json({ error: 'Action inconnue.' }, { status: 400 });
}
