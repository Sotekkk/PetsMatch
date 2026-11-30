// Client d'un séjour en pension (pension_entrees) : la demande de séjour, sinon
// le propriétaire de la fiche (animaux_proprietes, profil EXACT — un élevage qui
// met un animal en pension reste l'élevage, jamais is_main). Coordonnées : le
// profil, sinon le compte (users_complet), sinon ce qui est saisi sur le séjour.
// Utilisé par la facture (navigateur) et le contrat (serveur, service role).
// Miroir appli : lib/utils/client_pension.dart.
import type { SupabaseClient } from '@supabase/supabase-js';

export interface ClientPension {
  uid: string | null; profileId: string | null; estPro: boolean;
  prenom: string; nom: string; email: string; tel: string; rue: string; cp: string; ville: string;
}

type Ligne = Record<string, unknown>;
const t = (v: unknown) => (v == null ? '' : String(v).trim());
const premier = (...v: unknown[]) => v.map(t).find(x => x !== '') ?? '';
/** Téléphone utilisable (pas le « 0000000000 » des anciens profils). */
const telValide = (v: unknown) => { const x = t(v); return /^0+$/.test(x.replace(/\D/g, '')) ? '' : x; };

/** Adresse la plus complète connue : rue avec numéro, code postal, ville
 *  (profil, compte, adresse saisie d'un bloc sur le profil ou le séjour). */
function meilleureAdresse(champs: { rue: string; cp: string; ville: string }, blocs: unknown[]): { rue: string; cp: string; ville: string } {
  const scoreChamps = (a: { rue: string; cp: string; ville: string }) =>
    (a.rue ? 1 : 0) + (/\d/.test(a.rue) ? 1 : 0) + (a.cp ? 1 : 0) + (a.ville ? 1 : 0);
  const scoreBloc = (b: string) =>
    (b ? 1 : 0) + (/\d/.test(b.replace(/\b\d{5}\b/, '')) ? 1 : 0) + (/\b\d{5}\b/.test(b) ? 1 : 0) + (b.split(/[\s,]+/).filter(Boolean).length >= 3 ? 1 : 0);
  let meilleur = champs, score = scoreChamps(champs);
  for (const b of blocs.map(t)) {
    if (scoreBloc(b) > score) { meilleur = { rue: b, cp: '', ville: '' }; score = scoreBloc(b); }
  }
  return meilleur;
}

export function nomComplet(c: ClientPension) { return `${c.prenom} ${c.nom}`.trim(); }
export function adresseClient(c: ClientPension) { return [c.rue, [c.cp, c.ville].filter(Boolean).join(' ')].filter(Boolean).join(', '); }

export async function clientDuSejour(sb: SupabaseClient, e: Ligne, pensionUid?: string | null,
  /** Serveur (service role, sans jeton) : tables d'origine. Les vues *_complet
   *  masquent téléphone, rue et code postal à qui n'est ni le titulaire ni un pro
   *  — sans jeton, seule la ville passait (contrat « Adresse : Chatou »). */
  opts: { tablesBrutes?: boolean } = {}): Promise<ClientPension> {
  const tProfils = opts.tablesBrutes ? 'user_profiles' : 'user_profiles_complet';
  const tComptes = opts.tablesBrutes ? 'users' : 'users_complet';
  let uid: string | null = null, pid: string | null = null;
  try {
    const { data: dem } = await sb.from('pension_demandes').select('client_uid, client_profile_id')
      .or(`entree_id.eq.${e.id},essai_entree_id.eq.${e.id}`).limit(1).maybeSingle();
    if (t((dem as Ligne | null)?.client_uid)) uid = t((dem as Ligne).client_uid);
    if (t((dem as Ligne | null)?.client_profile_id)) pid = t((dem as Ligne).client_profile_id);
  } catch { /* table absente */ }
  const animalId = t(e.animal_id);
  if (!uid && animalId) {
    const { data } = await sb.from('animaux_proprietes').select('uid_proprio, profile_id_proprio, role_proprio')
      .eq('animal_id', animalId).is('date_fin', null);
    // On écarte la pension elle-même (son profil), pas tout son compte : un
    // élevage du même compte que la pension est un vrai client (facture
    // 2026-0010 partie sans client, rangée hors du profil élevage).
    const pensionCompte = t(pensionUid ?? e.pro_uid), pensionProfil = t(e.pro_profile_id);
    const rows = ((data ?? []) as Ligne[]).filter(r => t(r.uid_proprio) !== pensionCompte
        || (!!t(r.profile_id_proprio) && t(r.profile_id_proprio) !== pensionProfil))
      .sort((a, b) => (a.role_proprio === 'principal' ? 0 : 1) - (b.role_proprio === 'principal' ? 0 : 1));
    if (rows[0]) { uid = t(rows[0].uid_proprio) || null; pid = t(rows[0].profile_id_proprio) || null; }
  }
  let prof: Ligne | null = null, compte: Ligne | null = null;
  if (pid) {
    const { data } = await sb.from(tProfils)
      .select('profile_type, nom, firstname, lastname, phone_number, phone, telephone, email_contact, rue, code_postal, ville, rue_pro, code_postal_pro, ville_pro, adresse, adresse_pro')
      .eq('id', pid).maybeSingle();
    prof = data as Ligne | null;
  }
  if (uid) {
    const { data } = await sb.from(tComptes).select('firstname, lastname, email, phone_number, rue, code_postal, ville, adress').eq('uid', uid).maybeSingle();
    compte = data as Ligne | null;
  }
  const type = t(prof?.profile_type);
  const estPro = !!type && type !== 'particulier';
  const contact = t(e.proprietaire_contact);
  const prenom = estPro ? '' : premier(prof?.firstname, compte?.firstname);
  let nom = estPro ? premier(prof?.nom) : premier(prof?.lastname, compte?.lastname);
  if (!prenom && !nom) nom = premier(e.proprietaire_nom, prof?.nom);
  const rue = estPro ? premier(prof?.rue_pro, prof?.rue) : premier(prof?.rue, compte?.rue);
  const cp = estPro ? premier(prof?.code_postal_pro, prof?.code_postal) : premier(prof?.code_postal, compte?.code_postal);
  const ville = estPro ? premier(prof?.ville_pro, prof?.ville) : premier(prof?.ville, compte?.ville);
  const adr = meilleureAdresse({ rue, cp, ville },
    estPro ? [prof?.adresse_pro, prof?.adresse, e.proprietaire_adresse] : [prof?.adresse, compte?.adress, e.proprietaire_adresse]);
  return {
    uid, profileId: pid, estPro, prenom, nom,
    email: premier(prof?.email_contact, e.proprietaire_email, contact.includes('@') ? contact : '', compte?.email),
    tel: premier(telValide(prof?.phone_number), telValide(prof?.phone), telValide(prof?.telephone),
      contact.includes('@') ? '' : telValide(contact), telValide(compte?.phone_number)),
    rue: adr.rue, cp: adr.cp, ville: adr.ville,
  };
}

/** Deux séjours appartiennent-ils au même client ? Les deux rattachés à un
 *  compte PetsMatch : même compte ET même profil (un particulier et son
 *  élevage partagent l'e-mail mais ne sont pas le même client). Sinon, même
 *  e-mail saisi, sinon même nom. Règle de la facture groupée
 *  (sejoursMemeClient), partagée par l'arrivée / le départ groupé.
 *  `clientA` : client du séjour de référence, calculé une fois. */
export async function memeClientPension(sb: SupabaseClient, a: Ligne, clientA: ClientPension, b: Ligne, pensionUid?: string | null): Promise<boolean> {
  const cb = await clientDuSejour(sb, b, pensionUid);
  if (clientA.uid && cb.uid) {
    return cb.uid === clientA.uid && (!clientA.profileId || !cb.profileId || cb.profileId === clientA.profileId);
  }
  const ea = t(a.proprietaire_email).toLowerCase(), eb = t(b.proprietaire_email).toLowerCase();
  if (ea && eb) return ea === eb;
  const na = t(a.proprietaire_nom).toLowerCase();
  return !!na && t(b.proprietaire_nom).toLowerCase() === na;
}
