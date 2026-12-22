import 'package:drift/drift.dart';

/// Local-only mapping between a DaySpark item and the event mirrored into the
/// dedicated “DaySpark” system calendar (R11).
///
/// Never synchronized, backed up or written to the outbox: it is a device
/// binding plus the snapshot used to detect edits made in the system calendar.
@DataClassName('SystemCalendarLink')
@TableIndex(
  name: 'system_calendar_links_system_event_id',
  columns: {#systemEventId},
)
class SystemCalendarLinks extends Table {
  IntColumn get id => integer().autoIncrement()();
  /// `event` or `allocation`.
  TextColumn get entityType => text()();
  IntColumn get entityId => integer()();
  /// Occurrence start (UTC ms) for expanded recurring event instances; 0 for
  /// plain events and allocations.
  IntColumn get occurrenceStartMs =>
      integer().withDefault(const Constant(0))();
  TextColumn get systemCalendarId => text()();
  TextColumn get systemEventId => text()();
  TextColumn get snapshotTitle => text().withDefault(const Constant(''))();
  IntColumn get snapshotStartMs => integer()();
  IntColumn get snapshotEndMs => integer()();
  BoolColumn get snapshotAllDay =>
      boolean().withDefault(const Constant(false))();
  TextColumn get snapshotNotes => text().nullable()();
  TextColumn get snapshotLocation => text().nullable()();
  IntColumn get lastSyncedAt => integer()();

  @override
  List<Set<Column<Object>>> get uniqueKeys => [
    {entityType, entityId, occurrenceStartMs},
  ];
}
