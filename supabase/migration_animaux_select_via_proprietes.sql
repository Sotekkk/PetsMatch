-- Règle de lecture animaux_select_via_proprietes : créée à l'origine dans
-- l'éditeur Supabase, hors dépôt — recréée ici À L'IDENTIQUE pour être suivie.
-- Aucun changement de comportement.
--
-- Ce qu'elle fait : on voit une fiche animal dès qu'on voit une ligne de
-- propriété de cet animal. Elle n'est PAS ouverte à tous : la sous-requête
-- sur animaux_proprietes passe elle-même par la règle de cette table
-- (ap_owner_or_cogerant_or_principal_or_employe_select) — chacun n'y voit que
-- ses lignes (les siennes, celles de son élevage en cogérance / comme employé,
-- celles des animaux dont il est propriétaire principal).
-- Elle sert à voir les animaux dont on a EU la propriété (date_fin posée) :
-- les cédés de l'élevage / de l'association, y compris les fiches rattachées
-- par l'import I-CAD (migration_icad_rattachement_historique.sql).
-- Vérifié sur le staging le 02/12 : un compte sans lien voit 4 fiches sur 131
-- (reproducteurs publics, autre règle), un éleveur 9.
-- Ne pas supprimer sans remplacer cet accès aux cédés.
BEGIN;

DROP POLICY IF EXISTS animaux_select_via_proprietes ON public.animaux;
CREATE POLICY animaux_select_via_proprietes ON public.animaux
  AS PERMISSIVE FOR SELECT TO public
  USING (EXISTS (SELECT 1 FROM public.animaux_proprietes ap WHERE ap.animal_id = animaux.id));

COMMENT ON POLICY animaux_select_via_proprietes ON public.animaux IS
  'Lecture des fiches dont on a (ou a eu) la propriété — cédés compris. Filtrée par la règle d''animaux_proprietes : pas ouverte à tous. Voir supabase/migration_animaux_select_via_proprietes.sql.';

COMMIT;
