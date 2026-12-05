import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/services/connectivity_service.dart';
import 'package:gestion_stock/shared/services/synchronization_service.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';

void main() {
  test('un produit sans taille reçoit une variante Standard côté client', () {
    final operation = BusinessOperations.upsertProduct(
      name: 'Sac',
      purchasePrice: 2000,
      sellingPrice: 3500,
    );
    final variants = operation.payload['variants']! as List;
    expect(operation.operationType, 'product.upsert');
    expect(variants, hasLength(1));
    expect((variants.single as Map)['label'], 'Standard');
    expect((variants.single as Map)['id'], isNotEmpty);
  });

  test('un produit avec tailles envoie une variante par taille', () {
    final operation = BusinessOperations.upsertProduct(
      name: 'Chemise homme',
      sizes: const [
        VariantDraft(label: 'S'),
        VariantDraft(label: 'M'),
        VariantDraft(label: 'L'),
        VariantDraft(label: 'XL'),
      ],
    );
    final labels = [
      for (final variant in operation.payload['variants']! as List)
        (variant as Map)['label'],
    ];
    expect(labels, ['S', 'M', 'L', 'XL']);
  });

  test(
    'vente, entrée, pointage et dépense produisent des payloads valides',
    () {
      final sale = BusinessOperations.sale(
        items: const [ItemLine(variantId: 'v1', quantity: 5)],
        payments: const [PaymentLine(amount: 40000)],
      );
      expect(sale.entityType, 'sale');
      expect((sale.payload['payments']! as List).single, {
        'amount': 40000,
        'method': 'cash',
      });
      expect(
        ((sale.payload['items']! as List).single as Map).containsKey(
          'unit_price',
        ),
        isFalse,
      );

      final entry = BusinessOperations.stockEntry(
        items: const [ItemLine(variantId: 'v1', quantity: 5, unitCost: 5000)],
        paidAmount: 25000,
      );
      expect(entry.operationType, 'stock.entry');
      expect(entry.payload['paid_amount'], 25000);

      final count = BusinessOperations.stockCount(
        countedByVariant: {'v1': 3},
        expectedQuantities: {'v1': 4},
      );
      expect(((count.payload['items']! as List).single as Map), {
        'variant_id': 'v1',
        'counted_quantity': 3,
        'expected_quantity': 4,
      });

      final expense = BusinessOperations.expense(
        label: 'Taxi',
        amount: 2000,
        date: DateTime(2026, 11, 10),
      );
      expect(expense.payload['expense_date'], '2026-11-10');
    },
  );

  test('les opérations invalides sont refusées avant la file', () {
    expect(() => BusinessOperations.sale(items: const []), throwsArgumentError);
    expect(
      () => BusinessOperations.sale(
        items: const [ItemLine(variantId: 'v', quantity: 0)],
      ),
      throwsArgumentError,
    );
    expect(
      () => BusinessOperations.expense(label: 'x', amount: 0),
      throwsArgumentError,
    );
    expect(
      () => BusinessOperations.setOrderStatus('o', 'delivered'),
      throwsArgumentError,
    );
  });

  test('la livraison fournit l\'UUID de l\'unique vente créée', () {
    final delivery = BusinessOperations.deliverOrder(orderId: 'o1');
    expect(delivery.payload['sale_id'], isNotEmpty);
  });

  test(
    'une vente hors ligne reste en attente puis est confirmée au retour réseau',
    () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final queue = database.syncQueueDao;
      final network = _SwitchableNetwork(online: false);
      var calls = 0;
      final service = SynchronizationService(
        'owner-1',
        queue,
        network,
        _Executor((operation) async {
          calls++;
          if (calls == 1) throw Exception('réseau coupé');
          return SyncAccepted(operation.operationId, serverVersion: 'v1');
        }),
      );

      final operationId = await queue.enqueueOperation(
        'owner-1',
        BusinessOperations.sale(
          items: const [ItemLine(variantId: 'v1', quantity: 1)],
          payments: const [PaymentLine(amount: 8000)],
        ),
      );

      expect(
        (await service.synchronizePending()).status,
        SyncRunStatus.offline,
      );
      network.online = true;
      expect(
        (await service.synchronizePending()).status,
        SyncRunStatus.retryableFailure,
      );
      expect(
        (await queue.findById(operationId))?.status,
        SyncQueueStatus.pending,
      );
      expect(
        (await service.synchronizePending()).status,
        SyncRunStatus.completed,
      );
      final saved = await queue.findById(operationId);
      expect(saved?.status, SyncQueueStatus.synced);
      expect(saved?.attempts, 2);
      expect(saved?.operationId, operationId);
    },
  );
}

class _Executor implements SyncOperationExecutor {
  _Executor(this._handler);

  final Future<SyncExecutionResult> Function(SyncOperation) _handler;

  @override
  Future<SyncExecutionResult> execute(SyncOperation operation) =>
      _handler(operation);
}

class _SwitchableNetwork implements NetworkMonitor {
  _SwitchableNetwork({required this.online});

  bool online;

  @override
  Stream<bool> get availabilityChanges => const Stream.empty();

  @override
  Future<bool> hasNetworkInterface() async => online;
}
