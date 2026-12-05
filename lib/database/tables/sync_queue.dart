import 'package:drift/drift.dart';

/// File locale des opérations métier en attente de confirmation serveur.
@TableIndex(
  name: 'sync_queue_owner_status_created_idx',
  columns: {#ownerId, #status, #createdAt},
)
class SyncQueue extends Table {
  TextColumn get ownerId => text().nullable()();
  TextColumn get operationId => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get operationType => text()();
  TextColumn get payload => text()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  TextColumn get serverVersion => text().nullable()();
  DateTimeColumn get clientUpdatedAt =>
      dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get syncedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {operationId};
}
