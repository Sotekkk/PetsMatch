import 'package:flutter_test/flutter_test.dart';
import 'package:PetsMatch/utils/collectes.dart';

void main() {
  group('Lien HelloAsso', () {
    test('campagne valide, adresse nettoyée', () {
      final l = analyserLienHelloAsso('https://www.helloasso.com/associations/la-petite-poule/collectes/soins-de-louna?utm_source=x');
      expect(l, isNotNull);
      expect(l!.organisation, 'la-petite-poule');
      expect(l.typeApi, 'CrowdFunding');
      expect(l.url, 'https://www.helloasso.com/associations/la-petite-poule/collectes/soins-de-louna');
    });
    test('domaines et formats refusés', () {
      expect(analyserLienHelloAsso('http://www.helloasso.com/associations/a/collectes/b'), isNull);
      expect(analyserLienHelloAsso('https://helloasso.com.arnaque.fr/associations/a/collectes/b'), isNull);
      expect(analyserLienHelloAsso('https://www.helloasso.com/associations/a'), isNull);
      expect(analyserLienHelloAsso('https://www.helloasso.com/associations/a/inconnu/b'), isNull);
    });
  });

  group('Jauge financière', () {
    final base = {'type_collecte': 'financiere', 'objectif_montant': 2000};
    test('montant synchronisé récent → jauge', () {
      final j = jaugeFinanciere({...base, 'montant_collecte': 1350,
          'montant_synchro_at': DateTime.now().subtract(const Duration(hours: 1)).toIso8601String()});
      expect(j, isNotNull);
      expect(j!.pourcentage, 68);
    });
    test('pas de synchronisation, ou trop ancienne → aucune jauge', () {
      expect(jaugeFinanciere({...base, 'montant_collecte': null}), isNull);
      expect(jaugeFinanciere({...base, 'montant_collecte': 1350,
          'montant_synchro_at': DateTime.now().subtract(const Duration(days: 8)).toIso8601String()}), isNull);
    });
  });

  group('Besoins matériels', () {
    final b = {'quantite_recherchee': 20, 'quantite_promise': 15, 'quantite_recue': 12};
    test('reste à promettre et progression', () {
      expect(resteAPromettre(b), 5);
      final (recu, promis) = progressionBesoin(b);
      expect(recu, closeTo(0.6, 1e-9));
      expect(promis, closeTo(0.15, 1e-9));
    });
    test('jamais négatif ni au-delà de 100 %', () {
      final trop = {'quantite_recherchee': 10, 'quantite_promise': 14, 'quantite_recue': 12};
      expect(resteAPromettre(trop), 0);
      final (recu, promis) = progressionBesoin(trop);
      expect(recu, 1);
      expect(promis, 0);
    });
  });

  group('Statuts', () {
    test('date de fin passée → terminée', () {
      final c = {'statut': 'publiee', 'date_fin': '2026-01-01'};
      expect(estEnCours(c, '2026-02-01'), isFalse);
      expect(estTerminee(c, '2026-02-01'), isTrue);
      expect(libelleStatutCollecte(c, '2026-02-01'), 'Terminée');
      expect(estEnCours(c, '2025-12-31'), isTrue);
    });
    test('brouillon jamais terminé, clôturée toujours', () {
      expect(estTerminee({'statut': 'brouillon', 'date_fin': '2020-01-01'}, '2026-01-01'), isFalse);
      expect(estTerminee({'statut': 'cloturee'}), isTrue);
    });
  });

  group('Formulaire', () {
    String? err({String type = 'financiere', String titre = 'Titre', String description = 'Desc', String objectif = '2000',
            String helloasso = 'https://www.helloasso.com/associations/a/collectes/b', List<BesoinSaisi>? besoins,
            List<String> modalites = const ['depot'], bool brouillon = false}) =>
        erreurFormulaireCollecte(type: type, titre: titre, description: description, objectif: objectif,
            helloasso: helloasso, dateFin: '', besoins: besoins ?? [BesoinSaisi()], modalites: modalites,
            brouillon: brouillon);
    test('brouillon : seul le titre est exigé', () {
      expect(err(description: '', objectif: '', helloasso: '', brouillon: true), isNull);
      expect(err(titre: '', brouillon: true), isNotNull);
    });
    test('publication financière : objectif et lien HelloAsso requis', () {
      expect(err(), isNull);
      expect(err(helloasso: ''), contains('HelloAsso'));
      expect(err(helloasso: 'https://example.com/don'), contains('HelloAsso'));
      expect(err(objectif: '0'), contains('montant positif'));
    });
    test('publication matérielle : un besoin et une modalité', () {
      expect(err(type: 'materielle'), 'Ajoutez au moins un besoin.');
      expect(err(type: 'materielle', besoins: [BesoinSaisi(designation: 'Croquettes', quantite: '30', unite: 'kg')]), isNull);
      expect(err(type: 'materielle', modalites: [], besoins: [BesoinSaisi(designation: 'Croquettes', quantite: '30')]),
          contains('modalité'));
      expect(err(type: 'materielle', besoins: [BesoinSaisi(designation: 'Croquettes', quantite: '0')]), contains('Quantité'));
    });
  });
}
