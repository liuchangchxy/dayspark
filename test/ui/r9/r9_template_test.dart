import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/domain/records/todo_template.dart';
import 'package:dayspark/domain/records/writers/todo_template_writer.dart';
import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/pages/composer.dart';
import 'package:dayspark/ui/r9/pages/settings/template_settings.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

ProviderContainer containerOf(WidgetTester tester, Finder finder) =>
    ProviderScope.containerOf(tester.element(finder));

Finder inDialog(Finder matching) =>
    find.descendant(of: find.byType(Dialog), matching: matching);

/// Taps a target that may sit below the fold of its scroll view.
Future<void> tapTarget(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Lets a toast expire so it cannot cover controls tapped later.
Future<void> clearToast(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

/// Scrolls a dialog control into view before tapping it; the editor sheet is
/// taller than its 720px window once tags and subtasks are filled in.
Future<void> tapInDialog(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pump();
}

Future<void> enterInDialog(
  WidgetTester tester,
  Finder finder,
  String text,
) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.enterText(finder, text);
  await tester.pump();
}

void main() {
  r9TestWidgets(
    'composer saves a draft as a new template and updates the bound one',
    (tester) async {
      final db = await pumpR9App(
        tester,
        desktop: true,
        initialQuery: const {'composer': 'todo'},
      );
      await db.into(db.tags).insert(TagsCompanion.insert(name: '工作'));
      await tester.pumpAndSettle();
      final calendarId = (await db.select(
        db.calendars,
      ).get()).firstWhere((row) => row.isDefault).id;
      final tagId = (await db.select(db.tags).get()).single.id;
      final container = containerOf(tester, find.byType(R9ComposerSurface));
      final notifier = container.read(r9ComposerProvider.notifier);

      await tester.enterText(find.byType(TextField).first, '每周复盘');
      await tester.pump();
      await tapTarget(tester, find.text('更多选项 ›'));

      await tester.enterText(find.byType(TextField).last, '总结本周进展');
      await tester.pump();
      notifier.update(
        (d) => d.copyWith(
          tags: [tagId],
          calendarId: calendarId,
          manualCalendar: true,
        ),
      );
      await tester.pump();
      await tapTarget(tester, find.text('高'));

      // Effort 60 minutes through the shared picker.
      await tapTarget(tester, find.text('未估算'));
      await tester.tap(find.byKey(const ValueKey('effort:preset:60')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('effort:apply')));
      await tester.pumpAndSettle();
      expect(container.read(r9ComposerProvider)!.effortMinutes, 60);

      // One subtask with priority low and 45 minutes.
      await tapTarget(tester, find.text('添加子任务'));
      await tester.tap(inDialog(find.text('添加子任务')));
      await tester.pumpAndSettle();
      await tester.enterText(inDialog(find.byType(TextField)).last, '整理要点');
      await tester.pump();
      await tester.tap(inDialog(find.text('无')));
      await tester.pump();
      await tester.tap(inDialog(find.text('未估算')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('effort:preset:45')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('effort:apply')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      final draft = container.read(r9ComposerProvider)!;
      expect(draft.subtasks, hasLength(1));
      expect(draft.subtasks.single.title, '整理要点');
      expect(draft.subtasks.single.priority, 1);
      expect(draft.subtasks.single.effortMinutes, 45);

      // Save as a new template; a blank name is rejected first.
      await tapTarget(tester, find.text('存为模板'));
      final nameField = inDialog(find.byType(TextField));
      expect(tester.widget<TextField>(nameField).controller!.text, '每周复盘');
      await tester.enterText(nameField, '   ');
      await tester.pump();
      await tester.tap(inDialog(find.text('保存')));
      await tester.pump();
      expect(find.text('请填写模板名称'), findsOneWidget);
      await tester.enterText(nameField, '每周复盘');
      await tester.pump();
      await tester.tap(inDialog(find.text('保存')));
      await tester.pumpAndSettle();

      final saved = (await db.select(db.todoTemplates).get()).single;
      expect(saved.title, '每周复盘');
      expect(saved.notes, '总结本周进展');
      expect(saved.priority, 3);
      expect(saved.effortMinutes, 60);
      expect(saved.calendarId, calendarId);
      expect(decodeTemplateTags(saved.tagsJson), ['工作']);
      final savedSubtasks = decodeTemplateSubtasks(saved.subtasksJson);
      expect(savedSubtasks, hasLength(1));
      expect(savedSubtasks.single.title, '整理要点');
      expect(savedSubtasks.single.priority, 1);
      expect(savedSubtasks.single.effortMinutes, 45);
      expect(saved.deletedAt, isNull);
      final bound = container.read(r9ComposerProvider)!;
      expect(bound.appliedTemplateId, saved.id);
      expect(bound.appliedTemplateTitle, '每周复盘');
      expect(find.text('已保存模板「每周复盘」'), findsOneWidget);
      await clearToast(tester);

      // Edit the draft, then choose "update" so the same template row is
      // rewritten instead of creating a second one.
      await tester.enterText(find.byType(TextField).first, '每周复盘 v2');
      await tester.pump();
      await tester.enterText(find.byType(TextField).last, '新的备注');
      await tester.pump();
      await tapTarget(tester, find.text('存为模板'));
      expect(inDialog(find.text('另存为新模板')), findsOneWidget);
      expect(inDialog(find.text('更新「每周复盘」')), findsOneWidget);
      expect(
        tester.widget<TextField>(inDialog(find.byType(TextField))).controller!.text,
        '每周复盘 v2',
      );
      await tester.tap(inDialog(find.text('更新「每周复盘」')));
      await tester.pumpAndSettle();

      final updated = await (db.select(
        db.todoTemplates,
      )..where((row) => row.id.equals(saved.id))).getSingle();
      expect(updated.title, '每周复盘 v2');
      expect(updated.notes, '新的备注');
      expect(updated.priority, 3);
      expect(updated.effortMinutes, 60);
      expect(updated.calendarId, calendarId);
      expect(decodeTemplateTags(updated.tagsJson), ['工作']);
      expect(decodeTemplateSubtasks(updated.subtasksJson).single.title, '整理要点');
      expect(updated.createdAt, saved.createdAt);
      expect(updated.deletedAt, isNull);
      expect(await db.select(db.todoTemplates).get(), hasLength(1));
      final rebound = container.read(r9ComposerProvider)!;
      expect(rebound.appliedTemplateId, saved.id);
      expect(rebound.appliedTemplateTitle, '每周复盘 v2');
      expect(find.text('已更新模板「每周复盘 v2」'), findsOneWidget);
    },
  );

  r9TestWidgets(
    'composer applies a template, keeps unrelated draft fields, and creates subtasks on submit',
    (tester) async {
      final db = await pumpR9App(
        tester,
        desktop: true,
        initialQuery: const {'composer': 'todo'},
        overrides: [
          reminderNowProvider.overrideWithValue(
            () => DateTime(2026, 12, 20, 16),
          ),
        ],
      );
      final secondId = await db.into(db.calendars).insert(
        CalendarsCompanion.insert(
          name: '工作区',
          color: const Value('#123456'),
        ),
      );
      final tagId = await db
          .into(db.tags)
          .insert(TagsCompanion.insert(name: '工作'));
      final templateId = await TodoTemplateWriter.create(
        db,
        title: '周报模板',
        notes: '模板备注',
        priority: 2,
        effortMinutes: 90,
        calendarId: secondId,
        tagNames: const ['工作', '不存在'],
        subtasks: const [
          TodoTemplateSubtask(title: '收集数据', priority: 1, effortMinutes: 30),
          TodoTemplateSubtask(title: '写结论', priority: 3),
        ],
      );
      await tester.pumpAndSettle();

      final container = containerOf(tester, find.byType(R9ComposerSurface));
      final notifier = container.read(r9ComposerProvider.notifier);
      final due = DateTime(2026, 12, 20, 18);
      final planDate = DateTime(2026, 12, 19);
      final planStart = DateTime(2026, 12, 19, 9);
      final planEnd = DateTime(2026, 12, 19, 10);
      final reminder = DateTime(2026, 12, 20, 17);
      notifier.update(
        (d) => d.copyWith(
          title: '旧标题',
          notes: '旧备注',
          priority: 1,
          due: due,
          dueHasTime: true,
          planDate: planDate,
          planStart: planStart,
          planEnd: planEnd,
          reminders: [reminder],
          repeatRule: 'FREQ=WEEKLY',
          location: '会议室',
          attachments: const [R9ComposerAttachment(fileName: 'a.pdf')],
          manualDue: true,
          manualPlan: true,
        ),
      );
      await tester.pump();
      // The composer keeps the live title controller in sync; type through it
      // so the widget, not just the notifier, holds the old title.
      await tester.enterText(find.byType(TextField).first, '旧标题');
      await tester.pump();
      expect(container.read(r9ComposerProvider)!.title, '旧标题');
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        '旧标题',
      );

      await tapTarget(tester, find.text('更多选项 ›'));
      await tapTarget(tester, find.text('从模板填充'));
      expect(inDialog(find.text('周报模板')), findsOneWidget);
      expect(inDialog(find.textContaining('工作区')), findsOneWidget);
      await tester.tap(inDialog(find.text('周报模板')));
      await tester.pumpAndSettle();

      // The existing title differs, so the overwrite is confirmed first;
      // cancelling leaves the draft untouched.
      expect(find.text('套用模板？'), findsOneWidget);
      await tester.tap(find.text('取消').last);
      await tester.pumpAndSettle();
      expect(container.read(r9ComposerProvider)!.title, '旧标题');
      expect(container.read(r9ComposerProvider)!.reminders, [reminder]);

      await tapTarget(tester, find.text('从模板填充'));
      await tester.tap(inDialog(find.text('周报模板')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('套用'));
      await tester.pumpAndSettle();

      final applied = container.read(r9ComposerProvider)!;
      expect(applied.title, '周报模板');
      expect(applied.notes, '模板备注');
      expect(applied.priority, 2);
      expect(applied.effortMinutes, 90);
      expect(applied.calendarId, secondId);
      expect(applied.manualCalendar, isTrue);
      expect(applied.tags, [tagId]);
      expect(applied.subtasks, hasLength(2));
      expect(applied.subtasks[0].title, '收集数据');
      expect(applied.subtasks[0].priority, 1);
      expect(applied.subtasks[0].effortMinutes, 30);
      expect(applied.subtasks[1].title, '写结论');
      expect(applied.subtasks[1].priority, 3);
      expect(applied.subtasks[1].effortMinutes, isNull);
      expect(applied.appliedTemplateId, templateId);
      expect(applied.appliedTemplateTitle, '周报模板');
      // Never overwritten by a template.
      expect(applied.due, due);
      expect(applied.dueHasTime, isTrue);
      expect(applied.planDate, planDate);
      expect(applied.planStart, planStart);
      expect(applied.planEnd, planEnd);
      expect(applied.reminders, [reminder]);
      expect(applied.repeatRule, 'FREQ=WEEKLY');
      expect(applied.location, '会议室');
      expect(applied.attachments.single.fileName, 'a.pdf');
      expect(applied.manualDue, isTrue);
      expect(applied.manualPlan, isTrue);
      expect(find.text('已套用模板「周报模板」'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        '周报模板',
      );
      await clearToast(tester);

      // Drop the repeat rule and attachment so submit only exercises the
      // preserved date/plan/reminder invariants.
      notifier.update((d) => d.copyWith(repeatRule: null, attachments: const []));
      await tester.pump();
      await tapTarget(tester, find.text('创建待办'));

      final todos = await db.select(db.todos).get();
      expect(todos, hasLength(3));
      final parent = todos.singleWhere((row) => row.parentId == null);
      expect(parent.summary, '周报模板');
      expect(parent.description, '模板备注');
      expect(parent.priority, 2);
      expect(parent.effortMinutes, 90);
      expect(parent.calendarId, secondId);
      expect(parent.status, 'NEEDS-ACTION');
      expect(parent.dueDate, due);
      expect(parent.dueHasTime, isTrue);
      expect(parent.rrule, isNull);
      final children = todos.where((row) => row.parentId == parent.id).toList()
        ..sort((a, b) => a.id.compareTo(b.id));
      expect(children, hasLength(2));
      expect(children[0].summary, '收集数据');
      expect(children[0].priority, 1);
      expect(children[0].effortMinutes, 30);
      expect(children[0].status, 'NEEDS-ACTION');
      expect(children[0].calendarId, secondId);
      expect(children[0].dueDate, isNull);
      expect(children[1].summary, '写结论');
      expect(children[1].priority, 3);
      expect(children[1].effortMinutes, isNull);
      expect(children[1].status, 'NEEDS-ACTION');
      expect(children[1].calendarId, secondId);

      final links = await db.select(db.todoTags).get();
      expect(links, hasLength(1));
      expect(links.single.todoId, parent.id);
      expect(links.single.tagId, tagId);
      final reminders = await db.select(db.reminders).get();
      expect(reminders, hasLength(1));
      expect(reminders.single.parentType, 'todo');
      expect(reminders.single.parentId, parent.id);
      expect(reminders.single.triggerTime, reminder);
      final allocations = await db.select(db.taskAllocations).get();
      expect(allocations, hasLength(1));
      expect(allocations.single.todoId, parent.id);
      expect(allocations.single.startAt.toLocal(), planStart);
      expect(allocations.single.endAt.toLocal(), planEnd);
    },
  );

  r9TestWidgets(
    'applying a template falls back to the default calendar when its calendar is gone',
    (tester) async {
      final db = await pumpR9App(
        tester,
        desktop: true,
        initialQuery: const {'composer': 'todo'},
      );
      final defaultId = (await db.select(
        db.calendars,
      ).get()).firstWhere((row) => row.isDefault).id;
      await db.into(db.calendars).insert(
        CalendarsCompanion.insert(
          name: '工作区',
          color: const Value('#123456'),
        ),
      );
      await TodoTemplateWriter.create(
        db,
        title: '回退模板',
        notes: '备注',
        priority: 1,
        calendarId: 9999,
        tagNames: const ['已删除标签'],
        subtasks: const [TodoTemplateSubtask(title: '子步骤')],
      );
      await tester.pumpAndSettle();
      final container = containerOf(tester, find.byType(R9ComposerSurface));

      await tapTarget(tester, find.text('更多选项 ›'));
      await tapTarget(tester, find.text('从模板填充'));
      expect(inDialog(find.text('回退模板')), findsOneWidget);
      expect(inDialog(find.textContaining('默认日历')), findsOneWidget);
      await tester.tap(inDialog(find.text('回退模板')));
      await tester.pumpAndSettle();

      // An empty draft is filled without an overwrite confirmation.
      expect(find.text('套用模板？'), findsNothing);
      expect(find.text('已套用模板「回退模板」'), findsOneWidget);
      final applied = container.read(r9ComposerProvider)!;
      expect(applied.title, '回退模板');
      expect(applied.notes, '备注');
      expect(applied.priority, 1);
      expect(applied.calendarId, defaultId);
      expect(applied.manualCalendar, isTrue);
      expect(applied.tags, isEmpty);
      expect(applied.subtasks.single.title, '子步骤');
    },
  );

  r9TestWidgets('template picker manage opens the settings templates page', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      desktop: true,
      initialQuery: const {'composer': 'todo'},
    );
    await TodoTemplateWriter.create(db, title: '周报');
    await tester.pumpAndSettle();

    await tapTarget(tester, find.text('更多选项 ›'));
    await tapTarget(tester, find.text('从模板填充'));
    expect(inDialog(find.text('周报')), findsOneWidget);
    await tester.tap(inDialog(find.text('管理模板')));
    await tester.pumpAndSettle();

    expect(find.byType(R9TemplateSettingsPage), findsOneWidget);
    expect(find.text('全部模板'), findsOneWidget);
    expect(find.text('周报'), findsOneWidget);
  });

  r9TestWidgets('settings templates create, edit and delete with undo', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      desktop: true,
      initialQuery: const {'open': 'settings', 'section': 'templates'},
    );
    expect(find.byType(R9TemplateSettingsPage), findsOneWidget);
    expect(find.text('还没有模板'), findsOneWidget);

    // Create through the shared editor: name, notes, priority, tags, subtask.
    await tester.tap(find.text('新建模板').first);
    await tester.pumpAndSettle();
    expect(inDialog(find.text('新建模板')), findsOneWidget);
    final fields = inDialog(find.byType(TextField));
    expect(fields, findsNWidgets(3));
    await enterInDialog(tester, fields.at(0), '周报');
    await enterInDialog(tester, fields.at(1), '整理本周进展');

    await enterInDialog(tester, fields.at(2), '工作');
    await tapInDialog(tester, inDialog(find.text('添加标签')));
    await enterInDialog(tester, fields.at(2), '工作');
    await tapInDialog(tester, inDialog(find.text('添加标签')));
    expect(find.text('模板里已有这个标签'), findsOneWidget);
    await enterInDialog(tester, fields.at(2), '生活');
    await tapInDialog(tester, inDialog(find.text('添加标签')));
    expect(find.text('模板里已有这个标签'), findsNothing);

    await tapInDialog(tester, inDialog(find.text('高')));

    await tapInDialog(tester, inDialog(find.text('还没有子任务。')));
    await tester.pumpAndSettle();
    await tapTarget(tester, find.text('添加子任务'));
    final nestedFields = find.descendant(
      of: find.byType(Dialog).last,
      matching: find.byType(TextField),
    );
    await enterInDialog(tester, nestedFields.last, '写摘要');
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(find.text('· 写摘要'), findsOneWidget);

    await tapInDialog(tester, inDialog(find.text('保存')));
    await tester.pumpAndSettle();

    final created = (await db.select(db.todoTemplates).get()).single;
    expect(created.title, '周报');
    expect(created.notes, '整理本周进展');
    expect(created.priority, 3);
    expect(created.effortMinutes, isNull);
    expect(created.calendarId, isNull);
    expect(decodeTemplateTags(created.tagsJson), ['工作', '生活']);
    expect(decodeTemplateSubtasks(created.subtasksJson).single.title, '写摘要');
    expect(find.text('已保存模板「周报」'), findsOneWidget);
    expect(find.text('周报'), findsOneWidget);
    expect(find.textContaining('2 个标签'), findsOneWidget);
    expect(find.textContaining('1 个子任务'), findsOneWidget);
    await clearToast(tester);

    // Edit from the row.
    await tester.tap(find.text('周报'));
    await tester.pumpAndSettle();
    expect(inDialog(find.text('编辑模板')), findsOneWidget);
    final editFields = inDialog(find.byType(TextField));
    expect(tester.widget<TextField>(editFields.at(0)).controller!.text, '周报');
    expect(
      tester.widget<TextField>(editFields.at(1)).controller!.text,
      '整理本周进展',
    );
    await enterInDialog(tester, editFields.at(0), '周报模板');
    await tapInDialog(tester, inDialog(find.text('中')));
    await tapInDialog(tester, inDialog(find.text('保存')));
    await tester.pumpAndSettle();

    final updated = (await db.select(db.todoTemplates).get()).single;
    expect(updated.title, '周报模板');
    expect(updated.priority, 2);
    expect(updated.notes, '整理本周进展');
    expect(updated.createdAt, created.createdAt);
    expect(decodeTemplateTags(updated.tagsJson), ['工作', '生活']);
    expect(decodeTemplateSubtasks(updated.subtasksJson).single.title, '写摘要');
    expect(find.text('已更新模板「周报模板」'), findsOneWidget);
    expect(find.text('周报模板'), findsOneWidget);
    await clearToast(tester);

    // Delete asks first, hides the row, and Undo restores the same row.
    await tester.tap(find.byTooltip('删除模板'));
    await tester.pumpAndSettle();
    expect(find.text('删除模板'), findsOneWidget);
    expect(find.textContaining('周报模板'), findsWidgets);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    final deleted = (await db.select(db.todoTemplates).get()).single;
    expect(deleted.deletedAt, isNotNull);
    expect(find.text('周报模板'), findsNothing);
    expect(find.text('还没有模板'), findsOneWidget);
    expect(find.text('已删除模板「周报模板」'), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    final restored = (await db.select(db.todoTemplates).get()).single;
    expect(restored.deletedAt, isNull);
    expect(restored.title, '周报模板');
    expect(find.text('周报模板'), findsOneWidget);
    expect(find.text('还没有模板'), findsNothing);
  });
}
