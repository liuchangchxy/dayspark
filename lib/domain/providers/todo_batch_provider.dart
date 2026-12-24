import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/todo_batch_writer.dart';

/// Riverpod entry points for R12 #4 Todo multi-selection batch actions.
///
/// Each action opens its own [RecordScope.run] transaction so one batch is one
/// atomic write, one record-bus publication and one Undo group.

final batchCompleteTodosProvider =
    Provider<Future<TodoBatchResult> Function(List<int> ids)>((ref) {
      final db = ref.read(databaseProvider);
      return (List<int> ids) =>
          RecordScope.run(db, (tx) => TodoBatchWriter.complete(db, tx, ids));
    });

final batchDeleteTodosProvider =
    Provider<Future<TodoBatchResult> Function(List<int> ids)>((ref) {
      final db = ref.read(databaseProvider);
      return (List<int> ids) =>
          RecordScope.run(db, (tx) => TodoBatchWriter.delete(db, tx, ids));
    });

final batchSetDueTodosProvider =
    Provider<
      Future<TodoBatchResult> Function(
        List<int> ids, {
        required DateTime? dueDate,
        bool? dueHasTime,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return (
        List<int> ids, {
        required DateTime? dueDate,
        bool? dueHasTime,
      }) => RecordScope.run(
        db,
        (tx) => TodoBatchWriter.setDue(
          db,
          tx,
          ids,
          dueDate: dueDate,
          dueHasTime: dueHasTime,
        ),
      );
    });

final batchSetCalendarTodosProvider =
    Provider<
      Future<TodoBatchResult> Function(
        List<int> ids, {
        required int calendarId,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return (
        List<int> ids, {
        required int calendarId,
      }) => RecordScope.run(
        db,
        (tx) => TodoBatchWriter.setCalendar(db, tx, ids, calendarId: calendarId),
      );
    });

final undoTodoBatchProvider =
    Provider<Future<TodoBatchUndoResult> Function(TodoBatchUndo undo)>((ref) {
      final db = ref.read(databaseProvider);
      return (TodoBatchUndo undo) =>
          RecordScope.run(db, (tx) => TodoBatchWriter.undo(db, tx, undo));
    });
