import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/task_allocations_provider.dart';
import 'package:dayspark/domain/providers/todo_defaults_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/todo_hierarchy.dart';
import 'package:dayspark/domain/services/todo_rollover.dart';
import 'package:dayspark/domain/records/todo_series_writer.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';
import 'package:dayspark/domain/utils/effort.dart';
import 'package:dayspark/domain/records/writers/subtask_carryover_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/records/writers/task_instance_writer.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

final completedTodosProvider = StreamProvider<List<Todo>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.todosDao.watchCompleted();
});

final pendingTodosProvider = StreamProvider<List<Todo>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.todosDao.watchPending();
});

/// Unplanned means "no effective planned execution", not "no due date".
/// Membership is derived from active TaskAllocations using the same validity
/// rules the Calendar applies, so a canceled or invalidated block releases the
/// Todo back into this view instead of hiding it forever.
final unplannedTodosProvider = Provider.autoDispose<AsyncValue<List<Todo>>>((
  ref,
) {
  final pendingAsync = ref.watch(pendingTodosProvider);
  final allocationsAsync = ref.watch(allActiveTaskAllocationsProvider);
  if (pendingAsync.isLoading || allocationsAsync.isLoading) {
    return const AsyncValue.loading();
  }
  final error = pendingAsync.error ?? allocationsAsync.error;
  if (error != null) {
    return AsyncValue.error(
      error,
      pendingAsync.stackTrace ??
          allocationsAsync.stackTrace ??
          StackTrace.current,
    );
  }
  final planned = {
    for (final item
        in allocationsAsync.valueOrNull ?? const <TaskAllocationCalendarItem>[])
      item.todo.id,
  };
  final rows = [
    for (final todo in pendingAsync.valueOrNull ?? const <Todo>[])
      if (!planned.contains(todo.id)) todo,
  ];
  return AsyncValue.data(rows);
});

final deletedTodosProvider = StreamProvider<List<Todo>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.todosDao.watchDeleted();
});

final allTodosProvider = StreamProvider<List<Todo>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.todosDao.watchAllNotDeleted();
});

/// All non-deleted todos across every hierarchy depth (roots and nested
/// subtasks). Use [todoHierarchyProvider] for shared lookup maps, descendant
/// stats, and ancestor paths instead of subscribing to [subtasksProvider] per
/// row.
final allTodosIncludingSubtasksProvider = StreamProvider<List<Todo>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.todosDao.watchAllIncludingSubtasks();
});

/// Shared, single-pass in-memory hierarchy index derived from
/// [allTodosIncludingSubtasksProvider].
final todoHierarchyProvider = Provider<AsyncValue<TodoHierarchy>>((ref) {
  final todosAsync = ref.watch(allTodosIncludingSubtasksProvider);
  return todosAsync.whenData(TodoHierarchy.fromTodos);
});

/// One todo row for deep links: detail opened from a widget carries only the
/// local id, so the page must resolve and keep tracking the live row.
final liveTodoProvider = StreamProvider.autoDispose.family<Todo?, int>((
  ref,
  id,
) {
  final db = ref.watch(databaseProvider);
  return (db.select(
    db.todos,
  )..where((row) => row.id.equals(id) & row.deletedAt.isNull()))
      .watchSingleOrNull();
});

final createTodoProvider =
    Provider<
      Future<int> Function({
        required int calendarId,
        required String summary,
        required int priority,
        required String status,
        DateTime? dueDate,
        bool? dueHasTime,
        DateTime? startDate,
        String? description,
        String? rrule,
        RecurrenceSpec? recurrenceSpec,
        int? parentId,
        int? effortMinutes,
        String? spaceId,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({
        required calendarId,
        required summary,
        required priority,
        required status,
        dueDate,
        dueHasTime,
        startDate,
        description,
        rrule,
        recurrenceSpec,
        parentId,
        effortMinutes,
        spaceId,
      }) {
        return RecordScope.run(
          db,
          (tx) => TodoWriter.create(
            db,
            tx,
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: summary,
              priority: Value(priority),
              status: Value(status),
              // §23: a date-only deadline is stored at midnight so nothing can
              // read a clock into it; the kind travels beside it.
              dueDate: dueDate != null
                  ? Value(dueValueFor(dueDate, withTime: dueHasTime ?? false))
                  : const Value.absent(),
              dueHasTime: dueHasTime != null
                  ? Value(dueHasTime)
                  : const Value.absent(),
              startDate: startDate != null
                  ? Value(startDate)
                  : const Value.absent(),
              description: description != null
                  ? Value(description)
                  : const Value.absent(),
              rrule: rrule != null ? Value(rrule) : const Value.absent(),
              parentId: parentId != null
                  ? Value(parentId)
                  : const Value.absent(),
              effortMinutes: effortMinutes != null
                  ? Value(normalizeEffortMinutes(effortMinutes))
                  : const Value.absent(),
              spaceId: spaceId != null
                  ? Value(spaceId)
                  : const Value.absent(),
            ),
            recurrenceSpec: recurrenceSpec,
          ),
        );
      };
    });

final updateTodoProvider =
    Provider<
      Future<void> Function(
        int id,
        TodosCompanion data, {
        RecurrenceSpec? recurrenceSpec,
        bool replaceRecurrence,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return (
        int id,
        TodosCompanion data, {
        RecurrenceSpec? recurrenceSpec,
        bool replaceRecurrence = false,
      }) => RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          id,
          data,
          recurrenceSpec: recurrenceSpec,
          replaceRecurrence: replaceRecurrence,
        ),
      );
    });

final toggleTodoProvider =
    Provider<
      Future<void> Function({
        required int id,
        required bool isCompleted,
        String? occurrenceId,
        bool undo,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({
        required int id,
        required bool isCompleted,
        occurrenceId,
        bool undo = false,
      }) async {
        // The parent-completion preference is read at call time so tests and
        // a settings change take effect without rebuilding providers.
        final autoCompleteParent = isCompleted && !undo && occurrenceId == null
            ? ref.read(autoCompleteParentProvider)
            : false;
        await RecordScope.run(db, (tx) async {
          // Read before the write: reopening needs the child's completion
          // instant, which setCompletion clears.
          final child = await (db.select(
            db.todos,
          )..where((t) => t.id.equals(id))).getSingleOrNull();
          await TodoWriter.setCompletion(
            db,
            tx,
            id,
            isCompleted: isCompleted,
            occurrenceId: occurrenceId,
            restoreReleasedAllocations: undo,
            autoCompleteParent: autoCompleteParent,
          );
          if (!isCompleted && child?.parentId != null) {
            await TodoWriter.reopenAutoCompletedParent(
              db,
              tx,
              child!.parentId!,
              reopenedChildId: child.id,
              childCompletedAt: child.completedAt,
            );
          }
        });
      };
    });

final ensureTodoSyncIdentityProvider = Provider<Future<Todo> Function(int)>((
  ref,
) {
  final db = ref.read(databaseProvider);
  return (int todoId) => RecordScope.run(db, (tx) async {
    await SyncOutbox.enqueueUpsert(db, RecordType.todo, todoId);
    tx.applied(RecordType.todo, todoId);
    return (db.select(
      db.todos,
    )..where((row) => row.id.equals(todoId))).getSingle();
  });
});

/// Skips one occurrence of a repeating to-do (or restores it). The series row
/// itself is untouched.
final skipTodoInstanceProvider =
    Provider<
      Future<void> Function({
        required int todoId,
        required String occurrenceId,
        required bool skipped,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({
        required int todoId,
        required String occurrenceId,
        required bool skipped,
      }) => RecordScope.run(
        db,
        (tx) => TaskInstanceWriter.setSkipped(
          db,
          tx,
          todoId: todoId,
          occurrenceId: occurrenceId,
          skipped: skipped,
        ),
      );
    });

final deleteTodoProvider = Provider<Future<void> Function(int)>((ref) {
  final db = ref.read(databaseProvider);
  return (int id) =>
      RecordScope.run(db, (tx) => TodoWriter.softDelete(db, tx, id));
});

final restoreTodoProvider = Provider<Future<void> Function(int)>((ref) {
  final db = ref.read(databaseProvider);
  return (int id) =>
      RecordScope.run(db, (tx) => TodoWriter.restore(db, tx, id));
});

final permanentDeleteTodoProvider = Provider<Future<void> Function(int)>((ref) {
  final db = ref.read(databaseProvider);
  return (int id) =>
      RecordScope.run(db, (tx) => TodoWriter.permanentDelete(db, tx, id));
});

final emptyTrashProvider = Provider<Future<void> Function()>((ref) {
  final db = ref.read(databaseProvider);
  return () => RecordScope.run(db, (tx) => TodoWriter.emptyTrash(db, tx));
});

/// Subtasks for a given parent todo.
final subtasksProvider = StreamProvider.autoDispose.family<List<Todo>, int>((
  ref,
  parentId,
) {
  final db = ref.watch(databaseProvider);
  return db.todosDao.watchSubtasks(parentId);
});

/// Carries the unfinished subtasks of a to-do over to a new parent dated
/// [targetDate] (R10 benchmark C-08 / P2-2). Completed subtasks stay put.
final carryOverSubtasksProvider =
    Provider<
      Future<SubtaskCarryoverResult> Function({
        required int parentId,
        required DateTime targetDate,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({required parentId, required targetDate}) => RecordScope.run(
        db,
        (tx) => SubtaskCarryoverWriter.carryOver(
          db,
          tx,
          parentId: parentId,
          targetDate: targetDate,
        ),
      );
    });

// ── Scoped series edits (R9.1 §13.5) ─────────────────────────────────────

/// Edits only one occurrence: skip the series' instance, then carry the edit
/// on a standalone Todo for that date. Returns the new Todo's id.
final splitTodoOccurrenceProvider =
    Provider<
      Future<int> Function({
        required int todoId,
        required String occurrenceId,
        required TodosCompanion edits,
        bool copyTags,
        bool copyReminders,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({
        required int todoId,
        required String occurrenceId,
        required TodosCompanion edits,
        bool copyTags = true,
        bool copyReminders = true,
      }) => RecordScope.run(
        db,
        (tx) => TodoSeriesWriter.splitThisOccurrence(
          db,
          tx,
          todoId: todoId,
          occurrenceId: occurrenceId,
          edits: edits,
          copyTags: copyTags,
          copyReminders: copyReminders,
        ),
      );
    });

/// Edits one occurrence and everything after it: the series is cut before it
/// and continues as a new series with [remainder]. Returns the new id.
final splitTodoSeriesProvider =
    Provider<
      Future<int> Function({
        required int todoId,
        required String occurrenceId,
        required TodosCompanion edits,
        required RecurrenceSpec remainder,
        bool copyTags,
        bool copyReminders,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({
        required int todoId,
        required String occurrenceId,
        required TodosCompanion edits,
        required RecurrenceSpec remainder,
        bool copyTags = true,
        bool copyReminders = true,
      }) => RecordScope.run(
        db,
        (tx) => TodoSeriesWriter.splitThisAndFollowing(
          db,
          tx,
          todoId: todoId,
          occurrenceId: occurrenceId,
          edits: edits,
          remainder: remainder,
          copyTags: copyTags,
          copyReminders: copyReminders,
        ),
      );
    });

/// Ends the series at its last completed occurrence (or before today) while
/// keeping every record.
final endTodoSeriesProvider =
    Provider<Future<SeriesEndOutcome> Function({required int todoId})>((ref) {
      final db = ref.read(databaseProvider);
      return ({required int todoId}) => RecordScope.run(
        db,
        (tx) => TodoSeriesWriter.endSeries(db, tx, todoId: todoId),
      );
    });

/// Deletes this occurrence and every later one (UNTIL cut; the first
/// occurrence trashes the whole series).
final deleteTodoThisAndFollowingProvider =
    Provider<
      Future<void> Function({required int todoId, required String occurrenceId})
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({required int todoId, required String occurrenceId}) =>
          RecordScope.run(
            db,
            (tx) => TodoSeriesWriter.deleteThisAndFollowing(
              db,
              tx,
              todoId: todoId,
              occurrenceId: occurrenceId,
            ),
          );
    });

/// Extends a bounded series by [additional] occurrences (§13.5.3).
final extendTodoSeriesProvider =
    Provider<
      Future<bool> Function({required int todoId, required int additional})
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({required int todoId, required int additional}) =>
          RecordScope.run(
            db,
            (tx) => TodoSeriesWriter.extendSeries(
              db,
              tx,
              todoId: todoId,
              additional: additional,
            ),
          );
    });

/// Moves the selected unfinished overdues to today and pins them at the top of
/// today's deadline list (lower `sortOrder` sorts first). Every write goes
/// through [TodoWriter.updateTodo] inside one [RecordScope] transaction so the
/// outbox and reminders follow the normal single write entry.
final rolloverTodosProvider =
    Provider<
      Future<int> Function({required List<Todo> todos, required DateTime today})
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({required todos, required today}) =>
          RecordScope.run(db, (tx) async {
            final all = await db.select(db.todos).get();
            var nextSort = 0;
            for (final row in all) {
              if (row.sortOrder < nextSort) nextSort = row.sortOrder;
            }
            var moved = 0;
            for (final candidate in todos) {
              final fresh = await (db.select(
                db.todos,
              )..where((row) => row.id.equals(candidate.id))).getSingleOrNull();
              if (fresh == null || !TodoRollover.isCandidate(fresh, today)) {
                continue;
              }
              nextSort -= 1;
              await TodoWriter.updateTodo(
                db,
                tx,
                fresh.id,
                TodoRollover.companion(fresh, today, sortOrder: nextSort),
              );
              moved += 1;
            }
            return moved;
          });
    });
