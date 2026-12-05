import 'package:drift/drift.dart';

class EntityCache extends Table {
  TextColumn get ownerId => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get serverVersion => text()();
  DateTimeColumn get serverUpdatedAt => dateTime()();
  TextColumn get payload => text()();
  BoolColumn get isDeleted => boolean().withDefault(const Constant(false))();
  DateTimeColumn get cachedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {ownerId, entityType, entityId};
}
