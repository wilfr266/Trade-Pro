import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/database/daos/sync_queue_dao.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/services/connectivity_service.dart';
import 'package:gestion_stock/shared/services/synchronization_service.dart';

void main() {
  late AppDatabase database;

  setUp(() {
    database = AppDatabase.inMemory();
  });

  tearDown(() async {
    await database.close();
  });

  test(
    'does not duplicate an operation with the same idempotency UUID',
    () async {
      final queue = database.syncQueueDao;
      const operationId = '8d3bdf90-6c53-4d12-8d37-7f6bf880ff01';

      await _enqueue(queue, operationId: operationId, amount: 10);
      await _enqueue(queue, operationId: operationId, amount: 99);

      final operations = await queue.allOperations();
      expect(operations, hasLength(1));
      expect(operations.single.operationId, operationId);
      expect(operations.single.payload['amount'], 10);
    },
  );

  test('leaves operations pending while offline', () async {
    final operationId = await _enqueue(database.syncQueueDao);
    final executor = _FakeExecutor((operation) async {
      return SyncAccepted(operation.operationId, serverVersion: 'v1');
    });
    final service = SynchronizationService(
      'owner-1',
      database.syncQueueDao,
      _FakeNetworkMonitor(isOnline: false),
      executor,
    );

    final report = await service.synchronizePending();

    expect(report.status, SyncRunStatus.offline);
    expect(executor.calls, 0);
    expect(
      (await database.syncQueueDao.findById(operationId))?.status,
      SyncQueueStatus.pending,
    );
  });

  test(
    'marks an operation synced only after a matching server receipt',
    () async {
      final operationId = await _enqueue(database.syncQueueDao);
      final service = SynchronizationService(
        'owner-1',
        database.syncQueueDao,
        _FakeNetworkMonitor(isOnline: true),
        _FakeExecutor((operation) async {
          return SyncAccepted(
            operation.operationId,
            serverVersion: 'revision-4',
          );
        }),
      );

      final report = await service.synchronizePending();
      final savedOperation = await database.syncQueueDao.findById(operationId);

      expect(report.status, SyncRunStatus.completed);
      expect(report.confirmedCount, 1);
      expect(savedOperation?.status, SyncQueueStatus.synced);
      expect(savedOperation?.serverVersion, 'revision-4');
      expect(savedOperation?.syncedAt, isNotNull);
      expect(savedOperation?.attempts, 1);
    },
  );

  test('does not confirm an operation before it is being processed', () async {
    final queue = database.syncQueueDao;
    final operationId = await _enqueue(queue);

    await expectLater(
      queue.markServerConfirmed(operationId, serverVersion: 'revision-1'),
      throwsA(isA<StateError>()),
    );
    expect(
      (await queue.findById(operationId))?.status,
      SyncQueueStatus.pending,
    );
  });

  test(
    'resumes an in-progress operation after an application interruption',
    () async {
      final queue = database.syncQueueDao;
      final operationId = await _enqueue(queue);
      final interruptedOperation = await queue.claimNext('owner-1');

      expect(interruptedOperation?.status, SyncQueueStatus.processing);
      expect(
        (await queue.findById(operationId))?.status,
        SyncQueueStatus.processing,
      );

      final service = SynchronizationService(
        'owner-1',
        queue,
        _FakeNetworkMonitor(isOnline: true),
        _FakeExecutor((operation) async {
          return SyncAccepted(
            operation.operationId,
            serverVersion: 'revision-5',
          );
        }),
      );
      final report = await service.synchronizePending();

      expect(report.status, SyncRunStatus.completed);
      expect(
        (await queue.findById(operationId))?.status,
        SyncQueueStatus.synced,
      );
      expect((await queue.findById(operationId))?.attempts, 2);
    },
  );

  test('preserves local operation state on a version conflict', () async {
    final queue = database.syncQueueDao;
    final operationId = await _enqueue(queue, baseServerVersion: 'revision-2');
    final service = SynchronizationService(
      'owner-1',
      queue,
      _FakeNetworkMonitor(isOnline: true),
      _FakeExecutor((operation) async {
        return SyncConflict(
          operation.operationId,
          conflictCode: 'stale_version',
        );
      }),
    );

    final report = await service.synchronizePending();
    final savedOperation = await queue.findById(operationId);

    expect(report.status, SyncRunStatus.conflict);
    expect(savedOperation?.status, SyncQueueStatus.conflict);
    expect(savedOperation?.serverVersion, 'revision-2');
    expect(savedOperation?.payload['amount'], 10);
  });

  test(
    'returns a failed operation to pending without persisting exception text',
    () async {
      final queue = database.syncQueueDao;
      final operationId = await _enqueue(queue);
      final service = SynchronizationService(
        'owner-1',
        queue,
        _FakeNetworkMonitor(isOnline: true),
        _FakeExecutor((operation) async {
          throw StateError('sensitive response value');
        }),
      );

      final report = await service.synchronizePending();
      final savedOperation = await queue.findById(operationId);

      expect(report.status, SyncRunStatus.retryableFailure);
      expect(savedOperation?.status, SyncQueueStatus.pending);
      expect(savedOperation?.lastError, 'StateError');
      expect(savedOperation?.lastError, isNot(contains('sensitive')));
    },
  );

  test(
    'stores a permanent server rejection as failed instead of retrying it',
    () async {
      final queue = database.syncQueueDao;
      final operationId = await _enqueue(queue);
      final service = SynchronizationService(
        'owner-1',
        queue,
        _FakeNetworkMonitor(isOnline: true),
        _FakeExecutor((operation) async {
          throw const SyncPermanentFailure('23514');
        }),
      );

      final report = await service.synchronizePending();
      final savedOperation = await queue.findById(operationId);

      expect(report.status, SyncRunStatus.failed);
      expect(savedOperation?.status, SyncQueueStatus.failed);
      expect(savedOperation?.lastError, '23514');
    },
  );

  test('does not claim another owner’s pending operation', () async {
    final queue = database.syncQueueDao;
    await queue.enqueue(
      ownerId: 'owner-2',
      entityType: 'test_entity',
      entityId: '00000000-0000-4000-8000-000000000002',
      operationType: 'upsert',
      payload: {'amount': 10},
    );

    expect(await queue.claimNext('owner-1'), isNull);
    expect(await queue.claimNext('owner-2'), isNotNull);
  });
}

Future<String> _enqueue(
  SyncQueueDao queue, {
  String? operationId,
  String? baseServerVersion,
  int amount = 10,
}) {
  return queue.enqueue(
    ownerId: 'owner-1',
    entityType: 'test_entity',
    entityId: '00000000-0000-4000-8000-000000000001',
    operationType: 'upsert',
    payload: {'amount': amount},
    baseServerVersion: baseServerVersion,
    operationId: operationId,
  );
}

class _FakeNetworkMonitor implements NetworkMonitor {
  const _FakeNetworkMonitor({required this.isOnline});

  final bool isOnline;

  @override
  Future<bool> hasNetworkInterface() async => isOnline;

  @override
  Stream<bool> get availabilityChanges => const Stream<bool>.empty();
}

class _FakeExecutor implements SyncOperationExecutor {
  _FakeExecutor(this.handler);

  final Future<SyncExecutionResult> Function(SyncOperation operation) handler;
  int calls = 0;

  @override
  Future<SyncExecutionResult> execute(SyncOperation operation) {
    calls++;
    return handler(operation);
  }
}
