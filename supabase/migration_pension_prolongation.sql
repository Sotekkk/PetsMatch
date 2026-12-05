-- Pension : demande de prolongation d'un séjour accepté (au lieu d'une
-- seconde demande qui chevaucherait le séjour). Une prolongation est une
-- ligne pension_demandes de type 'prolongation' qui pointe vers la demande
-- d'origine ; acceptée, elle repousse la date de départ du séjour existant
-- (pas de second séjour, pas de second contrat) — /api/pension/sejour.
BEGIN;

ALTER TABLE public.pension_demandes ADD COLUMN IF NOT EXISTS type_demande text NOT NULL DEFAULT 'sejour';
ALTER TABLE public.pension_demandes DROP CONSTRAINT IF EXISTS pension_demandes_type_check;
ALTER TABLE public.pension_demandes ADD CONSTRAINT pension_demandes_type_check
  CHECK (type_demande IN ('sejour', 'prolongation'));
ALTER TABLE public.pension_demandes ADD COLUMN IF NOT EXISTS prolonge_demande_id uuid
  REFERENCES public.pension_demandes(id) ON DELETE CASCADE;
CREATE INDEX IF NOT EXISTS pension_demandes_animal_idx ON public.pension_demandes (animal_id, statut, date_arrivee);

COMMIT;
