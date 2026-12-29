import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

/// The four batch actions a Todo multi-selection can run (R12 #4).
enum TodoBatchAction { complete, delete, setDue, setCalendar }

/// Why a selected row was left untouched by a batch action.
enum TodoBatchSkipReason {
  notFound,
  alreadyDeleted,
  alreadyCompleted,
  recurringSeries,
  startAfterDue,
  unchanged,
}

/// Result of one batch action. A single action produces at most one [undo]
/// snapshot; undoing it restores every row the action changed in one step.
final class TodoBatchResult {
  const TodoBatchResult({
    required this.action,
    required this.changedIds,
    required this.skippedIds,
    required this.skipReasons,
    required this.undo,
  });

  final TodoBatchAction action;

  /// The requested ids that were actually modified, in request order.
  final List<int> changedIds;

  /// The requested ids that were skipped (not modified), in request order.
  final List<int> skippedIds;

  /// Why each skipped id was skipped.
  final Map<int, TodoBatchSkipReason> skipReasons;

  /// The snapshot a single Undo restores. Null when nothing changed.
  final TodoBatchUndo? undo;

  int get changedCount => changedIds.length;
  int get skippedCount => skippedIds.length;
  bool get isEmpty => changedIds.isEmpty;

  int skippedFor(TodoBatchSkipReason reason) => skipReasons.values
      .where((value) => value == reason)
      .length;
}

/// One undo group for a batch action.
final class TodoBatchUndo {
  const TodoBatchUndo({required this.action, required this.entries});

  final TodoBatchAction action;
  final List<TodoBatchUndoEntry> entries;

  bool get isEmpty => entries.isEmpty;
  int get length => entries.length;
}

/// The prior state of one row touched by a batch action plus the fingerprint
/// of the row right after the action wrote it.
///
/// The fingerprint guards Undo: if the user edited (or deleted/restored) the
/// row after the batch, the row no longer matches and Undo leaves that newer
/// decision alone instead of overwriting it.
final class TodoBatchUndoEntry {
  const TodoBatchUndoEntry({
    required this.todoId,
    required this.afterFingerprint,
    this.previousStatus,
    this.previousCompletedAt,
    this.previousPercentComplete,
    this.previousDueDate,
    this.previousDueHasTime,
    this.previousCalendarId,
    this.previousDeletedAt,
  });

  final int todoId;
  final String afterFingerprint;

  // complete
  final String? previousStatus;
  final DateTime? previousCompletedAt;
  final int? previousPercentComplete;

  // setDue
  final DateTime? previousDueDate;
  final bool? previousDueHasTime;

  // setCalendar
  final int? previousCalendarId;

  // delete
  final DateTime? previousDeletedAt;
}

/// Outcome of one Undo click.
final class TodoBatchUndoResult {
  const TodoBatchUndoResult({
    required this.restoredIds,
    required this.skippedIds,
  });

  final List<int> restoredIds;

  /// Rows that were modified again after the batch, so Undo left them alone.
  final List<int> skippedIds;

  int get restoredCount => restoredIds.length;
  int get skippedCount => skippedIds.length;
}

/// Batch operations over selected Todo rows (R12 #4).
///
/// Every change goes through the normal [TodoWriter] seam so reminders, task
/// allocations, the sync outbox and [RecordScope] events stay consistent with
/// single-row writes. Callers run one batch (and its Undo) inside one
/// [RecordScope.run] transaction.
final class TodoBatchWriter {
  const TodoBatchWriter._();

  /// Completes every ordinary selected todo.
  ///
  /// R10 recurrence semantics: a recurring series row (or a virtual instance,
  /// which has no row here) is skipped and counted instead of corrupting the
  /// series. Rows already completed/cancelled are skipped too.
  static Future<TodoBatchResult> complete(
    AppDatabase db,
    RecordScope tx,
    Iterable<int> todoIds,
  ) async {
    final changed = <int>[];
    final skipped = <int>[];
    final reasons = <int, TodoBatchSkipReason>{};
    final entries = <TodoBatchUndoEntry>[];

    for (final id in _dedupe(todoIds)) {
      final before = await _row(db, id);
      if (before == null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.notFound;
        continue;
      }
      if (before.deletedAt != null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.alreadyDeleted;
        continue;
      }
      if (_isRecurring(before)) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.recurringSeries;
        continue;
      }
      if (before.status == 'COMPLETED' || before.status == 'CANCELLED') {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.alreadyCompleted;
        continue;
      }
      await TodoWriter.setCompletion(db, tx, id, isCompleted: true);
      final after = await _row(db, id);
      if (after == null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.notFound;
        continue;
      }
      changed.add(id);
      entries.add(
        TodoBatchUndoEntry(
          todoId: id,
          afterFingerprint: _fingerprint(after),
          previousStatus: before.status,
          previousCompletedAt: before.completedAt,
          previousPercentComplete: before.percentComplete,
        ),
      );
    }

    return _result(
      TodoBatchAction.complete,
      changed,
      skipped,
      reasons,
      entries,
    );
  }

  /// Moves every selected todo (and its descendants) to the trash.
  ///
  /// A selected child of another selected parent is skipped as already deleted
  /// because the parent's cascade already trashed it.
  static Future<TodoBatchResult> delete(
    AppDatabase db,
    RecordScope tx,
    Iterable<int> todoIds,
  ) async {
    final changed = <int>[];
    final skipped = <int>[];
    final reasons = <int, TodoBatchSkipReason>{};
    // Keyed by todo id: when a selected child and its parent are both in the
    // same batch, the cascade writes the child twice. Keep the earliest
    // pre-batch deletedAt and the latest post-batch fingerprint so one Undo
    // puts the child back to its true prior state.
    final entries = <int, TodoBatchUndoEntry>{};

    for (final id in _dedupe(todoIds)) {
      final before = await _row(db, id);
      if (before == null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.notFound;
        continue;
      }
      if (before.deletedAt != null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.alreadyDeleted;
        continue;
      }
      final descendants = await _allDescendantIds(db, id);
      final affectedIds = <int>[id, ...descendants];
      final beforeRows = await _rowsByIds(db, affectedIds);
      await TodoWriter.softDelete(db, tx, id);
      final afterRows = await _rowsByIds(db, affectedIds);
      changed.add(id);
      for (final after in afterRows.values) {
        final previous = beforeRows[after.id];
        if (previous == null) continue;
        final existing = entries[after.id];
        entries[after.id] = TodoBatchUndoEntry(
          todoId: after.id,
          afterFingerprint: _fingerprint(after),
          previousDeletedAt: existing?.previousDeletedAt ?? previous.deletedAt,
        );
      }
    }

    return _result(
      TodoBatchAction.delete,
      changed,
      skipped,
      reasons,
      entries.values.toList(),
    );
  }

  /// Sets one deadline (and its date-only/time kind) on every ordinary todo.
  ///
  /// Recurring series rows are skipped to keep the series rule intact. A todo
  /// whose start date would fall after the new deadline is skipped rather than
  /// written into an invalid state.
  static Future<TodoBatchResult> setDue(
    AppDatabase db,
    RecordScope tx,
    Iterable<int> todoIds, {
    required DateTime? dueDate,
    bool? dueHasTime,
  }) async {
    final withTime = dueHasTime ?? false;
    final normalizedDue = dueValueFor(dueDate, withTime: withTime);
    final normalizedHasTime = dueKindFor(normalizedDue, withTime: withTime);
    final changed = <int>[];
    final skipped = <int>[];
    final reasons = <int, TodoBatchSkipReason>{};
    final entries = <TodoBatchUndoEntry>[];

    for (final id in _dedupe(todoIds)) {
      final before = await _row(db, id);
      if (before == null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.notFound;
        continue;
      }
      if (before.deletedAt != null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.alreadyDeleted;
        continue;
      }
      if (_isRecurring(before)) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.recurringSeries;
        continue;
      }
      if (normalizedDue != null &&
          before.startDate != null &&
          before.startDate!.isAfter(normalizedDue)) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.startAfterDue;
        continue;
      }
      if (_sameInstant(before.dueDate, normalizedDue) &&
          before.dueHasTime == normalizedHasTime) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.unchanged;
        continue;
      }
      await TodoWriter.updateTodo(
        db,
        tx,
        id,
        TodosCompanion(
          dueDate: Value(normalizedDue),
          dueHasTime: Value(normalizedHasTime),
          updatedAt: Value(DateTime.now()),
        ),
      );
      final after = await _row(db, id);
      if (after == null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.notFound;
        continue;
      }
      changed.add(id);
      entries.add(
        TodoBatchUndoEntry(
          todoId: id,
          afterFingerprint: _fingerprint(after),
          previousDueDate: before.dueDate,
          previousDueHasTime: before.dueHasTime,
        ),
      );
    }

    return _result(
      TodoBatchAction.setDue,
      changed,
      skipped,
      reasons,
      entries,
    );
  }

  /// Moves every selected todo to [calendarId].
  static Future<TodoBatchResult> setCalendar(
    AppDatabase db,
    RecordScope tx,
    Iterable<int> todoIds, {
    required int calendarId,
  }) async {
    final calendar = await (db.select(
      db.calendars,
    )..where((row) => row.id.equals(calendarId))).getSingleOrNull();
    if (calendar == null) {
      throw ArgumentError.value(calendarId, 'calendarId', 'does not exist');
    }
    final changed = <int>[];
    final skipped = <int>[];
    final reasons = <int, TodoBatchSkipReason>{};
    final entries = <TodoBatchUndoEntry>[];

    for (final id in _dedupe(todoIds)) {
      final before = await _row(db, id);
      if (before == null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.notFound;
        continue;
      }
      if (before.deletedAt != null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.alreadyDeleted;
        continue;
      }
      if (before.calendarId == calendarId) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.unchanged;
        continue;
      }
      await TodoWriter.updateTodo(
        db,
        tx,
        id,
        TodosCompanion(
          calendarId: Value(calendarId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      final after = await _row(db, id);
      if (after == null) {
        skipped.add(id);
        reasons[id] = TodoBatchSkipReason.notFound;
        continue;
      }
      changed.add(id);
      entries.add(
        TodoBatchUndoEntry(
          todoId: id,
          afterFingerprint: _fingerprint(after),
          previousCalendarId: before.calendarId,
        ),
      );
    }

    return _result(
      TodoBatchAction.setCalendar,
      changed,
      skipped,
      reasons,
      entries,
    );
  }

  /// Restores one batch snapshot in a single transaction.
  ///
  /// Any row edited again after the batch no longer matches its recorded
  /// fingerprint and is skipped, so Undo never overwrites newer user work.
  static Future<TodoBatchUndoResult> undo(
    AppDatabase db,
    RecordScope tx,
    TodoBatchUndo snapshot,
  ) async {
    final restored = <int>[];
    final skipped = <int>[];

    switch (snapshot.action) {
      case TodoBatchAction.complete:
        for (final entry in snapshot.entries) {
          final current = await _row(db, entry.todoId);
          if (current == null || _fingerprint(current) != entry.afterFingerprint) {
            skipped.add(entry.todoId);
            continue;
          }
          await TodoWriter.setCompletion(
            db,
            tx,
            entry.todoId,
            isCompleted: false,
            restoreReleasedAllocations: true,
          );
          // setCompletion(false) writes the generic NEEDS-ACTION completion
          // reset. Put back whatever the row actually carried before the batch
          // (normally NEEDS-ACTION / null / 0, which needs no extra write).
          final previousStatus = entry.previousStatus ?? 'NEEDS-ACTION';
          final previousPercent = entry.previousPercentComplete ?? 0;
          final reopened = await _row(db, entry.todoId);
          if (reopened != null &&
              (reopened.status != previousStatus ||
                  reopened.completedAt != entry.previousCompletedAt ||
                  reopened.percentComplete != previousPercent)) {
            await (db.update(
              db.todos,
            )..where((t) => t.id.equals(entry.todoId))).write(
              TodosCompanion(
                status: Value(previousStatus),
                completedAt: Value(entry.previousCompletedAt),
                percentComplete: Value(previousPercent),
                updatedAt: Value(DateTime.now()),
              ),
            );
            await SyncOutbox.enqueueUpsert(
              db,
              RecordType.todo,
              entry.todoId,
            );
          }
          restored.add(entry.todoId);
        }
        break;
      case TodoBatchAction.delete:
        final now = DateTime.now();
        for (final entry in snapshot.entries) {
          final current = await _row(db, entry.todoId);
          if (current == null || _fingerprint(current) != entry.afterFingerprint) {
            skipped.add(entry.todoId);
            continue;
          }
          await (db.update(
            db.todos,
          )..where((t) => t.id.equals(entry.todoId))).write(
            TodosCompanion(
              deletedAt: Value(entry.previousDeletedAt),
              updatedAt: Value(now),
            ),
          );
          await SyncOutbox.enqueueUpsert(db, RecordType.todo, entry.todoId);
          tx.applied(
            RecordType.todo,
            entry.todoId,
            previousReference: current.dueDate,
          );
          restored.add(entry.todoId);
        }
        break;
      case TodoBatchAction.setDue:
        for (final entry in snapshot.entries) {
          final current = await _row(db, entry.todoId);
          if (current == null || _fingerprint(current) != entry.afterFingerprint) {
            skipped.add(entry.todoId);
            continue;
          }
          await TodoWriter.updateTodo(
            db,
            tx,
            entry.todoId,
            TodosCompanion(
              dueDate: Value(entry.previousDueDate),
              dueHasTime: Value(entry.previousDueHasTime),
              updatedAt: Value(DateTime.now()),
            ),
          );
          restored.add(entry.todoId);
        }
        break;
      case TodoBatchAction.setCalendar:
        for (final entry in snapshot.entries) {
          final current = await _row(db, entry.todoId);
          if (current == null || _fingerprint(current) != entry.afterFingerprint) {
            skipped.add(entry.todoId);
            continue;
          }
          final previousCalendarId = entry.previousCalendarId;
          if (previousCalendarId == null) {
            skipped.add(entry.todoId);
            continue;
          }
          await TodoWriter.updateTodo(
            db,
            tx,
            entry.todoId,
            TodosCompanion(
              calendarId: Value(previousCalendarId),
              updatedAt: Value(DateTime.now()),
            ),
          );
          restored.add(entry.todoId);
        }
        break;
    }

    return TodoBatchUndoResult(
      restoredIds: List.unmodifiable(restored),
      skippedIds: List.unmodifiable(skipped),
    );
  }

  static TodoBatchResult _result(
    TodoBatchAction action,
    List<int> changed,
    List<int> skipped,
    Map<int, TodoBatchSkipReason> reasons,
    List<TodoBatchUndoEntry> entries,
  ) {
    return TodoBatchResult(
      action: action,
      changedIds: List.unmodifiable(changed),
      skippedIds: List.unmodifiable(skipped),
      skipReasons: Map.unmodifiable(reasons),
      undo: entries.isEmpty
          ? null
          : TodoBatchUndo(
              action: action,
              entries: List.unmodifiable(entries),
            ),
    );
  }

  static List<int> _dedupe(Iterable<int> ids) {
    final seen = <int>{};
    return [
      for (final id in ids)
        if (seen.add(id)) id,
    ];
  }

  static bool _isRecurring(Todo todo) =>
      (todo.rrule != null && todo.rrule!.isNotEmpty) ||
      (todo.recurrenceRule != null && todo.recurrenceRule!.isNotEmpty);

  static bool _sameInstant(DateTime? left, DateTime? right) {
    if (left == null || right == null) return left == right;
    return left.millisecondsSinceEpoch == right.millisecondsSinceEpoch;
  }

  static Future<Todo?> _row(AppDatabase db, int id) {
    return (db.select(
      db.todos,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  static Future<Map<int, Todo>> _rowsByIds(
    AppDatabase db,
    List<int> ids,
  ) async {
    if (ids.isEmpty) return const <int, Todo>{};
    final rows = await (db.select(
      db.todos,
    )..where((t) => t.id.isIn(ids))).get();
    return {for (final row in rows) row.id: row};
  }

  static Future<List<int>> _allDescendantIds(
    AppDatabase db,
    int rootId,
  ) async {
    final result = <int>[];
    final visited = <int>{rootId};
    var currentParents = [rootId];
    while (currentParents.isNotEmpty) {
      final children = await (db.select(
        db.todos,
      )..where((t) => t.parentId.isIn(currentParents))).get();
      if (children.isEmpty) break;
      final childIds = <int>[];
      for (final child in children) {
        if (visited.add(child.id)) {
          result.add(child.id);
          childIds.add(child.id);
        }
      }
      currentParents = childIds;
    }
    return result;
  }

  /// A canonical snapshot of everything a user or sync can change on the row.
  ///
  /// Compared before an Undo write: a single changed field means the row was
  /// modified after the batch, so the reverse write would overwrite newer work.
  static String _fingerprint(Todo todo) {
    return jsonEncode(<Object?>[
      todo.status,
      _stamp(todo.completedAt),
      todo.percentComplete,
      _stamp(todo.completionReversibleUntil),
      _stamp(todo.deletedAt),
      _stamp(todo.dueDate),
      todo.dueHasTime,
      todo.calendarId,
      _stamp(todo.startDate),
      _stamp(todo.updatedAt),
      todo.summary,
      todo.description,
      todo.priority,
      todo.rrule,
      todo.recurrenceRule,
      todo.recurrenceRevision,
      todo.recurrenceAnchorSource,
      todo.recurrenceValueType,
      todo.recurrenceAnchorValue,
      todo.recurrenceTimeZone,
      todo.recurrenceLegacyState,
      todo.parentId,
      todo.sortOrder,
      todo.effortMinutes,
    ]);
  }

  static int? _stamp(DateTime? value) =>
      value?.toUtc().millisecondsSinceEpoch;
}
