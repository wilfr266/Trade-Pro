import 'package:drift/drift.dart';

class SyncMetadata extends Table {
  TextColumn get ownerId => text()();
  TextColumn get entityType => text()();
  TextColumn get serverCursor => text().nullable()();
  DateTimeColumn get lastPullAt => dateTime().nullable()();
  DateTimeColumn get lastPushAt => dateTime().nullable()();

  /// Début du dernier rapatriement COMPLET de ce type. Toute opération
  /// confirmée avant cet instant est déjà reflétée par le cache (schéma v6).
  DateTimeColumn get passStartedAt => dateTime().nullable()();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {ownerId, entityType};
}
