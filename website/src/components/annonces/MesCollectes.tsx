'use client';
// Collectes & solidarité de l'association active, intégrées à « Mes
// annonces » (troisième catégorie). Brouillon, publication, modification,
// suspension, clôture et historique des collectes terminées.
// Miroir appli : lib/pages/annonces/collectes/mes_collectes_liste.dart.

import { useCallback, useEffect, useState } from 'react';
import { useAuth } from '@/lib/auth-context';
import { supabase } from '@/lib/supabase';
import { Puce } from '@/components/dashboard/kit';
import { CarteAnnonce, EtatVide, Chargement, correspondRecherche, TEINTES_STATUT, type ActionAnnonce } from '@/components/annonces/GestionAnnonces';
import {
  SELECT_COLLECTE, TYPES_COLLECTE, besoinsTries, estEnCours, estTerminee, euros, jaugeFinanciere,
  libelleStatut, messageErreurCollecte, nombre, teinteStatut, type Collecte, type StatutCollecte,
} from '@/lib/collectes';

/** `statut` : filtre commun de la page — 'toutes', 'disponible' (en cours), 'pause' (suspendues), 'cede' (terminées). */
export default function MesCollectes({ statut = 'toutes', recherche = '', onCompte }: { statut?: string; recherche?: string; onCompte?: (n: number) => void }) {
  const { user, activeProfileId } = useAuth();
  const [rows, setRows] = useState<Collecte[] | null>(null);
  const [busy, setBusy] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!user || !activeProfileId) return;
    const { data } = await supabase.from('collectes').select(SELECT_COLLECTE)
      .eq('uid', user.uid).eq('profile_id', activeProfileId).order('created_at', { ascending: false });
    setRows((data ?? []) as Collecte[]);
  }, [user, activeProfileId]);

  useEffect(() => { load(); }, [load]);
  useEffect(() => { if (rows) onCompte?.(rows.length); }, [rows, onCompte]);

  async function changerStatut(c: Collecte, s: StatutCollecte, confirmation?: string) {
    if (confirmation && !confirm(confirmation)) return;
    setBusy(c.id);
    const { error } = await supabase.from('collectes').update({ statut: s }).eq('id', c.id);
    setBusy(null);
    if (error) { alert(messageErreurCollecte(error.message)); return; }
    load();
  }
  async function supprimer(c: Collecte) {
    if (!confirm('Supprimer définitivement ce brouillon ?')) return;
    setBusy(c.id);
    const { error } = await supabase.from('collectes').delete().eq('id', c.id);
    setBusy(null);
    if (error) { alert(messageErreurCollecte(error.message)); return; }
    setRows(r => (r ?? []).filter(x => x.id !== c.id));
  }

  if (rows === null) return <Chargement />;
  const garde = (c: Collecte) => {
    if (statut === 'disponible') return estEnCours(c);
    if (statut === 'pause') return c.statut === 'suspendue';
    if (statut === 'cede') return estTerminee(c);
    return true;
  };
  const liste = rows.filter(garde).filter(c => correspondRecherche(recherche, c.titre, TYPES_COLLECTE[c.type_collecte]?.libelle));

  if (liste.length === 0) {
    if (rows.length === 0) return null; // « Aucune annonce » est affiché par la rubrique.
    return <EtatVide icone="solidarite" texte={recherche.trim() ? 'Aucune collecte ne correspond à la recherche.' : 'Aucune collecte avec ce statut.'} />;
  }

  return (
    <div className="space-y-3">
      {liste.map(c => {
        const t = TEINTES_STATUT[teinteStatut(c)];
        const terminee = estTerminee(c);
        const jauge = jaugeFinanciere(c);
        const besoins = besoinsTries(c);
        const recu = besoins.reduce((s, b) => s + Number(b.quantite_recue ?? 0), 0);
        const cherche = besoins.reduce((s, b) => s + Number(b.quantite_recherchee ?? 0), 0);
        const voir = `/annonces/collectes/${c.id}`;
        const modifier = `/annonces/collectes/creer?edit=${c.id}`;
        const menu: ActionAnnonce[] = [];
        if (c.statut === 'brouillon') {
          menu.push({ label: 'Publier', icone: 'lecture', disabled: busy === c.id, onClick: () => changerStatut(c, 'publiee') });
          menu.push({ label: 'Supprimer', icone: 'corbeille', danger: true, disabled: busy === c.id, onClick: () => supprimer(c) });
        } else if (c.statut !== 'cloturee') {
          menu.push(c.statut === 'suspendue'
            ? { label: 'Reprendre la collecte', icone: 'lecture', disabled: busy === c.id, onClick: () => changerStatut(c, 'publiee') }
            : { label: 'Suspendre', icone: 'pause', disabled: busy === c.id, onClick: () => changerStatut(c, 'suspendue') });
          menu.push({ label: 'Clôturer', icone: 'valide', disabled: busy === c.id,
            onClick: () => changerStatut(c, 'cloturee', 'Clôturer cette collecte ? Elle passera dans l’historique des collectes terminées et ne pourra plus recevoir de dons.') });
        }
        return (
          <CarteAnnonce key={c.id} href={voir} photo={c.photos?.[0]} iconeVide="solidarite"
            titre={c.titre}
            sousTitre={TYPES_COLLECTE[c.type_collecte]?.libelle}
            etiquettes={<>
              <Puce texte={libelleStatut(c)} fg={t.fg} bg={t.bg} point />
              {c.masquee_moderation && <Puce texte="Masquée (signalements)" fg="#B91C1C" bg="#FEF2F2" />}
            </>}
            prix={c.type_collecte === 'financiere'
              ? (jauge ? `${euros(jauge.collecte)} sur ${euros(jauge.objectif)}` : c.objectif_montant ? `Objectif ${euros(c.objectif_montant)}` : null)
              : cherche > 0 ? `${nombre(recu)} / ${nombre(cherche)} reçus` : null}
            indicateurs={[
              { icone: 'oeil', texte: `${c.vues ?? 0} vue${(c.vues ?? 0) > 1 ? 's' : ''}` },
              ...(c.date_fin ? [{ icone: 'calendrier', texte: `Fin le ${new Date(c.date_fin).toLocaleDateString('fr-FR')}` }] : []),
              ...(c.created_at ? [{ icone: 'horloge', texte: new Date(c.created_at).toLocaleDateString('fr-FR') }] : []),
            ]}
            principales={[
              { label: c.statut === 'brouillon' ? 'Aperçu' : 'Voir et gérer', icone: 'oeil', href: voir },
              ...(terminee ? [] : [{ label: 'Modifier', icone: 'crayon', href: modifier }]),
            ]}
            menu={menu} />
        );
      })}
    </div>
  );
}
