import 'package:flutter_test/flutter_test.dart';
import 'package:PetsMatch/utils/portee_suivi.dart';

PeseePortee p(String id, DateTime d, double kg, [String animal = 'a']) =>
    PeseePortee(id: id, animalId: animal, date: d, kg: kg);

void main() {
  final j0 = DateTime(2026, 11, 18, 8);

  test('âge en jours et libellés', () {
    expect(ageJours(DateTime(2026, 11, 18), DateTime(2026, 12, 2)), 14);
    expect(libelleJ(14), 'J+14');
    expect(libelleAge(14), '14 jours (2 semaines)');
    expect(libelleAge(10), '10 jours (1 semaine et 3 j)');
    expect(libelleAge(null), 'Date de naissance non renseignée');
  });

  test('compteurs selon les statuts', () {
    final c = compteurs([
      {'id': '1', 'sexe': 'male', 'statut': 'present'},
      {'id': '2', 'sexe': 'femelle', 'statut': 'reserve'},
      {'id': '3', 'sexe': 'femelle', 'statut': 'sorti'},
      {'id': '4', 'sexe': 'male', 'statut': 'decede'},
      {'id': '5', 'sexe': null, 'statut': 'cession_en_cours'},
    ]);
    expect([c.nes, c.males, c.femelles, c.presents, c.disponibles, c.reserves, c.conserves, c.cedes, c.decedes],
        [5, 2, 2, 3, 1, 2, 0, 1, 1]);
  });

  test('une seule pesée : données insuffisantes, jamais de variation inventée', () {
    final s = suiviPoids([p('1', j0, 0.3)]);
    expect(s.niveau, NiveauPoids.insuffisant);
    expect(s.variationG, isNull);
  });

  test('prise, stagnation et perte, selon l\'écart réel entre pesées', () {
    // +20 g en 1 jour sur 300 g = +6,7 %/j : prise de poids.
    expect(suiviPoids([p('1', j0, 0.300), p('2', j0.add(const Duration(days: 1)), 0.320)]).niveau, NiveauPoids.hausse);
    // +6 g en 3 jours sur 300 g = +0,67 %/j < 1 %/j : stagnation.
    final st = suiviPoids([p('1', j0, 0.300), p('2', j0.add(const Duration(days: 3)), 0.306)]);
    expect(st.niveau, NiveauPoids.stagnation);
    expect(st.variationG, 6);
    // −10 g : perte.
    final pe = suiviPoids([p('1', j0, 0.300), p('2', j0.add(const Duration(days: 1)), 0.290)]);
    expect(pe.niveau, NiveauPoids.perte);
    expect(pe.variationG, -10);
    // Seuil de perte à 5 % : −3,3 % n'est plus une perte signalée (gain négatif = stagnation).
    expect(suiviPoids([p('1', j0, 0.300), p('2', j0.add(const Duration(days: 1)), 0.290)],
        const ReglagesPortee(seuilPertePct: 5)).niveau, NiveauPoids.stagnation);
  });

  test('tendance sur 7 jours seulement avec une pesée entre J-10 et J-5', () {
    final l = [p('1', j0, 0.200), p('2', j0.add(const Duration(days: 7)), 0.300)];
    expect(suiviPoids(l).tendance7jPct, closeTo(50, 0.01));
    expect(suiviPoids([p('1', j0, 0.200), p('2', j0.add(const Duration(days: 2)), 0.240)]).tendance7jPct, isNull);
  });

  test('soin collectif : une ligne par chiot regroupée en un seul soin', () {
    final d = DateTime(2026, 11, 25);
    final g = grouperSoins([
      SoinLigne(table: 'vermifuges', id: '1', animalId: 'a', date: d, type: 'Vermifuge', produit: 'Drontal Puppy', dosage: '1 ml/kg'),
      SoinLigne(table: 'vermifuges', id: '2', animalId: 'b', date: d, type: 'Vermifuge', produit: 'drontal puppy '),
      SoinLigne(table: 'vaccinations', id: '3', animalId: 'a', date: d, type: 'Vaccination', produit: 'CHPPi'),
    ]);
    expect(g.length, 2);
    final v = g.firstWhere((x) => x.type == 'Vermifuge');
    expect(v.animalIds, ['a', 'b']);
    expect(v.dosage, '1 ml/kg');
    expect(libelleConcernes(v.animalIds, [{'id': 'a', 'nom': 'Bulle'}, {'id': 'b', 'nom': 'Loki'}]), 'Toute la portée');
  });

  test('échéances : tâches par chiot regroupées, statut en retard / fait', () {
    final hier = DateTime.now().subtract(const Duration(days: 1));
    final e = construireEcheances([
      EcheanceSource(source: 'protocole', id: '1', date: hier, titre: 'Vermifuge', animalIds: const ['a'], fait: false),
      EcheanceSource(source: 'protocole', id: '2', date: hier, titre: 'Vermifuge', animalIds: const ['b'], fait: true),
      EcheanceSource(source: 'cession', id: '3', date: hier, titre: 'Départ de Loki', animalIds: const ['b'], fait: true),
    ]);
    expect(e.length, 2);
    final v = e.firstWhere((x) => x.titre == 'Vermifuge');
    expect(v.animalIds, ['a', 'b']);
    expect(v.statut, StatutEcheance.enRetard);
    expect(v.categorie, CategorieEcheance.vermifuge);
    expect(e.firstWhere((x) => x.categorie == CategorieEcheance.depart).statut, StatutEcheance.fait);
  });

  test("vigilance : jamais « tout va bien » sans données", () {
    final v = pointsVigilance(
      chiots: [{'id': 'a', 'nom': 'Bulle', 'sexe': 'femelle', 'statut': 'present'}],
      suivis: {'a': suiviPoids(const [])},
      echeances: const [], reglages: const ReglagesPortee(), naissance: null, aDesSoins: false, aAlimentation: false,
    );
    expect(v.any((x) => x.texte.contains('pesé')), isTrue);
    expect(v.any((x) => x.texte.contains('Date de naissance')), isTrue);
    expect(v.any((x) => x.texte.contains('Alimentation')), isTrue);
  });
}
