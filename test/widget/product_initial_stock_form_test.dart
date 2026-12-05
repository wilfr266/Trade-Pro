import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/shared/models/sync_status.dart';
import 'package:gestion_stock/shared/repositories/shop_repository.dart';

import '../helpers/pump_app.dart';
import '../helpers/shop_fixtures.dart';

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey(key)));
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

Future<RecordingGateway> _openForm(WidgetTester tester, {Size? size}) async {
  final gateway = RecordingGateway();
  await pumpShopApp(
    tester,
    path: '/stock/nouveau',
    snapshot: demoShop().snapshot(),
    gateway: gateway,
    size: size ?? landscapeTablet,
  );
  return gateway;
}

void main() {
  setUpAll(initTestLocale);

  testWidgets('25 unités : une seule validation, une seule opération', (
    tester,
  ) async {
    final gateway = await _openForm(tester);
    expect(find.text('STOCK INITIAL'), findsOneWidget);
    await _enter(tester, 'field-name', 'Pagne wax');
    await _enter(tester, 'field-purchase', '2000');
    await _enter(tester, 'initial-qty', '25');
    expect(_total(tester), 'Stock initial : 25 · valeur 50 000 FCFA');

    await _tapKey(tester, 'save-product');
    final op = gateway.submitted.single;
    expect(op.operationType, 'product.create');
    final lines = (op.payload['initial_stock']! as List)
        .cast<Map<String, Object?>>();
    expect(lines.single['quantity'], 25);
    expect(lines.single['unit_cost'], 2000);
    expect(
      find.textContaining('Produit enregistré avec 25 en stock.'),
      findsOneWidget,
    );
  });

  testWidgets('quantité non renseignée ≠ 0 : création à zéro explicite', (
    tester,
  ) async {
    final gateway = await _openForm(tester);
    await _enter(tester, 'field-name', 'Foulard');
    expect(_total(tester), 'Quantité à renseigner');
    await _tapKey(tester, 'save-product');
    expect(gateway.submitted, isEmpty);
    expect(find.text('Ce champ est obligatoire.'), findsOneWidget);

    await _tapKey(tester, 'initial-zero');
    expect(_total(tester), 'Stock initial : 0');
    await _tapKey(tester, 'save-product');
    final op = gateway.submitted.single;
    expect(op.operationType, 'product.upsert');
    expect(op.payload.containsKey('initial_stock'), isFalse);
    expect(find.textContaining('stock à 0'), findsOneWidget);
  });

  testWidgets('le signe moins ne peut pas être saisi', (tester) async {
    await _openForm(tester);
    await _enter(tester, 'initial-qty', '-5');
    final field = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('initial-qty')),
        matching: find.byType(EditableText),
      ),
    );
    expect(field.controller.text, '5');
  });

  testWidgets('tailles : un champ par taille et total calculé', (tester) async {
    final gateway = await _openForm(tester);
    await _enter(tester, 'field-name', 'Robe');
    await _enter(tester, 'field-purchase', '2000');
    await _enter(tester, 'field-sizes', 'S, M, L, XL');
    expect(find.byKey(const ValueKey('initial-qty')), findsNothing);
    for (final (size, qty) in [('s', 5), ('m', 10), ('l', 8), ('xl', 4)]) {
      await _enter(tester, 'initial-qty-$size', '$qty');
    }
    expect(_total(tester), 'Stock initial : 27 · valeur 54 000 FCFA');

    await _tapKey(tester, 'save-product');
    final op = gateway.submitted.single;
    final variants = (op.payload['variants']! as List)
        .cast<Map<String, Object?>>();
    final lines = (op.payload['initial_stock']! as List)
        .cast<Map<String, Object?>>();
    expect(variants.map((v) => v['label']), ['S', 'M', 'L', 'XL']);
    expect(lines.map((l) => l['quantity']), [5, 10, 8, 4]);
    expect(lines.map((l) => l['variant_id']), variants.map((v) => v['id']));
  });

  testWidgets('« Enregistrer et ajouter un autre » vide le formulaire', (
    tester,
  ) async {
    final gateway = await _openForm(tester, size: const Size(360, 760));
    await _enter(tester, 'field-name', 'Pagne');
    await _enter(tester, 'initial-qty', '3');
    await _tapKey(tester, 'save-product-next');
    expect(gateway.submitted, hasLength(1));
    expect(find.text('Nouveau produit'), findsOneWidget);
    expect(_total(tester), 'Quantité à renseigner');
    final name = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('field-name')),
        matching: find.byType(EditableText),
      ),
    );
    expect(name.controller.text, isEmpty);
    // Le temps de saisir le produit suivant, la confirmation a disparu.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    await _enter(tester, 'field-name', 'Sac');
    await _enter(tester, 'initial-qty', '7');
    await _tapKey(tester, 'save-product-next');
    expect(gateway.submitted, hasLength(2));
    expect(gateway.submitted.map((o) => o.payload['name']), ['Pagne', 'Sac']);
    expect(gateway.submitted[0].entityId, isNot(gateway.submitted[1].entityId));
    expect(tester.takeException(), isNull);
  });

  testWidgets('hors ligne : le produit apparaît avec son stock initial', (
    tester,
  ) async {
    final repository = (await tester.runAsync(() async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      for (final entity in demoShop().rows.values.expand((rows) => rows)) {
        await database.entityCacheDao.applyServerEntity(entity);
      }
      return DriftShopRepository(database: database, ownerId: ownerId);
    }))!;
    await tester.runAsync(
      () => pumpShopApp(
        tester,
        path: '/stock/nouveau',
        repository: repository,
        syncStatus: const SyncStatusView(),
      ),
    );
    await tester.pumpAndSettle();
    await _enter(tester, 'field-name', 'Pagne wax');
    await _enter(tester, 'field-purchase', '2000');
    await _enter(tester, 'initial-qty', '25');
    await tester.ensureVisible(find.byKey(const ValueKey('save-product')));
    await tester.tap(find.byKey(const ValueKey('save-product')));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    // Fiche produit : stock initial immédiatement visible, en attente.
    expect(find.text('Pagne wax'), findsWidgets);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('total-quantity'))).data,
      '25',
    );
    expect(find.text('En attente'), findsWidgets);

    final queue = await tester.runAsync(
      () => repository.database.syncQueueDao.allOperations(),
    );
    expect(queue!.single.operationType, 'product.create');
  });
}
