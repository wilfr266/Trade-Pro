import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/shared/models/cached_entity.dart';
import 'package:gestion_stock/shared/models/sync_status.dart';
import 'package:gestion_stock/shared/repositories/shop_repository.dart';
import 'package:gestion_stock/shared/services/cache_pull_service.dart';

import '../helpers/pump_app.dart';
import '../helpers/shop_fixtures.dart';

Future<DriftShopRepository> _offlineRepository(CacheFixture cache) async {
  final database = AppDatabase.inMemory();
  addTearDown(database.close);
  for (final entity in cache.rows.values.expand((rows) => rows)) {
    await database.entityCacheDao.applyServerEntity(entity);
  }
  return DriftShopRepository(database: database, ownerId: ownerId);
}

String _quantityText(WidgetTester tester, String variantId) {
  final tile = find.byKey(ValueKey('size-$variantId'));
  final texts = tester.widgetList<Text>(
    find.descendant(of: tile, matching: find.byType(Text)),
  );
  return texts.last.data!;
}

/// Alterne temps réel (requêtes Drift) et images simulées (widgets) jusqu'à
/// ce que la vue reconstruite soit affichée.
Future<void> _settleWithDatabase(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(initTestLocale);

  testWidgets('fiche produit : quantités par taille et total exact', (
    tester,
  ) async {
    await pumpShopApp(
      tester,
      path: '/stock/shirt',
      snapshot: demoShop().snapshot(),
    );
    expect(find.text('Quantités par variante'), findsOneWidget);
    expect(_quantityText(tester, 'shirt-S'), '5');
    expect(_quantityText(tester, 'shirt-M'), '10');
    expect(_quantityText(tester, 'shirt-L'), '8');
    expect(_quantityText(tester, 'shirt-XL'), '4');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('total-quantity'))).data,
      '27',
    );
    expect(findNormalizedText('135 000 FCFA'), findsOneWidget);
    expect(find.text('Historique des mouvements'), findsOneWidget);
  });

  testWidgets('liste du stock : recherche, disponibilité et tailles', (
    tester,
  ) async {
    await pumpShopApp(tester, path: '/stock', snapshot: demoShop().snapshot());
    expect(find.text('S : 5 · M : 10 · L : 8 · XL : 4'), findsOneWidget);
    expect(find.text('Stock faible'), findsWidgets);

    await tester.enterText(find.byType(TextField).first, 'SAC');
    await tester.pumpAndSettle();
    expect(find.text('Sac à main'), findsOneWidget);
    expect(find.text('Chemise homme'), findsNothing);

    await tester.enterText(find.byType(TextField).first, '');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Rupture'));
    await tester.pumpAndSettle();
    expect(find.text('Aucun résultat'), findsOneWidget);
  });

  testWidgets('entrée hors ligne : le stock affiché augmente immédiatement', (
    tester,
  ) async {
    final repository = (await tester.runAsync(
      () => _offlineRepository(demoShop()),
    ))!;
    await tester.runAsync(
      () => pumpShopApp(
        tester,
        path: '/mouvements/entree?produit=shirt',
        repository: repository,
        syncStatus: const SyncStatusView(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('qty-shirt-S')), '4');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('save-entry')));
    await tester.tap(find.byKey(const ValueKey('save-entry')));
    await _settleWithDatabase(tester);

    expect(find.text('Quantités par variante'), findsOneWidget);
    expect(_quantityText(tester, 'shirt-S'), '9');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('total-quantity'))).data,
      '31',
    );
    expect(find.text('En attente'), findsWidgets);
  });

  testWidgets(
    'vente hors ligne puis synchronisation : stock diminué une seule fois',
    (tester) async {
      final repository = (await tester.runAsync(
        () => _offlineRepository(demoShop()),
      ))!;
      await tester.runAsync(
        () => pumpShopApp(
          tester,
          path: '/ventes/nouvelle',
          repository: repository,
          syncStatus: const SyncStatusView(),
        ),
      );
      await tester.pumpAndSettle();

      // Sac : produit sans taille, 3 en stock.
      await tester.tap(find.byKey(const ValueKey('product-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pick-bag')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('cart-quantity')), '2');
      await tester.tap(find.byKey(const ValueKey('cart-add')));
      await tester.pumpAndSettle();
      expect(
        normalizeSpaces(
          tester.widget<Text>(find.byKey(const ValueKey('sale-total'))).data!,
        ),
        '7 000 FCFA',
      );
      await tester.ensureVisible(find.byKey(const ValueKey('save-sale')));
      await tester.tap(find.byKey(const ValueKey('save-sale')));
      await _settleWithDatabase(tester);

      // Accueil : la vente en attente compte dans les ventes du jour.
      expect(
        find.textContaining('pas encore confirmées par le serveur'),
        findsOneWidget,
      );

      Future<void> openBag() async {
        await tester.tap(find.byKey(const ValueKey('nav-/stock')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('product-bag')));
        await tester.pumpAndSettle();
      }

      await openBag();
      expect(_quantityText(tester, 'bag-Standard'), '1');

      // Le serveur confirme ; le cache n'est pas encore rafraîchi.
      final database = repository.database;
      await tester.runAsync(() async {
        final operation = (await database.syncQueueDao.claimNext(ownerId))!;
        await database.syncQueueDao.markServerConfirmed(
          operation.operationId,
          serverVersion: 'v2',
        );
      });
      await _settleWithDatabase(tester);
      expect(_quantityText(tester, 'bag-Standard'), '1');

      // Rapatriement : la quantité serveur (1) remplace la projection.
      await tester.runAsync(() async {
        final passStart = DateTime.now().toUtc().add(
          const Duration(seconds: 1),
        );
        await database.entityCacheDao.applyServerEntity(
          CachedEntity(
            ownerId: ownerId,
            entityType: CacheEntityKind.stockBalance.name,
            entityId: 'balance-bag-Standard',
            serverVersion: '2',
            serverUpdatedAt: DateTime.utc(2026, 11, 19, 12),
            payload: {
              'id': 'balance-bag-Standard',
              'variant_id': 'bag-Standard',
              'product_id': 'bag',
              'quantity': 1,
              'average_cost': 2000,
            },
          ),
        );
        for (final kind in CacheEntityKind.values) {
          await database.entityCacheDao.markPassCompleted(
            ownerId: ownerId,
            entityType: kind.name,
            startedAt: passStart,
          );
        }
      });
      await _settleWithDatabase(tester);
      expect(_quantityText(tester, 'bag-Standard'), '1');
      expect(find.text('En attente'), findsNothing);
    },
  );

  testWidgets('pointage : écart affiché et confirmation obligatoire', (
    tester,
  ) async {
    final gateway = RecordingGateway();
    await pumpShopApp(
      tester,
      path: '/mouvements/pointage?produit=shirt',
      snapshot: demoShop().snapshot(),
      gateway: gateway,
    );
    await tester.enterText(find.byKey(const ValueKey('count-shirt-L')), '6');
    await tester.pumpAndSettle();
    expect(find.text('Écart : -2'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('save-count')));
    await tester.tap(find.byKey(const ValueKey('save-count')));
    await tester.pumpAndSettle();
    expect(find.text('Valider le pointage'), findsWidgets);
    expect(gateway.submitted, isEmpty, reason: 'rien avant confirmation');
    await tester.tap(find.widgetWithText(FilledButton, 'Valider'));
    await tester.pumpAndSettle();
    final payload = gateway.submitted.single.payload;
    expect(gateway.submitted.single.operationType, 'inventory.validate');
    expect((payload['items']! as List).single, {
      'variant_id': 'shirt-L',
      'counted_quantity': 6,
      'expected_quantity': 8,
    });
  });
}
