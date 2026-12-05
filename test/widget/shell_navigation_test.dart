import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/routing/app_destinations.dart';
import 'package:gestion_stock/routing/app_router.dart';
import 'package:gestion_stock/shared/providers/session_provider.dart';

import '../helpers/pump_app.dart';

void main() {
  setUpAll(initTestLocale);

  testWidgets('navigation latérale entre les neuf rubriques', (tester) async {
    await pumpShopApp(tester, snapshot: demoShop().snapshot());

    final expectations = {
      '/ventes': 'VTE-today · Client de passage',
      '/stock': 'Chemise homme',
      '/mouvements': 'Mouvements de stock',
      '/commandes': 'CMD-o-today · Awa Koné',
      '/clients': 'Ali Traoré',
      '/depenses': 'Taxi livraison',
      '/bilans': 'Mois précédents',
      '/parametres': 'Compte',
      '/': 'Activité récente',
    };
    for (final MapEntry(key: path, value: content) in expectations.entries) {
      await tester.tap(find.byKey(ValueKey('nav-$path')));
      await tester.pumpAndSettle();
      final label = appDestinations[destinationIndexFor(path)].label;
      expect(
        find.text(label),
        findsWidgets,
        reason: 'titre de la rubrique $path',
      );
      expect(find.text(content), findsWidgets, reason: 'contenu de $path');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('paysage : navigation latérale étendue avec libellés', (
    tester,
  ) async {
    await pumpShopApp(tester, snapshot: demoShop().snapshot());
    expect(find.byTooltip('Menu'), findsNothing);
    expect(find.byKey(const ValueKey('nav-/depenses')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('nav-/depenses'))).width,
      greaterThan(180),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('portrait tablette : navigation latérale compacte', (
    tester,
  ) async {
    await pumpShopApp(
      tester,
      snapshot: demoShop().snapshot(),
      size: portraitTablet,
    );
    expect(find.byTooltip('Menu'), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('nav-/depenses'))).width,
      lessThan(100),
    );
    await tester.tap(find.byKey(const ValueKey('nav-/stock')));
    await tester.pumpAndSettle();
    expect(find.text('Chemise homme'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('téléphone : barre inférieure et rubriques « Plus »', (
    tester,
  ) async {
    await pumpShopApp(tester, snapshot: demoShop().snapshot(), size: phone);
    // Rubriques principales directement dans la barre inférieure.
    await tester.tap(find.byKey(const ValueKey('nav-/stock')));
    await tester.pumpAndSettle();
    expect(find.text('Chemise homme'), findsWidgets);
    // Les autres rubriques restent accessibles par « Plus ».
    expect(find.byKey(const ValueKey('nav-/clients')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('nav-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-/clients')));
    await tester.pumpAndSettle();
    expect(find.text('Ali Traoré'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('les accès rapides ouvrent les vrais parcours', (tester) async {
    await pumpShopApp(tester, snapshot: demoShop().snapshot());
    final routes = {
      '/ventes/nouvelle': 'Nouvelle vente',
      '/mouvements/entree': 'Entrée de marchandises',
      '/stock': 'Stock',
      '/mouvements/sortie': 'Sortie de stock',
      '/depenses/nouvelle': 'Nouvelle dépense',
      '/bilans': 'Bilans',
    };
    for (final MapEntry(key: path, value: title) in routes.entries) {
      await tester.tap(find.byKey(const ValueKey('nav-/')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dashboard-actions-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('quick-$path')));
      await tester.pumpAndSettle();
      expect(find.text(title), findsWidgets, reason: path);
    }
  });

  test('redirection selon la session', () {
    expect(sessionRedirect(SessionStatus.unconfigured, '/'), '/configuration');
    expect(sessionRedirect(SessionStatus.signedOut, '/stock'), '/connexion');
    expect(sessionRedirect(SessionStatus.signedOut, '/connexion'), isNull);
    expect(sessionRedirect(SessionStatus.signedIn, '/connexion'), '/');
    expect(sessionRedirect(SessionStatus.signedIn, '/stock'), isNull);
  });
}
