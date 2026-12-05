import 'dart:convert';

import 'package:drift/drift.dart';

import '../../shared/models/cached_entity.dart';
import '../app_database.dart';
import '../tables/entity_cache.dart';
import '../tables/sync_metadata.dart';

part 'entity_cache_dao.g.dart';

@DriftAccessor(tables: [EntityCache, SyncMetadata])
class EntityCacheDao extends DatabaseAccessor<AppDatabase>
    with _$EntityCacheDaoMixin {
  EntityCacheDao(super.attachedDatabase);

  Future<CacheApplyResult> applyServerEntity(CachedEntity entity) =>
      transaction(() async {
        final existing =
            await (select(entityCache)..where(
                  (row) =>
                      row.ownerId.equals(entity.ownerId) &
                      row.entityType.equals(entity.entityType) &
                      row.entityId.equals(entity.entityId),
                ))
                .getSingleOrNull();
        final payload = jsonEncode(entity.payload);
        if (existing == null) {
          await into(entityCache).insert(_companion(entity, payload));
          return CacheApplyResult.inserted;
        }

        final incomingUpdatedAt = entity.serverUpdatedAt.toUtc();
        if (incomingUpdatedAt.isBefore(existing.serverUpdatedAt)) {
          return CacheApplyResult.ignoredOlder;
        }
        if (incomingUpdatedAt.isAtSameMomentAs(existing.serverUpdatedAt)) {
          if (entity.serverVersion == existing.serverVersion &&
              payload == existing.payload &&
              entity.isDeleted == existing.isDeleted) {
            return CacheApplyResult.unchanged;
          }
          return CacheApplyResult.conflict;
        }

        await (update(entityCache)..where(
              (row) =>
                  row.ownerId.equals(entity.ownerId) &
                  row.entityType.equals(entity.entityType) &
                  row.entityId.equals(entity.entityId),
            ))
            .write(_companion(entity, payload));
        return CacheApplyResult.updated;
      });

  Future<Map<String, List<String>>> rawPayloadsForOwner(String ownerId) async {
    final rows = await (select(
      entityCache,
    )..where((row) => row.ownerId.equals(ownerId))).get();
    final grouped = <String, List<String>>{};
    for (final row in rows) {
      grouped.putIfAbsent(row.entityType, () => []).add(row.payload);
    }
    return grouped;
  }

  Future<int> deleteOwnerCache(String ownerId) async {
    return (delete(
      entityCache,
    )..where((row) => row.ownerId.equals(ownerId))).go();
  }

  Future<List<CachedEntity>> listByType(
    String ownerId,
    String entityType,
  ) async {
    final rows =
        await (select(entityCache)
              ..where(
                (row) =>
                    row.ownerId.equals(ownerId) &
                    row.entityType.equals(entityType),
              )
              ..orderBy([(row) => OrderingTerm.asc(row.entityId)]))
            .get();
    return rows
        .map(
          (row) => CachedEntity(
            ownerId: row.ownerId,
            entityType: row.entityType,
            entityId: row.entityId,
            serverVersion: row.serverVersion,
            serverUpdatedAt: row.serverUpdatedAt,
            payload: Map<String, Object?>.from(jsonDecode(row.payload) as Map),
            isDeleted: row.isDeleted,
          ),
        )
        .toList(growable: false);
  }

  /// Toutes les lignes en cache d'un propriétaire, groupées par type.
  Future<Map<String, List<CachedEntity>>> allForOwner(String ownerId) async {
    final rows = await (select(
      entityCache,
    )..where((row) => row.ownerId.equals(ownerId))).get();
    final grouped = <String, List<CachedEntity>>{};
    for (final row in rows) {
      grouped
          .putIfAbsent(row.entityType, () => [])
          .add(
            CachedEntity(
              ownerId: row.ownerId,
              entityType: row.entityType,
              entityId: row.entityId,
              serverVersion: row.serverVersion,
              serverUpdatedAt: row.serverUpdatedAt,
              payload: Map<String, Object?>.from(
                jsonDecode(row.payload) as Map,
              ),
              isDeleted: row.isDeleted,
            ),
          );
    }
    return grouped;
  }

  /// Début du dernier rapatriement complet, par type d'entité.
  Future<Map<String, DateTime>> passStartTimes(String ownerId) async {
    final rows = await (select(
      syncMetadata,
    )..where((row) => row.ownerId.equals(ownerId))).get();
    return {
      for (final row in rows)
        if (row.passStartedAt != null) row.entityType: row.passStartedAt!,
    };
  }

  Future<void> markPassCompleted({
    required String ownerId,
    required String entityType,
    required DateTime startedAt,
  }) async {
    final updated =
        await (update(syncMetadata)..where(
              (row) =>
                  row.ownerId.equals(ownerId) &
                  row.entityType.equals(entityType),
            ))
            .write(
              SyncMetadataCompanion(passStartedAt: Value(startedAt.toUtc())),
            );
    if (updated == 0) {
      await into(syncMetadata).insert(
        SyncMetadataCompanion.insert(
          ownerId: ownerId,
          entityType: entityType,
          passStartedAt: Value(startedAt.toUtc()),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
    }
  }

  Future<String?> cursorFor(String ownerId, String entityType) async {
    final row =
        await (select(syncMetadata)..where(
              (metadata) =>
                  metadata.ownerId.equals(ownerId) &
                  metadata.entityType.equals(entityType),
            ))
            .getSingleOrNull();
    return row?.serverCursor;
  }

  Future<void> commitPageCursor({
    required String ownerId,
    required String entityType,
    required String? cursor,
    required DateTime completedAt,
  }) async {
    await into(syncMetadata).insertOnConflictUpdate(
      SyncMetadataCompanion.insert(
        ownerId: ownerId,
        entityType: entityType,
        serverCursor: Value(cursor),
        lastPullAt: Value(completedAt.toUtc()),
        updatedAt: Value(completedAt.toUtc()),
      ),
    );
  }

  EntityCacheCompanion _companion(CachedEntity entity, String payload) =>
      EntityCacheCompanion.insert(
        ownerId: entity.ownerId,
        entityType: entity.entityType,
        entityId: entity.entityId,
        serverVersion: entity.serverVersion,
        serverUpdatedAt: entity.serverUpdatedAt.toUtc(),
        payload: payload,
        isDeleted: Value(entity.isDeleted),
        cachedAt: Value(DateTime.now().toUtc()),
      );
}
