import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/features/reports/application/snapshot_financials.dart';
import 'package:gestion_stock/features/reports/domain/report_period.dart';
import 'package:gestion_stock/shared/models/cached_entity.dart';
import 'package:gestion_stock/shared/models/shop_models.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/repositories/shop_repository.dart';
import 'package:gestion_stock/shared/services/cache_pull_service.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';

import '../helpers/shop_fixtures.dart';

void main() {
  late CacheFixture cache;

  setUp(() {
    cache = CacheFixture()
      ..product(
        'shirt',
        'Chemise homme',
        sizes: {'S': 5, 'M': 10, 'L': 8, 'XL': 4},
      );
  });

  test('le stock total est la somme des tailles', () {
    final snapshot = cache.snapshot();
    expect(snapshot.quantityOfVariant('shirt-M'), 10);
    expect(snapshot.quantityOfProduct('shirt'), 27);
    expect(snapshot.stockValueOfProduct('shirt'), 27 * 5000);
  });

  test('une vente hors ligne diminue immédiatement le stock affiché', () {
    final sale = operation('sale.post', 'sale', 'sale-1', {
      'sale_date': DateTime.utc(2026, 11, 19, 9).toIso8601String(),
      'items': [
        {'variant_id': 'shirt-M', 'quantity': 3},
      ],
      'payments': [
        {'amount': 24000, 'method': 'cash'},
      ],
    });
    final snapshot = cache.snapshot(operations: [sale]);

    expect(snapshot.quantityOfVariant('shirt-M'), 7);
    expect(snapshot.quantityOfProduct('shirt'), 24);
    expect(snapshot.balances['shirt-M']!.hasPendingChanges, isTrue);
    expect(snapshot.sales['sale-1']!.syncState, SyncState.pending);
    expect(snapshot.movements.first.syncState, SyncState.pending);

    final today = summarizeSnapshot(
      snapshot,
      ReportPeriod.day(DateTime(2026, 11, 19)),
    );
    expect(today.revenue, 24000);
    expect(today.costOfGoodsSold, 15000);
    expect(today.grossProfit, 9000);
  });

  test('une entrée hors ligne augmente le stock et recalcule le CMP', () {
    final entry = operation('stock.entry', 'purchase', 'entry-1', {
      'items': [
        {'variant_id': 'shirt-S', 'quantity': 5, 'unit_cost': 6000},
      ],
      'paid_amount': 30000,
    });
    final snapshot = cache.snapshot(operations: [entry]);

    expect(snapshot.quantityOfVariant('shirt-S'), 10);
    expect(snapshot.balances['shirt-S']!.averageCost, 5500);
  });

  test('une sortie hors ligne diminue le stock affiché', () {
    final exit = operation('stock.adjust', 'product_variant', 'shirt-XL', {
      'movement_type': 'damage',
      'quantity': 1,
    });
    expect(cache.snapshot(operations: [exit]).quantityOfVariant('shirt-XL'), 3);
  });

  test('un pointage en attente fixe la quantité comptée', () {
    final count = operation('inventory.validate', 'inventory_session', 'c-1', {
      'items': [
        {
          'variant_id': 'shirt-L',
          'counted_quantity': 6,
          'expected_quantity': 8,
        },
      ],
    });
    final snapshot = cache.snapshot(operations: [count]);
    expect(snapshot.quantityOfVariant('shirt-L'), 6);
    expect(snapshot.movements.first.type, 'negative_adjustment');
    expect(snapshot.movements.first.quantity, 2);
  });

  test('un produit créé hors ligne apparaît avec ses tailles', () {
    final op = BusinessOperations.upsertProduct(
      productId: 'bag',
      name: 'Sac',
      sizes: const [VariantDraft(label: 'Petit', id: 'bag-P')],
    );
    final snapshot = cache.snapshot(
      operations: [
        operation(op.operationType, op.entityType, op.entityId, op.payload),
      ],
    );
    expect(snapshot.products['bag']!.name, 'Sac');
    expect(snapshot.variantsOf('bag').single.label, 'Petit');
    expect(snapshot.quantityOfProduct('bag'), 0);
  });

  group('pas de double application après synchronisation', () {
    final syncedAt = DateTime.utc(2026, 11, 19, 10, 5);
    SyncOperation confirmedSale() => operation(
      'sale.post',
      'sale',
      'sale-1',
      {
        'items': [
          {'variant_id': 'shirt-M', 'quantity': 3},
        ],
      },
      status: SyncQueueStatus.synced,
      syncedAt: syncedAt,
    );

    test('confirmée mais cache pas encore rafraîchi : toujours projetée', () {
      final snapshot = cache.snapshot(operations: [confirmedSale()]);
      expect(snapshot.quantityOfVariant('shirt-M'), 7);
    });

    test(
      'cache rafraîchi après confirmation : effet serveur compté une fois',
      () {
        cache.balance('shirt-M', 'shirt', 7, 5000);
        final after = syncedAt.add(const Duration(seconds: 1));
        final snapshot = cache.snapshot(
          operations: [confirmedSale()],
          passStartedAt: {
            for (final kind in CacheEntityKind.values) kind.name: after,
          },
        );
        expect(snapshot.quantityOfVariant('shirt-M'), 7);
        expect(snapshot.projectedOperationIds, isEmpty);
      },
    );

    test(
      'rafraîchissement partiel : seuls les effets absents sont projetés',
      () {
        cache.balance('shirt-M', 'shirt', 7, 5000);
        final after = syncedAt.add(const Duration(seconds: 1));
        final snapshot = cache.snapshot(
          operations: [confirmedSale()],
          passStartedAt: {CacheEntityKind.stockBalance.name: after},
        );
        expect(snapshot.quantityOfVariant('shirt-M'), 7);
        expect(snapshot.sales['sale-1'], isNotNull);
      },
    );

    test(
      'rapatriement commencé avant la confirmation : effet encore projeté',
      () {
        final before = syncedAt.subtract(const Duration(seconds: 1));
        final snapshot = cache.snapshot(
          operations: [confirmedSale()],
          passStartedAt: {
            for (final kind in CacheEntityKind.values) kind.name: before,
          },
        );
        expect(snapshot.quantityOfVariant('shirt-M'), 7);
      },
    );
  });

  test('une opération rejetée ou en conflit n’est pas projetée', () {
    for (final status in [
      SyncQueueStatus.failed,
      SyncQueueStatus.conflict,
      SyncQueueStatus.discarded,
    ]) {
      final rejected = operation('stock.adjust', 'product_variant', 'shirt-S', {
        'movement_type': 'loss',
        'quantity': 2,
      }, status: status);
      final snapshot = cache.snapshot(operations: [rejected]);
      expect(snapshot.quantityOfVariant('shirt-S'), 5, reason: status.name);
      if (status != SyncQueueStatus.discarded) {
        expect(snapshot.problemOperations, hasLength(1));
      }
    }
  });

  test(
    'parcours réel : file Drift hors ligne puis confirmation et rapatriement',
    () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      for (final entry in cache.rows.entries) {
        for (final entity in entry.value) {
          await database.entityCacheDao.applyServerEntity(entity);
        }
      }
      final repository = DriftShopRepository(
        database: database,
        ownerId: ownerId,
      );

      final operationId = await repository.submit(
        BusinessOperations.sale(
          items: const [ItemLine(variantId: 'shirt-M', quantity: 2)],
          payments: const [PaymentLine(amount: 16000)],
        ),
      );
      var snapshot = await repository.load();
      expect(snapshot.quantityOfVariant('shirt-M'), 8);
      expect(snapshot.waitingOperationCount, 1);

      // Le serveur confirme : statut synced, cache pas encore rafraîchi.
      await database.syncQueueDao.claimNext(ownerId);
      await database.syncQueueDao.markServerConfirmed(
        operationId,
        serverVersion: 'v2',
      );
      snapshot = await repository.load();
      expect(snapshot.quantityOfVariant('shirt-M'), 8);
      expect(snapshot.waitingOperationCount, 0);

      // Rapatriement complet ensuite : la quantité serveur remplace la
      // projection, sans double décrément.
      final passStart = DateTime.now().toUtc().add(const Duration(seconds: 1));
      await database.entityCacheDao.applyServerEntity(
        CachedEntity(
          ownerId: ownerId,
          entityType: CacheEntityKind.stockBalance.name,
          entityId: 'balance-shirt-M',
          serverVersion: '2',
          serverUpdatedAt: DateTime.utc(2026, 11, 19, 12),
          payload: {
            'id': 'balance-shirt-M',
            'variant_id': 'shirt-M',
            'product_id': 'shirt',
            'quantity': 8,
            'average_cost': 5000,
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
      snapshot = await repository.load();
      expect(snapshot.quantityOfVariant('shirt-M'), 8);
      expect(snapshot.projectedOperationIds, isEmpty);
    },
  );

  test('le flux du dépôt émet une nouvelle vue après chaque ajout', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    for (final entity in cache.rows.values.expand((e) => e)) {
      await database.entityCacheDao.applyServerEntity(entity);
    }
    final repository = DriftShopRepository(
      database: database,
      ownerId: ownerId,
    );
    final quantities = repository
        .watch()
        .map((s) => s.quantityOfVariant('shirt-S'))
        .distinct();
    final expectation = expectLater(quantities, emitsInOrder([5, 9]));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await repository.submit(
      BusinessOperations.stockEntry(
        items: const [
          ItemLine(variantId: 'shirt-S', quantity: 4, unitCost: 5000),
        ],
        paidAmount: 0,
      ),
    );
    await expectation;
  });
}
