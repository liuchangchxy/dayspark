import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/reminder_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/services/system_calendar_sync.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';
import 'package:dayspark/domain/utils/effort.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

import 'tabular_import_model.dart';
import 'tabular_import_parser.dart';

/// Imports to-dos from Excel/CSV with a resumable, idempotent checkpoint
/// (S-09).
///
/// Protocol:
/// * parse the whole file into canonical rows plus a source hash (SHA-256 over
///   the canonical rows, independent of CSV vs xlsx);
/// * a checkpoint row keyed by (sourceHash, calendarId) records the committed
///   row range `[0, rowEnd)` and the syncIds already enqueued in the outbox;
/// * each row is written in its own [RecordScope.run] transaction together
///   with the checkpoint advance, so a crash mid-import resumes at `rowEnd`
///   and a completed import is a no-op on re-run;
/// * every to-do carries a content-derived `icsUid`, so even without a
///   checkpoint (for example after a modified file) identical rows are
///   recognised as duplicates instead of being inserted again.
class TabularImportService {
  TabularImportService(this._db);

  final AppDatabase _db;

  /// Parses without writing anything and reports what the import would do.
  Future<TabularImportPreview> previewBytes(
    List<int> bytes, {
    required int calendarId,
    String? fileName,
  }) async {
    final parsed = TabularImportParser.parseBytes(bytes, fileName: fileName);
    final checkpoint = await _checkpoint(parsed.sourceHash, calendarId);
    final covered = checkpoint?.rowEnd ?? 0;
    final remaining = <TabularImportRow>[
      for (var i = covered; i < parsed.rows.length; i++) parsed.rows[i],
    ];
    final existing = await _existingUids(remaining, calendarId);
    var duplicates = 0;
    var pending = 0;
    for (final row in remaining) {
      if (existing.contains(row.importUidFor(calendarId))) {
        duplicates++;
      } else {
        pending++;
      }
    }
    final alreadyImported = covered > parsed.rows.length
        ? parsed.rows.length
        : covered;
    return TabularImportPreview(
      format: parsed.format,
      sourceHash: parsed.sourceHash,
      fileName: fileName,
      totalRows: parsed.rows.length,
      alreadyImported: alreadyImported,
      duplicates: duplicates,
      pending: pending,
      failed: parsed.failures.length,
      failures: parsed.failures,
      completed: parsed.rows.isNotEmpty && covered >= parsed.rows.length,
    );
  }

  /// Writes every not-yet-committed row into [calendarId].
  ///
  /// Safe to call repeatedly: committed rows are skipped by the checkpoint,
  /// rows already on this device are skipped by `icsUid`, and each committed
  /// row advances the checkpoint in the same transaction as its writes.
  Future<TabularImportResult> importBytes(
    List<int> bytes, {
    required int calendarId,
    String? fileName,
  }) async {
    final parsed = TabularImportParser.parseBytes(bytes, fileName: fileName);
    var checkpoint = await _checkpoint(parsed.sourceHash, calendarId);
    if (checkpoint == null) {
      final now = DateTime.now();
      final id = await _db
          .into(_db.importCheckpoints)
          .insert(
            ImportCheckpointsCompanion.insert(
              sourceHash: parsed.sourceHash,
              format: parsed.format,
              sourceName: Value(fileName),
              calendarId: calendarId,
              totalRows: parsed.rows.length,
              rowStart: const Value(0),
              rowEnd: const Value(0),
              syncIdsJson: const Value('[]'),
              completed: Value(parsed.rows.isEmpty),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      checkpoint = await _checkpoint(parsed.sourceHash, calendarId);
      if (checkpoint == null) {
        throw StateError('Import checkpoint $id disappeared after insert.');
      }
    }

    final startRowEnd = checkpoint.rowEnd > parsed.rows.length
        ? parsed.rows.length
        : checkpoint.rowEnd;
    final alreadyImported = startRowEnd;
    var imported = 0;
    var subtasks = 0;
    var duplicates = 0;
    // The checkpoint's committed entries are carried in memory and re-encoded
    // on every advance; the `checkpoint` row object itself is not refreshed.
    final checkpointRow = checkpoint;
    final syncEntries = _decodeSyncIds(checkpointRow.syncIdsJson);

    // Pause automatic system-calendar mirroring during the row-by-row import
    // loop so committed rows coalesce into a single reconcile after finish.
    final gate = SystemCalendarSyncGate.of(_db);
    await gate.runPaused(() async {
      for (var index = startRowEnd; index < parsed.rows.length; index++) {
        final row = parsed.rows[index];
        final outcome = await RecordScope.run(_db, (tx) async {
          final existing = await _todoByUid(row.importUidFor(calendarId));
          if (existing != null) {
            syncEntries.add(<String, Object?>{
              'row': row.row,
              'todoSyncId': existing.syncId,
              'subtaskSyncIds': const <String>[],
              'reminderSyncIds': const <String>[],
            });
            await _advanceCheckpoint(
              checkpointRow,
              rowEnd: index + 1,
              totalRows: parsed.rows.length,
              syncIdsJson: jsonEncode(syncEntries),
            );
            return _RowWrite.duplicate();
          }
          final parentId = await _writeRow(tx, row, calendarId);
          final parent = await _todoById(parentId);
          final subtaskIds = <int>[];
          for (final subtask in row.subtasks) {
            final childId = await TodoWriter.create(
              _db,
              tx,
              TodosCompanion.insert(
                calendarId: calendarId,
                summary: subtask.summary,
                priority: const Value(0),
                status: Value(
                  subtask.completed ? 'COMPLETED' : 'NEEDS-ACTION',
                ),
                parentId: Value(parentId),
              ),
            );
            if (subtask.completed) {
              await TodoWriter.setCompletion(_db, tx, childId, isCompleted: true);
            }
            subtaskIds.add(childId);
          }
          final reminderIds = <int>[];
          for (final trigger in row.reminders) {
            final reminderId = await ReminderWriter.add(
              _db,
              tx,
              parentType: 'todo',
              parentId: parentId,
              triggerTime: trigger,
            );
            reminderIds.add(reminderId);
          }
          await _attachTags(tx, parentId, row.tags);

          final todoSyncId = parent?.syncId;
          final childSyncIds = <String>[];
          for (final childId in subtaskIds) {
            final child = await _todoById(childId);
            if (child?.syncId != null) childSyncIds.add(child!.syncId!);
          }
          final reminderSyncIds = <String>[];
          for (final reminderId in reminderIds) {
            final reminder = await (_db.select(
              _db.reminders,
            )..where((t) => t.id.equals(reminderId))).getSingleOrNull();
            if (reminder?.syncId != null) reminderSyncIds.add(reminder!.syncId!);
          }
          final entries = syncEntries;
          entries.add(<String, Object?>{
            'row': row.row,
            'todoSyncId': todoSyncId,
            'subtaskSyncIds': childSyncIds,
            'reminderSyncIds': reminderSyncIds,
          });
          await _advanceCheckpoint(
            checkpointRow,
            rowEnd: index + 1,
            totalRows: parsed.rows.length,
            syncIdsJson: jsonEncode(entries),
          );
          return _RowWrite.written(subtaskIds.length);
        });
        if (outcome.duplicate) {
          duplicates++;
        } else {
          imported++;
          subtasks += outcome.subtasks;
          gate.markDirty();
        }
      }
    }, requestSyncOnComplete: false);

    final finalCheckpoint = await _checkpoint(parsed.sourceHash, calendarId);
    final completed =
        parsed.rows.isNotEmpty &&
        (finalCheckpoint?.rowEnd ?? 0) >= parsed.rows.length;
    return TabularImportResult(
      sourceHash: parsed.sourceHash,
      imported: imported,
      subtasks: subtasks,
      duplicates: duplicates,
      alreadyImported: alreadyImported,
      failed: parsed.failures.length,
      failures: parsed.failures,
      completed: completed,
    );
  }

  Future<int> _writeRow(
    RecordScope tx,
    TabularImportRow row,
    int calendarId,
  ) async {
    final normalizedDue = row.dueDate == null
        ? null
        : dueValueFor(row.dueDate!, withTime: row.dueHasTime);
    final normalizedHasTime = dueKindFor(
      normalizedDue,
      withTime: row.dueHasTime,
    );
    final parentId = await TodoWriter.create(
      _db,
      tx,
      TodosCompanion.insert(
        calendarId: calendarId,
        summary: row.summary,
        description: row.description == null
            ? const Value.absent()
            : Value(row.description),
        dueDate: normalizedDue == null
            ? const Value.absent()
            : Value(normalizedDue),
        dueHasTime: normalizedHasTime == null
            ? const Value.absent()
            : Value(normalizedHasTime),
        priority: Value(row.priority),
        status: Value(
          row.status == TabularImportRowStatus.cancelled
              ? 'CANCELLED'
              : 'NEEDS-ACTION',
        ),
        effortMinutes: row.effortMinutes == null
            ? const Value.absent()
            : Value(normalizeEffortMinutes(row.effortMinutes)),
        icsUid: Value(row.importUidFor(calendarId)),
      ),
    );
    if (row.status == TabularImportRowStatus.completed) {
      await TodoWriter.setCompletion(_db, tx, parentId, isCompleted: true);
    }
    return parentId;
  }

  Future<void> _attachTags(
    RecordScope tx,
    int todoId,
    List<String> names,
  ) async {
    for (final name in names) {
      var tag = await (_db.select(
        _db.tags,
      )..where((t) => t.name.equals(name))).getSingleOrNull();
      if (tag == null) {
        final tagId = await _db
            .into(_db.tags)
            .insert(TagsCompanion.insert(name: name));
        await SyncOutbox.enqueueUpsert(_db, RecordType.tag, tagId);
        tag = await (_db.select(
          _db.tags,
        )..where((t) => t.id.equals(tagId))).getSingleOrNull();
      }
      if (tag == null) continue;
      final existing =
          await (_db.select(_db.todoTags)..where(
                (t) => t.todoId.equals(todoId) & t.tagId.equals(tag!.id),
              ))
              .getSingleOrNull();
      if (existing != null) continue;
      await _db
          .into(_db.todoTags)
          .insert(TodoTagsCompanion.insert(todoId: todoId, tagId: tag.id));
      await SyncOutbox.enqueueTagAssociationUpsert(
        _db,
        parentType: 'todo',
        parentId: todoId,
        tagId: tag.id,
      );
    }
  }

  Future<void> _advanceCheckpoint(
    ImportCheckpoint checkpoint, {
    required int rowEnd,
    required int totalRows,
    required String syncIdsJson,
  }) async {
    await (_db.update(
      _db.importCheckpoints,
    )..where((t) => t.id.equals(checkpoint.id))).write(
      ImportCheckpointsCompanion(
        rowEnd: Value(rowEnd),
        syncIdsJson: Value(syncIdsJson),
        completed: Value(rowEnd >= totalRows),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  List<Map<String, Object?>> _decodeSyncIds(String raw) {
    if (raw.trim().isEmpty) return <Map<String, Object?>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <Map<String, Object?>>[];
      return <Map<String, Object?>>[
        for (final entry in decoded)
          if (entry is Map) Map<String, Object?>.from(entry),
      ];
    } on FormatException {
      return <Map<String, Object?>>[];
    }
  }

  Future<ImportCheckpoint?> _checkpoint(String sourceHash, int calendarId) {
    return (_db.select(_db.importCheckpoints)..where(
          (t) => t.sourceHash.equals(sourceHash) & t.calendarId.equals(calendarId),
        ))
        .getSingleOrNull();
  }

  Future<Set<String>> _existingUids(
    List<TabularImportRow> rows,
    int calendarId,
  ) async {
    if (rows.isEmpty) return const <String>{};
    final uids = rows.map((row) => row.importUidFor(calendarId)).toList();
    final existing = await (_db.select(
      _db.todos,
    )..where((t) => t.icsUid.isIn(uids))).get();
    return <String>{
      for (final todo in existing)
        if (todo.icsUid != null) todo.icsUid!,
    };
  }

  Future<Todo?> _todoByUid(String uid) {
    return (_db.select(
      _db.todos,
    )..where((t) => t.icsUid.equals(uid))).getSingleOrNull();
  }

  Future<Todo?> _todoById(int id) {
    return (_db.select(
      _db.todos,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }
}

class _RowWrite {
  const _RowWrite({required this.duplicate, required this.subtasks});

  const _RowWrite.duplicate() : duplicate = true, subtasks = 0;
  const _RowWrite.written(this.subtasks) : duplicate = false;

  final bool duplicate;
  final int subtasks;
}
