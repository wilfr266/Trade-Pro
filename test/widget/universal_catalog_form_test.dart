import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/shared/services/cache_pull_service.dart';

import '../helpers/pump_app.dart';
import '../helpers/shop_fixtures.dart';

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.enterText(find.byKey(ValueKey(key)), text);
  await tester.pumpAndSettle();
}

String _total(WidgetTester tester) => normalizeSpaces(
  tester.widget<Text>(find.byKey(const ValueKey('initial-total'))).data!,
);

CacheFixture _shop() => demoShop()
  ..unit('meter', 'Mètre', 'm', decimals: 2)
  ..category('tools', 'Outillage')
  ..product('cable', 'Câble 2,5 mm²', unitId: 'meter', standardQuantity: 100);

void main() {
  setUpAll(initTestLocale);

  testWidgets('nouveau produit : catégorie et unité créées sur place, '
      'stock initial dans l’unité', (tester) async {
    final gateway = RecordingGateway();
    await pumpShopApp(
      tester,
      path: '/stock/nouveau',
      snapshot: _shop().snapshot(),
      gateway: gateway,
    );
    // Aucun champ propre à l'habillement n'est obligatoire.
    expect(find.text('Variantes (facultatif)'), findsOneWidget);

    await _enter(tester, 'field-name', 'Eau minérale 1,5 L');
    await _tap(tester, find.byKey(const ValueKey('new-category')));
    await _enter(tester, 'dialog-name', 'Boissons');
    await _tap(tester, find.byKey(const ValueKey('dialog-save')));

    await _tap(tester, find.byKey(const ValueKey('new-unit')));
    await _tap(tester, find.byKey(const ValueKey('unit-suggestion-btl')));
    await _tap(tester, find.byKey(const ValueKey('dialog-save')));

    await _enter(tester, 'field-purchase', '250');
    await _enter(tester, 'initial-qty', '120');
    expect(_total(tester), 'Stock initial : 120 btl · valeur 30 000 FCFA');

    // Informations complémentaires facultatives.
    await _tap(tester, find.byKey(const ValueKey('optional-toggle')));
    await _enter(tester, 'field-brand', 'Awa');
    await _tap(tester, find.widgetWithText(ActionChip, 'Contenance'));
    await _enter(tester, 'attribute-value-0', '1,5 L');

    await _tap(tester, find.byKey(const ValueKey('save-product')));
    expect(gateway.submitted.map((o) => o.operationType), [
      'category.upsert',
      'unit.upsert',
      'product.create',
    ]);
    final category = gateway.submitted[0];
    final unit = gateway.submitted[1];
    final product = gateway.submitted[2];
    expect(category.payload, {'name': 'Boissons', 'is_active': true});
    expect(unit.payload['abbreviation'], 'btl');
    expect(unit.payload['decimal_places'], 0);
    expect(product.payload['category_id'], category.entityId);
    expect(product.payload['unit_id'], unit.entityId);
    expect(product.payload['brand'], 'Awa');
    expect(product.payload['attributes'], [
      {'label': 'Contenance', 'value': '1,5 L'},
    ]);
    expect(
      find.textContaining('Produit enregistré avec 120 btl'),
      findsOneWidget,
    );
  });

  testWidgets('unité entière : la virgule ne peut pas être saisie ; '
      'unité au mètre : décimales acceptées', (tester) async {
    final gateway = RecordingGateway();
    final shop = _shop()..unit('bag', 'Sac', 'sac');
    await pumpShopApp(
      tester,
      path: '/stock/nouveau',
      snapshot: shop.snapshot(),
      gateway: gateway,
    );
    await _enter(tester, 'field-name', 'Câble souple');
    await _tap(tester, find.byKey(const ValueKey('new-unit')).first);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();

    // Choix de l'unité « Mètre » dans la liste.
    await _tap(tester, find.text('Sans unité (à la pièce)'));
    await _tap(tester, find.text('Mètre (m)').last);
    await _enter(tester, 'initial-qty', '100,5');
    expect(_total(tester), 'Stock initial : 100,5 m');
    await _tap(tester, find.byKey(const ValueKey('save-product')));
    expect(gateway.submitted.single.payload['unit_id'], 'meter');
    final lines = (gateway.submitted.single.payload['initial_stock']! as List)
        .cast<Map<String, Object?>>();
    expect(lines.single['quantity'], 100.5);
  });

  testWidgets('catégories et unités : liste, création, suppression d’un '
      'élément inutilisé seulement', (tester) async {
    final gateway = RecordingGateway();
    final shop = _shop()..category('empty', 'Peinture');
    await pumpShopApp(
      tester,
      path: '/stock',
      snapshot: shop.snapshot(),
      gateway: gateway,
    );
    await _tap(tester, find.byKey(const ValueKey('catalog-settings')));
    expect(find.text('Catégories et unités'), findsWidgets);
    expect(find.text('Outillage'), findsOneWidget);
    expect(find.text('Mètre (m)'), findsOneWidget);

    // « Mètre » est utilisé par le câble : suppression refusée.
    await _tap(tester, find.byKey(const ValueKey('delete-unit-meter')));
    expect(find.textContaining('Utilisée par 1 produit'), findsOneWidget);
    expect(gateway.submitted, isEmpty);

    // « Peinture » n'est utilisée par aucun produit : suppression logique.
    await _tap(tester, find.byKey(const ValueKey('delete-category-empty')));
    await _tap(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Supprimer'),
      ),
    );
    expect(gateway.submitted.single.operationType, 'category.upsert');
    expect(gateway.submitted.single.payload, {'is_active': false});

    await _tap(tester, find.byKey(const ValueKey('add-category')));
    await _enter(tester, 'dialog-name', 'outillage');
    await _tap(tester, find.byKey(const ValueKey('dialog-save')));
    expect(find.text('Ce nom existe déjà.'), findsOneWidget, reason: 'doublon');
    await _enter(tester, 'dialog-name', 'Électricité');
    await _tap(tester, find.byKey(const ValueKey('dialog-save')));
    expect(gateway.submitted.last.payload['name'], 'Électricité');
    expect(tester.takeException(), isNull);
  });

  testWidgets('vente : quantité exprimée dans l’unité du produit', (
    tester,
  ) async {
    await pumpShopApp(
      tester,
      path: '/ventes/nouvelle',
      snapshot: _shop().snapshot(),
    );
    await _tap(tester, find.byKey(const ValueKey('product-picker')));
    await _tap(tester, find.byKey(const ValueKey('pick-cable')));
    expect(find.text('Quantité (m) *'), findsOneWidget);
    expect(find.textContaining('100 m'), findsWidgets);
  });

  testWidgets('fiche produit : unité, marque et caractéristiques affichées', (
    tester,
  ) async {
    final shop = _shop()
      ..add(CacheEntityKind.product, {
        'id': 'fridge',
        'name': 'Réfrigérateur 300 L',
        'brand': 'Nasco',
        'unit_id': 'meter',
        'selling_price': 250000,
        'is_active': true,
        'attributes': [
          {'label': 'Garantie', 'value': '12 mois'},
        ],
      })
      ..add(CacheEntityKind.productVariant, {
        'id': 'fridge-std',
        'product_id': 'fridge',
        'label': 'Standard',
        'is_default': true,
        'is_active': true,
      })
      ..balance('fridge-std', 'fridge', 3, 180000);
    await pumpShopApp(tester, path: '/stock/fridge', snapshot: shop.snapshot());
    expect(find.text('Nasco'), findsOneWidget);
    expect(find.text('Garantie'), findsOneWidget);
    expect(find.text('12 mois'), findsOneWidget);
    expect(find.text('3 m'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
