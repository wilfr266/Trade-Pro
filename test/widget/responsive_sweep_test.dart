import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/routing/app_router.dart';

import '../helpers/pump_app.dart';

/// Tous les écrans principaux, à chaque largeur cible : aucun débordement
/// (RenderFlex overflow) ni exception de mise en page.
const _pages = [
  '/',
  '/stock',
  '/stock/shirt',
  '/stock/nouveau',
  '/ventes',
  '/ventes/nouvelle',
  '/mouvements',
  '/mouvements/entree',
  '/mouvements/sortie',
  '/mouvements/pointage',
  '/commandes',
  '/commandes/nouvelle',
  '/clients',
  '/depenses',
  '/bilans',
  '/parametres',
];

const _sizes = {
  '320 dp': Size(320, 640),
  '360 dp': Size(360, 760),
  '390 dp': Size(390, 844),
  '430 dp': Size(430, 932),
  '600 dp': Size(600, 960),
  '800 dp': Size(800, 1280),
  '1024 dp': Size(1024, 768),
  '1280 dp': Size(1280, 800),
  'téléphone paysage': Size(780, 360),
};

Future<void> _sweep(WidgetTester tester, Size size) async {
  final container = await pumpShopApp(
    tester,
    snapshot: demoShop().snapshot(),
    size: size,
  );
  for (final path in _pages) {
    container.read(appRouterProvider).go(path);
    await tester.pumpAndSettle();
    final error = tester.takeException();
    expect(error, isNull, reason: '$path à ${size.width}×${size.height}');
  }
}

void main() {
  setUpAll(initTestLocale);

  for (final MapEntry(key: label, value: size) in _sizes.entries) {
    testWidgets('aucun débordement — $label', (tester) => _sweep(tester, size));
  }

  testWidgets('texte agrandi (130 %) sur téléphone 360 dp', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _sweep(tester, const Size(360, 760));
  });

  testWidgets('sélecteur de produits ouvert à 320 dp et texte agrandi', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpShopApp(
      tester,
      path: '/ventes/nouvelle',
      snapshot: demoShop().snapshot(),
      size: const Size(320, 640),
    );
    await tester.ensureVisible(find.byKey(const ValueKey('product-picker')));
    await tester.tap(find.byKey(const ValueKey('product-picker')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pick-shirt')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
