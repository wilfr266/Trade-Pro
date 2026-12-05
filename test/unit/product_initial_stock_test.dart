import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/features/stock/presentation/product_form_page.dart';
import 'package:gestion_stock/shared/models/cached_entity.dart';
import 'package:gestion_stock/shared/models/shop_models.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/repositories/shop_repository.dart';
import 'package:gestion_stock/shared/services/cache_pull_service.dart';
import 'package:gestion_stock/shared/services/connectivity_service.dart';
import 'package:gestion_stock/shared/services/synchronization_service.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';

import '../helpers/shop_fixtures.dart';

/// Correction Tome 7 : stock initial saisi à la création du produit.
void main() {
  PendingOperation create25() => BusinessOperations.createProduct(
    name: 'Pagne wax',
    purchasePrice: 2000,
    sellingPrice: 3500,
    standardOpeningQuantity: 25,
    occurredAt: DateTime.utc(2026, 11, 24, 8),
  );

  SyncOperation queued(PendingOperation op, {String owner = ownerId}) =>
      SyncOperation(
        ownerId: owner,
        operationId: 'op-${op.entityId}',
        entityType: op.entityType,
        entityId: op.entityId,
        operationType: op.operationType,
        payload: op.payload,
        status: SyncQueueStatus.pending,
        attempts: 0,
        clientUpdatedAt: DateTime.utc(2026, 11, 24, 8),
        createdAt: DateTime.utc(2026, 11, 24, 8),
        updatedAt: DateTime.utc(2026, 11, 24, 8),
      );

  group('opération métier', () {
    test('1. 25 unités : UNE opération produit + stock initial', () {
      final op = create25();
      expect(op.operationType, 'product.create');
      expect(op.entityType, 'product');
      final variants = (op.payload['variants']! as List)
          .cast<Map<String, Object?>>();
      expect(variants.single['is_default'], isTrue);
      expect(op.payload['initial_stock'], [
        {
          'variant_id': variants.single['id'],
          'quantity': 25,
          'unit_cost': 2000,
        },
      ]);
      expect(op.payload['occurred_at'], '2026-11-24T08:00:00.000Z');
    });

    test('4. zéro : création simple, aucun mouvement', () {
      final op = BusinessOperations.createProduct(
        name: 'Foulard',
        standardOpeningQuantity: 0,
      );
      expect(op.operationType, 'product.upsert');
      expect(op.payload.containsKey('initial_stock'), isFalse);
    });

    test('5. quantité négative refusée', () {
      expect(
        () => BusinessOperations.createProduct(
          name: 'X',
          standardOpeningQuantity: -5,
        ),
        throwsArgumentError,
      );
      expect(
        () => BusinessOperations.createProduct(
          name: 'X',
          sizes: [const VariantDraft(label: 'S', openingQuantity: -1)],
        ),
        throwsArgumentError,
      );
      expect(
        validateOpeningQuantity('-5'),
        'La valeur ne peut pas être négative.',
      );
      expect(
        validateOpeningQuantity(''),
        'Ce champ est obligatoire.',
        reason: 'non renseigné ≠ 0',
      );
      expect(validateOpeningQuantity('0'), isNull);
      expect(validateOpeningQuantity('2,5'), isNull);
      expect(validateOpeningQuantity('1,005'), isNull);
      expect(validateOpeningQuantity('1,2345'), '3 décimales au maximum.');
    });

    test('6. tailles : une ligne par taille non nulle, mêmes UUID', () {
      final op = BusinessOperations.createProduct(
        name: 'Robe',
        sizes: [
          for (final (label, qty) in [
            ('S', 5),
            ('M', 10),
            ('L', 8),
            ('XL', 4),
            ('XXL', 0),
          ])
            VariantDraft(label: label, openingQuantity: qty),
        ],
      );
      final variants = (op.payload['variants']! as List)
          .cast<Map<String, Object?>>();
      final lines = (op.payload['initial_stock']! as List)
          .cast<Map<String, Object?>>();
      expect(variants, hasLength(5), reason: 'pas de taille Standard');
      expect(lines.map((l) => l['quantity']), [5, 10, 8, 4]);
      expect(
        lines.map((l) => l['variant_id']),
        variants.take(4).map((v) => v['id']),
      );
    });
  });

  group('projection locale (hors ligne)', () {
    test('2-3, 8. stock 25, un seul mouvement initial, valeur', () {
      final op = create25();
      final snapshot = CacheFixture().snapshot(operations: [queued(op)]);
      final product = snapshot.products[op.entityId]!;
      expect(product.name, 'Pagne wax');
      expect(snapshot.quantityOfProduct(op.entityId), 25);
      expect(snapshot.stockValueOfProduct(op.entityId), 50000);
      final movements = snapshot.movements
          .where((m) => m.productId == op.entityId)
          .toList();
      expect(movements, hasLength(1));
      expect(movements.single.type, 'opening_balance');
      expect(movements.single.quantity, 25);
      expect(movements.single.unitCost, 2000);
      expect(movements.single.syncState, SyncState.pending);
    });

    test('7. total des tailles sans double comptage', () {
      final op = BusinessOperations.createProduct(
        name: 'Robe',
        purchasePrice: 2000,
        sizes: [
          for (final (label, qty) in [('S', 5), ('M', 10), ('L', 8), ('XL', 4)])
            VariantDraft(label: label, openingQuantity: qty),
        ],
      );
      final snapshot = CacheFixture().snapshot(operations: [queued(op)]);
      final sizes = snapshot.variantsOf(op.entityId);
      expect(
        {for (final v in sizes) v.label: snapshot.quantityOfVariant(v.id)},
        {'S': 5, 'M': 10, 'L': 8, 'XL': 4},
      );
      expect(snapshot.quantityOfProduct(op.entityId), 27);
      expect(snapshot.stockValueOfProduct(op.entityId), 54000);
      expect(
        snapshot.movements.where((m) => m.productId == op.entityId),
        hasLength(4),
      );
    });

    test('une opération refusée n’affiche ni produit ni stock', () {
      final op = create25();
      final rejected = SyncOperation(
        ownerId: ownerId,
        operationId: 'op-1',
        entityType: op.entityType,
        entityId: op.entityId,
        operationType: op.operationType,
        payload: op.payload,
        status: SyncQueueStatus.failed,
        attempts: 1,
        clientUpdatedAt: DateTime.utc(2026, 11, 24),
        createdAt: DateTime.utc(2026, 11, 24),
        updatedAt: DateTime.utc(2026, 11, 24),
      );
      final snapshot = CacheFixture().snapshot(operations: [rejected]);
      expect(snapshot.products[op.entityId], isNull);
      expect(snapshot.movements, isEmpty);
    });
  });

  group('file hors ligne et synchronisation', () {
    late Directory directory;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('initial_stock');
    });
    tearDown(() => directory.delete(recursive: true));

    test('9-11. hors ligne, redémarrage, nouvel essai sans doublon, '
        'puis données confirmées', () async {
      final file = File('${directory.path}/shop.sqlite');
      final op = create25();

      // Hors ligne : enregistrement local puis « fermeture de l'application ».
      var database = AppDatabase.open(file);
      await DriftShopRepository(
        database: database,
        ownerId: ownerId,
      ).submit(op);
      await database.close();

      // 10. Redémarrage : l'opération est toujours en attente et projetée.
      database = AppDatabase.open(file);
      addTearDown(database.close);
      final repository = DriftShopRepository(
        database: database,
        ownerId: ownerId,
      );
      var snapshot = await repository.load();
      expect(snapshot.operations.single.status, SyncQueueStatus.pending);
      expect(snapshot.quantityOfProduct(op.entityId), 25);

      // 9 et 11. Reconnexion : coupure au premier envoi, succès au second.
      final sent = <String>[];
      final executor = _Executor((operation) {
        sent.add(operation.operationId);
        if (sent.length == 1) throw const SocketException('coupure');
        expect(operation.operationType, 'product.create');
        expect(operation.payload, op.payload, reason: 'payload identique');
        return SyncAccepted(operation.operationId, serverVersion: 'v1');
      });
      final service = SynchronizationService(
        ownerId,
        database.syncQueueDao,
        _Network(),
        executor,
      );
      await service.synchronizePending();
      expect(
        (await database.syncQueueDao.allOperations()).single.status,
        SyncQueueStatus.pending,
      );
      await service.synchronizePending();
      final queue = await database.syncQueueDao.allOperations();
      expect(queue, hasLength(1));
      expect(queue.single.status, SyncQueueStatus.synced);
      expect(sent, hasLength(2));
      expect(sent.toSet(), hasLength(1), reason: 'même identifiant renvoyé');
      await service.dispose();

      // Données confirmées par Supabase : elles remplacent la projection,
      // le stock et le mouvement ne sont pas comptés deux fois.
      final variantId =
          ((op.payload['variants']! as List).single as Map)['id']! as String;
      final passStart = DateTime.now().toUtc().add(const Duration(seconds: 1));
      final cache = database.entityCacheDao;
      Future<void> server(CacheEntityKind kind, Map<String, Object?> row) =>
          cache.applyServerEntity(
            CachedEntity(
              ownerId: ownerId,
              entityType: kind.name,
              entityId: '${row['id']}',
              serverVersion: '1',
              serverUpdatedAt: DateTime.utc(2026, 11, 24, 9),
              payload: row,
            ),
          );
      await server(CacheEntityKind.product, {
        'id': op.entityId,
        'name': 'Pagne wax',
        'purchase_price': 2000,
        'selling_price': 3500,
        'is_active': true,
      });
      await server(CacheEntityKind.productVariant, {
        'id': variantId,
        'product_id': op.entityId,
        'label': 'Standard',
        'is_default': true,
        'is_active': true,
      });
      await server(CacheEntityKind.stockBalance, {
        'id': 'balance-$variantId',
        'variant_id': variantId,
        'product_id': op.entityId,
        'quantity': 25,
        'average_cost': 2000,
      });
      await server(CacheEntityKind.stockMovement, {
        'id': 'mvt-server',
        'product_id': op.entityId,
        'variant_id': variantId,
        'movement_type': 'opening_balance',
        'quantity': 25,
        'unit_cost': 2000,
        'occurred_at': '2026-11-24T08:00:00Z',
        'notes': 'Entrée de stock initiale',
      });
      for (final kind in CacheEntityKind.values) {
        await cache.markPassCompleted(
          ownerId: ownerId,
          entityType: kind.name,
          startedAt: passStart,
        );
      }
      snapshot = await repository.load();
      expect(snapshot.quantityOfProduct(op.entityId), 25);
      final movements = snapshot.movements
          .where((m) => m.productId == op.entityId)
          .toList();
      expect(movements.single.id, 'mvt-server');
      expect(snapshot.products[op.entityId]!.syncState, SyncState.confirmed);
    });

    test('12. isolation : l’opération d’un autre compte n’est ni visible '
        'ni envoyée', () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final op = create25();
      await DriftShopRepository(
        database: database,
        ownerId: 'owner-2',
      ).submit(op);

      final mine = await DriftShopRepository(
        database: database,
        ownerId: ownerId,
      ).load();
      expect(mine.products[op.entityId], isNull);
      expect(mine.operations, isEmpty);

      final executor = _Executor(
        (operation) => SyncAccepted(operation.operationId, serverVersion: 'v'),
      );
      await SynchronizationService(
        ownerId,
        database.syncQueueDao,
        _Network(),
        executor,
      ).synchronizePending();
      expect(executor.calls, 0);
      final theirs = await DriftShopRepository(
        database: database,
        ownerId: 'owner-2',
      ).load();
      expect(theirs.quantityOfProduct(op.entityId), 25);
    });
  });
}

class _Network implements NetworkMonitor {
  @override
  Future<bool> hasNetworkInterface() async => true;

  @override
  Stream<bool> get availabilityChanges => const Stream<bool>.empty();
}

class _Executor implements SyncOperationExecutor {
  _Executor(this.handler);

  final SyncExecutionResult Function(SyncOperation operation) handler;
  int calls = 0;

  @override
  Future<SyncExecutionResult> execute(SyncOperation operation) async {
    calls++;
    return handler(operation);
  }
}
