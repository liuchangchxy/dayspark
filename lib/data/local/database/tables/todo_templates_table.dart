import 'package:drift/drift.dart';

/// Local-only reusable to-do template (R12 #3).
///
/// Templates never enter the sync outbox or the server; they are exported and
/// restored only through the local backup. `calendarId` deliberately has no
/// foreign key: deleting a calendar must not be blocked by templates, and
/// applying a template whose calendar is gone falls back to the default
/// calendar. Tags are stored by name so they survive tag deletion and rebuilds.
@DataClassName('TodoTemplate')
class TodoTemplates extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get title => text().withLength(min: 1, max: 200)();
  TextColumn get notes => text().nullable()();
  IntColumn get priority => integer().withDefault(const Constant(0))();
  IntColumn get effortMinutes => integer().nullable()();
  IntColumn get calendarId => integer().nullable()();
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();
  TextColumn get subtasksJson => text().withDefault(const Constant('[]'))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get deletedAt => dateTime().nullable()();
}
