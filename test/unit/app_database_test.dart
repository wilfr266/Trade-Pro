import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:gestion_stock/shared/models/cached_entity.dart';

void main() {
  test('opens a local in-memory SQLite database', () async {
    final database = AppDatabase.inMemory();
    addTearDown(database.close);

    await database
        .into(database.appPreferences)
        .insert(AppPreferencesCompanion.insert(key: 'locale', value: 'fr_FR'));
    final result = await database.select(database.appPreferences).getSingle();

    expect(result.key, 'locale');
    expect(result.value, 'fr_FR');
  });

  test(
    'does not replace a newer cached server entity with an older page',
    () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final cache = database.entityCacheDao;
      final newerTimestamp = DateTime.utc(2026, 11, 17, 12);

      await cache.applyServerEntity(
        CachedEntity(
          ownerId: 'owner-1',
          entityType: 'product',
          entityId: 'product-1',
          serverVersion: 'v2',
          serverUpdatedAt: newerTimestamp,
          payload: {'name': 'New name'},
        ),
      );
      final result = await cache.applyServerEntity(
        CachedEntity(
          ownerId: 'owner-1',
          entityType: 'product',
          entityId: 'product-1',
          serverVersion: 'v1',
          serverUpdatedAt: newerTimestamp.subtract(const Duration(minutes: 1)),
          payload: {'name': 'Old name'},
        ),
      );
      final cached = await cache.listByType('owner-1', 'product');

      expect(result, CacheApplyResult.ignoredOlder);
      expect(cached.single.payload['name'], 'New name');
    },
  );

  test(
    'flags same-time divergent server versions as a cache conflict',
    () async {
      final database = AppDatabase.inMemory();
      addTearDown(database.close);
      final cache = database.entityCacheDao;
      final timestamp = DateTime.utc(2026, 11, 17, 12);

      await cache.applyServerEntity(
        CachedEntity(
          ownerId: 'owner-1',
          entityType: 'product',
          entityId: 'product-1',
          serverVersion: 'v1',
          serverUpdatedAt: timestamp,
          payload: {'name': 'First'},
        ),
      );
      final result = await cache.applyServerEntity(
        CachedEntity(
          ownerId: 'owner-1',
          entityType: 'product',
          entityId: 'product-1',
          serverVersion: 'v2',
          serverUpdatedAt: timestamp,
          payload: {'name': 'Second'},
        ),
      );

      expect(result, CacheApplyResult.conflict);
      expect(
        (await cache.listByType('owner-1', 'product')).single.payload['name'],
        'First',
      );
    },
  );

  test(
    'persists cached data and page cursors across database reopen',
    () async {
      final temporaryDirectory = await Directory.systemTemp.createTemp();
      addTearDown(() => temporaryDirectory.delete(recursive: true));
      final databaseFile = File(
        '${temporaryDirectory.path}/offline-cache.sqlite',
      );
      final firstDatabase = AppDatabase.open(databaseFile);
      final cache = firstDatabase.entityCacheDao;
      final timestamp = DateTime.utc(2026, 11, 17, 12);

      await cache.applyServerEntity(
        CachedEntity(
          ownerId: 'owner-1',
          entityType: 'product',
          entityId: 'product-1',
          serverVersion: 'revision-3',
          serverUpdatedAt: timestamp,
          payload: {'name': 'Cached product'},
        ),
      );
      await cache.commitPageCursor(
        ownerId: 'owner-1',
        entityType: 'product',
        cursor: 'page-2',
        completedAt: timestamp,
      );
      await firstDatabase.close();

      final reopenedDatabase = AppDatabase.open(databaseFile);
      addTearDown(reopenedDatabase.close);
      final cachedEntities = await reopenedDatabase.entityCacheDao.listByType(
        'owner-1',
        'product',
      );

      expect(cachedEntities.single.serverVersion, 'revision-3');
      expect(cachedEntities.single.payload['name'], 'Cached product');
      expect(
        await reopenedDatabase.entityCacheDao.cursorFor('owner-1', 'product'),
        'page-2',
      );
    },
  );
}
