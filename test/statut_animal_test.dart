import 'package:flutter_test/flutter_test.dart';
import 'package:PetsMatch/utils/portee_suivi.dart';
import 'package:PetsMatch/utils/reproducteurs.dart';
import 'package:PetsMatch/utils/statut_animal.dart';

// Cas du cahier de recette (destination / présence / statut commercial).
void main() {
  const portee = 'portee_ayana';
  Map<String, dynamic> chiot(String nom, String sexe, {String statut = 'present', String? destination, bool repro = false, bool retraite = false}) => {
        'id': nom, 'nom': nom, 'sexe': sexe, 'statut': statut, 'portee_id': portee,
        'destination': destination, 'reproducteur': repro, 'is_retraite': retraite,
      };

  test('chiot disponible : bébés, réservable', () {
    final a = chiot('Perle', 'femelle', destination: 'vente');
    expect(estAPlacer(a), isTrue);
    expect(commercialDe(a), 'disponible');
    expect(estDansReproducteurs(a), isFalse);
  });

  test('chiot réservé : bébés, statut réservé', () {
    final a = chiot('Loki', 'male', statut: 'reserve', destination: 'vente');
    expect(estAPlacer(a), isTrue);
    expect(libelleCommercial(a), 'Réservé');
  });

  test('Bulle, conservée pour la reproduction : reproductrice future, non commercialisable, présente', () {
    final bulle = chiot('Bulle', 'femelle', destination: 'futur_reproducteur', repro: true);
    expect(estAPlacer(bulle), isFalse, reason: 'retirée de la vue Bébés');
    expect(estDansReproducteurs(bulle), isTrue);
    expect(commercialDe(bulle), 'non_commercialisable');
    expect(presenceDe(bulle), 'present');
    expect(libelleDestination(bulle), 'Future reproductrice');
    expect(estReproducteurEligible(bulle), isFalse, reason: 'pas encore active : pas de saillie');
    expect(situationChiot(bulle).$1, 'Future reproductrice', reason: 'jamais « Disponible » dans sa portée');
  });

  test('ancienne donnée sans destination : « Reproducteur » coché = reproducteur actif', () {
    final a = chiot('Rex', 'male', repro: true);
    expect(destinationDe(a), 'reproducteur');
    expect(estReproducteurEligible(a), isTrue);
    expect(libelleDestination(a), 'Reproducteur');
  });

  test('reproductrice active : accordée au féminin, éligible', () {
    final a = chiot('Ayana', 'femelle', destination: 'reproducteur', repro: true);
    expect(libelleDestination(a), 'Reproductrice');
    expect(estReproducteurEligible(a), isTrue);
  });

  test('reproducteur retraité : statut retraité, plus éligible aux saillies', () {
    final a = chiot('Max', 'male', destination: 'retraite', repro: true, retraite: true);
    expect(libelleDestination(a), 'Retraité');
    expect(estReproducteurEligible(a), isFalse);
  });

  test('Wolf : réservé, non destiné à la reproduction, aucune mention retraité', () {
    final wolf = chiot('Wolf', 'male', statut: 'reserve', destination: 'vente');
    expect(estDansReproducteurs(wolf), isFalse);
    expect(libelleDestination(wolf), isNot(contains('Retrait')));
    expect(libelleCommercial(wolf), 'Réservé');
    expect(presenceDe(wolf), 'present');
    // « Mettre à la retraite » n'est jamais proposé à un chiot non reproducteur.
    expect(changementsDestination(wolf).map((c) => c.$1), isNot(contains('retraite')));
  });

  test('chiot cédé / décédé : exclus des présents et des disponibilités', () {
    final cede = chiot('Plume', 'femelle', statut: 'sorti', destination: 'vente');
    final mort = chiot('Lune', 'femelle', statut: 'decede', destination: 'vente');
    expect(commercialDe(cede), 'cede');
    expect(commercialDe(mort), 'non_commercialisable');
    expect(estPresent(cede), isFalse);
    expect(estPresent(mort), isFalse);
    expect(changementsDestination(mort), isEmpty);
  });

  test('effectifs : un chiot conservé ne change pas le total, seulement la répartition', () {
    final avant = [
      chiot('Bulle', 'femelle', destination: 'vente'),
      chiot('Wolf', 'male', statut: 'reserve', destination: 'vente'),
      chiot('Perle', 'femelle', destination: 'vente'),
      chiot('Plume', 'femelle', statut: 'sorti', destination: 'vente'),
      chiot('Lune', 'femelle', statut: 'decede', destination: 'vente'),
    ];
    final apres = [...avant]..[0] = chiot('Bulle', 'femelle', destination: 'futur_reproducteur', repro: true);
    final a = compteurs(avant), b = compteurs(apres);
    expect([a.nes, a.presents, a.disponibles, a.reserves, a.conserves, a.cedes, a.decedes], [5, 3, 2, 1, 0, 1, 1]);
    expect([b.nes, b.presents, b.disponibles, b.reserves, b.conserves, b.cedes, b.decedes], [5, 3, 1, 1, 1, 1, 1]);
    // Sous-ensembles des présents : jamais additionnés au total.
    expect(b.disponibles + b.reserves + b.conserves, b.presents);
    expect(b.presents + b.cedes + b.decedes, b.nes);
  });

  test('situation des chiots sortis : cédé avec date, décédé', () {
    expect(situationChiot({...chiot('Plume', 'femelle', statut: 'sorti'), 'date_sortie': '2026-11-20'}).$1, 'Cédée le 20/11/2026');
    expect(situationChiot(chiot('Lune', 'femelle', statut: 'decede')).$2, TonSituation.decede);
  });

  test('annonce depuis une portée de 6 : seuls les 3 disponibles sont proposables', () {
    final portee6 = [
      chiot('A', 'male', destination: 'vente'),
      chiot('B', 'femelle', destination: 'vente'),
      chiot('C', 'male', destination: 'vente'),
      chiot('D', 'femelle', statut: 'reserve', destination: 'vente'),
      chiot('E', 'male', statut: 'reserve', destination: 'vente'),
      chiot('Bulle', 'femelle', destination: 'futur_reproducteur', repro: true),
    ];
    final proposables = portee6.where((c) => commercialDe(c) == 'disponible').map((c) => c['nom']).toList();
    expect(proposables, ['A', 'B', 'C']);
    // Le conservé n'est ni réservé, ni cédé, ni retraité : il reste présent, hors vente.
    final bulle = portee6.last;
    expect(commercialDe(bulle), 'non_commercialisable');
    expect(presenceDe(bulle), 'present');
    expect(libelleDestination(bulle), isNot(contains('Retrait')));
  });
}
