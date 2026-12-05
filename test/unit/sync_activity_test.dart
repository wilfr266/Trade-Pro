import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/services/connectivity_service.dart';
import 'package:gestion_stock/shared/services/synchronization_service.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';

void main() {
  test(
    'l’indicateur passe par « en cours » puis « terminé » sur reçu serveur',
    () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      await database.syncQueueDao.enqueueOperation(
        'owner-1',
        BusinessOperations.expense(label: 'Taxi', amount: 2000),
      );
      final service = SynchronizationService(
        'owner-1',
        database.syncQueueDao,
        _Network(),
        _AcceptAll(),
      );
      final states = <(bool, SyncRunStatus?)>[];
      final subscription = service.activityChanges.listen(
        (activity) =>
            states.add((activity.isRunning, activity.lastReport?.status)),
      );

      final report = await service.synchronizeAll();
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(report.status, SyncRunStatus.completed);
      expect(report.confirmedCount, 1);
      expect(states.first.$1, isTrue);
      expect(states.last, (false, SyncRunStatus.completed));
      expect(
        (await database.syncQueueDao.allOperations()).single.status,
        SyncQueueStatus.synced,
      );
    },
  );

  test('une saisie faite pendant une passe est envoyée sans attendre', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);
    final executor = _AcceptAll();
    final service = SynchronizationService(
      'owner-1',
      database.syncQueueDao,
      _Network(),
      executor,
    );
    await database.syncQueueDao.enqueueOperation(
      'owner-1',
      BusinessOperations.expense(label: 'A', amount: 1000),
    );
    executor.onExecute = () async {
      if (executor.calls == 1) {
        // Saisie pendant l'envoi : elle ne doit pas attendre le prochain réseau.
        await database.syncQueueDao.enqueueOperation(
          'owner-1',
          BusinessOperations.expense(label: 'B', amount: 1000),
        );
        final concurrent = await service.synchronizeAll();
        expect(concurrent.failureCode, 'sync_already_running');
      }
    };

    await service.synchronizeAll();

    final operations = await database.syncQueueDao.allOperations();
    expect(operations, hasLength(2));
    expect(operations.every((o) => o.status == SyncQueueStatus.synced), isTrue);
  });
}

class _Network implements NetworkMonitor {
  @override
  Stream<bool> get availabilityChanges => const Stream.empty();

  @override
  Future<bool> hasNetworkInterface() async => true;
}

class _AcceptAll implements SyncOperationExecutor {
  int calls = 0;
  Future<void> Function()? onExecute;

  @override
  Future<SyncExecutionResult> execute(SyncOperation operation) async {
    calls++;
    await onExecute?.call();
    return SyncAccepted(operation.operationId, serverVersion: 'v$calls');
  }
}
