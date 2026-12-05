import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../shared/models/sync_operation.dart';
import '../app_database.dart';
import '../tables/sync_queue.dart';

part 'sync_queue_dao.g.dart';

@DriftAccessor(tables: [SyncQueue])
class SyncQueueDao extends DatabaseAccessor<AppDatabase>
    with _$SyncQueueDaoMixin {
  SyncQueueDao(super.attachedDatabase);

  static const _pending = 'pending';
  static const _processing = 'processing';
  static const _synced = 'synced';
  static const _failed = 'failed';
  static const _conflict = 'conflict';
  static const _discarded = 'discarded';
  static const _uuid = Uuid();

  Future<String> enqueue({
    required String ownerId,
    required String entityType,
    required String entityId,
    required String operationType,
    required Map<String, Object?> payload,
    DateTime? clientUpdatedAt,
    String? baseServerVersion,
    String? operationId,
  }) async {
    final id = operationId ?? _uuid.v4();
    final now = DateTime.now().toUtc();

    await into(syncQueue).insert(
      SyncQueueCompanion.insert(
        ownerId: Value(ownerId),
        operationId: id,
        entityType: entityType,
        entityId: entityId,
        operationType: operationType,
        payload: jsonEncode(payload),
        serverVersion: Value(baseServerVersion),
        clientUpdatedAt: Value(clientUpdatedAt ?? now),
        createdAt: Value(now),
        updatedAt: Value(now),
      ),
      onConflict: DoNothing(),
    );
    return id;
  }

  Future<void> resumeInterrupted(String ownerId) async {
    final now = DateTime.now().toUtc();
    await (update(syncQueue)..where(
          (row) => row.ownerId.equals(ownerId) & row.status.equals(_processing),
        ))
        .write(
          SyncQueueCompanion(
            status: const Value(_pending),
            updatedAt: Value(now),
          ),
        );
  }

  Future<SyncOperation?> claimNext(String ownerId) => transaction(() async {
    final row =
        await (select(syncQueue)
              ..where(
                (entry) =>
                    entry.ownerId.equals(ownerId) &
                    entry.status.equals(_pending),
              )
              ..orderBy([(entry) => OrderingTerm.asc(entry.createdAt)])
              ..limit(1))
            .getSingleOrNull();
    if (row == null) return null;

    final now = DateTime.now().toUtc();
    await (update(syncQueue)..where(
          (entry) =>
              entry.ownerId.equals(ownerId) &
              entry.operationId.equals(row.operationId),
        ))
        .write(
          SyncQueueCompanion(
            status: const Value(_processing),
            attempts: Value(row.attempts + 1),
            updatedAt: Value(now),
          ),
        );

    return SyncOperation.fromFields(
      ownerId: row.ownerId,
      operationId: row.operationId,
      entityType: row.entityType,
      entityId: row.entityId,
      operationType: row.operationType,
      payload: row.payload,
      status: _processing,
      attempts: row.attempts + 1,
      clientUpdatedAt: row.clientUpdatedAt,
      createdAt: row.createdAt,
      updatedAt: now,
      lastError: row.lastError,
      serverVersion: row.serverVersion,
      syncedAt: row.syncedAt,
    );
  });

  Future<void> markServerConfirmed(
    String operationId, {
    required String serverVersion,
  }) async {
    if (serverVersion.trim().isEmpty) {
      throw ArgumentError.value(serverVersion, 'serverVersion');
    }
    final now = DateTime.now().toUtc();
    final updatedRows =
        await (update(syncQueue)..where(
              (row) =>
                  row.operationId.equals(operationId) &
                  row.status.equals(_processing),
            ))
            .write(
              SyncQueueCompanion(
                status: const Value(_synced),
                serverVersion: Value(serverVersion),
                syncedAt: Value(now),
                updatedAt: Value(now),
                lastError: const Value(null),
              ),
            );
    if (updatedRows != 1) {
      throw StateError('Only a processing operation can be confirmed.');
    }
  }

  Future<void> markFailed(String operationId, String safeErrorCode) async {
    await _updateById(
      operationId,
      SyncQueueCompanion(
        status: const Value(_failed),
        lastError: Value(safeErrorCode),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  Future<void> markRetryable(String operationId, String safeErrorCode) async {
    await _updateById(
      operationId,
      SyncQueueCompanion(
        status: const Value(_pending),
        lastError: Value(safeErrorCode),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  Future<void> markConflict(String operationId, String safeConflictCode) async {
    await _updateById(
      operationId,
      SyncQueueCompanion(
        status: const Value(_conflict),
        lastError: Value(safeConflictCode),
        updatedAt: Value(DateTime.now().toUtc()),
      ),
    );
  }

  /// Remet en file une opération rejetée (`failed`) pour un nouvel essai.
  /// Un conflit n'est pas réessayable : le serveur renverrait le même reçu.
  Future<bool> retryFailed(String ownerId, String operationId) async {
    final updated =
        await (update(syncQueue)..where(
              (row) =>
                  row.ownerId.equals(ownerId) &
                  row.operationId.equals(operationId) &
                  row.status.equals(_failed),
            ))
            .write(
              SyncQueueCompanion(
                status: const Value(_pending),
                updatedAt: Value(DateTime.now().toUtc()),
              ),
            );
    return updated == 1;
  }

  /// Abandon explicite d'une opération rejetée ou en conflit.
  Future<bool> discard(String ownerId, String operationId) async {
    final updated =
        await (update(syncQueue)..where(
              (row) =>
                  row.ownerId.equals(ownerId) &
                  row.operationId.equals(operationId) &
                  row.status.isIn([_failed, _conflict]),
            ))
            .write(
              SyncQueueCompanion(
                status: const Value(_discarded),
                updatedAt: Value(DateTime.now().toUtc()),
              ),
            );
    return updated == 1;
  }

  Future<List<SyncOperation>> operationsForOwner(String ownerId) async {
    final rows =
        await (select(syncQueue)
              ..where((entry) => entry.ownerId.equals(ownerId))
              ..orderBy([(entry) => OrderingTerm.asc(entry.createdAt)]))
            .get();
    return rows
        .map(
          (row) => SyncOperation.fromFields(
            ownerId: row.ownerId,
            operationId: row.operationId,
            entityType: row.entityType,
            entityId: row.entityId,
            operationType: row.operationType,
            payload: row.payload,
            status: row.status,
            attempts: row.attempts,
            clientUpdatedAt: row.clientUpdatedAt,
            createdAt: row.createdAt,
            updatedAt: row.updatedAt,
            lastError: row.lastError,
            serverVersion: row.serverVersion,
            syncedAt: row.syncedAt,
          ),
        )
        .toList(growable: false);
  }

  Future<SyncOperation?> findById(String operationId) async {
    final row =
        await (select(syncQueue)
              ..where((entry) => entry.operationId.equals(operationId)))
            .getSingleOrNull();
    return row == null
        ? null
        : SyncOperation.fromFields(
            ownerId: row.ownerId,
            operationId: row.operationId,
            entityType: row.entityType,
            entityId: row.entityId,
            operationType: row.operationType,
            payload: row.payload,
            status: row.status,
            attempts: row.attempts,
            clientUpdatedAt: row.clientUpdatedAt,
            createdAt: row.createdAt,
            updatedAt: row.updatedAt,
            lastError: row.lastError,
            serverVersion: row.serverVersion,
            syncedAt: row.syncedAt,
          );
  }

  Future<List<SyncOperation>> allOperations() async {
    final rows = await (select(
      syncQueue,
    )..orderBy([(entry) => OrderingTerm.asc(entry.createdAt)])).get();
    return rows
        .map(
          (row) => SyncOperation.fromFields(
            ownerId: row.ownerId,
            operationId: row.operationId,
            entityType: row.entityType,
            entityId: row.entityId,
            operationType: row.operationType,
            payload: row.payload,
            status: row.status,
            attempts: row.attempts,
            clientUpdatedAt: row.clientUpdatedAt,
            createdAt: row.createdAt,
            updatedAt: row.updatedAt,
            lastError: row.lastError,
            serverVersion: row.serverVersion,
            syncedAt: row.syncedAt,
          ),
        )
        .toList(growable: false);
  }

  Future<void> _updateById(
    String operationId,
    SyncQueueCompanion values,
  ) async {
    await (update(
      syncQueue,
    )..where((row) => row.operationId.equals(operationId))).write(values);
  }
}
