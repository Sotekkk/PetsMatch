'use client';
// Favoris des collectes (table collectes_favoris) — liste, ajout / retrait.

import { useCallback, useEffect, useState } from 'react';
import { useRouter } from 'next/navigation';
import { supabase } from '@/lib/supabase';
import { useAuth } from '@/lib/auth-context';

export function useFavorisCollectes() {
  const { user, activeProfileId } = useAuth();
  const router = useRouter();
  const [favoris, setFavoris] = useState<Set<string>>(new Set());

  useEffect(() => {
    if (!user) { setFavoris(new Set()); return; }
    supabase.from('collectes_favoris').select('collecte_id').eq('user_uid', user.uid)
      .then(({ data }) => setFavoris(new Set((data ?? []).map(r => String(r.collecte_id)))));
  }, [user]);

  const basculer = useCallback(async (id: string) => {
    if (!user) { router.push('/connexion'); return; }
    const etait = favoris.has(id);
    setFavoris(f => { const n = new Set(f); if (etait) n.delete(id); else n.add(id); return n; });
    const { error } = etait
      ? await supabase.from('collectes_favoris').delete().eq('user_uid', user.uid).eq('collecte_id', id)
      : await supabase.from('collectes_favoris').insert({ user_uid: user.uid, collecte_id: id, profile_id: activeProfileId ?? null });
    if (error) setFavoris(f => { const n = new Set(f); if (etait) n.add(id); else n.delete(id); return n; });
  }, [user, activeProfileId, favoris, router]);

  return { favoris, basculer };
}
