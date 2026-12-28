import 'package:drift/drift.dart';

/// A task context: built-in personal/shared spaces plus human-created project
/// spaces. Project spaces sync across devices as first-class records.
@DataClassName('SpaceRecord')
class Spaces extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get slug => text()();
  TextColumn get name => text()();
  TextColumn get description => text().nullable()();
  TextColumn get kind => text().withDefault(const Constant('project'))();
  TextColumn get color => text().withDefault(const Constant('#5F7183'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get deletedAt => dateTime().nullable()();
  TextColumn get syncId => text().nullable()();
  IntColumn get serverRev => integer().withDefault(const Constant(0))();
}
