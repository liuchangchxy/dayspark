import 'package:drift/drift.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';

/// Result of carrying unfinished subtasks over to a new dated parent to-do.
///
/// [newParentId] is null when there was nothing to carry over: every subtask
/// was already completed/cancelled or the parent has no subtasks.
final class SubtaskCarryoverResult {
  const SubtaskCarryoverResult({
    required this.newParentId,
    required this.movedIds,
    required this.keptIds,
  });

  final int? newParentId;
  final List<int> movedIds;
  final List<int> keptIds;

  bool get didCarry => newParentId != null && movedIds.isNotEmpty;
}

/// Splits a half-finished parent to-do (R10 benchmark C-08 / P2-2).
///
/// Unfinished subtasks move under a new parent to-do dated [targetDate];
/// finished subtasks stay with the original parent. The original parent's
/// state is not changed: completing it is still a user decision, and the
/// optional auto-complete rule only runs when a subtask is completed.
final class SubtaskCarryoverWriter {
  const SubtaskCarryoverWriter._();

  static Future<SubtaskCarryoverResult> carryOver(
    AppDatabase db,
    RecordScope tx, {
    required int parentId,
    required DateTime targetDate,
  }) async {
    final parent = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(parentId))).getSingleOrNull();
    if (parent == null || parent.deletedAt != null) {
      throw StateError('Todo $parentId does not exist.');
    }
    if (parent.rrule != null ||
        parent.recurrenceRule != null ||
        parent.recurrenceLegacyState != null) {
      throw StateError('Recurring series cannot carry subtasks over.');
    }
    final children = await (db.select(db.todos)
          ..where(
            (t) => t.parentId.equals(parentId) & t.deletedAt.isNull(),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.priority),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();
    final unfinished = children
        .where(
          (t) => t.status != 'COMPLETED' && t.status != 'CANCELLED',
        )
        .toList();
    final keptIds = children
        .where((t) => !unfinished.contains(t))
        .map((t) => t.id)
        .toList();
    if (unfinished.isEmpty) {
      return SubtaskCarryoverResult(
        newParentId: null,
        movedIds: const <int>[],
        keptIds: keptIds,
      );
    }
    final day = DateTime(targetDate.year, targetDate.month, targetDate.day);
    final newParentId = await TodoWriter.create(
      db,
      tx,
      TodosCompanion.insert(
        calendarId: parent.calendarId,
        summary: parent.summary,
        priority: Value(parent.priority),
        status: const Value('NEEDS-ACTION'),
        dueDate: Value(day),
        dueHasTime: const Value(false),
        spaceId: parent.spaceId == null
            ? const Value.absent()
            : Value(parent.spaceId),
      ),
    );
    await _copyTags(db, fromTodoId: parent.id, toTodoId: newParentId);
    final movedIds = <int>[];
    for (var index = 0; index < unfinished.length; index++) {
      final child = unfinished[index];
      await TodoWriter.updateTodo(
        db,
        tx,
        child.id,
        TodosCompanion(
          parentId: Value(newParentId),
          dueDate: Value(day),
          dueHasTime: const Value(false),
          sortOrder: Value(index),
          updatedAt: Value(DateTime.now()),
        ),
      );
      movedIds.add(child.id);
    }
    return SubtaskCarryoverResult(
      newParentId: newParentId,
      movedIds: movedIds,
      keptIds: keptIds,
    );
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
}
