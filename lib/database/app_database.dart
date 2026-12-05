import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import 'daos/entity_cache_dao.dart';
import 'daos/sync_queue_dao.dart';
import 'tables/app_preferences.dart';
import 'tables/entity_cache.dart';
import 'tables/sync_metadata.dart';
import 'tables/sync_queue.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [AppPreferences, SyncQueue, EntityCache, SyncMetadata],
  daos: [SyncQueueDao, EntityCacheDao],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  factory AppDatabase.open(File file) =>
      AppDatabase(NativeDatabase.createInBackground(file));

  factory AppDatabase.inMemory() => AppDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 6;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async => migrator.createAll(),
    onUpgrade: (migrator, from, to) async {
      if (from < 2) await migrator.createTable(syncQueue);
      if (from < 3) {
        await migrator.createTable(entityCache);
        await migrator.createTable(syncMetadata);
      }
      if (from < 4) await migrator.addColumn(syncQueue, syncQueue.ownerId);
      if (from < 5) {
        await migrator.createIndex(syncQueueOwnerStatusCreatedIdx);
      }
      if (from < 6) {
        await migrator.addColumn(syncMetadata, syncMetadata.passStartedAt);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
