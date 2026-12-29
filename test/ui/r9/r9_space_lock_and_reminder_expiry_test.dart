import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/domain/providers/todos_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/reminder_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/composer_submit.dart';
import 'package:dayspark/ui/r9/data.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_database.dart';
import '../../support/r9_harness.dart';

void main() {
  final fixedNow = DateTime(2026, 12, 29, 22, 29, 0);
  final exactNow = DateTime(2026, 12, 29, 22, 29, 0);
  final past = DateTime(2026, 12, 29, 22, 28, 0);
  final future = DateTime(2026, 12, 29, 22, 30, 0);

  Future<void> openEditor(WidgetTester tester) async {
    await tester.tap(find.byTooltip('更多动作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑').last);
    await tester.pumpAndSettle();
  }

  Future<int> seedEvent(
    AppDatabase db, {
    required String summary,
    required DateTime startDt,
    required DateTime endDt,
    String? rrule,
  }) async {
    final calId = (await db.select(db.calendars).get()).first.id;
    return db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: summary,
            startDt: startDt,
            endDt: endDt,
            rrule: Value(rrule),
          ),
        );
  }

  Future<int> seedReminder(
    AppDatabase db, {
    required String parentType,
    required int parentId,
    required DateTime triggerTime,
  }) {
    return RecordScope.run(
      db,
      (tx) => ReminderWriter.add(
        db,
        tx,
        parentType: parentType,
        parentId: parentId,
        triggerTime: triggerTime,
      ),
    );
  }

  group('todo editor space locking (P2)', () {
    r9TestWidgets('subtask locks space field and explains why on tap', (
      tester,
    ) async {
      final db = await pumpR9App(tester, desktop: true);
      final calId = (await db.select(db.calendars).get()).first.id;
      final parentId = await RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(calendarId: calId, summary: '父任务'),
        ),
      );
      final childId = await RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(
            calendarId: calId,
            summary: '子任务',
            parentId: Value(parentId),
          ),
        ),
      );

      await updateR9Query(tester, db, {'open': 'todo', 'id': '$childId'});
      await openEditor(tester);

      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.text('子任务须与父任务同空间'), findsOneWidget);

      await tester.ensureVisible(find.text('空间'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('空间'));
      await tester.pumpAndSettle();

      expect(find.text('选择空间'), findsNothing);
      expect(find.text('子任务须与父任务同空间'), findsWidgets);
    });

    r9TestWidgets('parent with active child locks space field', (tester) async {
      final db = await pumpR9App(tester, desktop: true);
      final calId = (await db.select(db.calendars).get()).first.id;
      final parentId = await RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(calendarId: calId, summary: '有子任务的父项'),
        ),
      );
      await RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(
            calendarId: calId,
            summary: '子项',
            parentId: Value(parentId),
          ),
        ),
      );

      await updateR9Query(tester, db, {'open': 'todo', 'id': '$parentId'});
      await openEditor(tester);

      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.text('含子任务的待办不可直接更改空间'), findsOneWidget);

      await tester.ensureVisible(find.text('空间'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('空间'));
      await tester.pumpAndSettle();

      expect(find.text('选择空间'), findsNothing);
      expect(find.text('含子任务的待办不可直接更改空间'), findsWidgets);
    });

    r9TestWidgets('parent whose children are soft-deleted can pick space', (
      tester,
    ) async {
      final db = await pumpR9App(tester, desktop: true);
      final calId = (await db.select(db.calendars).get()).first.id;
      final parentId = await RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(calendarId: calId, summary: '独立父项'),
        ),
      );
      final childId = await RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(
            calendarId: calId,
            summary: '已删子项',
            parentId: Value(parentId),
          ),
        ),
      );
      await RecordScope.run(db, (tx) => TodoWriter.softDelete(db, tx, childId));

      await updateR9Query(tester, db, {'open': 'todo', 'id': '$parentId'});
      await openEditor(tester);

      expect(find.byIcon(Icons.lock_outline), findsNothing);
      await tester.ensureVisible(find.text('空间'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('空间'));
      await tester.pumpAndSettle();

      expect(find.text('选择空间'), findsOneWidget);
    });

    r9TestWidgets('save catch reports precise space ArgumentError message', (
      tester,
    ) async {
      final overrides = [
        updateTodoProvider.overrideWithValue(
          (id, data, {recurrenceSpec, replaceRecurrence = false}) async {
            throw ArgumentError(
              "A todo's space must match its children's space.",
            );
          },
        ),
      ];
      final db = await pumpR9App(tester, desktop: true, overrides: overrides);
      final todoId = await seedTodo(db, summary: '待办');
      await updateR9Query(
        tester,
        db,
        {'open': 'todo', 'id': '$todoId'},
        overrides: overrides,
      );
      await openEditor(tester);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('含子任务的待办不可直接更改空间'), findsOneWidget);
      expect(find.text('保存失败，请重试'), findsNothing);
    });
  });

  group('expired one-time reminder UI & composer (01a2bd3e-fcd5)', () {
    r9TestWidgets(
      'submitR9ComposerDraft rejects past reminder (and inline tag) then allows future and recurring',
      (tester) async {
        final db = createTestDatabase();
        addTearDown(db.close);
        await db
            .into(db.calendars)
            .insert(
              CalendarsCompanion.insert(
                name: 'Personal',
                isDefault: const Value(true),
              ),
            );
        late BuildContext capturedContext;
        late WidgetRef capturedRef;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              reminderNowProvider.overrideWithValue(() => fixedNow),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    capturedContext = context;
                    capturedRef = ref;
                    ref.watch(r9CalendarsProvider);
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final failed = await submitR9ComposerDraft(
          context: capturedContext,
          ref: capturedRef,
          draft: R9ComposerDraft(
            kind: R9ComposerKind.todo,
            origin: R9ComposerOrigin.today,
            title: '过期提醒测试 #工作',
            due: exactNow,
            dueHasTime: true,
            reminders: [exactNow],
          ),
        );
        expect(failed.failure, R9ComposerSubmitFailure.reminderInPast);
        expect(await db.select(db.todos).get(), isEmpty);
        expect(await db.select(db.tags).get(), isEmpty);
        expect(await db.select(db.reminders).get(), isEmpty);
        expect(await db.select(db.syncOutbox).get(), isEmpty);

        final succeeded = await submitR9ComposerDraft(
          context: capturedContext,
          ref: capturedRef,
          draft: R9ComposerDraft(
            kind: R9ComposerKind.todo,
            origin: R9ComposerOrigin.today,
            title: '未来提醒测试 #工作',
            due: future,
            dueHasTime: true,
            reminders: [future],
          ),
        );
        expect(succeeded.isCreated, isTrue);
        expect(await db.select(db.todos).get(), hasLength(1));
        expect(await db.select(db.tags).get(), hasLength(1));
        expect(await db.select(db.reminders).get(), hasLength(1));

        final recurring = await submitR9ComposerDraft(
          context: capturedContext,
          ref: capturedRef,
          draft: R9ComposerDraft(
            kind: R9ComposerKind.todo,
            origin: R9ComposerOrigin.today,
            title: '重复提醒测试',
            due: exactNow,
            dueHasTime: true,
            repeatRule: 'FREQ=DAILY',
            reminders: [past],
          ),
        );
        expect(recurring.isCreated, isTrue);
        expect(await db.select(db.reminders).get(), hasLength(2));
      },
    );

    r9TestWidgets('composer UI rejects past reminder and keeps full draft', (
      tester,
    ) async {
      final db = await pumpR9App(
        tester,
        desktop: true,
        initialQuery: {
          'composer': 'todo',
          'summary': '提交前提醒校验',
          'due': '${exactNow.millisecondsSinceEpoch}',
          'dueHasTime': 'true',
        },
        overrides: [reminderNowProvider.overrideWithValue(() => fixedNow)],
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('添加提醒'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('准时'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('创建待办').last);
      await tester.pumpAndSettle();

      expect(find.text('提醒时间已过，请选择未来时间或移除提醒'), findsOneWidget);
      expect(find.text('提交前提醒校验'), findsWidgets);
      expect(await db.select(db.todos).get(), isEmpty);
      expect(await db.select(db.reminders).get(), isEmpty);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    r9TestWidgets(
      'todo editor rejects new past reminder and preserves draft; allows future',
      (tester) async {
        final overrides = [
          reminderNowProvider.overrideWithValue(() => fixedNow),
        ];
        final db = await pumpR9App(tester, desktop: true, overrides: overrides);
        final todoId = await seedTodo(
          db,
          summary: '原标题',
          dueDate: future,
          dueHasTime: true,
        );
        await updateR9Query(
          tester,
          db,
          {'open': 'todo', 'id': '$todoId'},
          overrides: overrides,
        );
        await openEditor(tester);

        await tester.enterText(find.byType(TextField).first, '修改后的草稿标题');
        await tester.tap(find.text('还没有提醒，点此添加。').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('提前 5 分钟'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();

        final outboxBefore = (await db.select(db.syncOutbox).get()).length;
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        expect(find.text('提醒时间已过，请选择未来时间或移除提醒'), findsOneWidget);
        expect(find.text('编辑待办'), findsOneWidget);
        expect(find.text('修改后的草稿标题'), findsOneWidget);
        final rowAfterFail = await (db.select(
          db.todos,
        )..where((t) => t.id.equals(todoId))).getSingle();
        expect(rowAfterFail.summary, '原标题');
        expect(await db.select(db.reminders).get(), isEmpty);
        expect((await db.select(db.syncOutbox).get()).length, outboxBefore);

        await tester.tap(find.text('1 条提醒').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.close).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('准时'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        final saved = await (db.select(
          db.todos,
        )..where((t) => t.id.equals(todoId))).getSingle();
        expect(saved.summary, '修改后的草稿标题');
        final reminders = await db.select(db.reminders).get();
        expect(reminders, hasLength(1));
        expect(reminders.single.triggerTime, future);
      },
    );

    r9TestWidgets(
      'todo editor allows saving unrelated edits with untouched past reminder',
      (tester) async {
        final overrides = [
          reminderNowProvider.overrideWithValue(() => fixedNow),
        ];
        final db = await pumpR9App(tester, desktop: true, overrides: overrides);
        final todoId = await seedTodo(
          db,
          summary: '历史任务',
          dueDate: past,
          dueHasTime: true,
        );
        final reminderId = await seedReminder(
          db,
          parentType: 'todo',
          parentId: todoId,
          triggerTime: past,
        );
        await updateR9Query(
          tester,
          db,
          {'open': 'todo', 'id': '$todoId'},
          overrides: overrides,
        );
        await openEditor(tester);

        await tester.enterText(find.byType(TextField).first, '历史任务新标题');
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        final saved = await (db.select(
          db.todos,
        )..where((t) => t.id.equals(todoId))).getSingle();
        expect(saved.summary, '历史任务新标题');
        final reminder = await (db.select(
          db.reminders,
        )..where((t) => t.id.equals(reminderId))).getSingle();
        expect(reminder.triggerTime, past);
      },
    );

    r9TestWidgets(
      'recurring todo allows adding reminder whose initial anchor is past',
      (tester) async {
        final overrides = [
          reminderNowProvider.overrideWithValue(() => fixedNow),
        ];
        final db = await pumpR9App(tester, desktop: true, overrides: overrides);
        final todoId = await seedRecurringTodo(
          db,
          summary: '每日复盘',
          start: exactNow,
        );
        await updateR9Query(
          tester,
          db,
          {'open': 'todo', 'id': '$todoId'},
          overrides: overrides,
        );
        await openEditor(tester);

        await tester.tap(find.text('还没有提醒，点此添加。').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('准时'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        expect(find.text('提醒时间已过，请选择未来时间或移除提醒'), findsNothing);
        final reminders = await db.select(db.reminders).get();
        expect(reminders, hasLength(1));
        expect(reminders.single.triggerTime, exactNow);
      },
    );

    r9TestWidgets(
      'event editor rejects new past reminder and preserves draft',
      (tester) async {
        final overrides = [
          reminderNowProvider.overrideWithValue(() => fixedNow),
        ];
        final db = await pumpR9App(tester, desktop: true, overrides: overrides);
        final eventId = await seedEvent(
          db,
          summary: '原日程',
          startDt: exactNow,
          endDt: future.add(const Duration(hours: 1)),
        );
        await updateR9Query(
          tester,
          db,
          {'open': 'event', 'id': '$eventId'},
          overrides: overrides,
        );
        await tester.tap(find.byTooltip('更多动作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('更多字段').last);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).first, '日程草稿标题');
        await tester.tap(find.text('还没有提醒，点此添加。').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('准时'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();

        final outboxBefore = (await db.select(db.syncOutbox).get()).length;
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        expect(find.text('提醒时间已过，请选择未来时间或移除提醒'), findsOneWidget);
        expect(find.text('编辑日程'), findsOneWidget);
        expect(find.text('日程草稿标题'), findsOneWidget);
        final eventAfterFail = await (db.select(
          db.events,
        )..where((e) => e.id.equals(eventId))).getSingle();
        expect(eventAfterFail.summary, '原日程');
        expect(await db.select(db.reminders).get(), isEmpty);
        expect((await db.select(db.syncOutbox).get()).length, outboxBefore);
      },
    );

    r9TestWidgets(
      'event editor allows untouched historical past reminder on title edit',
      (tester) async {
        final overrides = [
          reminderNowProvider.overrideWithValue(() => fixedNow),
        ];
        final db = await pumpR9App(tester, desktop: true, overrides: overrides);
        final eventId = await seedEvent(
          db,
          summary: '原日程',
          startDt: past,
          endDt: future.add(const Duration(hours: 1)),
        );
        await seedReminder(
          db,
          parentType: 'event',
          parentId: eventId,
          triggerTime: past,
        );
        await updateR9Query(
          tester,
          db,
          {'open': 'event', 'id': '$eventId'},
          overrides: overrides,
        );
        await tester.tap(find.byTooltip('更多动作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('更多字段').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, '日程新标题');
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        final saved = await (db.select(
          db.events,
        )..where((e) => e.id.equals(eventId))).getSingle();
        expect(saved.summary, '日程新标题');
        expect(await db.select(db.reminders).get(), hasLength(1));
      },
    );

    r9TestWidgets(
      'recurring event allows adding reminder whose initial anchor is past',
      (tester) async {
        final overrides = [
          reminderNowProvider.overrideWithValue(() => fixedNow),
        ];
        final db = await pumpR9App(tester, desktop: true, overrides: overrides);
        final recurringEventId = await seedEvent(
          db,
          summary: '每日例会',
          startDt: exactNow,
          endDt: future.add(const Duration(hours: 1)),
          rrule: 'FREQ=DAILY',
        );
        await updateR9Query(
          tester,
          db,
          {'open': 'event', 'id': '$recurringEventId'},
          overrides: overrides,
        );
        await tester.tap(find.byTooltip('更多动作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('更多字段').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('还没有提醒，点此添加。').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('准时'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('应用'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        expect(find.text('提醒时间已过，请选择未来时间或移除提醒'), findsNothing);
        final recurringReminders = await (db.select(
          db.reminders,
        )..where((r) => r.parentId.equals(recurringEventId))).get();
        expect(recurringReminders, hasLength(1));
        expect(recurringReminders.single.triggerTime, exactNow);
      },
    );
  });
}