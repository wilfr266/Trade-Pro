import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/core/utils/formatters.dart';
import 'package:gestion_stock/shared/data/shop_snapshot.dart';

import '../helpers/pump_app.dart';

String _text(WidgetTester tester, Finder finder) =>
    normalizeSpaces((tester.widget<Text>(finder)).data!);

void main() {
  setUpAll(initTestLocale);

  test('formatage FCFA, quantités et saisie', () {
    expect(normalizeSpaces(AppFormat.money(12500)), '12 500 FCFA');
    expect(normalizeSpaces(AppFormat.money(1234567.6)), '1 234 568 FCFA');
    expect(normalizeSpaces(AppFormat.money(0)), '0 FCFA');
    expect(normalizeSpaces(AppFormat.signedMoney(2000)), '+2 000 FCFA');
    expect(AppFormat.quantity(12), '12');
    expect(AppFormat.quantity(2.5), '2,5');
    expect(AppFormat.parseNumber('12 500'), 12500);
    expect(AppFormat.parseNumber('2,5'), 2.5);
    expect(AppFormat.parseNumber(''), isNull);
  });

  testWidgets('tableau de bord : indicateurs du jour, stock et mois', (
    tester,
  ) async {
    await pumpShopApp(tester, snapshot: demoShop().snapshot());

    String metric(String key) =>
        _text(tester, find.byKey(ValueKey('$key-value')));
    expect(metric('kpi-today-sales'), '40 000 FCFA');
    expect(metric('kpi-today-gross'), '15 000 FCFA');
    expect(metric('kpi-today-net'), '13 000 FCFA');
    // Livraison du jour + une en retard.
    expect(metric('kpi-orders'), '2');
    expect(find.text('Dont 1 en retard'), findsOneWidget);
    expect(metric('kpi-receivables'), '11 000 FCFA');

    // Stock : 2 produits, 27 + 3 articles, valeur 27×5 000 + 3×2 000.
    expect(metric('kpi-products'), '2');
    expect(find.text('30 articles en stock'), findsOneWidget);
    expect(metric('kpi-stock-value'), '141 000 FCFA');
    // Chemise : 27 > seuil 6 ; sac : 3 ≤ 5. Aucune rupture.
    expect(metric('kpi-low-stock'), '1');
    expect(metric('kpi-out-of-stock'), '0');

    // Graphiques alimentés par les vraies données.
    expect(find.byKey(const ValueKey('chart-daily-sales')), findsOneWidget);
    expect(find.byKey(const ValueKey('chart-monthly-cash')), findsOneWidget);
    expect(find.byKey(const ValueKey('chart-top-products')), findsOneWidget);
    expect(find.text('Chemise homme'), findsWidgets);

    // Mois : CA 56 000, dépenses 52 000, net 56 000 - 35 000 - 52 000.
    final month = find.byKey(const ValueKey('month-card'));
    Finder inMonth(String value) =>
        find.descendant(of: month, matching: findNormalizedText(value));
    expect(inMonth('56 000 FCFA'), findsOneWidget);
    expect(inMonth('-31 000 FCFA'), findsOneWidget);
    expect(inMonth('52 000 FCFA'), findsOneWidget);
    expect(inMonth('45 000 FCFA'), findsOneWidget);
    expect(inMonth('11 000 FCFA'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('détail du jour : ventes, coût, bénéfices, reste à encaisser', (
    tester,
  ) async {
    await pumpShopApp(
      tester,
      path: '/bilans/jour',
      snapshot: demoShop().snapshot(),
    );
    String value(String key) => _text(tester, find.byKey(ValueKey(key)));
    expect(value('fin-revenue'), '40 000 FCFA');
    expect(value('fin-gross'), '15 000 FCFA');
    expect(value('fin-net'), '13 000 FCFA');
    expect(value('fin-cash-in'), '40 000 FCFA');
    expect(value('fin-unpaid'), '0 FCFA');
    expect(findNormalizedText('-25 000 FCFA'), findsOneWidget);
  });

  testWidgets('bilan du mois et mois précédents', (tester) async {
    await pumpShopApp(tester, path: '/bilans', snapshot: demoShop().snapshot());
    String value(String key) => _text(tester, find.byKey(ValueKey(key)));
    expect(find.text('Bilan du mois — Novembre 2026'), findsOneWidget);
    expect(value('fin-revenue'), '56 000 FCFA');
    expect(value('fin-gross'), '21 000 FCFA');
    expect(value('fin-net'), '-31 000 FCFA');
    expect(value('fin-cash-in'), '45 000 FCFA');
    expect(value('fin-unpaid'), '11 000 FCFA');
    expect(find.text('Octobre 2026'), findsOneWidget);
    expect(find.text('Juin 2026'), findsOneWidget);
  });

  group('états chargement, vide et erreur', () {
    testWidgets('chargement', (tester) async {
      await pumpShopApp(
        tester,
        snapshotStream: const Stream<ShopSnapshot>.empty(),
        settle: false,
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('erreur avec nouvelle tentative', (tester) async {
      await pumpShopApp(
        tester,
        snapshotStream: Stream<ShopSnapshot>.error(StateError('test')),
      );
      expect(
        find.textContaining('Les données n’ont pas pu être chargées'),
        findsOneWidget,
      );
      expect(find.text('Réessayer'), findsOneWidget);
    });

    testWidgets('vide', (tester) async {
      await pumpShopApp(tester, path: '/stock');
      expect(find.text('Aucun produit'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nav-/depenses')));
      await tester.pumpAndSettle();
      expect(find.text('Aucune dépense'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nav-/')));
      await tester.pumpAndSettle();
      expect(find.text('Aucune opération pour le moment.'), findsOneWidget);
    });
  });
}
