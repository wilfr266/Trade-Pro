import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gestion_stock/database/app_database.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'la mise à niveau v4 → v6 conserve la file, ajoute index et marqueurs',
    () async {
      final directory = await Directory.systemTemp.createTemp();
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/upgrade.sqlite');

      // Base v4 telle que produite par la version précédente de l'application.
      final legacy = sqlite3.open(file.path);
      legacy.execute('''
      CREATE TABLE sync_queue (
        owner_id TEXT NULL, operation_id TEXT NOT NULL PRIMARY KEY,
        entity_type TEXT NOT NULL, entity_id TEXT NOT NULL,
        operation_type TEXT NOT NULL, payload TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending', attempts INTEGER NOT NULL DEFAULT 0,
        last_error TEXT NULL, server_version TEXT NULL,
        client_updated_at INTEGER NOT NULL, created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL, synced_at INTEGER NULL);
      CREATE TABLE app_preferences (key TEXT NOT NULL PRIMARY KEY,
        value TEXT NOT NULL, updated_at INTEGER NOT NULL);
      CREATE TABLE entity_cache (owner_id TEXT NOT NULL, entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL, server_version TEXT NOT NULL,
        server_updated_at INTEGER NOT NULL, payload TEXT NOT NULL,
        is_deleted INTEGER NOT NULL DEFAULT 0, cached_at INTEGER NOT NULL,
        PRIMARY KEY (owner_id, entity_type, entity_id));
      CREATE TABLE sync_metadata (owner_id TEXT NOT NULL, entity_type TEXT NOT NULL,
        server_cursor TEXT NULL, last_pull_at INTEGER NULL, last_push_at INTEGER NULL,
        updated_at INTEGER NOT NULL, PRIMARY KEY (owner_id, entity_type));
      INSERT INTO sync_queue (owner_id, operation_id, entity_type, entity_id,
        operation_type, payload, client_updated_at, created_at, updated_at)
      VALUES ('owner-1', 'op-1', 'sale', 'sale-1', 'sale.post', '{}', 0, 0, 0);
      PRAGMA user_version = 4;
    ''');
      legacy.close();

      final database = AppDatabase.open(file);
      addTearDown(database.close);
      final operation = await database.syncQueueDao.findById('op-1');
      expect(operation?.operationType, 'sale.post');
      final indexes = await database
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' "
            "AND name = 'sync_queue_owner_status_created_idx'",
          )
          .get();
      expect(indexes, hasLength(1));
      expect(
        await database
            .customSelect('PRAGMA user_version')
            .map((row) => row.read<int>('user_version'))
            .getSingle(),
        6,
      );
      final columns = await database
          .customSelect('PRAGMA table_info(sync_metadata)')
          .map((row) => row.read<String>('name'))
          .get();
      expect(columns, contains('pass_started_at'));
    },
  );
}
