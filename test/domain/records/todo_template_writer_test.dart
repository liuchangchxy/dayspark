import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/todo_template.dart';
import 'package:dayspark/domain/records/writers/todo_template_writer.dart';
import 'package:dayspark/domain/utils/effort.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TodoTemplate codecs', () {
    test('tags are trimmed, deduplicated and sorted stably', () {
      final encoded = encodeTemplateTags([' 工作 ', '学习', '工作', '', '  ']);
      expect(encoded, '["学习","工作"]');
      expect(decodeTemplateTags(encoded), ['学习', '工作']);
      expect(encodeTemplateTags(const []), '[]');
      expect(decodeTemplateTags('[]'), isEmpty);
    });

    test('corrupt tag JSON yields an empty list instead of throwing', () {
      expect(decodeTemplateTags(null), isEmpty);
      expect(decodeTemplateTags(''), isEmpty);
      expect(decodeTemplateTags('not json'), isEmpty);
      expect(decodeTemplateTags('{"a":1}'), isEmpty);
      expect(decodeTemplateTags('[1, "ok", null, " ok "]'), ['ok']);
    });

    test('subtasks round trip and clean invalid values', () {
      final encoded = encodeTemplateSubtasks(const [
        TodoTemplateSubtask(title: ' 列提纲 ', priority: 2, effortMinutes: 30),
        TodoTemplateSubtask(title: '   ', priority: 3, effortMinutes: 10),
        TodoTemplateSubtask(title: '发邮件', priority: 9, effortMinutes: 0),
      ]);
      expect(encoded, contains('列提纲'));
      expect(encoded, contains('发邮件'));
      final decoded = decodeTemplateSubtasks(encoded);
      expect(decoded, hasLength(2));
      expect(decoded[0].title, '列提纲');
      expect(decoded[0].priority, 2);
      expect(decoded[0].effortMinutes, 30);
      expect(decoded[1].title, '发邮件');
      expect(decoded[1].priority, 3);
      expect(decoded[1].effortMinutes, isNull);
    });

    test('corrupt subtask JSON and malformed rows are skipped', () {
      expect(decodeTemplateSubtasks(null), isEmpty);
      expect(decodeTemplateSubtasks('broken'), isEmpty);
      expect(decodeTemplateSubtasks('{"title":"x"}'), isEmpty);
      expect(decodeTemplateSubtasks('[42, {"title":""}, {"title":"ok"}]'), [
        const TodoTemplateSubtask(title: 'ok'),
      ]);
      final sub = TodoTemplateSubtask.fromJson({
        'title': '  x ',
        'priority': -5,
        'effortMinutes': -10,
      });
      expect(sub.title, 'x');
      expect(sub.priority, 0);
      expect(sub.effortMinutes, isNull);
    });
  });

  group('TodoTemplateWriter', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() => db.close());

    test('create stores clean fields without touching the sync outbox', () async {
      final id = await TodoTemplateWriter.create(
        db,
        title: '  每周复盘  ',
        notes: '   ',
        priority: 9,
        effortMinutes: 0,
        calendarId: 42,
        tagNames: const ['工作', '学习', '工作'],
        subtasks: const [
          TodoTemplateSubtask(title: ' 列提纲 ', priority: 1, effortMinutes: 30),
          TodoTemplateSubtask(title: '   '),
        ],
      );

      final row = await db.todoTemplatesDao.findById(id);
      expect(row, isNotNull);
      expect(row!.title, '每周复盘');
      expect(row.notes, isNull);
      expect(row.priority, 3);
      expect(row.effortMinutes, isNull);
      expect(row.calendarId, 42);
      expect(decodeTemplateTags(row.tagsJson), ['学习', '工作']);
      final subtasks = decodeTemplateSubtasks(row.subtasksJson);
      expect(subtasks, hasLength(1));
      expect(subtasks.single.title, '列提纲');
      expect(subtasks.single.priority, 1);
      expect(subtasks.single.effortMinutes, 30);
      expect(row.deletedAt, isNull);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test('update rewrites fields, preserves createdAt and bumps updatedAt', () async {
      final id = await TodoTemplateWriter.create(
        db,
        title: '旧模板',
        notes: '旧备注',
        priority: 1,
        effortMinutes: 30,
        tagNames: const ['旧标签'],
        subtasks: const [TodoTemplateSubtask(title: '旧子任务')],
      );
      final created = await db.todoTemplatesDao.findById(id);
      // Drift stores DateTime at second precision; pin both stamps to a known
      // past instant so the bump is deterministic without sleeping.
      final old = DateTime(2020, 1, 1, 8, 30);
      await (db.update(db.todoTemplates)..where((row) => row.id.equals(id)))
          .write(
            TodoTemplatesCompanion(
              createdAt: Value(old),
              updatedAt: Value(old),
            ),
          );
      final before = (await db.todoTemplatesDao.findById(id))!;
      expect(created!.createdAt, isNotNull);

      await TodoTemplateWriter.update(
        db,
        id,
        title: '新模板',
        notes: '新备注',
        priority: 2,
        effortMinutes: 90,
        calendarId: 7,
        tagNames: const ['新标签', '另一个'],
        subtasks: const [
          TodoTemplateSubtask(title: '新子任务', priority: 2, effortMinutes: 45),
        ],
      );

      final updated = await db.todoTemplatesDao.findById(id);
      expect(updated!.title, '新模板');
      expect(updated.notes, '新备注');
      expect(updated.priority, 2);
      expect(updated.effortMinutes, 90);
      expect(updated.calendarId, 7);
      expect(decodeTemplateTags(updated.tagsJson), ['另一个', '新标签']);
      expect(decodeTemplateSubtasks(updated.subtasksJson).single.title, '新子任务');
      expect(updated.createdAt, before.createdAt);
      expect(updated.createdAt, old);
      expect(updated.updatedAt.isAfter(old), isTrue);
      expect(normalizeEffortMinutes(updated.effortMinutes), 90);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test('softDelete hides from active lists, restore brings it back', () async {
      final id = await TodoTemplateWriter.create(db, title: '待删除');
      final emitted = <List<TodoTemplate>>[];
      final sub = db.todoTemplatesDao.watchActive().listen(emitted.add);
      await pumpEventQueue();
      expect(emitted.last.map((t) => t.title), ['待删除']);

      await TodoTemplateWriter.softDelete(db, id);
      await pumpEventQueue();
      expect(await db.todoTemplatesDao.listActive(), isEmpty);
      expect(emitted.last, isEmpty);
      final deleted = await db.todoTemplatesDao.findById(id);
      expect(deleted!.deletedAt, isNotNull);
      expect((await db.todoTemplatesDao.listAll()).single.id, id);

      await TodoTemplateWriter.restore(db, id);
      await pumpEventQueue();
      expect((await db.todoTemplatesDao.listActive()).single.title, '待删除');
      expect((await db.todoTemplatesDao.findById(id))!.deletedAt, isNull);
      expect(emitted.last.single.id, id);
      await sub.cancel();
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test('validation: empty title and missing rows are rejected', () async {
      await expectLater(
        TodoTemplateWriter.create(db, title: '   '),
        throwsArgumentError,
      );
      await expectLater(
        TodoTemplateWriter.create(db, title: List.filled(201, 'x').join()),
        throwsArgumentError,
      );
      await expectLater(
        TodoTemplateWriter.update(db, 999, title: '标题'),
        throwsStateError,
      );
      await expectLater(
        TodoTemplateWriter.softDelete(db, 999),
        throwsStateError,
      );
      await expectLater(TodoTemplateWriter.restore(db, 999), throwsStateError);

      final id = await TodoTemplateWriter.create(db, title: 'ok');
      await expectLater(
        TodoTemplateWriter.update(db, id, title: '  '),
        throwsArgumentError,
      );
    });

    test('templates stay local-only and allow a dangling calendar id', () async {
      // No foreign key on calendarId: a template may point at a calendar that
      // is later deleted without blocking the calendar delete.
      final calendars = await db.select(db.calendars).get();
      final defaultId = calendars.first.id;
      final tempId = await db
          .into(db.calendars)
          .insert(CalendarsCompanion.insert(name: 'Temp'));
      final templateId = await TodoTemplateWriter.create(
        db,
        title: '关联日历',
        calendarId: tempId,
      );
      await (db.delete(db.calendars)..where((c) => c.id.equals(tempId))).go();
      final row = await db.todoTemplatesDao.findById(templateId);
      expect(row!.calendarId, tempId);
      expect(defaultId, isNot(tempId));
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });
  });
}
