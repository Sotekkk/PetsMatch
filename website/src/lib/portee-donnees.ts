// Tableau de bord d'une portée — chargement des données. Aucune copie : les
// pesées et les soins sont lus dans le carnet de chaque chiot, les échéances
// dans les protocoles, les tâches et l'agenda de l'élevage.
// Miroir appli : lib/utils/portee_donnees.dart.
import { supabase } from '@/lib/supabase';
import {
  REGLAGES_DEFAUT, type ChiotPortee, type EcheanceSource, type PeseePortee, type ReglagesPortee, type SoinLigne,
} from '@/lib/portee-suivi';

export interface ChiotDetail extends ChiotPortee {
  uid_acquereur?: string | null;
  destinataire_nom?: string | null;
  race?: string | null;
  espece?: string | null;
  identification?: string | null;
  reproducteur?: boolean | null;
  uid_eleveur?: string | null;
  profile_id?: string | null;
  nom_pere?: string | null;
  puce_pere?: string | null;
  race_pere?: string | null;
  nom_mere?: string | null;
  puce_mere?: string | null;
  race_mere?: string | null;
}

export interface ParentPortee { id: string | null; nom: string; race: string | null; photo_url: string | null; sexe: 'male' | 'femelle' }

export interface ObservationPortee {
  id: string; portee_id: string; date: string; categorie: string; commentaire: string;
  animaux_ids: string[]; photos: string[]; auteur_uid: string | null; auteur_nom: string | null; created_at: string;
}

export interface AlimentationPortee {
  id: string; portee_id: string; date_effet: string; mode: string; date_debut_sevrage: string | null;
  aliment: string | null; frequence: string | null; quantites: string | null; complements: string | null;
  observations_digestives: string | null; auteur_uid: string | null; auteur_nom: string | null; created_at: string;
}

export interface DonneesPortee {
  pid: string;
  chiots: ChiotDetail[];
  pere: ParentPortee | null;
  mere: ParentPortee | null;
  photoUrl: string | null;
  reglages: ReglagesPortee;
  pesees: PeseePortee[];
  soins: SoinLigne[];
  echeances: EcheanceSource[];
  observations: ObservationPortee[];
  alimentation: AlimentationPortee[];
  /** Tables propres à la portée absentes (migration non appliquée). */
  tablesAbsentes: boolean;
}

const COLS_CHIOT = 'id, nom, sexe, statut, destination, is_retraite, portee_id, date_sortie, uid_acquereur, destinataire_nom, photo_url, date_naissance, race, espece, identification, reproducteur, uid_eleveur, profile_id, nom_pere, puce_pere, race_pere, nom_mere, puce_mere, race_mere';

const t = (v: unknown) => String(v ?? '').trim();
const listePg = (ids: string[]) => `{${ids.map(i => `"${i.replace(/"/g, '')}"`).join(',')}}`;
const inPg = (ids: string[]) => `(${ids.map(i => `"${i.replace(/"/g, '')}"`).join(',')})`;

/** Date de la portée : la plus ancienne date de naissance des chiots. */
export function naissancePortee(chiots: ChiotPortee[]): string | null {
  return chiots.map(c => c.date_naissance?.slice(0, 10)).filter((d): d is string => !!d).sort()[0] ?? null;
}

async function trouverParent(chiot: ChiotDetail, sexe: 'male' | 'femelle', idConnu: string | null): Promise<ParentPortee | null> {
  const nom = t(sexe === 'male' ? chiot.nom_pere : chiot.nom_mere);
  const puce = t(sexe === 'male' ? chiot.puce_pere : chiot.puce_mere);
  const race = t(sexe === 'male' ? chiot.race_pere : chiot.race_mere) || null;
  type Row = { id: string; nom: string | null; race: string | null; photo_url: string | null };
  let row: Row | null = null;
  if (idConnu) {
    const { data } = await supabase.from('animaux').select('id, nom, race, photo_url').eq('id', idConnu).maybeSingle();
    row = data as Row | null;
  }
  if (!row && chiot.uid_eleveur && (puce || nom)) {
    // Animaux de l'élevage : puce (sans espaces ni casse), sinon nom ou nom
    // de pedigree — une puce saisie autrement sur les petits ne doit pas
    // empêcher de retrouver le parent par son nom.
    const { data } = await supabase.from('animaux')
      .select('id, nom, nom_pedigree, sexe, identification, race, photo_url, profile_id')
      .eq('uid_eleveur', chiot.uid_eleveur).neq('id', chiot.id).limit(2000);
    const norm = (v: unknown) => t(v).replace(/\s+/g, '').toUpperCase();
    const bas = (v: unknown) => t(v).toLowerCase();
    // Même profil que les petits d'abord : un homonyme d'un autre profil du
    // compte (association…) ne prend pas la place du vrai parent.
    const profil = t((chiot as { profile_id?: string | null }).profile_id);
    const candidats = ((data ?? []) as (Row & { nom_pedigree: string | null; sexe: string | null; identification: string | null; profile_id: string | null })[])
      .filter(a => !a.sexe || a.sexe.toLowerCase().startsWith(sexe === 'male' ? 'm' : 'f'))
      .sort((a, b) => (profil && t(a.profile_id) === profil ? 0 : 1) - (profil && t(b.profile_id) === profil ? 0 : 1));
    row = (puce ? candidats.find(a => norm(a.identification) === norm(puce)) : undefined)
      ?? (nom ? candidats.find(a => bas(a.nom) === bas(nom) || bas(a.nom_pedigree) === bas(nom)) : undefined)
      ?? null;
  }
  if (!row && !nom) return null;
  return { id: row?.id ?? null, nom: t(row?.nom) || nom, race: row?.race ?? race, photo_url: row?.photo_url ?? null, sexe };
}

export async function chargerPortee(pid: string): Promise<DonneesPortee | null> {
  let { data: rows, error: errChiots } = await supabase.from('animaux').select(COLS_CHIOT).eq('portee_id', pid).order('nom');
  // Base pas encore à jour (migration_destination_animaux.sql) : colonne
  // « destination » absente → relecture sans elle (règles déduites des
  // anciens champs, lib/statut-animal) plutôt que « portée introuvable ».
  const colonneAbsente = !!errChiots && /destination|does not exist|42703/i.test(`${errChiots.code} ${errChiots.message}`);
  if (colonneAbsente) {
    const r = await supabase.from('animaux').select(COLS_CHIOT.replace('destination, ', '')).eq('portee_id', pid).order('nom');
    rows = r.data as unknown as typeof rows;
    errChiots = r.error;
  }
  const chiots = (rows ?? []) as ChiotDetail[];
  if (!chiots.length) return null;
  const ids = chiots.map(c => c.id);
  const ref = chiots[0];

  const [gest, portee, obs, alim, poids, verm, vacc, anti, trait, vis, plan, taches, agenda, cessions] = await Promise.all([
    supabase.from('gestations').select('animal_id').eq('portee_id', pid).limit(1),
    supabase.from('portees').select('photo_url, seuil_stagnation_pct, seuil_perte_pct, delai_pesee_jours').eq('portee_id', pid).maybeSingle(),
    supabase.from('portee_observations').select('*').eq('portee_id', pid).order('date', { ascending: false }).order('created_at', { ascending: false }),
    supabase.from('portee_alimentation').select('*').eq('portee_id', pid).order('date_effet', { ascending: false }).order('created_at', { ascending: false }),
    // Plus récentes d'abord : si le serveur plafonne le nombre de lignes,
    // ce sont les plus anciennes qui manquent, jamais les dernières pesées.
    supabase.from('poids').select('id, animal_id, date, valeur, notes, created_at, extra_data').in('animal_id', ids)
      .order('date', { ascending: false }).order('created_at', { ascending: false }).range(0, 4999),
    supabase.from('vermifuges').select('id, animal_id, date, produit, dosage').in('animal_id', ids),
    supabase.from('vaccinations').select('id, animal_id, date, vaccin, veterinaire').in('animal_id', ids),
    supabase.from('antiparasitaires').select('id, animal_id, date, produit').in('animal_id', ids),
    supabase.from('traitements').select('id, animal_id, date, nom, posologie, veterinaire, type').in('animal_id', ids),
    supabase.from('visites').select('id, animal_id, date, motif, diagnostic, veterinaire').in('animal_id', ids),
    supabase.from('plan_taches').select('id, animal_id, label, date_prevue, statut, type_acte')
      .or(`portee_id.eq.${pid},animal_id.in.${inPg(ids)}`).neq('statut', 'annule'),
    supabase.from('taches_elevage').select('id, animal_id, animaux_ids, titre, date, statut')
      .or(`animal_id.in.${inPg(ids)},animaux_ids.ov.${listePg(ids)}`),
    supabase.from('agenda_events').select('id, animal_id, animaux_ids, titre, date_debut, type')
      .or(`animal_id.in.${inPg(ids)},animaux_ids.ov.${listePg(ids)}`),
    supabase.from('cessions').select('id, animal_id, date_cession, statut').in('animal_id', ids),
  ]);

  const tablesAbsentes = colonneAbsente || [portee.error, obs.error, alim.error].some(e => e && /does not exist|schema cache|relation|Could not find/i.test(e.message));
  const mereId = t((gest.data ?? [])[0]?.animal_id) || null;
  const [pere, mere] = await Promise.all([trouverParent(ref, 'male', null), trouverParent(ref, 'femelle', mereId)]);

  // Pesées : jour + heure (saisie collective) ou heure d'enregistrement.
  const pesees: PeseePortee[] = ((poids.data ?? []) as { id: string; animal_id: string; date: string | null; valeur: number | string | null; notes: string | null; created_at: string | null; extra_data: { heure?: string } | null }[])
    .filter(p => p.date && p.valeur != null && Number(p.valeur) > 0)
    .map(p => {
      const heure = /^\d{2}:\d{2}$/.test(p.extra_data?.heure ?? '') ? p.extra_data!.heure! : null;
      const cree = p.created_at ? new Date(p.created_at) : null;
      const h = heure ?? (cree && cree.toISOString().slice(0, 10) === p.date!.slice(0, 10)
        ? `${String(cree.getHours()).padStart(2, '0')}:${String(cree.getMinutes()).padStart(2, '0')}` : '12:00');
      return { id: p.id, animal_id: p.animal_id, date: `${p.date!.slice(0, 10)}T${h}`, kg: Number(p.valeur), notes: p.notes };
    });

  // Soins du carnet.
  type R = Record<string, string | null>;
  const soins: SoinLigne[] = [
    ...((verm.data ?? []) as R[]).map(r => ({ table: 'vermifuges', id: r.id!, animal_id: r.animal_id!, date: t(r.date), type: 'Vermifuge', produit: t(r.produit), dosage: r.dosage })),
    ...((vacc.data ?? []) as R[]).map(r => ({ table: 'vaccinations', id: r.id!, animal_id: r.animal_id!, date: t(r.date), type: 'Vaccination', produit: t(r.vaccin), intervenant: r.veterinaire })),
    ...((anti.data ?? []) as R[]).map(r => ({ table: 'antiparasitaires', id: r.id!, animal_id: r.animal_id!, date: t(r.date), type: 'Antiparasitaire', produit: t(r.produit) })),
    ...((trait.data ?? []) as R[]).map(r => ({ table: 'traitements', id: r.id!, animal_id: r.animal_id!, date: t(r.date), type: 'Traitement', produit: t(r.nom), dosage: r.posologie, intervenant: r.veterinaire })),
    ...((vis.data ?? []) as R[]).map(r => ({ table: 'visites', id: r.id!, animal_id: r.animal_id!, date: t(r.date), type: 'Visite vétérinaire', produit: t(r.motif) + (t(r.diagnostic) ? ` — ${t(r.diagnostic)}` : ''), intervenant: r.veterinaire })),
  ].filter(s => s.date);
  // « Administré par » : inscrit au registre de l'élevage (lecture selon les droits).
  const sansIntervenant = soins.filter(s => !t(s.intervenant)).map(s => s.id);
  if (sansIntervenant.length) {
    const { data: reg } = await supabase.from('registre_sanitaire').select('source_id, intervenant').in('source_id', sansIntervenant);
    const parSource = new Map(((reg ?? []) as R[]).map(r => [t(r.source_id), t(r.intervenant)]));
    // Soins saisis depuis la portée : ligne de registre « rs_<id> ».
    const { data: reg2 } = await supabase.from('registre_sanitaire').select('id, intervenant').in('id', sansIntervenant.map(i => `rs_${i}`));
    for (const r of (reg2 ?? []) as R[]) parSource.set(t(r.id).replace(/^rs_/, ''), t(r.intervenant));
    for (const s of soins) if (!t(s.intervenant) && parSource.get(s.id)) s.intervenant = parSource.get(s.id);
  }

  const dansPortee = (v: unknown) => (Array.isArray(v) ? (v as string[]).filter(i => ids.includes(i)) : []);
  const echeances: EcheanceSource[] = [
    ...((plan.data ?? []) as R[]).filter(r => r.date_prevue).map(r => ({
      source: 'protocole' as const, id: r.id!, date: t(r.date_prevue), titre: t(r.label), typeActe: r.type_acte,
      animalIds: r.animal_id ? [r.animal_id] : [...ids], fait: r.statut === 'fait',
    })),
    ...((taches.data ?? []) as (R & { animaux_ids?: string[] | null })[]).filter(r => r.date && r.statut !== 'annulee' && r.statut !== 'annule').map(r => ({
      source: 'tache' as const, id: r.id!, date: t(r.date), titre: t(r.titre),
      animalIds: [...new Set([...(r.animal_id && ids.includes(r.animal_id) ? [r.animal_id] : []), ...dansPortee(r.animaux_ids)])], fait: r.statut === 'fait',
    })),
    ...((agenda.data ?? []) as (R & { animaux_ids?: string[] | null })[]).filter(r => r.date_debut).map(r => {
      const d = new Date(t(r.date_debut));
      const jour = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
      return {
        source: 'agenda' as const, id: r.id!, date: jour, titre: t(r.titre), typeActe: r.type,
        animalIds: [...new Set([...(r.animal_id && ids.includes(r.animal_id) ? [r.animal_id] : []), ...dansPortee(r.animaux_ids)])],
        // Événement d'agenda : passé = échu (aucun statut « fait » à valider).
        fait: jour < new Date().toISOString().slice(0, 10),
      };
    }),
    ...((cessions.data ?? []) as R[]).filter(r => r.date_cession && r.statut !== 'annulee').map(r => {
      const chiot = chiots.find(c => c.id === r.animal_id);
      return {
        source: 'cession' as const, id: r.id!, date: t(r.date_cession), titre: `Départ de ${t(chiot?.nom) || 'un chiot'}`,
        animalIds: [r.animal_id!], fait: chiot?.statut === 'sorti',
      };
    }),
  ];

  const reg = portee.data as Partial<ReglagesPortee> & { photo_url?: string | null } | null;
  return {
    pid, chiots, pere, mere,
    photoUrl: reg?.photo_url ?? null,
    reglages: {
      seuil_stagnation_pct: Number(reg?.seuil_stagnation_pct ?? REGLAGES_DEFAUT.seuil_stagnation_pct),
      seuil_perte_pct: Number(reg?.seuil_perte_pct ?? REGLAGES_DEFAUT.seuil_perte_pct),
      delai_pesee_jours: Number(reg?.delai_pesee_jours ?? REGLAGES_DEFAUT.delai_pesee_jours),
    },
    pesees, soins, echeances,
    observations: (obs.data ?? []) as ObservationPortee[],
    alimentation: (alim.data ?? []) as AlimentationPortee[],
    tablesAbsentes,
  };
}

/** Enregistre la photo ou les seuils de la portée (ligne créée au besoin). */
export async function enregistrerReglagesPortee(pid: string, champs: Partial<ReglagesPortee> & { photo_url?: string | null }): Promise<string | null> {
  const { error } = await supabase.from('portees').upsert({ portee_id: pid, ...champs }, { onConflict: 'portee_id' });
  return error ? error.message : null;
}
