import 'package:dayspark/core/router/app_router.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/domain/providers/home_widget_provider.dart';
import 'package:dayspark/domain/providers/todos_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';
import 'package:dayspark/infrastructure/platform/home_widget_interactivity.dart';
import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/format.dart';
import 'package:dayspark/ui/r9/pages/capture.dart';
import 'package:dayspark/ui/r9/pages/composer.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/quick_add.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

String isoDate(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// Runs the real widget deep-link mapping and the router's `/quick-add`
/// normalization, exactly as native code + go_router do.
Map<String, String> quickAddFrom(String link) {
  final location = widgetDeepLinkLocation(Uri.parse(link));
  expect(location, isNotNull, reason: 'link should map to a widget location');
  final uri = Uri.parse(location!);
  expect(uri.path, '/quick-add');
  return quickAddInitialQuery(uri.queryParameters);
}

ProviderContainer containerOf(WidgetTester tester, Finder finder) =>
    ProviderScope.containerOf(tester.element(finder));

Future<List<Calendar>> calendarsById(AppDatabase db) async {
  final rows = await db.select(db.calendars).get();
  rows.sort((a, b) => a.id.compareTo(b.id));
  return rows;
}

Future<int> defaultCalendarId(AppDatabase db) async {
  final rows = await calendarsById(db);
  return rows.firstWhere((row) => row.isDefault).id;
}

void main() {
  group('quick-add query normalization (R12 §6.8)', () {
    test('date maps to date-only due; missing date is unscheduled', () {
      final dated = r9ComposerSeedFromQuery(
        quickAddFrom('dayspark://quick-add?date=2026-12-08'),
      );
      expect(dated.kind, R9ComposerKind.todo);
      expect(dated.capture, isTrue);
      expect(dated.more, isFalse);
      expect(dated.captureDate, DateTime(2026, 12, 8));
      expect(dated.due, DateTime(2026, 12, 8));
      expect(dated.dueHasTime, isFalse);
      expect(dated.priority, 0);

      final unscheduled = r9ComposerSeedFromQuery(
        quickAddFrom('dayspark://quick-add'),
      );
      expect(unscheduled.kind, R9ComposerKind.todo);
      expect(unscheduled.capture, isTrue);
      expect(unscheduled.captureDate, isNull);
      expect(unscheduled.due, isNull);

      // The old widget alias is the same quick-add Todo entry.
      final alias = r9ComposerSeedFromQuery(
        quickAddFrom('dayspark://open/new-todo?date=2026-12-08'),
      );
      expect(alias.capture, isTrue);
      expect(alias.due, DateTime(2026, 12, 8));
    });

    test('advanced query fields upgrade to L2 and stay in the seed', () {
      final seed = r9ComposerSeedFromQuery(
        quickAddFrom(
          'dayspark://quick-add?type=todo&date=2026-12-08'
          '&summary=Write+paper&due=2026-12-08T15:30:00.000'
          '&dueHasTime=true&priority=3&tags=1,2&notes=Bring+sources'
          '&location=Library&calendarId=7&recurring=FREQ%3DWEEKLY',
        ),
      );
      expect(seed.capture, isFalse);
      expect(seed.more, isTrue);
      expect(seed.title, 'Write paper');
      expect(seed.due, DateTime(2026, 12, 8, 15, 30));
      expect(seed.dueHasTime, isTrue);
      expect(seed.priority, 3);
      expect(seed.tags, [1, 2]);
      expect(seed.notes, 'Bring sources');
      expect(seed.location, 'Library');
      expect(seed.calendarId, 7);
      expect(seed.repeatRule, 'FREQ=WEEKLY');
    });

    test('Event quick-add stays L1 and does not turn date into due', () {
      final seed = r9ComposerSeedFromQuery(
        quickAddFrom('dayspark://quick-add?type=event&date=2026-12-08'),
      );
      expect(seed.kind, R9ComposerKind.event);
      expect(seed.capture, isFalse);
      expect(seed.more, isFalse);
      expect(seed.date, DateTime(2026, 12, 8));
      expect(seed.due, isNull);
    });
  });

  group('draft capture semantics', () {
    late ProviderContainer container;

    setUp(() => container = ProviderContainer());
    tearDown(() => container.dispose());

    R9ComposerDraft? draft() => container.read(r9ComposerProvider);

    test('capture does not overwrite a live draft with content', () {
      final notifier = container.read(r9ComposerProvider.notifier);
      notifier.open(
        const R9ComposerSeed(
          kind: R9ComposerKind.todo,
          title: '旧草稿',
          notes: '已有备注',
          priority: 2,
        ),
        now: DateTime(2026, 12, 8, 9),
      );

      notifier.open(
        R9ComposerSeed(
          kind: R9ComposerKind.todo,
          capture: true,
          captureDate: DateTime(2026, 12, 8),
          due: DateTime(2026, 12, 8),
        ),
        now: DateTime(2026, 12, 8, 9, 5),
      );

      final live = draft()!;
      expect(live.title, '旧草稿');
      expect(live.notes, '已有备注');
      expect(live.priority, 2);
      expect(live.due, isNull);
      expect(live.capture, isTrue);
      expect(live.captureResumed, isTrue);
    });

    test('capture fills an empty draft with the landing date', () {
      final notifier = container.read(r9ComposerProvider.notifier);
      notifier.open(
        const R9ComposerSeed(kind: R9ComposerKind.todo),
        now: DateTime(2026, 12, 8, 9),
      );
      notifier.open(
        R9ComposerSeed(
          kind: R9ComposerKind.todo,
          capture: true,
          captureDate: DateTime(2026, 12, 8),
          due: DateTime(2026, 12, 8),
        ),
        now: DateTime(2026, 12, 8, 9, 5),
      );
      final live = draft()!;
      expect(live.capture, isTrue);
      expect(live.captureResumed, isFalse);
      expect(live.due, DateTime(2026, 12, 8));
    });

    test('type switching keeps every field while hiding the other type', () {
      final notifier = container.read(r9ComposerProvider.notifier);
      notifier.open(
        R9ComposerSeed(
          kind: R9ComposerKind.todo,
          title: '写周报',
          due: DateTime(2026, 12, 8, 17),
          dueHasTime: true,
          priority: 3,
          tags: const [1, 2],
          repeatRule: 'FREQ=WEEKLY',
        ),
        now: DateTime(2026, 12, 8, 9),
      );
      final before = draft()!;
      notifier.setKind(R9ComposerKind.event);
      final asEvent = draft()!;
      expect(asEvent.kind, R9ComposerKind.event);
      expect(asEvent.title, before.title);
      expect(asEvent.due, before.due);
      expect(asEvent.dueHasTime, before.dueHasTime);
      expect(asEvent.priority, before.priority);
      expect(asEvent.tags, before.tags);
      expect(asEvent.repeatRule, before.repeatRule);
      notifier.setKind(R9ComposerKind.todo);
      final back = draft()!;
      expect(back.kind, R9ComposerKind.todo);
      expect(back.due, before.due);
      expect(back.priority, before.priority);
      expect(back.tags, before.tags);
      expect(back.repeatRule, before.repeatRule);
    });
  });

  group('L0 capture surface', () {
    r9TestWidgets('today quick-add renders only L0 and creates a due-today todo', (
      tester,
    ) async {
      final today = r9Day(DateTime.now());
      var refreshes = 0;
      final db = await pumpR9App(
        tester,
        initialQuery: quickAddFrom(
          'dayspark://quick-add?date=${isoDate(today)}',
        ),
        overrides: [
          updateHomeWidgetProvider.overrideWithValue(() async {
            refreshes++;
          }),
        ],
      );
      final calendarId = await defaultCalendarId(db);

      expect(find.byType(R9CaptureSurface), findsOneWidget);
      expect(find.byType(R9ComposerSurface), findsNothing);
      expect(find.text('快速记录'), findsOneWidget);
      expect(find.text('今天 · ${r9Md(today)}'), findsOneWidget);
      // L0 shows no Composer chips/controls.
      expect(find.byType(R9Chip), findsNothing);
      expect(find.text('设置截止'), findsNothing);
      expect(find.text('安排时间'), findsNothing);
      expect(find.text('添加提醒'), findsNothing);
      expect(find.text('标签'), findsNothing);
      expect(find.text('优先级'), findsNothing);
      expect(find.text('备注'), findsNothing);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasFocus, isTrue);

      await tester.enterText(find.byType(TextField), '买牛奶');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(refreshes, 1);
      final rows = await db.select(db.todos).get();
      expect(rows, hasLength(1));
      final row = rows.single;
      expect(row.summary, '买牛奶');
      expect(row.calendarId, calendarId);
      expect(row.priority, 0);
      expect(row.status, 'NEEDS-ACTION');
      expect(row.dueDate, DateTime(today.year, today.month, today.day));
      expect(row.dueHasTime, isFalse);
      expect(await db.select(db.taskAllocations).get(), isEmpty);
      // Offline/local writes travel through the same outbox as the Composer.
      expect(await db.select(db.syncOutbox).get(), isNotEmpty);
    });

    r9TestWidgets('dated deep link shows the chosen day and uses the Default Calendar', (
      tester,
    ) async {
      final db = await pumpR9App(tester);
      final before = await calendarsById(db);
      final firstId = before.first.id;
      await (db.update(
        db.calendars,
      )..where((t) => t.isDefault.equals(true))).write(
        const CalendarsCompanion(isDefault: Value(false)),
      );
      final workId = await db
          .into(db.calendars)
          .insert(
            CalendarsCompanion.insert(
              name: 'Work',
              color: const Value('#2266AA'),
              isDefault: const Value(true),
            ),
          );
      await tester.pumpAndSettle();

      final day = DateTime(2026, 12, 8);
      await updateR9Query(
        tester,
        db,
        quickAddFrom('dayspark://quick-add?date=2026-12-08'),
      );
      expect(find.byType(R9CaptureSurface), findsOneWidget);
      expect(find.textContaining('12 月 8 日'), findsWidgets);

      await tester.enterText(find.byType(TextField), '写周报');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final row = (await db.select(db.todos).get()).single;
      expect(row.summary, '写周报');
      expect(row.dueDate, day);
      expect(row.dueHasTime, isFalse);
      expect(row.priority, 0);
      expect(row.calendarId, workId);
      expect(row.calendarId, isNot(firstId));
    });

    r9TestWidgets('quick-add without date is unscheduled and creates no allocation', (
      tester,
    ) async {
      final db = await pumpR9App(
        tester,
        initialQuery: quickAddFrom('dayspark://quick-add'),
      );
      expect(find.text('未安排'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '收件箱想法');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final row = (await db.select(db.todos).get()).single;
      expect(row.summary, '收件箱想法');
      expect(row.dueDate, isNull);
      expect(row.priority, 0);
      expect(row.status, 'NEEDS-ACTION');
      expect(await db.select(db.taskAllocations).get(), isEmpty);
    });

    r9TestWidgets('write failure keeps input, shows inline retry and never opens Composer', (
      tester,
    ) async {
      var attempts = 0;
      final today = r9Day(DateTime.now());
      final db = await pumpR9App(
        tester,
        initialQuery: quickAddFrom(
          'dayspark://quick-add?date=${isoDate(today)}',
        ),
        overrides: [
          createTodoProvider.overrideWith((ref) {
            final db = ref.read(databaseProvider);
            return ({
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
            }) async {
              attempts++;
              if (attempts == 1) throw StateError('offline');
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
                    dueDate: dueDate != null
                        ? Value(
                            dueValueFor(
                              dueDate,
                              withTime: dueHasTime ?? false,
                            ),
                          )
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
                    rrule: rrule != null
                        ? Value(rrule)
                        : const Value.absent(),
                    parentId: parentId != null
                        ? Value(parentId)
                        : const Value.absent(),
                    effortMinutes: effortMinutes != null
                        ? Value(effortMinutes)
                        : const Value.absent(),
                  ),
                  recurrenceSpec: recurrenceSpec,
                ),
              );
            };
          }),
        ],
      );

      await tester.enterText(find.byType(TextField), '买牛奶');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(attempts, 1);
      expect(find.byType(R9CaptureSurface), findsOneWidget);
      expect(find.byType(R9ComposerSurface), findsNothing);
      expect(find.text('保存失败，请重试'), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, '买牛奶');
      expect(await db.select(db.todos).get(), isEmpty);

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();

      expect(attempts, 2);
      expect(find.byType(R9CaptureSurface), findsNothing);
      final row = (await db.select(db.todos).get()).single;
      expect(row.summary, '买牛奶');
      expect(row.dueDate, DateTime(today.year, today.month, today.day));
    });

    r9TestWidgets('existing live draft is preserved and offers continue', (
      tester,
    ) async {
      final db = await pumpR9App(tester, desktop: true);
      await tester.tap(find.text('记一件事……'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '已有草稿');
      await tester.pump();
      // Existing draft is in L2; continue-draft must return to L2, not reset.
      await tester.tap(find.text('更多选项 ›'));
      await tester.pumpAndSettle();
      expect(find.text('收起更多'), findsOneWidget);

      await updateR9Query(
        tester,
        db,
        quickAddFrom('dayspark://quick-add?date=2026-12-08'),
      );

      expect(find.byType(R9CaptureSurface), findsOneWidget);
      expect(find.text('有未完成草稿 · 继续编辑'), findsOneWidget);
      final liveDraft = containerOf(
        tester,
        find.byType(R9CaptureSurface),
      ).read(r9ComposerProvider)!;
      expect(liveDraft.title, '已有草稿');
      expect(liveDraft.due, isNull);
      expect(liveDraft.captureResumed, isTrue);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '已有草稿',
      );

      await tester.tap(find.text('有未完成草稿 · 继续编辑'));
      await tester.pumpAndSettle();
      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(find.byType(R9ComposerSurface), findsOneWidget);
      expect(find.text('收起更多'), findsOneWidget);
      final continued = containerOf(
        tester,
        find.byType(R9ComposerSurface),
      ).read(r9ComposerProvider)!;
      expect(continued.title, '已有草稿');
      expect(continued.capture, isFalse);
      expect(continued.more, isTrue);
    });

    r9TestWidgets('NLP light hint does not auto-apply and ignore adds nothing', (
      tester,
    ) async {
      final db = await pumpR9App(
        tester,
        initialQuery: quickAddFrom('dayspark://quick-add'),
      );
      await tester.enterText(find.byType(TextField), '周五下午三点写论文');
      await tester.pump();

      expect(find.textContaining('识别到'), findsOneWidget);
      expect(find.text('设为截止'), findsOneWidget);
      expect(find.text('忽略'), findsOneWidget);
      final container = containerOf(tester, find.byType(R9CaptureSurface));
      expect(container.read(r9ComposerProvider)!.due, isNull);
      expect(await db.select(db.todos).get(), isEmpty);

      await tester.tap(find.text('忽略'));
      await tester.pump();
      expect(find.text('设为截止'), findsNothing);
      expect(container.read(r9ComposerProvider)!.due, isNull);
      expect(container.read(r9ComposerProvider)!.suggestions, isEmpty);
      expect(await db.select(db.todos).get(), isEmpty);
    });

    r9TestWidgets('more options upgrades L0 to L1 without losing input or NLP', (
      tester,
    ) async {
      await pumpR9App(
        tester,
        desktop: true,
        initialQuery: quickAddFrom('dayspark://quick-add'),
      );
      await tester.enterText(find.byType(TextField), '周五下午三点写论文');
      await tester.pump();
      expect(find.textContaining('识别到'), findsOneWidget);

      await tester.tap(find.text('更多选项 ›'));
      await tester.pumpAndSettle();

      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(find.byType(R9ComposerSurface), findsOneWidget);
      final draft = containerOf(
        tester,
        find.byType(R9ComposerSurface),
      ).read(r9ComposerProvider)!;
      expect(draft.title, '周五下午三点写论文');
      expect(draft.capture, isFalse);
      expect(draft.more, isFalse);
      expect(draft.due, isNull);
      expect(draft.suggestions, isNotEmpty);
      expect(find.textContaining('设为截止'), findsWidgets);
    });

    r9TestWidgets('blank title focuses the field and creates nothing', (
      tester,
    ) async {
      final db = await pumpR9App(
        tester,
        initialQuery: quickAddFrom('dayspark://quick-add'),
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.text('先写一个标题'), findsOneWidget);
      expect(find.byType(R9CaptureSurface), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasFocus, isTrue);
      expect(await db.select(db.todos).get(), isEmpty);
    });

    r9TestWidgets('missing Default Calendar fails without writing anything', (
      tester,
    ) async {
      final db = await pumpR9App(tester);
      await db.delete(db.calendars).go();
      await tester.pumpAndSettle();

      await updateR9Query(
        tester,
        db,
        quickAddFrom('dayspark://quick-add?date=2026-12-08'),
      );
      await tester.enterText(find.byType(TextField), '无日历任务');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(find.byType(R9CaptureSurface), findsOneWidget);
      expect(find.text('还没有日历，先创建一个。'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '无日历任务',
      );
      expect(await db.select(db.todos).get(), isEmpty);
    });

    r9TestWidgets('Esc cancels empty L0 and controls keep 48dp targets', (
      tester,
    ) async {
      await pumpR9App(
        tester,
        initialQuery: quickAddFrom('dayspark://quick-add'),
      );
      expect(
        tester.getSize(find.byType(R9Button)).height,
        greaterThanOrEqualTo(48),
      );
      expect(
        tester.getSize(find.byTooltip('关闭')).height,
        greaterThanOrEqualTo(48),
      );
      expect(
        tester
            .getSize(
              find.ancestor(
                of: find.text('更多选项 ›'),
                matching: find.byType(TextButton),
              ),
            )
            .height,
        greaterThanOrEqualTo(48),
      );
      await tester.enterText(find.byType(TextField), '临时内容');
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(find.byType(R9ComposerSurface), findsNothing);
    });
  });

  group('L1 / L2 same-draft tiers', () {
    r9TestWidgets('Event quick-add opens L1 with the prefilled time block', (
      tester,
    ) async {
      await pumpR9App(
        tester,
        desktop: true,
        initialQuery: quickAddFrom(
          'dayspark://quick-add?type=event&date=2026-12-08',
        ),
      );
      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(find.byType(R9ComposerSurface), findsOneWidget);
      expect(find.textContaining('09:00–10:00'), findsOneWidget);
      expect(find.text('更多选项 ›'), findsOneWidget);
      expect(find.text('收起更多'), findsNothing);
      // Event L1 shows time + reminder only, not Todo's deadline/plan chips.
      expect(find.text('设置截止'), findsNothing);
      expect(find.text('安排时间'), findsNothing);
      expect(find.text('添加提醒'), findsOneWidget);
      expect(find.text('备注'), findsNothing);
    });

    r9TestWidgets('L1 -> L2 fill -> collapse shows summary and submits all', (
      tester,
    ) async {
      final today = r9Day(DateTime.now());
      final db = await pumpR9App(
        tester,
        desktop: true,
        initialQuery: const {'composer': 'todo'},
        overrides: [
          reminderNowProvider.overrideWithValue(
            () => DateTime(today.year, today.month, today.day, 8, 0),
          ),
        ],
      );

      await tester.enterText(find.byType(TextField).first, '整理报告');
      await tester.pump();
      // L1: due + reminder (with a time so the reminder has an anchor).
      await tester.tap(find.text('设置截止'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('今天').last);
      await tester.pump();
      await tester.tap(find.text('日期+时间'));
      await tester.pump();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(find.textContaining('截止 今天'), findsOneWidget);

      await tester.tap(find.text('添加提醒'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('准时'));
      await tester.pump();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(find.text('1 条提醒'), findsOneWidget);

      // Upgrade to L2 and fill priority + notes.
      await tester.tap(find.text('更多选项 ›'));
      await tester.pumpAndSettle();
      expect(find.text('收起更多'), findsOneWidget);
      await tester.tap(find.text('高'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).last, '补充说明');
      await tester.pump();

      // Collapse only hides the more area; values stay on the Draft.
      await tester.tap(find.text('收起更多'));
      await tester.pumpAndSettle();
      expect(find.text('更多选项 ›'), findsOneWidget);
      expect(find.text('收起更多'), findsNothing);
      expect(find.text('优先级 高'), findsOneWidget);
      expect(find.text('备注'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);

      await tester.tap(find.text('创建待办'));
      await tester.pumpAndSettle();

      final row = (await db.select(db.todos).get()).single;
      expect(row.summary, '整理报告');
      expect(row.priority, 3);
      expect(row.description, '补充说明');
      expect(row.dueHasTime, isTrue);
      expect(row.dueDate?.year, today.year);
      expect(row.dueDate?.month, today.month);
      expect(row.dueDate?.day, today.day);
      final reminders = await db.select(db.reminders).get();
      expect(reminders, hasLength(1));
      expect(reminders.single.parentType, 'todo');
      expect(reminders.single.parentId, row.id);
    });

    r9TestWidgets('L2 advanced fields keep every summary chip and value', (
      tester,
    ) async {
      final db = await pumpR9App(tester, desktop: true);
      await db.into(db.tags).insert(TagsCompanion.insert(name: '工作'));
      await db.into(db.tags).insert(TagsCompanion.insert(name: '紧急'));
      await tester.pumpAndSettle();
      final calendarId = await defaultCalendarId(db);

      await updateR9Query(
        tester,
        db,
        quickAddFrom(
          'dayspark://quick-add?type=todo&date=2026-12-08'
          '&due=2026-12-08T09:00:00.000&dueHasTime=true&priority=3'
          '&tags=1,2&notes=详细说明&location=办公室'
          '&calendarId=$calendarId&recurring=FREQ%3DWEEKLY'
          '&summary=完整任务',
        ),
      );
      expect(find.byType(R9ComposerSurface), findsOneWidget);
      expect(find.text('收起更多'), findsOneWidget);

      await tester.tap(find.text('收起更多'));
      await tester.pumpAndSettle();
      expect(find.text('优先级 高'), findsOneWidget);
      expect(find.text('重复 每周'), findsOneWidget);
      expect(find.text('2 个标签'), findsOneWidget);
      expect(find.text('备注'), findsOneWidget);
      expect(find.text('地点 办公室'), findsOneWidget);
      expect(find.textContaining('日历 Personal'), findsOneWidget);

      // Tapping a read-only summary chip reopens L2 without losing values.
      await tester.tap(find.text('优先级 高'));
      await tester.pumpAndSettle();
      expect(find.text('收起更多'), findsOneWidget);
      await tester.tap(find.text('收起更多'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('创建待办'));
      await tester.pumpAndSettle();

      final row = (await db.select(db.todos).get()).single;
      expect(row.summary, '完整任务');
      expect(row.priority, 3);
      expect(row.description, '详细说明');
      expect(row.rrule, isNotNull);
      expect(row.dueHasTime, isTrue);
      expect(row.dueDate, DateTime(2026, 12, 8, 9));
      expect(row.calendarId, calendarId);
      final links = await db.select(db.todoTags).get();
      expect(links.map((link) => link.tagId).toSet(), {1, 2});
    });
  });
}
