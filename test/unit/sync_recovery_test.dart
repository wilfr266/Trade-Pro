import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/shared/models/sync_operation.dart';
import 'package:gestion_stock/shared/models/sync_status.dart';
import 'package:gestion_stock/shared/repositories/entity_cache_repository.dart';
import 'package:gestion_stock/shared/services/cache_pull_service.dart';
import 'package:gestion_stock/shared/services/connectivity_service.dart';
import 'package:gestion_stock/shared/services/synchronization_service.dart';
import 'package:gestion_stock/shared/sync/business_operations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Incident « Erreur de synchronisation » au démarrage : la table `profiles`
/// était filtrée sur une colonne `owner_id` inexistante (42703 sur le vrai
/// Supabase), et cet échec empêchait aussi l'envoi de la file.
void main() {
  const owner = 'owner-1';
  late AppDatabase database;

  setUp(() => database = AppDatabase.inMemory());
  tearDown(() => database.close());

  Future<void> enqueue(String label) => database.syncQueueDao.enqueueOperation(
    owner,
    BusinessOperations.expense(label: label, amount: 1000),
  );

  Future<List<SyncOperation>> queue() => database.syncQueueDao.allOperations();

  CachePullService pullWith(_Source source) => CachePullService(
    cacheRepository: DriftEntityCacheRepository(database.entityCacheDao),
    pullSource: source,
  );

  group('colonnes du rapatriement', () {
    test('profiles est filtrée sur id, les autres tables sur owner_id', () {
      expect(CacheEntityKind.profile.ownerColumn, 'id');
      for (final kind in CacheEntityKind.values) {
        if (kind == CacheEntityKind.profile) continue;
        expect(kind.ownerColumn, 'owner_id', reason: kind.tableName);
      }
    });

    test('chaque table rapatriée possède les colonnes interrogées '
        '(schéma réel des migrations)', () {
      final schema =
          jsonDecode(
                File('test/fixtures/postgres_schema.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
      final viewSql = File(
        'supabase/migrations/20261120000100_order_history_and_photos.sql',
      ).readAsStringSync();
      for (final kind in CacheEntityKind.values) {
        final columns = <String>{};
        final table = schema[kind.tableName];
        if (table == null) {
          // Vue Tome 4 : colonnes lues dans sa définition.
          expect(kind.tableName, 'v_order_events');
          for (final name in ['id', 'owner_id', 'created_at']) {
            if (viewSql.contains('l.$name')) columns.add(name);
          }
        } else {
          columns.addAll(_columnNames(table));
        }
        for (final column in {'id', kind.ownerColumn, kind.changedAtColumn}) {
          expect(
            columns,
            contains(column),
            reason: '${kind.tableName}.$column',
          );
        }
      }
    });
  });

  test(
    'une table en échec n’empêche ni les autres tables ni l’envoi',
    () async {
      await enqueue('Taxi');
      final source = _Source(
        failOn: {
          CacheEntityKind.profile: const PostgrestException(
            message: 'column profiles.owner_id does not exist',
            code: '42703',
            details: 'valeur-sensible',
          ),
        },
      );
      final service = SynchronizationService(
        owner,
        database.syncQueueDao,
        _Network(),
        _Executor(),
        pullWith(source),
      );

      final report = await service.synchronizeAll();

      expect((await queue()).single.status, SyncQueueStatus.synced);
      expect(report.confirmedCount, 1);
      expect(report.status, SyncRunStatus.retryableFailure);
      expect(report.failureStep, SyncStep.pull);
      expect(report.failureEntity, 'profiles');
      expect(report.failureCode, '42703');
      expect(report.failureMessage, contains('owner_id'));
      expect(report.failureMessage, isNot(contains('valeur-sensible')));
      // Toutes les autres tables ont quand même été interrogées.
      expect(
        source.requested,
        containsAll(
          CacheEntityKind.values.where((k) => k != CacheEntityKind.profile),
        ),
      );
      await service.dispose();
    },
  );

  test('rapatriement corrigé : passe complète sans erreur', () async {
    await enqueue('Taxi');
    final service = SynchronizationService(
      owner,
      database.syncQueueDao,
      _Network(),
      _Executor(),
      pullWith(_Source()),
    );
    final report = await service.synchronizeAll();
    expect(report.status, SyncRunStatus.completed);
    expect(
      SyncStatusView(isOnline: true, lastRun: report.status).label,
      'Synchronisé',
    );
    await service.dispose();
  });

  test('une opération refusée est conservée, les suivantes partent', () async {
    await enqueue('A');
    await enqueue('B');
    final executor = _Executor(
      onCall: (call) =>
          call == 1 ? throw const SyncPermanentFailure('23514') : null,
    );
    final service = SynchronizationService(
      owner,
      database.syncQueueDao,
      _Network(),
      executor,
    );

    final report = await service.synchronizePending();
    final operations = await queue();

    expect(report.status, SyncRunStatus.failed);
    expect(report.failureCode, '23514');
    expect(report.confirmedCount, 1);
    expect(operations.map((o) => o.status), [
      SyncQueueStatus.failed,
      SyncQueueStatus.synced,
    ]);
    expect(operations.first.lastError, '23514');
  });

  test('le retour du réseau déclenche l’envoi automatiquement', () async {
    final network = _Network(false);
    final service = SynchronizationService(
      owner,
      database.syncQueueDao,
      network,
      _Executor(),
    );
    await service.start();
    await enqueue('Hors ligne');
    expect((await queue()).single.status, SyncQueueStatus.pending);

    network.setOnline(true);
    await _until(
      () async => (await queue()).single.status == SyncQueueStatus.synced,
    );
    await service.dispose();
  });

  test('erreur réseau : nouvel essai automatique temporisé, sans doublon '
      '(même identifiant renvoyé)', () async {
    await enqueue('Coupure');
    final executor = _Executor(
      onCall: (call) => call == 1
          ? throw const SocketException('connexion interrompue')
          : null,
    );
    final delays = <int>[];
    final service = SynchronizationService(
      owner,
      database.syncQueueDao,
      _Network(),
      executor,
      null,
      (attempt) {
        delays.add(attempt);
        return const Duration(milliseconds: 20);
      },
    );

    await service.start();
    final afterFirst = (await queue()).single;
    expect(afterFirst.status, SyncQueueStatus.pending);
    expect(afterFirst.lastError, 'network');

    await _until(
      () async => (await queue()).single.status == SyncQueueStatus.synced,
    );
    expect(delays, [0]);
    // Le serveur reçoit deux fois le même identifiant : son reçu
    // d'idempotence (testé en SQL) empêche toute double application.
    expect(executor.sentIds.toSet(), hasLength(1));
    expect(executor.sentIds, hasLength(2));
    expect(await queue(), hasLength(1));
    await service.dispose();
  });

  test('temporisation progressive plafonnée à 5 minutes', () {
    expect(defaultSyncRetryDelay(0), const Duration(seconds: 5));
    expect(defaultSyncRetryDelay(1), const Duration(seconds: 10));
    expect(defaultSyncRetryDelay(3), const Duration(seconds: 40));
    expect(defaultSyncRetryDelay(20), const Duration(minutes: 5));
  });

  test('diagnostic : codes sûrs, jamais details ni hint', () {
    final described = describeSyncError(
      const PostgrestException(
        message: 'permission denied for table products',
        code: '42501',
        details: 'jeton',
        hint: 'mot de passe',
      ),
    );
    expect(described.code, '42501');
    expect(described.message, 'permission denied for table products');
    expect(describeSyncError(const SocketException('x')).code, 'network');
    expect(describeSyncError(TimeoutException('x')).code, 'timeout');
    expect(describeSyncError(StateError('secret')).message, isNull);
  });

  test('indicateur : états distincts erreur / conflit / en attente', () {
    expect(
      const SyncStatusView(
        isOnline: true,
        problemCount: 1,
        conflictCount: 1,
      ).label,
      'Conflit à résoudre',
    );
    expect(
      const SyncStatusView(
        isOnline: true,
        problemCount: 2,
        conflictCount: 1,
      ).label,
      'Erreur de synchronisation',
    );
    expect(
      const SyncStatusView(
        isOnline: true,
        waitingCount: 2,
        lastRun: SyncRunStatus.completed,
      ).label,
      'En attente d’envoi',
      reason: 'jamais « Synchronisé » avec des opérations en attente',
    );
    expect(const SyncStatusView(waitingCount: 2).label, 'Hors ligne');
  });
}

Iterable<String> _columnNames(Object? table) sync* {
  if (table is Map) {
    for (final key in table.keys) {
      yield key.toString();
    }
  } else if (table is List) {
    for (final column in table) {
      if (column is String) yield column;
      if (column is Map && column['name'] is String) {
        yield column['name'] as String;
      }
    }
  }
}

Future<void> _until(Future<bool> Function() condition) async {
  for (var i = 0; i < 200; i++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition not reached');
}

class _Network implements NetworkMonitor {
  _Network([this._online = true]);

  bool _online;
  final _changes = StreamController<bool>.broadcast();

  void setOnline(bool value) {
    _online = value;
    _changes.add(value);
  }

  @override
  Future<bool> hasNetworkInterface() async => _online;

  @override
  Stream<bool> get availabilityChanges => _changes.stream;
}

class _Executor implements SyncOperationExecutor {
  _Executor({this.onCall});

  final void Function(int call)? onCall;
  final List<String> sentIds = [];
  int _calls = 0;

  @override
  Future<SyncExecutionResult> execute(SyncOperation operation) async {
    _calls++;
    sentIds.add(operation.operationId);
    onCall?.call(_calls);
    return SyncAccepted(operation.operationId, serverVersion: 'v$_calls');
  }
}

class _Source implements CachePullSource {
  _Source({this.failOn = const {}});

  final Map<CacheEntityKind, Exception> failOn;
  final Set<CacheEntityKind> requested = {};

  @override
  Future<RemoteEntityPage> fetchPage({
    required String ownerId,
    required CacheEntityKind entityKind,
    required String? cursor,
    required int pageSize,
  }) async {
    requested.add(entityKind);
    final failure = failOn[entityKind];
    if (failure != null) throw failure;
    return RemoteEntityPage(
      entities: const [],
      nextCursor: cursor,
      hasMore: false,
    );
  }
}
