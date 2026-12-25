import 'package:drift/drift.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/records/todo_series.dart';
import 'package:dayspark/domain/records/writers/reminder_writer.dart';
import 'package:dayspark/domain/records/writers/task_allocation_writer.dart';
import 'package:dayspark/domain/records/writers/task_instance_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:timezone/timezone.dart' as tz;

/// Scoped writes on a recurring Todo (R9.1 §13.5).
///
/// Three scopes share one invariant: the series row is the only place the rule
/// lives, so a scope that narrows the series must write a narrower rule and a
/// scope that forks the series must create a second row. Occurrences are never
/// materialized — "this one occurrence" is one skipped sparse state plus one
/// standalone Todo.
///
/// Completed occurrences are history: a split copies their sparse states to
/// the new series instead of dropping them, and refuses when the edited rule
/// cannot represent them (a changed wall-clock time makes the old
/// `occurrenceId` invalid). Losing a completion would be worse than asking the
/// user to pick a different scope.
final class TodoSeriesWriter {
  const TodoSeriesWriter._();

  /// Deletes one occurrence (or brings it back): the same sparse fact as the
  /// list's "skip this occurrence".
  static Future<void> skipOccurrence(
    AppDatabase db,
    RecordScope tx, {
    required int todoId,
    required String occurrenceId,
    bool skipped = true,
  }) => TaskInstanceWriter.setSkipped(
    db,
    tx,
    todoId: todoId,
    occurrenceId: occurrenceId,
    skipped: skipped,
  );

  /// Deletes this occurrence and every later one by cutting the rule before
  /// [occurrenceId]. When the target is the first occurrence there is nothing
  /// to keep, so the whole series moves to Trash.
  static Future<void> deleteThisAndFollowing(
    AppDatabase db,
    RecordScope tx, {
    required int todoId,
    required String occurrenceId,
  }) async {
    final todo = await _requireSeries(db, todoId);
    final spec = _requireSpec(todo);
    final target = _requireOccurrence(spec, occurrenceId);
    await _requireNotCompletedInstance(db, todo, occurrenceId);
    final truncated = truncateSpecBefore(spec, target);
    if (truncated == null) {
      await TodoWriter.softDelete(db, tx, todoId);
      return;
    }
    await TodoWriter.updateTodo(
      db,
      tx,
      todoId,
      TodosCompanion(updatedAt: Value(DateTime.now())),
      recurrenceSpec: truncated,
      replaceRecurrence: true,
    );
  }

  /// Ends the series while keeping every record already made: the rule stops
  /// at the last completed occurrence, or at the last occurrence before today
  /// when nothing was completed. No occurrence is deleted.
  static Future<SeriesEndOutcome> endSeries(
    AppDatabase db,
    RecordScope tx, {
    required int todoId,
    DateTime? now,
  }) async {
    final todo = await _requireSeries(db, todoId);
    final spec = _requireSpec(todo);
    final todoSyncId = todo.syncId;
    final completed = <String>{};
    if (todoSyncId != null && todoSyncId.isNotEmpty) {
      final states = await (db.select(db.taskInstanceStates)..where(
            (row) =>
                row.todoSyncId.equals(todoSyncId) &
                row.status.equals('completed'),
          ))
          .get();
      completed.addAll(states.map((state) => state.occurrenceId));
    }
    final target = now ?? DateTime.now();
    final cutoff = _lastOccurrenceBefore(spec, completed, target);
    if (cutoff == null) {
      await TodoWriter.softDelete(db, tx, todoId);
      return const SeriesEndOutcome.deleted();
    }
    await TodoWriter.updateTodo(
      db,
      tx,
      todoId,
      TodosCompanion(updatedAt: Value(DateTime.now())),
      recurrenceSpec: endSpecAt(spec, cutoff),
      replaceRecurrence: true,
    );
    return SeriesEndOutcome.endedAt(cutoff.occurrenceId.value);
  }

  /// Extends a bounded series by [additional] more occurrences (R9.1 §13.5.3).
  ///
  /// A COUNT series grows its COUNT; an UNTIL series moves its UNTIL to the
  /// [additional]-th real occurrence after the current last one. An unbounded
  /// series has nothing to extend, and a rule the editor cannot re-parse
  /// refuses instead of being replaced with a guess. Returns false when
  /// nothing changed.
  static Future<bool> extendSeries(
    AppDatabase db,
    RecordScope tx, {
    required int todoId,
    required int additional,
  }) async {
    final todo = await _requireSeries(db, todoId);
    final spec = _requireSpec(todo);
    final extended = extendSpec(spec, additional: additional);
    if (extended == null) return false;
    await TodoWriter.updateTodo(
      db,
      tx,
      todoId,
      TodosCompanion(updatedAt: Value(DateTime.now())),
      recurrenceSpec: extended,
      replaceRecurrence: true,
    );
    return true;
  }

  /// Edits only [occurrenceId]: the original instance is skipped and a
  /// standalone Todo carries the edited fields for that date.
  ///
  /// A completed occurrence cannot be forked — its completion is history, and
  /// silently replacing it with a pending copy would either double-count the
  /// day or erase the record. The caller offers the whole series instead.
  static Future<int> splitThisOccurrence(
    AppDatabase db,
    RecordScope tx, {
    required int todoId,
    required String occurrenceId,
    required TodosCompanion edits,
    bool copyTags = true,
    bool copyReminders = true,
  }) async {
    final todo = await _requireSeries(db, todoId);
    final spec = _requireSpec(todo);
    final target = _requireOccurrence(spec, occurrenceId);
    await _requireEditableInstance(db, todo, occurrenceId);
    await TaskInstanceWriter.setSkipped(
      db,
      tx,
      todoId: todoId,
      occurrenceId: occurrenceId,
      skipped: true,
    );
    await _cancelOccurrenceAllocations(db, tx, todoId, occurrenceId);
    final due = _occurrenceDue(todo, target);
    final newId = await TodoWriter.create(
      db,
      tx,
      _singleCompanion(todo, edits, due),
    );
    if (copyTags) await _copyTags(db, fromTodoId: todoId, toTodoId: newId);
    if (copyReminders) {
      await _copyReminders(
        db,
        tx,
        fromTodoId: todoId,
        toTodoId: newId,
      );
    }
    return newId;
  }

  /// Edits [occurrenceId] and every later occurrence: the series is cut just
  /// before the target and the remainder becomes a new series with [edits].
  ///
  /// Sparse states at or after the cut move to the new series; allocations
  /// whose occurrence identity survives the edit move with them. Anything the
  /// new rule cannot represent refuses the split instead of losing it.
  static Future<int> splitThisAndFollowing(
    AppDatabase db,
    RecordScope tx, {
    required int todoId,
    required String occurrenceId,
    required TodosCompanion edits,
    required RecurrenceSpec remainder,
    bool copyTags = true,
    bool copyReminders = true,
  }) async {
    final todo = await _requireSeries(db, todoId);
    final spec = _requireSpec(todo);
    final target = _requireOccurrence(spec, occurrenceId);
    final truncated = truncateSpecBefore(spec, target);
    if (truncated == null) {
      throw StateError(
        'This is the first occurrence; edit the whole series instead.',
      );
    }
    final states = await _statesFrom(db, todo, target);
    final invalid = states.where(
      (state) => !isOccurrenceValidForSpec(remainder, state.occurrenceId),
    );
    if (invalid.isNotEmpty) {
      throw StateError(
        'The new rule cannot represent completed instances after this point.',
      );
    }
    final start = _seriesStart(todo, target, remainder);
    final due = _seriesDue(todo, target, remainder, start);
    final newId = await TodoWriter.create(
      db,
      tx,
      _seriesCompanion(todo, edits, start: start, due: due),
      recurrenceSpec: remainder,
    );
    for (final state in states) {
      await _copyState(db, tx, state, newId);
      await SyncOutbox.enqueueDelete(db, RecordType.taskInstanceState, state.id);
      await (db.delete(
        db.taskInstanceStates,
      )..where((row) => row.id.equals(state.id))).go();
    }
    await _moveAllocations(
      db,
      tx,
      fromTodoId: todoId,
      toTodoId: newId,
      remainder: remainder,
      fromOccurrence: target.nominal,
    );
    if (copyTags) await _copyTags(db, fromTodoId: todoId, toTodoId: newId);
    if (copyReminders) {
      await _copyReminders(
        db,
        tx,
        fromTodoId: todoId,
        toTodoId: newId,
      );
    }
    await TodoWriter.updateTodo(
      db,
      tx,
      todoId,
      TodosCompanion(updatedAt: Value(DateTime.now())),
      recurrenceSpec: truncated,
      replaceRecurrence: true,
    );
    return newId;
  }

  // ── helpers ────────────────────────────────────────────────────────────

  static Future<Todo> _requireSeries(AppDatabase db, int todoId) async {
    final todo = await (db.select(
      db.todos,
    )..where((row) => row.id.equals(todoId))).getSingleOrNull();
    if (todo == null) throw StateError('Todo does not exist.');
    if (todo.rrule == null || todo.rrule!.isEmpty) {
      throw StateError('Todo is not recurring.');
    }
    return todo;
  }

  static RecurrenceSpec _requireSpec(Todo todo) {
    final recurrence = TodoRecurrence.fromTodo(todo);
    if (recurrence.spec == null || recurrence.isUnknownLegacy) {
      throw StateError('A confirmed recurrence is required for scoped edits.');
    }
    return recurrence.spec!;
  }

  static RecurrenceOccurrence _requireOccurrence(
    RecurrenceSpec spec,
    String occurrenceId,
  ) {
    final occurrence = occurrenceForId(spec, occurrenceId);
    if (occurrence == null) {
      throw StateError('Occurrence does not belong to the current series.');
    }
    return occurrence;
  }

  static Future<void> _requireEditableInstance(
    AppDatabase db,
    Todo todo,
    String occurrenceId,
  ) async {
    final syncId = todo.syncId;
    if (syncId == null || syncId.isEmpty) return;
    final state =
        await (db.select(db.taskInstanceStates)..where(
              (row) =>
                  row.todoSyncId.equals(syncId) &
                  row.occurrenceId.equals(occurrenceId),
            ))
            .getSingleOrNull();
    if (state?.status == 'completed') {
      throw StateError(
        'A completed occurrence is history and cannot be edited alone.',
      );
    }
  }

  static Future<void> _requireNotCompletedInstance(
    AppDatabase db,
    Todo todo,
    String occurrenceId,
  ) async {
    final syncId = todo.syncId;
    if (syncId == null || syncId.isEmpty) return;
    final state =
        await (db.select(db.taskInstanceStates)..where(
              (row) =>
                  row.todoSyncId.equals(syncId) &
                  row.occurrenceId.equals(occurrenceId),
            ))
            .getSingleOrNull();
    if (state?.status == 'completed') {
      throw StateError(
        'A completed occurrence is history and cannot be deleted by scope.',
      );
    }
  }

  static Future<List<TaskInstanceState>> _statesFrom(
    AppDatabase db,
    Todo todo,
    RecurrenceOccurrence target,
  ) async {
    final syncId = todo.syncId;
    if (syncId == null || syncId.isEmpty) return const [];
    final states = await (db.select(
      db.taskInstanceStates,
    )..where((row) => row.todoSyncId.equals(syncId))).get();
    final out = <TaskInstanceState>[];
    for (final state in states) {
      final parsed = OccurrenceId.parse(state.occurrenceId);
      if (parsed.nominal.canonical.compareTo(target.nominal.canonical) >= 0) {
        out.add(state);
      }
    }
    return out;
  }

  static Future<void> _copyState(
    AppDatabase db,
    RecordScope tx,
    TaskInstanceState state,
    int newTodoId,
  ) async {
    final todo = await (db.select(
      db.todos,
    )..where((row) => row.id.equals(newTodoId))).getSingle();
    final syncId = taskInstanceStateRecordId(todo.syncId!, state.occurrenceId);
    await db
        .into(db.taskInstanceStates)
        .insert(
          TaskInstanceStatesCompanion.insert(
            syncId: syncId,
            todoSyncId: todo.syncId!,
            todoId: Value(newTodoId),
            occurrenceId: state.occurrenceId,
            status: Value(state.status),
            completedAt: Value(state.completedAt),
            updatedAt: Value(state.updatedAt),
          ),
        );
    final row = await (db.select(
      db.taskInstanceStates,
    )..where((row) => row.syncId.equals(syncId))).getSingle();
    await SyncOutbox.enqueueUpsert(db, RecordType.taskInstanceState, row.id);
    tx.taskInstanceStateChanged(row.id);
  }

  static Future<void> _moveAllocations(
    AppDatabase db,
    RecordScope tx, {
    required int fromTodoId,
    required int toTodoId,
    required RecurrenceSpec remainder,
    required RecurrenceLocalValue fromOccurrence,
  }) async {
    final target = await (db.select(
      db.todos,
    )..where((row) => row.id.equals(toTodoId))).getSingle();
    final rows = await (db.select(
      db.taskAllocations,
    )..where((row) => row.todoId.equals(fromTodoId))).get();
    for (final row in rows) {
      final occurrenceId = row.occurrenceId;
      if (occurrenceId == null || row.state != 'active') continue;
      final parsed = OccurrenceId.parse(occurrenceId);
      if (parsed.nominal.canonical.compareTo(fromOccurrence.canonical) < 0) {
        continue;
      }
      if (!isOccurrenceValidForSpec(remainder, occurrenceId)) continue;
      await (db.update(
        db.taskAllocations,
      )..where((r) => r.id.equals(row.id))).write(
        TaskAllocationsCompanion(
          todoId: Value(toTodoId),
          todoSyncId: Value(target.syncId),
          updatedAt: Value(DateTime.now()),
        ),
      );
      await SyncOutbox.enqueueUpsert(db, RecordType.taskAllocation, row.id);
      tx.taskAllocationChanged(row.id);
    }
  }

  static Future<void> _cancelOccurrenceAllocations(
    AppDatabase db,
    RecordScope tx,
    int todoId,
    String occurrenceId,
  ) async {
    final rows = await (db.select(db.taskAllocations)..where(
          (row) =>
              row.todoId.equals(todoId) &
              row.occurrenceId.equals(occurrenceId) &
              row.state.equals('active'),
        ))
        .get();
    for (final row in rows) {
      await TaskAllocationWriter.cancel(db, tx, row.id);
    }
  }

  static Future<void> _copyTags(
    AppDatabase db, {
    required int fromTodoId,
    required int toTodoId,
  }) async {
    final rows = await (db.select(
      db.todoTags,
    )..where((row) => row.todoId.equals(fromTodoId))).get();
    for (final row in rows) {
      await db
          .into(db.todoTags)
          .insert(
            TodoTagsCompanion.insert(
              todoId: toTodoId,
              tagId: row.tagId,
            ),
          );
      await SyncOutbox.enqueueTagAssociationUpsert(
        db,
        parentType: 'todo',
        parentId: toTodoId,
        tagId: row.tagId,
      );
    }
  }

  /// Copies the series' reminders as rules, not as instants: a reminder is
  /// "N minutes before the deadline", so the new record's own reference time
  /// decides the projected trigger.
  static Future<void> _copyReminders(
    AppDatabase db,
    RecordScope tx, {
    required int fromTodoId,
    required int toTodoId,
  }) async {
    final target = await (db.select(
      db.todos,
    )..where((row) => row.id.equals(toTodoId))).getSingle();
    final rows = await (db.select(db.reminders)..where(
          (row) =>
              row.parentType.equals('todo') & row.parentId.equals(fromTodoId),
        ))
        .get();
    for (final row in rows) {
      final offset = row.offsetSeconds;
      final reference = target.dueDate;
      final trigger = offset == null || reference == null
          ? row.triggerTime
          : reference.subtract(Duration(seconds: offset));
      await ReminderWriter.add(
        db,
        tx,
        parentType: 'todo',
        parentId: toTodoId,
        triggerTime: trigger,
      );
    }
  }

  /// The occurrence's deadline as the user sees it: a DATE occurrence keeps
  /// the series' due clock on that date, a DATE-TIME occurrence uses the
  /// resolved instant in the device zone (the stored form of `dueDate`).
  static DateTime? _occurrenceDue(Todo todo, RecurrenceOccurrence target) {
    if (_anchorSourceOf(todo) == RecurrenceAnchorSource.start) {
      final start = _anchorDateTime(todo, target, RecurrenceAnchorSource.start);
      final originalStart = todo.startDate;
      final originalDue = todo.dueDate;
      if (start == null) return null;
      if (originalStart == null || originalDue == null) return start;
      return start.add(originalDue.difference(originalStart));
    }
    return _anchorDateTime(todo, target, RecurrenceAnchorSource.due);
  }

  /// [target]'s nominal value as the wall-clock value the series anchor means.
  static DateTime? _anchorDateTime(
    Todo todo,
    RecurrenceOccurrence target,
    RecurrenceAnchorSource source,
  ) {
    final base = source == RecurrenceAnchorSource.start
        ? todo.startDate
        : todo.dueDate;
    if (base == null) return null;
    switch (target.nominal) {
      case LocalDate date:
        // A DATE occurrence is a civil day; it carries no wall clock.
        return DateTime(date.year, date.month, date.day);
      case LocalDateTime():
        final instant = target.resolvedInstant;
        return instant == null ? base : instant.toLocal();
    }
  }

  /// Which value the series' rule is anchored on, from its stored columns.
  static RecurrenceAnchorSource _anchorSourceOf(Todo todo) =>
      todo.recurrenceAnchorSource == 'start'
      ? RecurrenceAnchorSource.start
      : RecurrenceAnchorSource.due;

  static DateTime? _seriesStart(
    Todo todo,
    RecurrenceOccurrence target,
    RecurrenceSpec remainder,
  ) {
    if (remainder.anchor.source != RecurrenceAnchorSource.start) {
      return null;
    }
    return _anchorDateTime(todo, target, RecurrenceAnchorSource.start);
  }

  static DateTime? _seriesDue(
    Todo todo,
    RecurrenceOccurrence target,
    RecurrenceSpec remainder,
    DateTime? start,
  ) {
    if (remainder.anchor.source == RecurrenceAnchorSource.due) {
      return _anchorDateTime(todo, target, RecurrenceAnchorSource.due);
    }
    if (start == null) return null;
    final originalStart = todo.startDate;
    final originalDue = todo.dueDate;
    if (originalStart == null || originalDue == null) return start;
    return start.add(originalDue.difference(originalStart));
  }

  static TodosCompanion _singleCompanion(
    Todo todo,
    TodosCompanion edits,
    DateTime? due,
  ) {
    final dueValue = edits.dueDate.present ? edits.dueDate.value : due;
    return TodosCompanion(
      calendarId: edits.calendarId.present
          ? edits.calendarId
          : Value(todo.calendarId),
      summary: edits.summary.present ? edits.summary : Value(todo.summary),
      description: edits.description.present
          ? edits.description
          : Value(todo.description),
      priority: edits.priority.present
          ? edits.priority
          : Value(todo.priority),
      effortMinutes: edits.effortMinutes.present
          ? edits.effortMinutes
          : Value(todo.effortMinutes),
      status: edits.status.present
          ? edits.status
          : const Value('NEEDS-ACTION'),
      dueDate: Value(dueValue),
      dueHasTime: edits.dueHasTime.present
          ? edits.dueHasTime
          : Value(todo.dueHasTime),
      startDate: const Value(null),
      spaceId: edits.spaceId.present
          ? edits.spaceId
          : Value(todo.spaceId ?? personalSpaceSlug),
      createdBy: const Value('human'),
      lastModifiedBy: const Value('human'),
      parentId: Value(todo.parentId),
      sortOrder: Value(todo.sortOrder),
      updatedAt: Value(DateTime.now()),
    );
  }

  static TodosCompanion _seriesCompanion(
    Todo todo,
    TodosCompanion edits, {
    required DateTime? start,
    required DateTime? due,
  }) {
    return TodosCompanion(
      calendarId: edits.calendarId.present
          ? edits.calendarId
          : Value(todo.calendarId),
      summary: edits.summary.present ? edits.summary : Value(todo.summary),
      description: edits.description.present
          ? edits.description
          : Value(todo.description),
      priority: edits.priority.present
          ? edits.priority
          : Value(todo.priority),
      effortMinutes: edits.effortMinutes.present
          ? edits.effortMinutes
          : Value(todo.effortMinutes),
      status: const Value('NEEDS-ACTION'),
      startDate: Value(
        edits.startDate.present ? edits.startDate.value : start,
      ),
      dueDate: Value(edits.dueDate.present ? edits.dueDate.value : due),
      dueHasTime: edits.dueHasTime.present
          ? edits.dueHasTime
          : Value(todo.dueHasTime),
      spaceId: edits.spaceId.present
          ? edits.spaceId
          : Value(todo.spaceId ?? personalSpaceSlug),
      createdBy: const Value('human'),
      lastModifiedBy: const Value('human'),
      parentId: Value(todo.parentId),
      sortOrder: Value(todo.sortOrder),
      updatedAt: Value(DateTime.now()),
    );
  }

  /// The last occurrence that may keep the series alive: the latest completed
  /// occurrence, or the last one before [now] when nothing was completed.
  static RecurrenceOccurrence? _lastOccurrenceBefore(
    RecurrenceSpec spec,
    Set<String> completed,
    DateTime now,
  ) {
    final local = tz.TZDateTime.from(now.toUtc(), tz.getLocation(spec.timeZone));
    final today = LocalDate(local.year, local.month, local.day);
    final nowNominal = spec.anchor.value is LocalDate
        ? today
        : LocalDateTime(
            local.year,
            local.month,
            local.day,
            local.hour,
            local.minute,
            local.second,
          );
    final List<RecurrenceOccurrence> occurrences;
    try {
      occurrences = expandSeriesRange(spec, to: nowNominal);
    } on RecurrenceExpansionException {
      return null;
    } on RecurrenceRuleException {
      return null;
    }
    RecurrenceOccurrence? last;
    for (final occurrence in occurrences) {
      if (completed.contains(occurrence.occurrenceId.value)) {
        last = occurrence;
      }
    }
    if (last != null) return last;
    for (final occurrence in occurrences) {
      if (occurrence.nominal.canonical.compareTo(nowNominal.canonical) < 0) {
        last = occurrence;
      }
    }
    return last;
  }
}

/// What "end series" actually did, so the UI can say it truthfully.
final class SeriesEndOutcome {
  const SeriesEndOutcome.endedAt(this.lastOccurrenceId) : deleted = false;
  const SeriesEndOutcome.deleted()
    : lastOccurrenceId = null,
      deleted = true;

  /// The occurrence the rule now stops at; null when the series had no
  /// occurrence left and was moved to Trash instead.
  final String? lastOccurrenceId;
  final bool deleted;
}
