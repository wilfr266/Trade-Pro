import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/shared/models/cached_entity.dart';
import 'package:gestion_stock/shared/repositories/entity_cache_repository.dart';
import 'package:gestion_stock/shared/services/cache_pull_service.dart';

void main() {
  test('applies each page and advances the cursor after the page', () async {
    final repository = _FakeEntityCacheRepository();
    final source = _FakeCachePullSource([
      RemoteEntityPage(
        entities: [
          _entity('product-1', DateTime.utc(2026, 11, 17, 10)),
          _entity('product-2', DateTime.utc(2026, 11, 17, 11)),
        ],
        nextCursor: 'cursor-2',
        hasMore: true,
      ),
      RemoteEntityPage(
        entities: [_entity('product-3', DateTime.utc(2026, 11, 17, 12))],
        nextCursor: 'cursor-3',
        hasMore: false,
      ),
    ]);
    final service = CachePullService(
      cacheRepository: repository,
      pullSource: source,
      pageSize: 2,
    );

    final report = await service.pull('owner-1', CacheEntityKind.product);

    expect(report.status, CachePullStatus.completed);
    expect(report.entityCount, 3);
    expect(source.requestedCursors, [null, 'cursor-2']);
    expect(repository.entities, hasLength(3));
    expect(repository.lastCommittedCursor, 'cursor-3');
  });

  test('does not commit the cursor past an ambiguous cache conflict', () async {
    final repository = _FakeEntityCacheRepository(
      conflictingEntityId: 'product-2',
    );
    final source = _FakeCachePullSource([
      RemoteEntityPage(
        entities: [
          _entity('product-1', DateTime.utc(2026, 11, 17, 10)),
          _entity('product-2', DateTime.utc(2026, 11, 17, 11)),
        ],
        nextCursor: 'cursor-after-conflict',
        hasMore: true,
      ),
    ]);
    final service = CachePullService(
      cacheRepository: repository,
      pullSource: source,
      pageSize: 2,
    );

    final report = await service.pull('owner-1', CacheEntityKind.product);

    expect(report.status, CachePullStatus.conflict);
    expect(report.conflictedEntityId, 'product-2');
    expect(repository.lastCommittedCursor, isNull);
  });
}

CachedEntity _entity(String entityId, DateTime updatedAt) => CachedEntity(
  ownerId: 'owner-1',
  entityType: CacheEntityKind.product.name,
  entityId: entityId,
  serverVersion: updatedAt.toIso8601String(),
  serverUpdatedAt: updatedAt,
  payload: {'name': entityId},
);

class _FakeEntityCacheRepository implements EntityCacheRepository {
  _FakeEntityCacheRepository({this.conflictingEntityId});

  final String? conflictingEntityId;
  final Map<String, CachedEntity> entities = {};
  String? currentCursor;
  String? lastCommittedCursor;

  @override
  Future<CacheApplyResult> applyServerEntity(CachedEntity entity) async {
    if (entity.entityId == conflictingEntityId) {
      return CacheApplyResult.conflict;
    }
    entities[entity.entityId] = entity;
    return CacheApplyResult.inserted;
  }

  @override
  Future<void> commitCursor({
    required String ownerId,
    required String entityType,
    required String? cursor,
    required DateTime completedAt,
  }) async {
    currentCursor = cursor;
    lastCommittedCursor = cursor;
  }

  final List<String> completedPasses = [];

  @override
  Future<void> markPassCompleted({
    required String ownerId,
    required String entityType,
    required DateTime startedAt,
  }) async {
    completedPasses.add(entityType);
  }

  @override
  Future<List<CachedEntity>> readEntities(
    String ownerId,
    String entityType,
  ) async => entities.values.toList(growable: false);

  @override
  Future<String?> readCursor(String ownerId, String entityType) async =>
      currentCursor;
}

class _FakeCachePullSource implements CachePullSource {
  _FakeCachePullSource(this.pages);

  final List<RemoteEntityPage> pages;
  final List<String?> requestedCursors = [];
  int _nextPage = 0;

  @override
  Future<RemoteEntityPage> fetchPage({
    required String ownerId,
    required CacheEntityKind entityKind,
    required String? cursor,
    required int pageSize,
  }) async {
    requestedCursors.add(cursor);
    return pages[_nextPage++];
  }
}
