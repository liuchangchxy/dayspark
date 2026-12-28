import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/services/tabular_import/tabular_import_service.dart';
import 'package:dayspark/domain/services/tabular_import/tabular_export_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:excel_plus/excel_plus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late int calendarId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
  });

  tearDown(() => db.close());

  test('exports to-dos with subtasks, tags, reminders and round-trips', () async {
    final parentId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: '写周报',
            dueDate: Value(DateTime(2026, 12, 30, 14, 30)),
            dueHasTime: const Value(true),
            priority: const Value(3),
            status: const Value('NEEDS-ACTION'),
            description: const Value('整理进展'),
            effortMinutes: const Value(30),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: '买牛奶',
            dueDate: Value(DateTime(2026, 12, 31)),
            dueHasTime: const Value(false),
            priority: const Value(1),
            status: const Value('COMPLETED'),
            completedAt: Value(DateTime(2026, 12, 30, 10)),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: '收集数据',
            parentId: Value(parentId),
            status: const Value('NEEDS-ACTION'),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: '写总结',
            parentId: Value(parentId),
            status: const Value('COMPLETED'),
            completedAt: Value(DateTime(2026, 12, 30, 12)),
          ),
        );
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: '工作'));
    await db
        .into(db.todoTags)
        .insert(TodoTagsCompanion.insert(todoId: parentId, tagId: tagId));
    await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'todo',
            parentId: parentId,
            triggerTime: DateTime(2026, 12, 30, 14, 15),
          ),
        );

    final bytes = await TabularExportService(db).exportXlsx();
    final excel = Excel.decodeBytes(bytes);
    final sheet = excel.tables.values.first;
    final rows = sheet.rows;
    expect(rows.first.map((cell) => cell?.value.toString()).toList(), [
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
    ]);
    // Two parent rows: subtasks are folded into the parent cell.
    expect(rows, hasLength(3));

    final parsed = await TabularImportService(db).previewBytes(
      bytes,
      calendarId: calendarId,
      fileName: 'export.xlsx',
    );
    expect(parsed.totalRows, 2);
    expect(parsed.failed, 0);
    expect(parsed.pending, 2);

    // Import into a fresh calendar to prove the round trip is lossless.
    final targetCalendar = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Target'));
    final result = await TabularImportService(db).importBytes(
      bytes,
      calendarId: targetCalendar,
      fileName: 'export.xlsx',
    );
    expect(result.imported, 2);
    expect(result.subtasks, 2);
    final imported = (await db.select(db.todos).get())
        .where((t) => t.calendarId == targetCalendar && t.parentId == null)
        .toList();
    final weekly = imported.firstWhere((t) => t.summary == '写周报');
    expect(weekly.dueDate, DateTime(2026, 12, 30, 14, 30));
    expect(weekly.dueHasTime, isTrue);
    expect(weekly.priority, 3);
    expect(weekly.description, '整理进展');
    expect(weekly.effortMinutes, 30);
    final milk = imported.firstWhere((t) => t.summary == '买牛奶');
    expect(milk.status, 'COMPLETED');
    expect(milk.dueHasTime, isFalse);
    final children = (await db.select(db.todos).get())
        .where((t) => t.parentId == weekly.id)
        .toList();
    expect(children.map((t) => t.summary).toSet(), {'收集数据', '写总结'});
    final reminders = await db.select(db.reminders).get();
    expect(
      reminders.any(
        (r) => r.parentId == weekly.id && r.triggerTime == DateTime(2026, 12, 30, 14, 15),
      ),
      isTrue,
    );
    final importedTags = await db.select(db.tags).get();
    expect(importedTags.any((t) => t.name == '工作'), isTrue);
  });

  test('skips soft-deleted rows and exports an empty workbook cleanly', () async {
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Trashed',
            deletedAt: Value(DateTime(2026, 12, 30)),
          ),
        );
    final bytes = await TabularExportService(db).exportXlsx();
    final excel = Excel.decodeBytes(bytes);
    final rows = excel.tables.values.first.rows;
    expect(rows, hasLength(1));
    expect(rows.single.first?.value.toString(), '标题');
  });

  test('filters by calendar and encodes a prior-day reminder as a lead time', () async {
    final otherCalendar = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Other'));
    final id = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'With lead reminder',
            dueDate: Value(DateTime(2026, 12, 30, 9)),
            dueHasTime: const Value(true),
          ),
        );
    await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'todo',
            parentId: id,
            triggerTime: DateTime(2026, 12, 29, 9),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: otherCalendar,
            summary: 'Other calendar row',
          ),
        );

    final bytes = await TabularExportService(
      db,
    ).exportXlsx(calendarId: calendarId);
    final excel = Excel.decodeBytes(bytes);
    final rows = excel.tables.values.first.rows;
    expect(rows, hasLength(2));
    expect(rows[1][0]?.value.toString(), 'With lead reminder');
    expect(rows[1][3]?.value.toString(), '提前 1440 分钟');
    final parsed = TabularImportService(db).previewBytes(
      bytes,
      calendarId: otherCalendar,
    );
    expect((await parsed).totalRows, 1);
  });
}
