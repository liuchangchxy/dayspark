import 'dart:convert';

import 'package:charset/charset.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/services/tabular_import/tabular_import_model.dart';
import 'package:dayspark/domain/services/tabular_import/tabular_import_parser.dart';
import 'package:dayspark/domain/services/tabular_import/tabular_import_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:excel_plus/excel_plus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TabularImportParser · CSV', () {
    test('parses Chinese headers and every supported field', () {
      const csv = '标题,日期,时间,提醒,描述,优先级,是否完成,工作量,标签,子任务\r\n'
          '写周报,2026-12-30,14:30,15m,整理本周进展,高,否,30,工作;周报,"- [ ] 收集数据\r\n- [x] 写总结"\r\n'
          '买牛奶,2026.12.31,,,家用,低,是,10,购物,';
      final parsed = TabularImportParser.parseBytes(
        utf8.encode(csv),
        fileName: 'todos.csv',
      );
      expect(parsed.format, 'csv');
      expect(parsed.failures, isEmpty);
      expect(parsed.rows, hasLength(2));

      final first = parsed.rows[0];
      expect(first.row, 2);
      expect(first.summary, '写周报');
      expect(first.dueDate, DateTime(2026, 12, 30, 14, 30));
      expect(first.dueHasTime, isTrue);
      expect(first.description, '整理本周进展');
      expect(first.priority, 3);
      expect(first.status, TabularImportRowStatus.open);
      expect(first.effortMinutes, 30);
      expect(first.tags, ['工作', '周报']);
      expect(first.subtasks, hasLength(2));
      expect(first.subtasks[0].summary, '收集数据');
      expect(first.subtasks[0].completed, isFalse);
      expect(first.subtasks[1].summary, '写总结');
      expect(first.subtasks[1].completed, isTrue);
      expect(first.reminders, [DateTime(2026, 12, 30, 14, 15)]);

      final second = parsed.rows[1];
      expect(second.summary, '买牛奶');
      expect(second.dueDate, DateTime(2026, 12, 31));
      expect(second.dueHasTime, isFalse);
      expect(second.priority, 1);
      expect(second.status, TabularImportRowStatus.completed);
      expect(second.effortMinutes, 10);
      expect(second.tags, ['购物']);
      expect(second.subtasks, isEmpty);
    });

    test('parses English headers and completion flags', () {
      const csv = 'title,due,priority,completed,tags,reminder\n'
          'Ship release,2026-12-30,high,yes,"release, urgent",-15m\n'
          'Write docs,2026-12-31,medium,no,,';
      final parsed = TabularImportParser.parseBytes(utf8.encode(csv));
      expect(parsed.failures, isEmpty);
      expect(parsed.rows, hasLength(2));
      expect(parsed.rows[0].priority, 3);
      expect(parsed.rows[0].status, TabularImportRowStatus.completed);
      expect(parsed.rows[0].tags, ['release', 'urgent']);
      expect(parsed.rows[0].reminders, [DateTime(2026, 12, 29, 23, 45)]);
      expect(parsed.rows[1].status, TabularImportRowStatus.open);
    });

    test('decodes UTF-8 BOM and GBK encodings', () {
      const csv = '标题,日期\n读取GBK,2026-12-30\n';
      final bom = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(csv)];
      final fromBom = TabularImportParser.parseBytes(bom);
      expect(fromBom.rows.single.summary, '读取GBK');
      expect(fromBom.rows.single.dueDate, DateTime(2026, 12, 30));

      final gbkBytes = gbk.encode(csv);
      final fromGbk = TabularImportParser.parseBytes(gbkBytes);
      expect(fromGbk.rows.single.summary, '读取GBK');
      expect(fromGbk.sourceHash, fromBom.sourceHash);
    });

    test('reports row failures with 1-based row numbers and reasons', () {
      const csv = '标题,日期,时间,优先级,是否完成,工作量,提醒\n'
          ',2026-12-30,,,,,\n'
          '坏日期,not-a-date,,,,,\n'
          '坏时间,2026-12-30,25:00,,,,\n'
          '没日期的时间,,10:00,,,,\n'
          '时间冲突,2026-12-30 14:00,15:00,,,,\n'
          '坏优先级,2026-12-30,,9,,,\n'
          '坏状态,2026-12-30,,,maybe,,\n'
          '坏工作量,2026-12-30,,,,abc,\n'
          '坏提醒,2026-12-30,,,,,soon\n'
          '没日期的提醒,,,,,,10:00\n';
      final parsed = TabularImportParser.parseBytes(utf8.encode(csv));
      expect(parsed.rows, isEmpty);
      expect(parsed.failures, hasLength(10));
      expect(parsed.failures.map((f) => f.reason).toList(), [
        TabularImportFailureReason.emptyTitle,
        TabularImportFailureReason.badDate,
        TabularImportFailureReason.badTime,
        TabularImportFailureReason.timeWithoutDate,
        TabularImportFailureReason.timeConflict,
        TabularImportFailureReason.badPriority,
        TabularImportFailureReason.badStatus,
        TabularImportFailureReason.badEffort,
        TabularImportFailureReason.badReminder,
        TabularImportFailureReason.reminderWithoutDate,
      ]);
      expect(parsed.failures.first.row, 2);
      expect(parsed.failures.last.row, 11);
    });

    test('rejects a file without a title column', () {
      expect(
        () => TabularImportParser.parseBytes(utf8.encode('foo,bar\n1,2\n')),
        throwsA(isA<TabularImportFormatException>()),
      );
    });

    test('identical rows get distinct occurrences and stable identities', () {
      const csv = '标题,日期\n重复任务,2026-12-30\n重复任务,2026-12-30\n';
      final parsed = TabularImportParser.parseBytes(utf8.encode(csv));
      expect(parsed.rows, hasLength(2));
      expect(parsed.rows[0].occurrence, 0);
      expect(parsed.rows[1].occurrence, 1);
      expect(
        parsed.rows[0].importUidFor(1),
        isNot(parsed.rows[1].importUidFor(1)),
      );
      expect(
        parsed.rows[0].importUidFor(1),
        parsed.rows[0].importUidFor(1),
      );
    });
  });

  group('TabularImportParser · xlsx', () {
    List<int> buildWorkbook(List<List<CellValue?>> rows) {
      final excel = Excel.createExcel();
      final sheetName = excel.getDefaultSheet() ?? excel.sheetOrder.first;
      final sheet = excel[sheetName];
      for (var r = 0; r < rows.length; r++) {
        for (var c = 0; c < rows[r].length; c++) {
          final value = rows[r][c];
          if (value != null) {
            sheet.updateCell(
              CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r),
              value,
            );
          }
        }
      }
      final bytes = excel.encode();
      expect(bytes, isNotNull);
      return bytes!;
    }

    test('parses typed date, time, number and boolean cells', () {
      final bytes = buildWorkbook([
        [
          TextCellValue('标题'),
          TextCellValue('日期'),
          TextCellValue('时间'),
          TextCellValue('优先级'),
          TextCellValue('是否完成'),
          TextCellValue('工作量'),
        ],
        [
          TextCellValue('Excel 任务'),
          DateCellValue(year: 2026, month: 12, day: 30),
          const TimeCellValue(hour: 9, minute: 30),
          const IntCellValue(2),
          const BoolCellValue(false),
          const IntCellValue(45),
        ],
        [
          TextCellValue('全天任务'),
          DateCellValue(year: 2026, month: 12, day: 31),
          null,
          const IntCellValue(0),
          const BoolCellValue(true),
          const IntCellValue(0),
        ],
      ]);
      final parsed = TabularImportParser.parseBytes(
        bytes,
        fileName: 'todos.xlsx',
      );
      expect(parsed.format, 'xlsx');
      expect(parsed.failures, isEmpty);
      expect(parsed.rows, hasLength(2));
      expect(parsed.rows[0].summary, 'Excel 任务');
      expect(parsed.rows[0].dueDate, DateTime(2026, 12, 30, 9, 30));
      expect(parsed.rows[0].dueHasTime, isTrue);
      expect(parsed.rows[0].priority, 2);
      expect(parsed.rows[0].status, TabularImportRowStatus.open);
      expect(parsed.rows[0].effortMinutes, 45);
      expect(parsed.rows[1].dueDate, DateTime(2026, 12, 31));
      expect(parsed.rows[1].dueHasTime, isFalse);
      expect(parsed.rows[1].status, TabularImportRowStatus.completed);
      expect(parsed.rows[1].effortMinutes, isNull);
    });

    test('CSV and xlsx with the same values produce the same source hash', () {
      const csv = '标题,日期,时间,优先级,工作量,标签,子任务\n'
          '同一任务,2026-12-30,09:30,2,45,工作,"- [ ] 第一步\r\n- [x] 第二步"\n';
      final fromCsv = TabularImportParser.parseBytes(utf8.encode(csv));
      final bytes = buildWorkbook([
        [
          TextCellValue('标题'),
          TextCellValue('日期'),
          TextCellValue('时间'),
          TextCellValue('优先级'),
          TextCellValue('工作量'),
          TextCellValue('标签'),
          TextCellValue('子任务'),
        ],
        [
          TextCellValue('同一任务'),
          DateCellValue(year: 2026, month: 12, day: 30),
          const TimeCellValue(hour: 9, minute: 30),
          const IntCellValue(2),
          const IntCellValue(45),
          TextCellValue('工作'),
          TextCellValue('- [ ] 第一步\n- [x] 第二步'),
        ],
      ]);
      final fromXlsx = TabularImportParser.parseBytes(bytes);
      expect(fromXlsx.rows.single.canonicalJson, fromCsv.rows.single.canonicalJson);
      expect(fromXlsx.sourceHash, fromCsv.sourceHash);
    });
  });

  group('TabularImportService', () {
    late AppDatabase db;
    late TabularImportService service;
    late int calendarId;
    late int otherCalendarId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      service = TabularImportService(db);
      calendarId = await db
          .into(db.calendars)
          .insert(CalendarsCompanion.insert(name: '导入目标'));
      otherCalendarId = await db
          .into(db.calendars)
          .insert(CalendarsCompanion.insert(name: '另一个日历'));
    });

    tearDown(() => db.close());

    List<int> csvBytes([String? content]) => utf8.encode(
      content ??
          '标题,日期,时间,提醒,描述,优先级,状态,工作量,标签,子任务\r\n'
              '写周报,2026-12-30,14:30,15m,整理进展,高,未完成,30,工作;周报,"- [ ] 收集数据\r\n- [x] 写总结"\r\n'
              '买牛奶,2026.12.31,,,家用,低,已完成,10,购物,\r\n'
              '取消的事,2026-12-31,,,,,已取消,,\r\n'
              '坏行,not-a-date,,,,,,,,\r\n',
    );

    test('preview reports counts without writing anything', () async {
      final preview = await service.previewBytes(
        csvBytes(),
        calendarId: calendarId,
        fileName: 'plan.csv',
      );
      expect(preview.format, 'csv');
      expect(preview.totalRows, 3);
      expect(preview.pending, 3);
      expect(preview.duplicates, 0);
      expect(preview.alreadyImported, 0);
      expect(preview.failed, 1);
      expect(preview.completed, isFalse);
      expect(await db.select(db.todos).get(), isEmpty);
      expect(await db.select(db.importCheckpoints).get(), isEmpty);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test('import writes todos, subtasks, reminders, tags and outbox ops', () async {
      final result = await service.importBytes(
        csvBytes(),
        calendarId: calendarId,
        fileName: 'plan.csv',
      );
      expect(result.imported, 3);
      expect(result.subtasks, 2);
      expect(result.duplicates, 0);
      expect(result.failed, 1);
      expect(result.completed, isTrue);

      final todos = await db.select(db.todos).get();
      final parents = todos.where((t) => t.parentId == null).toList();
      final children = todos.where((t) => t.parentId != null).toList();
      expect(parents, hasLength(3));
      expect(children, hasLength(2));

      final weekly = parents.firstWhere((t) => t.summary == '写周报');
      expect(weekly.calendarId, calendarId);
      expect(weekly.dueDate, DateTime(2026, 12, 30, 14, 30));
      expect(weekly.dueHasTime, isTrue);
      expect(weekly.priority, 3);
      expect(weekly.status, 'NEEDS-ACTION');
      expect(weekly.description, '整理进展');
      expect(weekly.effortMinutes, 30);
      expect(weekly.icsUid, startsWith('dayspark-import-'));
      expect(weekly.syncId, isNotNull);

      final subtasks = children.where((t) => t.parentId == weekly.id).toList();
      expect(subtasks.map((t) => t.summary).toSet(), {'收集数据', '写总结'});
      final doneSubtask = subtasks.firstWhere((t) => t.summary == '写总结');
      expect(doneSubtask.status, 'COMPLETED');
      expect(doneSubtask.completedAt, isNotNull);
      expect(doneSubtask.syncId, isNotNull);

      final reminders = await db.select(db.reminders).get();
      expect(reminders, hasLength(1));
      expect(reminders.single.parentType, 'todo');
      expect(reminders.single.parentId, weekly.id);
      expect(reminders.single.triggerTime, DateTime(2026, 12, 30, 14, 15));
      expect(reminders.single.offsetSeconds, 900);
      expect(reminders.single.syncId, isNotNull);

      final tags = await db.select(db.tags).get();
      expect(tags.map((t) => t.name).toSet(), {'工作', '周报', '购物'});
      expect(tags.every((t) => t.syncId != null), isTrue);
      final links = await db.select(db.todoTags).get();
      expect(links, hasLength(3));
      expect(links.every((l) => l.syncId != null), isTrue);

      final milk = parents.firstWhere((t) => t.summary == '买牛奶');
      expect(milk.status, 'COMPLETED');
      expect(milk.completedAt, isNotNull);
      final cancelled = parents.firstWhere((t) => t.summary == '取消的事');
      expect(cancelled.status, 'CANCELLED');

      // Outbox: 3 parents + 2 subtasks + 1 reminder + 3 tags + 3 tag links.
      final outbox = await db.select(db.syncOutbox).get();
      expect(outbox, hasLength(12));
      expect(
        outbox.where((op) => op.type == 'todo').length,
        5,
      );
      expect(outbox.where((op) => op.type == 'reminder').length, 1);
      expect(outbox.where((op) => op.type == 'tag').length, 3);
      expect(outbox.where((op) => op.type == 'tag_association').length, 3);
    });

    test('checkpoint stores source hash, row range and outbox syncIds', () async {
      final bytes = csvBytes();
      final parsed = TabularImportParser.parseBytes(bytes, fileName: 'plan.csv');
      await service.importBytes(bytes, calendarId: calendarId, fileName: 'plan.csv');
      final checkpoints = await db.select(db.importCheckpoints).get();
      expect(checkpoints, hasLength(1));
      final checkpoint = checkpoints.single;
      expect(checkpoint.sourceHash, parsed.sourceHash);
      expect(checkpoint.format, 'csv');
      expect(checkpoint.sourceName, 'plan.csv');
      expect(checkpoint.calendarId, calendarId);
      expect(checkpoint.totalRows, 3);
      expect(checkpoint.rowStart, 0);
      expect(checkpoint.rowEnd, 3);
      expect(checkpoint.completed, isTrue);

      final entries = (jsonDecode(checkpoint.syncIdsJson) as List)
          .cast<Map<String, dynamic>>();
      expect(entries, hasLength(3));
      final todos = await db.select(db.todos).get();
      final parents = todos.where((t) => t.parentId == null).toList();
      for (final entry in entries) {
        final todoSyncId = entry['todoSyncId'] as String;
        expect(parents.any((t) => t.syncId == todoSyncId), isTrue);
        final reminderSyncIds =
            (entry['reminderSyncIds'] as List).cast<String>();
        if (entry['row'] == 2) {
          expect(reminderSyncIds, hasLength(1));
          final reminders = await db.select(db.reminders).get();
          expect(reminders.single.syncId, reminderSyncIds.single);
        }
      }
    });

    test('re-importing the same file is idempotent', () async {
      final first = await service.importBytes(csvBytes(), calendarId: calendarId);
      expect(first.imported, 3);
      final todoCount = (await db.select(db.todos).get()).length;
      final outboxBefore = await db.select(db.syncOutbox).get();

      final preview = await service.previewBytes(csvBytes(), calendarId: calendarId);
      expect(preview.totalRows, 3);
      expect(preview.alreadyImported, 3);
      expect(preview.pending, 0);
      expect(preview.duplicates, 0);
      expect(preview.completed, isTrue);

      final second = await service.importBytes(csvBytes(), calendarId: calendarId);
      expect(second.imported, 0);
      expect(second.subtasks, 0);
      expect(second.duplicates, 0);
      expect(second.alreadyImported, 3);
      expect(second.completed, isTrue);

      expect((await db.select(db.todos).get()).length, todoCount);
      final outboxAfter = await db.select(db.syncOutbox).get();
      expect(
        outboxAfter.map((op) => op.opId).toList(),
        outboxBefore.map((op) => op.opId).toList(),
      );
      expect(await db.select(db.importCheckpoints).get(), hasLength(1));
    });

    test('a modified file skips rows already on this device by content identity', () async {
      await service.importBytes(csvBytes(), calendarId: calendarId);
      // Same first row, new second row: the source hash changes, so the
      // checkpoint does not cover it; the existing row is still recognised.
      final modified = '标题,日期,时间,提醒,描述,优先级,状态,工作量,标签,子任务\r\n'
          '写周报,2026-12-30,14:30,15m,整理进展,高,未完成,30,工作;周报,"- [ ] 收集数据\r\n- [x] 写总结"\r\n'
          '新任务,2027-01-02,,,新加的一行,中,未完成,20,工作,\r\n';
      final preview = await service.previewBytes(
        utf8.encode(modified),
        calendarId: calendarId,
      );
      expect(preview.pending, 1);
      expect(preview.duplicates, 1);

      final result = await service.importBytes(
        utf8.encode(modified),
        calendarId: calendarId,
      );
      expect(result.imported, 1);
      expect(result.duplicates, 1);
      final parents = (await db.select(db.todos).get())
          .where((t) => t.parentId == null)
          .toList();
      expect(parents.map((t) => t.summary).toSet(), {
        '写周报',
        '买牛奶',
        '取消的事',
        '新任务',
      });
      // No duplicate tag rows either.
      expect((await db.select(db.tags).get()).length, 3);
    });

    test('an interrupted import resumes from the checkpoint without duplicates', () async {
      final bytes = csvBytes();
      final parsed = TabularImportParser.parseBytes(bytes);
      final firstRow = parsed.rows.first;
      // Simulate a run that committed only the first row before crashing.
      final firstTodoId = await db.into(db.todos).insert(
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: firstRow.summary,
          icsUid: Value(firstRow.importUidFor(calendarId)),
          syncId: const Value('sync-first'),
        ),
      );
      await db.into(db.importCheckpoints).insert(
        ImportCheckpointsCompanion.insert(
          sourceHash: parsed.sourceHash,
          format: parsed.format,
          calendarId: calendarId,
          totalRows: parsed.rows.length,
          rowEnd: const Value(1),
          syncIdsJson: Value(
            jsonEncode([
              {'row': firstRow.row, 'todoSyncId': 'sync-first'},
            ]),
          ),
        ),
      );

      final preview = await service.previewBytes(bytes, calendarId: calendarId);
      expect(preview.alreadyImported, 1);
      expect(preview.pending, 2);
      expect(preview.duplicates, 0);
      expect(preview.completed, isFalse);

      final result = await service.importBytes(bytes, calendarId: calendarId);
      expect(result.imported, 2);
      expect(result.alreadyImported, 1);
      expect(result.duplicates, 0);
      expect(result.completed, isTrue);

      final parents = (await db.select(db.todos).get())
          .where((t) => t.parentId == null)
          .toList();
      expect(parents, hasLength(3));
      expect(parents.where((t) => t.summary == '写周报').single.id, firstTodoId);

      final checkpoint = (await db.select(db.importCheckpoints).get()).single;
      expect(checkpoint.rowEnd, 3);
      expect(checkpoint.completed, isTrue);
      final entries = (jsonDecode(checkpoint.syncIdsJson) as List);
      expect(entries, hasLength(3));
      expect(
        (entries.first as Map)['todoSyncId'],
        'sync-first',
      );
    });

    test('the same source into another calendar is a separate import', () async {
      await service.importBytes(csvBytes(), calendarId: calendarId);
      final other = await service.importBytes(
        csvBytes(),
        calendarId: otherCalendarId,
      );
      expect(other.imported, 3);
      expect(other.alreadyImported, 0);
      final checkpoints = await db.select(db.importCheckpoints).get();
      expect(checkpoints, hasLength(2));
      final otherParents = (await db.select(db.todos).get())
          .where((t) => t.parentId == null && t.calendarId == otherCalendarId)
          .toList();
      expect(otherParents, hasLength(3));
    });
  });
}
