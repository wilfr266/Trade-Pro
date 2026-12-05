// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'entity_cache_dao.dart';

// ignore_for_file: type=lint
mixin _$EntityCacheDaoMixin on DatabaseAccessor<AppDatabase> {
  $EntityCacheTable get entityCache => attachedDatabase.entityCache;
  $SyncMetadataTable get syncMetadata => attachedDatabase.syncMetadata;
  EntityCacheDaoManager get managers => EntityCacheDaoManager(this);
}

class EntityCacheDaoManager {
  final _$EntityCacheDaoMixin _db;
  EntityCacheDaoManager(this._db);
  $$EntityCacheTableTableManager get entityCache =>
      $$EntityCacheTableTableManager(_db.attachedDatabase, _db.entityCache);
  $$SyncMetadataTableTableManager get syncMetadata =>
      $$SyncMetadataTableTableManager(_db.attachedDatabase, _db.syncMetadata);
}
