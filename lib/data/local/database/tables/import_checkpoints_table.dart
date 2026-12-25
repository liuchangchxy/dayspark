import 'package:drift/drift.dart';

/// Local-only progress record for a tabular (Excel/CSV) import (S-09).
///
/// One row per (source hash, target calendar). It remembers how far a file has
/// been committed — the row range `[rowStart, rowEnd)` — and which sync
/// identities were enqueued into the outbox for those rows. Re-running the
/// same file resumes at `rowEnd` instead of inserting duplicates.
///
/// Never synchronized, backed up or written to the outbox: it is device-local
/// bookkeeping, like [SystemCalendarLinks].
@DataClassName('ImportCheckpoint')
@TableIndex(
  name: 'import_checkpoints_source_calendar',
  columns: {#sourceHash, #calendarId},
  unique: true,
)
class ImportCheckpoints extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// SHA-256 of the canonical normalized rows (format-independent).
  TextColumn get sourceHash => text()();

  /// `csv` or `xlsx` (diagnostics only; not part of the hash).
  TextColumn get format => text()();

  /// Original file name, for the user-facing record.
  TextColumn get sourceName => text().nullable()();

  /// Target calendar local id. A different calendar is a separate import.
  IntColumn get calendarId => integer()();

  /// Number of valid normalized rows in the source.
  IntColumn get totalRows => integer()();

  /// Committed row range `[rowStart, rowEnd)`; rows before [rowEnd] were
  /// written and enqueued in the same transaction as this checkpoint.
  IntColumn get rowStart => integer().withDefault(const Constant(0))();
  IntColumn get rowEnd => integer().withDefault(const Constant(0))();

  /// JSON array of `{row, todoSyncId, reminderSyncIds}` for the committed
  /// range: the sync identities already in the outbox.
  TextColumn get syncIdsJson => text().withDefault(const Constant('[]'))();

  /// True when `rowEnd == totalRows`.
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}
