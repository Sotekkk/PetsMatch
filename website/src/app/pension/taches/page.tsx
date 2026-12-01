'use client';
// Pension : tâches de protocole du jour et en retard (séjours en cours),
// à valider ou à attribuer à un employé. Ouverte depuis la notification
// « Protocoles du jour » et le tableau de bord pension.
// Miroir appli : lib/pages/pro/pension_taches_jour_page.dart.
import { useEffect } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { usePensionAccess } from '@/hooks/usePensionAccess';
import { useActiveProfile } from '@/hooks/useActiveProfile';
import TachesPensionJour from '@/components/pension/TachesPensionJour';

export default function PensionTachesPage() {
  const { user, isPension, loading } = usePensionAccess();
  const activeProfileId = useActiveProfile();
  const router = useRouter();
  useEffect(() => { if (!loading && !user) router.push('/connexion'); }, [loading, user, router]);
  if (loading || !user) return <div className="p-8 text-center text-gray-400">Chargement…</div>;
  if (!isPension) return <div className="p-8 text-center text-gray-500">Réservé aux pensions.</div>;
  return (
    <div className="max-w-2xl mx-auto px-4 py-6" style={{ fontFamily: 'Galey, sans-serif' }}>
      <div className="flex items-center gap-3 mb-1">
        <h1 className="flex-1 text-xl font-bold text-[#1E2025]">Tâches des protocoles</h1>
        <Link href="/elevage/planning?profilSource=pension" className="text-sm font-semibold text-[#0C5C6C] hover:underline">Protocoles →</Link>
      </div>
      <p className="text-sm text-gray-500 mb-4">Aujourd&apos;hui et en retard, pour les pensionnaires présents. Validez-les ou attribuez-les à un employé.</p>
      <TachesPensionJour proUid={user.uid} proProfileId={activeProfileId || null} monUid={user.uid} monProfileId={activeProfileId || null} />
    </div>
  );
}
