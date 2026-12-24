import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/records/todo_template.dart';
import 'package:dayspark/domain/records/writers/todo_template_writer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final todoTemplatesProvider = StreamProvider<List<TodoTemplate>>((ref) {
  final db = ref.watch(databaseProvider);
  return db.todoTemplatesDao.watchActive();
});

final createTodoTemplateProvider =
    Provider<
      Future<int> Function({
        required String title,
        String? notes,
        int priority,
        int? effortMinutes,
        int? calendarId,
        List<String> tagNames,
        List<TodoTemplateSubtask> subtasks,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({
        required title,
        notes,
        priority = 0,
        effortMinutes,
        calendarId,
        tagNames = const [],
        subtasks = const [],
      }) => TodoTemplateWriter.create(
        db,
        title: title,
        notes: notes,
        priority: priority,
        effortMinutes: effortMinutes,
        calendarId: calendarId,
        tagNames: tagNames,
        subtasks: subtasks,
      );
    });

final updateTodoTemplateProvider =
    Provider<
      Future<void> Function(
        int id, {
        required String title,
        String? notes,
        int priority,
        int? effortMinutes,
        int? calendarId,
        List<String> tagNames,
        List<TodoTemplateSubtask> subtasks,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return (
        int id, {
        required title,
        notes,
        priority = 0,
        effortMinutes,
        calendarId,
        tagNames = const [],
        subtasks = const [],
      }) => TodoTemplateWriter.update(
        db,
        id,
        title: title,
        notes: notes,
        priority: priority,
        effortMinutes: effortMinutes,
        calendarId: calendarId,
        tagNames: tagNames,
        subtasks: subtasks,
      );
    });

final deleteTodoTemplateProvider = Provider<Future<void> Function(int)>((ref) {
  final db = ref.read(databaseProvider);
  return (int id) => TodoTemplateWriter.softDelete(db, id);
});

final restoreTodoTemplateProvider = Provider<Future<void> Function(int)>((ref) {
  final db = ref.read(databaseProvider);
  return (int id) => TodoTemplateWriter.restore(db, id);
});
