import 'dart:convert';

import 'package:crypto/crypto.dart';

/// What a row in a tabular (Excel/CSV) source says about completion.
enum TabularImportRowStatus { open, completed, cancelled }

/// Why a row could not be read. The UI layer owns the localized wording;
/// the domain layer never carries user-facing text for these.
enum TabularImportFailureReason {
  emptyTitle,
  badDate,
  badTime,
  timeWithoutDate,
  timeConflict,
  badPriority,
  badStatus,
  badEffort,
  badReminder,
  reminderWithoutDate,
}

/// One row the parser rejected, with its 1-based record number in the file.
class TabularImportFailure {
  const TabularImportFailure({
    required this.row,
    required this.summary,
    required this.reason,
  });

  /// 1-based record number in the source file (the spreadsheet row number).
  final int row;

  /// Best-effort title (empty when the title cell was blank).
  final String summary;
  final TabularImportFailureReason reason;
}

/// One checklist item carried in a row's subtask cell.
class TabularSubtask {
  const TabularSubtask({required this.summary, this.completed = false});

  final String summary;
  final bool completed;
}

/// A validated row ready to be written as a to-do.
class TabularImportRow {
  const TabularImportRow({
    required this.row,
    required this.summary,
    this.description,
    this.dueDate,
    this.dueHasTime = false,
    this.priority = 0,
    this.status = TabularImportRowStatus.open,
    this.effortMinutes,
    this.tags = const [],
    this.subtasks = const [],
    this.reminders = const [],
    this.occurrence = 0,
  });

  /// 1-based record number in the source file.
  final int row;
  final String summary;
  final String? description;
  final DateTime? dueDate;
  final bool dueHasTime;
  final int priority;
  final TabularImportRowStatus status;
  final int? effortMinutes;
  final List<String> tags;
  final List<TabularSubtask> subtasks;

  /// Resolved reminder trigger instants, ascending and de-duplicated.
  final List<DateTime> reminders;

  /// 0-based index among rows in this file with the same [contentHash].
  ///
  /// Two byte-identical rows in one sheet are two tasks, so the row's import
  /// identity is (content, occurrence) rather than content alone.
  final int occurrence;

  /// The row's canonical content: format-independent (CSV and xlsx produce
  /// the same JSON for the same values) so the source hash and the row's sync
  /// identity do not depend on which spreadsheet format was used.
  String get canonicalJson => jsonEncode(<String, Object?>{
    'summary': summary,
    'description': description,
    'due': dueDate?.toIso8601String(),
    'dueHasTime': dueHasTime,
    'priority': priority,
    'status': status.name,
    'effortMinutes': effortMinutes,
    'tags': tags,
    'subtasks': [
      for (final subtask in subtasks)
        <String, Object?>{
          'summary': subtask.summary,
          'completed': subtask.completed,
        },
    ],
    'reminders': [for (final reminder in reminders) reminder.toIso8601String()],
  });

  /// SHA-256 of the canonical row.
  String get contentHash =>
      sha256.convert(utf8.encode(canonicalJson)).toString();

  /// The `icsUid` stamped on the imported to-do (local-only identity). Two
  /// identical rows get distinct identities via [occurrence]; re-importing
  /// the same content into the same calendar finds the existing row instead
  /// of inserting a duplicate. A different calendar is a separate import.
  String importUidFor(int calendarId) =>
      'dayspark-import-${contentHash.substring(0, 32)}-$occurrence-c$calendarId@dayspark';

  TabularImportRow withOccurrence(int occurrence) => TabularImportRow(
    row: row,
    summary: summary,
    description: description,
    dueDate: dueDate,
    dueHasTime: dueHasTime,
    priority: priority,
    status: status,
    effortMinutes: effortMinutes,
    tags: tags,
    subtasks: subtasks,
    reminders: reminders,
    occurrence: occurrence,
  );
}

/// Result of parsing a tabular file before anything is written.
class ParsedTabularImport {
  const ParsedTabularImport({
    required this.format,
    required this.rows,
    required this.failures,
    required this.sourceHash,
  });

  /// `csv` or `xlsx`.
  final String format;
  final List<TabularImportRow> rows;
  final List<TabularImportFailure> failures;

  /// SHA-256 over the canonical valid rows in file order (S-09 source hash).
  final String sourceHash;
}

/// Thrown when the file as a whole cannot be read (not a spreadsheet, no
/// header, no title column). Row-level problems are reported as failures.
class TabularImportFormatException implements Exception {
  const TabularImportFormatException(this.message);

  final String message;

  @override
  String toString() => 'TabularImportFormatException: $message';
}

/// What the preview promises, computed with the same parser and checkpoint
/// the import uses.
class TabularImportPreview {
  const TabularImportPreview({
    required this.format,
    required this.sourceHash,
    required this.fileName,
    required this.totalRows,
    required this.alreadyImported,
    required this.duplicates,
    required this.pending,
    required this.failed,
    required this.failures,
    required this.completed,
  });

  final String format;
  final String sourceHash;
  final String? fileName;

  /// Valid rows in the source.
  final int totalRows;

  /// Rows a previous (possibly interrupted) import already committed.
  final int alreadyImported;

  /// Rows that would be skipped: already present on this device or repeated
  /// identically inside the same file.
  final int duplicates;

  /// Rows that would be written on confirm.
  final int pending;
  final int failed;
  final List<TabularImportFailure> failures;

  /// True when the checkpoint for this source is complete.
  final bool completed;
}

/// What the import actually did.
class TabularImportResult {
  const TabularImportResult({
    required this.sourceHash,
    required this.imported,
    required this.subtasks,
    required this.duplicates,
    required this.alreadyImported,
    required this.failed,
    required this.failures,
    required this.completed,
  });

  final String sourceHash;

  /// New parent to-dos written in this run.
  final int imported;

  /// Subtasks created under those to-dos.
  final int subtasks;

  /// Rows skipped in this run because the content already existed.
  final int duplicates;

  /// Rows skipped because the checkpoint already covered them.
  final int alreadyImported;
  final int failed;
  final List<TabularImportFailure> failures;

  /// True when every valid row has been committed.
  final bool completed;
}
