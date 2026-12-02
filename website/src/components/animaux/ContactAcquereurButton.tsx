'use client';

import { useState } from 'react';
import { fetchContactAcquereur, fetchContactReservation, saveContactAcquereurManuel, saveContactReservation, waPhone, type ContactAcquereur } from '@/lib/contact-acquereur';

interface AnimalRef {
  id: string;
  nom?: string;
  uid_acquereur?: string | null;
  destinataire_nom?: string | null;
  statut?: string | null;
}

/**
 * Bouton compact « coordonnées » : au clic, charge et affiche les coordonnées
 * du propriétaire (animal cédé) ou du futur propriétaire (animal réservé :
 * fiche client de la réservation, reprise à la cession) — nom, téléphone,
 * email, adresse — + actions rapides (appeler, WhatsApp, email).
 *
 * Si le client n'a pas (ou plus) de compte PetsMatch actif, les coordonnées
 * sont modifiables (info reçue autrement que par l'appli).
 * Miroir appli : ContactAcquereurButton (acquereur_contact.dart).
 */
export default function ContactAcquereurButton({ animal, className = '', variante = 'icone', onOuvert }: {
  animal: AnimalRef; className?: string;
  /** 'menu' : ligne de menu texte ; 'bouton' : icône + libellé (fiche portée). */
  variante?: 'icone' | 'menu' | 'bouton';
  onOuvert?: () => void;
}) {
  const [loading, setLoading] = useState(false);
  const [open, setOpen] = useState(false);
  const [contact, setContact] = useState<ContactAcquereur | null>(null);
  const [editable, setEditable] = useState(false);
  const [editing, setEditing] = useState(false);
  const [form, setForm] = useState<ContactAcquereur>({});
  const [saving, setSaving] = useState(false);
  const [erreur, setErreur] = useState('');
  const [reservationId, setReservationId] = useState<string | null>(null);
  const reserve = animal.statut === 'reserve';
  const libelle = reserve ? 'Futur propriétaire' : 'Propriétaire';

  async function handleOpen() {
    setLoading(true);
    try {
      const r = reserve ? await fetchContactReservation(animal.id) : { ...(await fetchContactAcquereur(animal)), reservationId: null };
      const { contact: c, editable: e } = r;
      setReservationId(r.reservationId);
      setContact(c);
      setEditable(reserve ? e && !!r.reservationId : e);
      setErreur('');
      setForm(c);
      setEditing(false);
      setOpen(true);
    } finally {
      setLoading(false);
    }
  }

  async function handleSave() {
    setSaving(true);
    try {
      const cleaned: ContactAcquereur = {};
      (Object.keys(form) as (keyof ContactAcquereur)[]).forEach(k => {
        const v = (form[k] ?? '').trim();
        if (v) cleaned[k] = v;
      });
      if (reserve && reservationId) await saveContactReservation(reservationId, cleaned);
      else await saveContactAcquereurManuel(animal.id, cleaned);
      setContact(cleaned);
      setEditing(false);
    } catch (e) {
      setErreur(`Enregistrement impossible : ${(e as Error).message}`);
    } finally {
      setSaving(false);
    }
  }

  const nomComplet = contact ? [contact.prenom, contact.nom].filter(Boolean).join(' ') : '';
  const aucune = !!contact && !nomComplet && !contact.raison_sociale && !contact.tel && !contact.email && !contact.adresse;

  return (
    <>
      {variante === 'menu' ? (
        <button type="button" onClick={async () => { await handleOpen(); onOuvert?.(); }} disabled={loading}
          className={`w-full text-left px-3 py-2 text-sm text-[#1F2A2E] hover:bg-gray-50 disabled:opacity-50 ${className}`}>
          {loading ? 'Chargement…' : libelle}
        </button>
      ) : variante === 'bouton' ? (
        <button type="button" onClick={handleOpen} disabled={loading}
          className={`inline-flex items-center gap-1.5 h-8 px-2.5 rounded-md text-xs font-semibold text-[#0C5C6C] hover:bg-[#0C5C6C]/10 transition-colors disabled:opacity-50 ${className}`}>
          <svg className="w-4 h-4" fill="none" stroke="currentColor" strokeWidth={1.6} viewBox="0 0 24 24" aria-hidden>
            <path strokeLinecap="round" strokeLinejoin="round" d="M2.25 6.75c0 8.28 6.72 15 15 15h2.25a2.25 2.25 0 002.25-2.25v-1.37c0-.52-.35-.97-.85-1.09l-4.42-1.1a1.12 1.12 0 00-1.17.42l-.97 1.29a1.12 1.12 0 01-1.21.38 12.04 12.04 0 01-7.14-7.14 1.12 1.12 0 01.38-1.21l1.29-.97c.36-.27.52-.73.42-1.17l-1.1-4.42a1.13 1.13 0 00-1.09-.85H4.5A2.25 2.25 0 002.25 4.5v2.25z" />
          </svg>
          {loading ? 'Chargement…' : libelle}
        </button>
      ) : (
        <button type="button" onClick={handleOpen} disabled={loading}
          title={`Coordonnées — ${libelle}`} aria-label={`Coordonnées — ${libelle}`}
          className={`shrink-0 w-8 h-8 rounded-md flex items-center justify-center text-[#0C5C6C] hover:bg-[#0C5C6C]/10 transition-colors disabled:opacity-50 ${className}`}>
          {loading ? '…' : (
            <svg className="w-4 h-4" fill="none" stroke="currentColor" strokeWidth={1.6} viewBox="0 0 24 24" aria-hidden>
              <path strokeLinecap="round" strokeLinejoin="round" d="M2.25 6.75c0 8.28 6.72 15 15 15h2.25a2.25 2.25 0 002.25-2.25v-1.37c0-.52-.35-.97-.85-1.09l-4.42-1.1a1.12 1.12 0 00-1.17.42l-.97 1.29a1.12 1.12 0 01-1.21.38 12.04 12.04 0 01-7.14-7.14 1.12 1.12 0 01.38-1.21l1.29-.97c.36-.27.52-.73.42-1.17l-1.1-4.42a1.13 1.13 0 00-1.09-.85H4.5A2.25 2.25 0 002.25 4.5v2.25z" />
            </svg>
          )}
        </button>
      )}

      {open && contact && (
        <div className="fixed inset-0 z-50 flex items-end sm:items-center justify-center bg-black/40 sm:p-4"
          onClick={() => setOpen(false)}>
          <div className="bg-white rounded-t-2xl sm:rounded-2xl w-full sm:max-w-sm p-5 max-h-[85vh] overflow-y-auto"
            onClick={e => e.stopPropagation()}>
            <div className="flex items-center justify-between mb-1">
              <h3 className="font-bold text-[#1F2A2E] text-base" style={{ fontFamily: 'Galey, sans-serif' }}>
                {libelle} — {animal.nom ?? 'Animal'}
              </h3>
              {editable && !editing && (
                <button onClick={() => setEditing(true)} className="text-xs font-semibold text-[#0C5C6C] shrink-0">
                  Modifier
                </button>
              )}
            </div>
            {editable && (
              <p className="text-[11px] text-gray-400 mb-3">
                {reserve
                  ? 'Fiche client de la réservation : reprise automatiquement à la cession.'
                  : editing
                    ? "Le propriétaire n'a pas (ou plus) de compte actif — corrigez si vous avez une info plus récente."
                    : 'Propriétaire sans compte actif : coordonnées modifiables si besoin.'}
              </p>
            )}

            {erreur && <p className="text-xs text-red-600 mb-2" role="alert">{erreur}</p>}
            {editing ? (
              <div className="space-y-2 mb-4">
                {(contact?.raison_sociale || form.raison_sociale) && (
                  <input value={form.raison_sociale ?? ''} onChange={e => setForm(f => ({ ...f, raison_sociale: e.target.value }))}
                    placeholder="Raison sociale" className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm" />
                )}
                <div className="grid grid-cols-2 gap-2">
                  <input value={form.prenom ?? ''} onChange={e => setForm(f => ({ ...f, prenom: e.target.value }))}
                    placeholder="Prénom" className="border border-gray-200 rounded-xl px-3 py-2 text-sm" />
                  <input value={form.nom ?? ''} onChange={e => setForm(f => ({ ...f, nom: e.target.value }))}
                    placeholder="Nom" className="border border-gray-200 rounded-xl px-3 py-2 text-sm" />
                </div>
                <input value={form.tel ?? ''} onChange={e => setForm(f => ({ ...f, tel: e.target.value }))}
                  placeholder="Téléphone" className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm" />
                <input value={form.email ?? ''} onChange={e => setForm(f => ({ ...f, email: e.target.value }))}
                  placeholder="Email" className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm" />
                <input value={form.adresse ?? ''} onChange={e => setForm(f => ({ ...f, adresse: e.target.value }))}
                  placeholder="Adresse" className="w-full border border-gray-200 rounded-xl px-3 py-2 text-sm" />
                <div className="flex gap-2 pt-1">
                  <button onClick={() => { setForm(contact); setEditing(false); }} disabled={saving}
                    className="flex-1 border border-gray-200 text-gray-600 text-sm font-semibold py-2 rounded-xl disabled:opacity-50">
                    Annuler
                  </button>
                  <button onClick={handleSave} disabled={saving}
                    className="flex-1 bg-[#0C5C6C] text-white text-sm font-semibold py-2 rounded-xl disabled:opacity-50">
                    {saving ? '…' : 'Enregistrer'}
                  </button>
                </div>
              </div>
            ) : aucune ? (
              <p className="text-sm text-gray-500 mb-4">{reserve && !reservationId ? 'Aucune réservation active pour cet animal.' : 'Aucune coordonnée enregistrée pour cet animal.'}</p>
            ) : (
              <div className="rounded-xl bg-gray-50 border border-gray-200 p-3 text-sm space-y-1 mb-4">
                {contact.raison_sociale && <p><span className="text-gray-500">Structure : </span>{contact.raison_sociale}</p>}
                {nomComplet && <p><span className="text-gray-500">{contact.raison_sociale ? 'Représentant : ' : 'Nom : '}</span>{nomComplet}</p>}
                {contact.siret && <p><span className="text-gray-500">SIRET : </span>{contact.siret}</p>}
                {contact.rna && <p><span className="text-gray-500">RNA : </span>{contact.rna}</p>}
                {contact.tel && <p><span className="text-gray-500">Téléphone : </span><a href={`tel:${contact.tel}`} className="hover:underline">{contact.tel}</a></p>}
                {contact.email && <p><span className="text-gray-500">Email : </span><a href={`mailto:${contact.email}`} className="hover:underline break-all">{contact.email}</a></p>}
                {contact.adresse && (
                  <p><span className="text-gray-500">Adresse : </span><a href={`https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(contact.adresse)}`}
                    target="_blank" rel="noopener noreferrer" className="hover:underline">{contact.adresse}</a></p>
                )}
              </div>
            )}

            {!editing && (
              <div className="flex flex-wrap gap-2">
                {contact.tel && (
                  <a href={`tel:${contact.tel}`}
                    className="px-3.5 py-2 rounded-xl text-xs font-bold text-[#0C5C6C] bg-[#0C5C6C]/10 border border-[#0C5C6C]/30">
                    Appeler
                  </a>
                )}
                {contact.tel && (
                  <a href={`https://wa.me/${waPhone(contact.tel)}`} target="_blank" rel="noopener noreferrer"
                    className="px-3.5 py-2 rounded-xl text-xs font-bold text-[#1a9e4b] bg-[#25D366]/10 border border-[#25D366]/40">
                    WhatsApp
                  </a>
                )}
                {contact.email && (
                  <a href={`mailto:${contact.email}`}
                    className="px-3.5 py-2 rounded-xl text-xs font-bold text-[#EA4335] bg-[#EA4335]/10 border border-[#EA4335]/30">
                    Email
                  </a>
                )}
              </div>
            )}
            <button onClick={() => setOpen(false)} className="mt-4 w-full text-xs text-gray-500 py-2">Fermer</button>
          </div>
        </div>
      )}
    </>
  );
}
