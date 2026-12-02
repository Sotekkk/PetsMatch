import 'package:flutter_test/flutter_test.dart';
import 'package:PetsMatch/utils/acquereur_identite.dart';

// Formulaire de cession, étape 2 : champs et règles selon la qualité.
void main() {
  const adresse = '12 rue des Lilas, 75001 Paris';

  test('particulier : personne physique, prénom + nom obligatoires', () {
    const i = IdentiteAcquereur(qualite: 'particulier', prenom: 'Léa', nom: 'Martin',
        email: 'lea@exemple.fr', tel: '0600000000', adresse: adresse);
    expect(i.morale, isFalse);
    expect(nomAffiche(i), 'Léa Martin');
    expect(erreurIdentite(i), isNull);
    expect(erreurIdentite(const IdentiteAcquereur(qualite: 'particulier', nom: 'Martin',
        email: 'a@b.fr', tel: '06', adresse: adresse)), isNotNull);
  });

  test('éleveur : la structure est l\'identité principale, le responsable est facultatif', () {
    const sansResponsable = IdentiteAcquereur(qualite: 'eleveur', raisonSociale: 'Élevage du Val',
        email: 'contact@elevage.fr', tel: '0600000000', adresse: adresse);
    expect(erreurIdentite(sansResponsable), isNull);
    expect(nomAffiche(sansResponsable), 'Élevage du Val');
    expect(mentionsComplementaires(sansResponsable), isEmpty);
    expect(erreurIdentite(const IdentiteAcquereur(qualite: 'refuge', raisonSociale: 'Refuge des Collines',
        email: 'a@refuge.fr', tel: '0600000000', adresse: adresse)), isNull);
    const i = IdentiteAcquereur(qualite: 'eleveur', raisonSociale: 'Élevage des Grands Prés',
        prenom: 'Jean', nom: 'Dupont', siret: '123 456 789 00012',
        email: 'contact@elevage.fr', tel: '0600000000', adresse: adresse);
    expect(i.morale, isTrue);
    expect(nomAffiche(i), 'Élevage des Grands Prés');
    expect(erreurIdentite(i), isNull);
    expect(mentionsComplementaires(i), 'Représenté par Jean Dupont · SIRET 123 456 789 00012');
    expect(contactDepuisIdentite(i)['siret'], '12345678900012');
    expect(metadataIdentite(i)['acquereur_nom'], 'Élevage des Grands Prés');
  });

  test('refuge : nom obligatoire, SIRET / RNA facultatifs mais vérifiés', () {
    const base = IdentiteAcquereur(qualite: 'refuge', prenom: 'Anne', nom: 'Roy',
        email: 'a@refuge.fr', tel: '0600000000', adresse: adresse);
    expect(erreurIdentite(base), contains('Nom du refuge'));
    const ok = IdentiteAcquereur(qualite: 'refuge', raisonSociale: 'Refuge des Collines', rna: 'w123456789',
        prenom: 'Anne', nom: 'Roy', email: 'a@refuge.fr', tel: '0600000000', adresse: adresse);
    expect(erreurIdentite(ok), isNull);
    expect(contactDepuisIdentite(ok)['rna'], 'W123456789');
    const rnaFaux = IdentiteAcquereur(qualite: 'refuge', raisonSociale: 'Refuge', rna: '1234',
        prenom: 'Anne', nom: 'Roy', email: 'a@refuge.fr', tel: '06', adresse: adresse);
    expect(erreurIdentite(rnaFaux), contains('RNA'));
  });

  test('autre : personne physique par défaut, personne morale au choix', () {
    expect(typePersonneDe('autre'), 'physique');
    expect(typePersonneDe('autre', 'morale'), 'morale');
    expect(libellesIdentite('autre', 'morale').adresse, 'Adresse du siège');
    expect(libellesIdentite('autre').structure, isEmpty);
  });

  test('anciennes données : nom de structure sans prénom repris comme raison sociale', () {
    expect(identiteDepuisAncienne('eleveur', null, 'Élevage du Val'), ('', '', 'Élevage du Val'));
    expect(identiteDepuisAncienne('eleveur', 'Jean', 'Dupont'), ('Jean', 'Dupont', ''));
    expect(identiteDepuisAncienne('particulier', '', 'Martin'), ('', 'Martin', ''));
  });

  test('re-cession (don / abandon) : seule l\'identité principale est exigée', () {
    expect(erreurIdentite(const IdentiteAcquereur(qualite: 'particulier', nom: 'Martin'), reCession: true), isNull);
    expect(erreurIdentite(const IdentiteAcquereur(qualite: 'refuge', raisonSociale: 'SPA'), reCession: true), isNull);
  });
}
