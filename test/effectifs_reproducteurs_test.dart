import 'package:flutter_test/flutter_test.dart';
import 'package:PetsMatch/utils/statut_animal.dart';

// Mes animaux › Présents : effectifs reproducteurs distincts (cas One-one, Ramy).
void main() {
  Map<String, dynamic> animal(String nom, {String sexe = 'femelle', String statut = 'present', String? destination,
          bool repro = false, bool retraite = false, bool? sterilise, String? portee}) =>
      {'id': nom, 'nom': nom, 'sexe': sexe, 'statut': statut, 'destination': destination,
       'reproducteur': repro, 'is_retraite': retraite, 'sterilise': sterilise, 'portee_id': portee};

  final oneOne = animal('One-one', destination: 'retraite', repro: true, retraite: true, sterilise: false);
  final ramy = animal('Ramy', destination: 'retraite', repro: true, retraite: true);
  final ayana = animal('Ayana', destination: 'reproducteur', repro: true, sterilise: false);
  final bulle = animal('Bulle', destination: 'futur_reproducteur', repro: true, portee: 'p1');
  final lilo = animal('Lilo', destination: 'conserve', sterilise: true);
  final perle = animal('Perle', destination: 'vente', portee: 'p1');
  final rex = animal('Rex', sexe: 'male', destination: 'reproducteur', repro: true, sterilise: true);
  final plume = animal('Plume', statut: 'sorti', destination: 'reproducteur', repro: true);

  test('One-one et Ramy, retraitées : hors reproducteurs actifs, dans Retraités, toujours présentes', () {
    for (final a in [oneOne, ramy]) {
      expect(dansCategorie(a, 'actifs'), isFalse, reason: a['nom']);
      expect(dansCategorie(a, 'retraites'), isTrue, reason: a['nom']);
      expect(presenceDe(a), 'present');
      expect(estReproducteurActif(a), isFalse);
      expect(libelleStatutReproducteur(a), 'Retraitée');
    }
  });

  test('reproducteurs actifs : ni futurs, ni retraités, ni stérilisés, ni compagnie', () {
    final tous = [oneOne, ramy, ayana, bulle, lilo, perle, rex];
    expect(tous.where((a) => dansCategorie(a, 'actifs')).map((a) => a['nom']), ['Ayana']);
    expect(tous.where((a) => dansCategorie(a, 'futurs')).map((a) => a['nom']), ['Bulle']);
    expect(tous.where((a) => dansCategorie(a, 'compagnie')).map((a) => a['nom']), ['Lilo']);
    expect(tous.where((a) => dansCategorie(a, 'jeunes')).map((a) => a['nom']), ['Perle']);
    // Stérilisé encore marqué reproducteur (donnée ancienne) : compté en retraité.
    expect(statutReproducteurDe(rex), 'retraite');
  });

  test('compteurs : présents seulement, sous-ensembles distincts', () {
    final c = compteursEffectifs([oneOne, ramy, ayana, bulle, lilo, perle, rex, plume]);
    expect(c, {'tous': 7, 'actifs': 1, 'futurs': 1, 'retraites': 3, 'compagnie': 1, 'jeunes': 1});
  });

  test('stérilisation : statuts proposés et plus de retour vers la reproduction', () {
    expect(destinationsApresSterilisation(ayana).map((o) => o.$1), ['retraite', 'conserve']);
    expect(destinationsApresSterilisation(bulle).map((o) => o.$1), ['conserve']);
    expect(destinationsApresSterilisation(oneOne), isEmpty);
    expect(changementsDestination(lilo).map((c) => c.$1), isNot(contains('reproducteur')));
    expect(changementsDestination(lilo).map((c) => c.$1), isNot(contains('futur_reproducteur')));
  });

  test('statut de stérilisation : stérilisé, non stérilisé, non renseigné', () {
    expect(libelleSterilisation(lilo), 'Stérilisée');
    expect(libelleSterilisation(oneOne), 'Non stérilisée');
    expect(libelleSterilisation(ramy), 'Non renseigné');
  });

  group('âge minimal d\'une reproductrice (12 mois)', () {
    final ref = DateTime(2026, 12, 2);
    String ilYa(int mois) => DateTime(ref.year, ref.month - mois, ref.day).toIso8601String().split('T').first;
    final jeune = animal('Nala', destination: 'reproducteur', repro: true, sterilise: false)..['date_naissance'] = ilYa(8);
    final douzeMois = animal('Iris', destination: 'futur_reproducteur', repro: true, sterilise: false)..['date_naissance'] = ilYa(12);
    final jeuneMale = animal('Tao', sexe: 'male', destination: 'reproducteur', repro: true, sterilise: false)..['date_naissance'] = ilYa(8);

    test('femelle de moins de 12 mois : future reproductrice, jamais active', () {
      expect(ageEnMois(jeune['date_naissance'], ref), 8);
      expect(reproductriceTropJeune(jeune, ref), isTrue);
      expect(reproductriceTropJeune(jeune), isTrue);
      expect(statutReproducteurDe(jeune), 'futur');
      expect(dansCategorie(jeune, 'actifs'), isFalse);
      expect(changementsDestination({...jeune, 'destination': 'futur_reproducteur'}).map((c) => c.$1), isNot(contains('reproducteur')));
    });

    test('à 12 mois : éligible, mais reste future reproductrice jusqu\'à validation', () {
      expect(reproductriceTropJeune(douzeMois, ref), isFalse);
      expect(statutReproducteurDe(douzeMois), 'futur');
      expect(changementsDestination(douzeMois).map((c) => c.$1), contains('reproducteur'));
    });

    test('la règle ne vise que les femelles', () {
      expect(reproductriceTropJeune(jeuneMale), isFalse);
      expect(statutReproducteurDe(jeuneMale), 'actif');
    });
  });

  test('retraité : peut passer en animal de compagnie (même stérilisé)', () {
    expect(changementsDestination(ramy).map((c) => c.$1), contains('conserve'));
    final ramySterilisee = {...ramy, 'sterilise': true};
    expect(changementsDestination(ramySterilisee).map((c) => c.$1), ['conserve']);
    final apres = {...ramy, 'destination': 'conserve', 'reproducteur': false, 'is_retraite': false};
    expect(dansCategorie(apres, 'compagnie'), isTrue);
    expect(dansCategorie(apres, 'retraites'), isFalse);
    expect(presenceDe(apres), 'present');
  });
}
