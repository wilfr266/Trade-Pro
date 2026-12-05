import '../../database/daos/entity_cache_dao.dart';
import '../models/cached_entity.dart';

abstract interface class EntityCacheRepository {
  Future<List<CachedEntity>> readEntities(String ownerId, String entityType);

  Future<CacheApplyResult> applyServerEntity(CachedEntity entity);

  Future<String?> readCursor(String ownerId, String entityType);

  Future<void> commitCursor({
    required String ownerId,
    required String entityType,
    required String? cursor,
    required DateTime completedAt,
  });

  /// Enregistre qu'un rapatriement complet commencé à [startedAt] a abouti.
  Future<void> markPassCompleted({
    required String ownerId,
    required String entityType,
    required DateTime startedAt,
  });
}

class DriftEntityCacheRepository implements EntityCacheRepository {
  const DriftEntityCacheRepository(this._dao);

  final EntityCacheDao _dao;

  @override
  Future<CacheApplyResult> applyServerEntity(CachedEntity entity) =>
      _dao.applyServerEntity(entity);

  @override
  Future<void> commitCursor({
    required String ownerId,
    required String entityType,
    required String? cursor,
    required DateTime completedAt,
  }) => _dao.commitPageCursor(
    ownerId: ownerId,
    entityType: entityType,
    cursor: cursor,
    completedAt: completedAt,
  );

  @override
  Future<void> markPassCompleted({
    required String ownerId,
    required String entityType,
    required DateTime startedAt,
  }) => _dao.markPassCompleted(
    ownerId: ownerId,
    entityType: entityType,
    startedAt: startedAt,
  );

  @override
  Future<String?> readCursor(String ownerId, String entityType) =>
      _dao.cursorFor(ownerId, entityType);

  @override
  Future<List<CachedEntity>> readEntities(String ownerId, String entityType) =>
      _dao.listByType(ownerId, entityType);
}
