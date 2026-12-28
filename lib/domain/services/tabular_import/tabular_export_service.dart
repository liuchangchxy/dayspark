import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:excel_plus/excel_plus.dart';

/// Column headers of the exported to-do workbook. They are the same Chinese
/// names the tabular importer recognises, so an exported file imports back
/// without a mapping step.
const List<String> kTodoXlsxHeaders = [
  '标题',
  '日期',
  '时间',
  '提醒',
  '描述',
  '优先级',
  '状态',
  '工作量',
  '标签',
  '子任务',
];

/// Exports to-dos as an `.xlsx` workbook (P3-5).
///
/// Subtasks are folded into the parent's 子任务 cell as `- [ ]` / `- [x]`
/// lines, tags are joined with `;`, and reminders are written as `HH:mm` on
/// the due day or as `提前 N 分钟` when they fire on an earlier day. The
/// output round-trips through [TabularImportParser] and the import service.
class TabularExportService {
  TabularExportService(this._db);

  final AppDatabase _db;

  Future<List<int>> exportXlsx({int? calendarId}) async {
    final todoQuery = _db.select(_db.todos)
      ..where((t) => t.deletedAt.isNull())
      ..orderBy([
        (t) => OrderingTerm.asc(t.calendarId),
        (t) => OrderingTerm.asc(t.dueDate),
        (t) => OrderingTerm.asc(t.sortOrder),
        (t) => OrderingTerm.asc(t.id),
      ]);
    if (calendarId != null) {
      todoQuery.where((t) => t.calendarId.equals(calendarId));
    }
    final todos = await todoQuery.get();

    final tagRows = await _db.select(_db.todoTags).get();
    final tags = await _db.select(_db.tags).get();
    final tagNameById = {for (final tag in tags) tag.id: tag.name};
    final tagNamesByTodo = <int, List<String>>{};
    for (final link in tagRows) {
      final name = tagNameById[link.tagId];
      if (name == null) continue;
      tagNamesByTodo.putIfAbsent(link.todoId, () => <String>[]).add(name);
    }
    for (final names in tagNamesByTodo.values) {
      names.sort();
    }

    final reminders = await (_db.select(
      _db.reminders,
    )..where((r) => r.parentType.equals('todo')))
        .get();
    final reminderTimesByTodo = <int, List<DateTime>>{};
    for (final reminder in reminders) {
      reminderTimesByTodo
          .putIfAbsent(reminder.parentId, () => <DateTime>[])
          .add(reminder.triggerTime);
    }
    for (final times in reminderTimesByTodo.values) {
      times.sort();
    }

    final childrenByParent = <int, List<Todo>>{};
    for (final todo in todos) {
      final parentId = todo.parentId;
      if (parentId == null) continue;
      childrenByParent.putIfAbsent(parentId, () => <Todo>[]).add(todo);
    }

    final excel = Excel.createExcel();
    final sheetName = excel.getDefaultSheet() ?? excel.sheetOrder.first;
    if (sheetName != '待办清单') {
      excel.rename(sheetName, '待办清单');
      excel.setDefaultSheet('待办清单');
    }
    final sheet = excel['待办清单'];

    void write(int row, int column, CellValue? value) {
      if (value == null) return;
      sheet.updateCell(
        CellIndex.indexByColumnRow(columnIndex: column, rowIndex: row),
        value,
      );
    }

    for (var c = 0; c < kTodoXlsxHeaders.length; c++) {
      write(0, c, TextCellValue(kTodoXlsxHeaders[c]));
    }

    var rowIndex = 1;
    for (final todo in todos) {
      if (todo.parentId != null) continue;
      final due = todo.dueDate;
      final hasClock = due != null && dueHasClock(due, explicit: todo.dueHasTime);
      write(rowIndex, 0, TextCellValue(todo.summary));
      if (due != null) {
        write(
          rowIndex,
          1,
          DateCellValue(year: due.year, month: due.month, day: due.day),
        );
      }
      if (due != null && hasClock) {
        write(
          rowIndex,
          2,
          TextCellValue(
            '${due.hour.toString().padLeft(2, '0')}:'
            '${due.minute.toString().padLeft(2, '0')}',
          ),
        );
      }
      final reminders = reminderTimesByTodo[todo.id];
      if (reminders != null && reminders.isNotEmpty) {
        final encoded = <String>[
          for (final trigger in reminders) _encodeReminder(trigger, due),
        ];
        write(rowIndex, 3, TextCellValue(encoded.join(';')));
      }
      if (todo.description != null && todo.description!.isNotEmpty) {
        write(rowIndex, 4, TextCellValue(todo.description!));
      }
      write(rowIndex, 5, IntCellValue(todo.priority));
      write(rowIndex, 6, TextCellValue(_statusLabel(todo.status)));
      if (todo.effortMinutes != null) {
        write(rowIndex, 7, IntCellValue(todo.effortMinutes!));
      }
      final tagNames = tagNamesByTodo[todo.id];
      if (tagNames != null && tagNames.isNotEmpty) {
        write(rowIndex, 8, TextCellValue(tagNames.join(';')));
      }
      final children = childrenByParent[todo.id];
      if (children != null && children.isNotEmpty) {
        final lines = <String>[
          for (final child in children)
            '- [${child.status == 'COMPLETED' ? 'x' : ' '}] ${child.summary}',
        ];
        write(rowIndex, 9, TextCellValue(lines.join('\n')));
      }
      rowIndex++;
    }

    final bytes = excel.encode();
    if (bytes == null) {
      throw StateError('xlsx encode returned no bytes');
    }
    return bytes;
  }

  static String _statusLabel(String status) => switch (status) {
    'COMPLETED' => '已完成',
    'CANCELLED' => '已取消',
    _ => '未完成',
  };

  /// `HH:mm` when the trigger falls on the due day; otherwise the lead time
  /// before the due date, which the importer turns back into the same instant.
  static String _encodeReminder(DateTime trigger, DateTime? due) {
    final hh = trigger.hour.toString().padLeft(2, '0');
    final mm = trigger.minute.toString().padLeft(2, '0');
    if (due == null) return '$hh:$mm';
    final sameDay =
        trigger.year == due.year &&
        trigger.month == due.month &&
        trigger.day == due.day;
    if (sameDay) return '$hh:$mm';
    final lead = due.difference(trigger);
    if (lead.inMinutes > 0) return '提前 ${lead.inMinutes} 分钟';
    return '$hh:$mm';
  }
}
