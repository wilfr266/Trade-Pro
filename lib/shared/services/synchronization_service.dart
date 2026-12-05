import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../database/daos/sync_queue_dao.dart';
import '../../shared/models/sync_operation.dart';
import 'cache_pull_service.dart';
import 'connectivity_service.dart';

Future<bool> ensureOwnerSession(
  GoTrueClient auth,
  String ownerId, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  try {
    final session = auth.currentSession;
    if (session == null || session.user.id != ownerId) return false;

    final expiresAtSeconds = session.expiresAt;
    if (expiresAtSeconds != null) {
      final expiresAt = DateTime.fromMillisecondsSinceEpoch(
        expiresAtSeconds * 1000,
      );
      if (expiresAt.isAfter(DateTime.now().add(const Duration(minutes: 1)))) {
        return auth.currentUser?.id == ownerId;
      }
    }

    await auth.refreshSession().timeout(timeout);
    return auth.currentUser?.id == ownerId;
  } catch (_) {
    return false;
  }
}

sealed class SyncExecutionResult {
  const SyncExecutionResult(this.operationId);

  final String operationId;
}

class SyncAccepted extends SyncExecutionResult {
  const SyncAccepted(super.operationId, {required this.serverVersion});

  final String serverVersion;
}

class SyncConflict extends SyncExecutionResult {
  const SyncConflict(super.operationId, {required this.conflictCode});

  final String conflictCode;
}

abstract interface class SyncOperationExecutor {
  Future<SyncExecutionResult> execute(SyncOperation operation);
}

class SyncPermanentFailure implements Exception {
  const SyncPermanentFailure(this.safeCode);

  final String safeCode;
}

class SyncSessionMismatch implements Exception {
  const SyncSessionMismatch();
}

Duration defaultSyncRetryDelay(int attempt) {
  final seconds = 5 * (1 << attempt.clamp(0, 6));
  return Duration(seconds: seconds > 300 ? 300 : seconds);
}

class SyncErrorDescription {
  const SyncErrorDescription({required this.code, this.message});

  final String code;
  final String? message;
}

SyncErrorDescription describeSyncError(Object error) {
  if (error is SocketException) {
    return const SyncErrorDescription(code: 'network');
  }
  if (error is TimeoutException) {
    return const SyncErrorDescription(code: 'timeout');
  }
  if (error is PostgrestException) {
    final message = error.code == null || error.code!.isEmpty
        ? null
        : error.message;
    return SyncErrorDescription(
      code: error.code ?? 'postgrest',
      message: message,
    );
  }
  if (error is StateError) {
    return const SyncErrorDescription(code: 'StateError');
  }
  return const SyncErrorDescription(code: 'unknown');
}

class SupabaseRpcSyncExecutor implements SyncOperationExecutor {
  const SupabaseRpcSyncExecutor(this._client);

  final SupabaseClient _client;

  @override
  Future<SyncExecutionResult> execute(SyncOperation operation) async {
    if (operation.ownerId == null ||
        operation.ownerId != _client.auth.currentUser?.id) {
      throw const SyncPermanentFailure('owner_mismatch');
    }
    final Map<String, Object?> response;
    try {
      response = await _client.rpc<Map<String, Object?>>(
        'apply_sync_operation',
        params: {
          'p_operation_id': operation.operationId,
          'p_entity_type': operation.entityType,
          'p_entity_id': operation.entityId,
          'p_operation_type': operation.operationType,
          'p_payload': operation.payload,
          'p_base_server_version': operation.serverVersion,
          'p_client_updated_at': operation.clientUpdatedAt.toIso8601String(),
        },
      );
    } on PostgrestException catch (error) {
      final code = error.code;
      if (code != null && _isPermanentPostgrestCode(code)) {
        throw SyncPermanentFailure(code);
      }
      rethrow;
    }
    final responseOperationId = response['operation_id'];
    if (responseOperationId != operation.operationId) {
      throw const FormatException('Synchronization receipt ID mismatch.');
    }

    return switch (response['status']) {
      'accepted' => SyncAccepted(
        operation.operationId,
        serverVersion: response['server_version']?.toString() ?? '',
      ),
      'conflict' => SyncConflict(
        operation.operationId,
        conflictCode:
            response['conflict_code']?.toString() ?? 'version_conflict',
      ),
      _ => throw const FormatException('Unknown synchronization response.'),
    };
  }

  bool _isPermanentPostgrestCode(String code) =>
      code.startsWith('22') ||
      code.startsWith('23') ||
      code.startsWith('28') ||
      code.startsWith('42') ||
      code == 'P0002' ||
      code == 'PGRST202';
}

enum SyncRunStatus { completed, offline, conflict, failed, retryableFailure }

enum SyncStep { pull, push }

class SyncRunReport {
  const SyncRunReport({
    required this.status,
    this.confirmedCount = 0,
    this.failureCode,
    this.failureStep,
    this.failureEntity,
    this.failureMessage,
  });

  final SyncRunStatus status;
  final int confirmedCount;
  final String? failureCode;
  final SyncStep? failureStep;
  final String? failureEntity;
  final String? failureMessage;
}

class SynchronizationService {
  SynchronizationService(
    this._ownerId,
    this._queue,
    this._network,
    this._executor, [
    this._cachePull,
    Duration Function(int attempt)? retryDelay,
  ]) : _retryDelay = retryDelay ?? defaultSyncRetryDelay;

  final String _ownerId;
  final SyncQueueDao _queue;
  final NetworkMonitor _network;
  final SyncOperationExecutor _executor;
  final CachePullService? _cachePull;
  final Duration Function(int attempt) _retryDelay;
  bool _isRunning = false;
  bool _isStarted = false;
  StreamSubscription<bool>? _connectivitySubscription;
  Timer? _retryTimer;
  int _retryAttempt = 0;

  Future<void> recoverInterruptedOperations() =>
      _queue.resumeInterrupted(_ownerId);

  Future<void> start() async {
    if (_isStarted) return;
    _isStarted = true;
    await recoverInterruptedOperations();
    _connectivitySubscription = _network.availabilityChanges.listen((online) {
      if (online) unawaited(synchronizeAll());
    });
    if (_cachePull == null) {
      await synchronizeAll();
    } else {
      unawaited(synchronizeAll());
    }
  }

  Future<void> dispose() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    await _connectivitySubscription?.cancel();
    _connectivitySubscription = null;
    _isStarted = false;
    await _activityController.close();
  }

  Future<SyncRunReport> synchronizePending() async {
    if (_isRunning) {
      return const SyncRunReport(
        status: SyncRunStatus.retryableFailure,
        failureCode: 'sync_already_running',
      );
    }
    if (!await _network.hasNetworkInterface()) {
      return const SyncRunReport(status: SyncRunStatus.offline);
    }

    _isRunning = true;
    var confirmedCount = 0;
    SyncRunReport? terminalFailure;
    try {
      await recoverInterruptedOperations();
      while (true) {
        final operation = await _queue.claimNext(_ownerId);
        if (operation == null) {
          if (terminalFailure != null) {
            return SyncRunReport(
              status: terminalFailure.status,
              confirmedCount: confirmedCount,
              failureCode: terminalFailure.failureCode,
              failureStep: terminalFailure.failureStep,
              failureEntity: terminalFailure.failureEntity,
              failureMessage: terminalFailure.failureMessage,
            );
          }
          return SyncRunReport(
            status: SyncRunStatus.completed,
            confirmedCount: confirmedCount,
          );
        }

        try {
          final result = await _executor.execute(operation);
          if (result.operationId != operation.operationId) {
            throw const FormatException('Synchronization receipt ID mismatch.');
          }

          switch (result) {
            case SyncAccepted(:final serverVersion):
              if (serverVersion.isEmpty) {
                throw const FormatException('Server version is required.');
              }
              await _queue.markServerConfirmed(
                operation.operationId,
                serverVersion: serverVersion,
              );
              confirmedCount++;
            case SyncConflict(:final conflictCode):
              await _queue.markConflict(operation.operationId, conflictCode);
              return SyncRunReport(
                status: SyncRunStatus.conflict,
                confirmedCount: confirmedCount,
                failureCode: conflictCode,
              );
          }
        } on SyncSessionMismatch {
          await _queue.markRetryable(operation.operationId, 'session_changed');
          return SyncRunReport(
            status: SyncRunStatus.retryableFailure,
            confirmedCount: confirmedCount,
            failureCode: 'session_changed',
            failureStep: SyncStep.push,
          );
        } on SyncPermanentFailure catch (error) {
          await _queue.markFailed(operation.operationId, error.safeCode);
          terminalFailure ??= SyncRunReport(
            status: SyncRunStatus.failed,
            confirmedCount: confirmedCount,
            failureCode: error.safeCode,
            failureStep: SyncStep.push,
          );
        } catch (error) {
          final description = describeSyncError(error);
          await _queue.markRetryable(operation.operationId, description.code);
          if (description.code == 'network' || description.code == 'timeout') {
            _scheduleRetry();
          }
          return SyncRunReport(
            status: SyncRunStatus.retryableFailure,
            confirmedCount: confirmedCount,
            failureCode: description.code,
            failureStep: SyncStep.push,
            failureMessage: description.message,
          );
        }
      }
    } finally {
      _isRunning = false;
    }
  }

  /// Passe complète : rapatriement, envoi de la file, puis nouveau
  /// rapatriement si des opérations ont été confirmées (le cache reflète
  /// alors l'effet serveur et la projection locale cesse de l'appliquer).
  /// Une demande reçue pendant une passe en déclenche une nouvelle ensuite.
  Future<SyncRunReport> synchronizeAll() async {
    if (_isFullRunActive) {
      _rerunRequested = true;
      return const SyncRunReport(
        status: SyncRunStatus.retryableFailure,
        failureCode: 'sync_already_running',
      );
    }
    _isFullRunActive = true;
    try {
      SyncRunReport report;
      do {
        _rerunRequested = false;
        report = await _runOnce();
      } while (_rerunRequested && report.status == SyncRunStatus.completed);
      return report;
    } finally {
      _isFullRunActive = false;
    }
  }

  /// Dernier état connu, pour l'indicateur de synchronisation.
  SyncActivity get currentActivity => _activity;

  Stream<SyncActivity> get activityChanges => _activityController.stream;

  Future<SyncRunReport> _runOnce() async {
    if (!await _network.hasNetworkInterface()) {
      return _finish(const SyncRunReport(status: SyncRunStatus.offline));
    }
    _emit(SyncActivity(isRunning: true, lastReport: _activity.lastReport));

    final pullFailure = await _pullAll();

    final pushReport = await synchronizePending();
    if (pushReport.confirmedCount > 0) {
      await _pullAll();
    }
    if (pullFailure != null) {
      return _finish(
        SyncRunReport(
          status: pullFailure.status,
          confirmedCount: pushReport.confirmedCount,
          failureCode: pullFailure.failureCode,
          failureStep: pullFailure.failureStep,
          failureEntity: pullFailure.failureEntity,
          failureMessage: pullFailure.failureMessage,
        ),
      );
    }
    if (pushReport.status == SyncRunStatus.completed) {
      _retryAttempt = 0;
    }
    return _finish(pushReport);
  }

  Future<SyncRunReport?> _pullAll() async {
    final cachePull = _cachePull;
    if (cachePull == null) return null;
    SyncRunReport? firstFailure;
    for (final entityKind in CacheEntityKind.values) {
      try {
        final report = await cachePull.pull(_ownerId, entityKind);
        if (report.status == CachePullStatus.conflict) {
          firstFailure ??= const SyncRunReport(
            status: SyncRunStatus.conflict,
            failureCode: 'cache_version_conflict',
            failureStep: SyncStep.pull,
            failureEntity: 'cache',
          );
        }
      } catch (error) {
        final description = describeSyncError(error);
        firstFailure ??= SyncRunReport(
          status: SyncRunStatus.retryableFailure,
          failureCode: description.code,
          failureStep: SyncStep.pull,
          failureEntity: entityKind.tableName,
          failureMessage: description.message,
        );
      }
    }
    return firstFailure;
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    final attempt = _retryAttempt++;
    final delay = _retryDelay(attempt);
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      unawaited(synchronizeAll());
    });
  }

  SyncRunReport _finish(SyncRunReport report) {
    _emit(SyncActivity(isRunning: false, lastReport: report));
    return report;
  }

  void _emit(SyncActivity activity) {
    _activity = activity;
    if (!_activityController.isClosed) _activityController.add(activity);
  }

  bool _isFullRunActive = false;
  bool _rerunRequested = false;
  SyncActivity _activity = const SyncActivity(isRunning: false);
  final StreamController<SyncActivity> _activityController =
      StreamController<SyncActivity>.broadcast();
}

/// Activité du moteur de synchronisation (aucun contenu métier).
class SyncActivity {
  const SyncActivity({required this.isRunning, this.lastReport});

  final bool isRunning;
  final SyncRunReport? lastReport;
}
