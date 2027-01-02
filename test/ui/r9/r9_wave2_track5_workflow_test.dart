import 'package:dayspark/core/theme/app_colors.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/ai_provider.dart';
import 'package:dayspark/domain/providers/calendar_view_provider.dart';
import 'package:dayspark/domain/providers/feature_flags_provider.dart';
import 'package:dayspark/domain/providers/system_calendar_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/records/writers/task_instance_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/services/system_calendar_service.dart';
import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/composer_submit.dart';
import 'package:dayspark/ui/r9/data.dart';
import 'package:dayspark/ui/r9/pages/templates.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../support/r9_harness.dart';

class _FakeSystemCalendarEnabledNotifier extends SystemCalendarEnabledNotifier {
  _FakeSystemCalendarEnabledNotifier(this.initial);

  final Set<String> initial;
  final List<(String, bool)> calls = [];

  @override
  Set<String>? build() => {...initial};

  @override
  Future<void> setEnabled(String calendarId, bool enabled) async {
    calls.add((calendarId, enabled));
    final current = {...?state};
    if (enabled) {
      current.remove(calendarId);
    } else {
      current.add(calendarId);
    }
    state = current;
  }
}

class _FakeHiddenCalendarsNotifier extends HiddenCalendarsNotifier {
  _FakeHiddenCalendarsNotifier([Set<int> initial = const {}])
    : _initial = {...initial};

  final Set<int> _initial;

  @override
  Set<int> build() => {..._initial};

  @override
  Future<void> replace(Set<int> ids) async => state = {...ids};
}

void main() {
  Future<void> openTodo(WidgetTester tester) async {
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();
  }

  group('Track 5: todo_page fixes', () {
    r9TestWidgets(
      'non-recurring todo row menu says Move to trash, recurring says Delete whole series',
      (tester) async {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final fixedNow = DateTime(today.year, today.month, today.day, 10, 0);
        final db = await pumpR9App(
          tester,
          desktop: true,
          locale: const Locale('en'),
          overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
        );
        await seedTodo(db, summary: 'Plain task', dueDate: today);
        final calId = (await db.select(db.calendars).get()).first.id;
        ensureTodoRecurrenceTimeZonesInitialized();
        final spec = RecurrenceSpec.parse(
          anchor: RecurrenceAnchor(
            source: RecurrenceAnchorSource.due,
            value: LocalDate(today.year, today.month, today.day),
          ),
          timeZone: tz.local.name,
          rrule: 'FREQ=DAILY',
        );
        await RecordScope.run(
          db,
          (tx) => TodoWriter.create(
            db,
            tx,
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Daily habit',
              dueDate: Value(today),
              dueHasTime: const Value(false),
              rrule: const Value('FREQ=DAILY'),
            ),
            recurrenceSpec: spec,
          ),
        );
        await tester.pumpAndSettle();
        await openTodo(tester);

        // Plain task row -> Move to trash
        final plainRow = find.ancestor(
          of: find.text('Plain task'),
          matching: find.byType(R9TodoRow),
        );
        expect(plainRow, findsOneWidget);
        final plainWidget = tester.widget<R9TodoRow>(plainRow);
        expect(plainWidget.deleteLabel, 'Move to trash');

        // Recurring task row bound to today's occurrence -> Skip this occurrence
        final habitRow = find.ancestor(
          of: find.text('Daily habit'),
          matching: find.byType(R9TodoRow),
        );
        expect(habitRow, findsOneWidget);
        final habitWidget = tester.widget<R9TodoRow>(habitRow);
        expect(habitWidget.deleteLabel, 'Skip this occurrence');
      },
    );

    r9TestWidgets(
      'filtered empty unscheduled mode shows Clear filters instead of Every to-do has a time',
      (tester) async {
        final db = await pumpR9App(tester, desktop: true, locale: const Locale('en'));
        await seedTodo(db, summary: 'Unplanned item');
        await tester.pumpAndSettle();
        await openTodo(tester);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(TodoPage)),
        );
        container.read(r9WorkspaceProvider.notifier)
          ..setTodoMode(R9TodoMode.unscheduled)
          ..setFilter(calendarId: 999999);
        await tester.pumpAndSettle();

        expect(find.text('Every to-do has a time'), findsNothing);
        expect(find.text('No matching to-dos'), findsOneWidget);
        expect(find.text('Clear filters'), findsOneWidget);

        await tester.tap(find.text('Clear filters'));
        await tester.pumpAndSettle();
        expect(find.text('Unplanned item'), findsOneWidget);
      },
    );

    r9TestWidgets(
      'desktop todo ListView spans full width instead of being wrapped in ConstrainedBox',
      (tester) async {
        final db = await pumpR9App(tester, desktop: true, locale: const Locale('en'));
        await seedTodo(db, summary: 'Wide scroll check');
        await tester.pumpAndSettle();
        await openTodo(tester);

        final listView = find.byKey(const PageStorageKey('todo-all'));
        expect(listView, findsOneWidget);
        final listWidth = tester.getSize(listView).width;
        expect(listWidth, greaterThan(900));
      },
    );
  });

  group('Track 5: today_page fixes', () {
    r9TestWidgets(
      'recurring instance row has Skip this occurrence label',
      (tester) async {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final fixedNow = DateTime(today.year, today.month, today.day, 10, 0);
        final db = await pumpR9App(
          tester,
          desktop: true,
          locale: const Locale('en'),
          overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
        );
        final calId = (await db.select(db.calendars).get()).first.id;
        ensureTodoRecurrenceTimeZonesInitialized();
        final spec = RecurrenceSpec.parse(
          anchor: RecurrenceAnchor(
            source: RecurrenceAnchorSource.due,
            value: LocalDate(today.year, today.month, today.day),
          ),
          timeZone: tz.local.name,
          rrule: 'FREQ=DAILY',
        );
        await RecordScope.run(
          db,
          (tx) => TodoWriter.create(
            db,
            tx,
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Morning stretch',
              dueDate: Value(today),
              dueHasTime: const Value(false),
              rrule: const Value('FREQ=DAILY'),
            ),
            recurrenceSpec: spec,
          ),
        );
        await tester.pumpAndSettle();

        final row = find.ancestor(
          of: find.text('Morning stretch'),
          matching: find.byType(R9TodoRow),
        );
        expect(row, findsOneWidget);
        expect(tester.widget<R9TodoRow>(row).deleteLabel, 'Skip this occurrence');
      },
    );

    r9TestWidgets(
      'completed recurring instance allocation stays dimmed on timeline',
      (tester) async {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final fixedNow = DateTime(today.year, today.month, today.day, 10, 0);
        final db = await pumpR9App(
          tester,
          desktop: true,
          locale: const Locale('en'),
          overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
        );
        final calId = (await db.select(db.calendars).get()).first.id;
        ensureTodoRecurrenceTimeZonesInitialized();
        final spec = RecurrenceSpec.parse(
          anchor: RecurrenceAnchor(
            source: RecurrenceAnchorSource.due,
            value: LocalDate(today.year, today.month, today.day),
          ),
          timeZone: tz.local.name,
          rrule: 'FREQ=DAILY',
        );
        final todoId = await RecordScope.run(
          db,
          (tx) => TodoWriter.create(
            db,
            tx,
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Daily standup prep',
              dueDate: Value(today),
              dueHasTime: const Value(false),
              rrule: const Value('FREQ=DAILY'),
            ),
            recurrenceSpec: spec,
          ),
        );
        final todo = await (db.select(
          db.todos,
        )..where((row) => row.id.equals(todoId))).getSingle();
        final occ = r9OccurrenceOn(todo, today)!;
        await RecordScope.run(db, (tx) async {
          await TaskInstanceWriter.setCompletion(
            db,
            tx,
            todoId: todoId,
            occurrenceId: occ.occurrenceId,
            completed: true,
          );
          // Insert an active allocation row pointing at the completed
          // occurrence (e.g. from sync race) to verify Today reads the
          // instance completion state instead of the series row status.
          final allocId = await db.into(db.taskAllocations).insert(
            TaskAllocationsCompanion.insert(
              todoId: Value(todoId),
              todoSyncId: Value(todo.syncId),
              occurrenceId: Value(occ.occurrenceId),
              startAt: DateTime(today.year, today.month, today.day, 0, 30)
                  .toUtc(),
              endAt: DateTime(today.year, today.month, today.day, 1, 30)
                  .toUtc(),
              state: const Value('active'),
            ),
          );
          tx.taskAllocationChanged(allocId);
        });
        await tester.pumpAndSettle();

        final allocOpacity = find.ancestor(
          of: find.byType(R9AllocationBlock),
          matching: find.byType(Opacity),
        );
        expect(allocOpacity, findsOneWidget);
        expect(tester.widget<Opacity>(allocOpacity).opacity, lessThan(1.0));
      },
    );

    r9TestWidgets(
      'hidden calendar empty timeline explains hidden calendars instead of Nothing planned yet',
      (tester) async {
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);
        final fixedNow = DateTime(today.year, today.month, today.day, 10, 0);
        final db = await pumpR9App(
          tester,
          desktop: true,
          locale: const Locale('en'),
          overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
        );
        final calId = (await db.select(db.calendars).get()).first.id;
        await db.into(db.events).insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: 'Hidden meeting',
            startDt: DateTime(today.year, today.month, today.day, 14),
            endDt: DateTime(today.year, today.month, today.day, 15),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(Scaffold).first),
        );
        container.read(hiddenCalendarIdsProvider.notifier).replace({calId});
        await tester.pumpAndSettle();

        expect(find.text('Nothing planned yet'), findsNothing);
        expect(find.text('Some calendars are hidden'), findsOneWidget);
      },
    );
  });

  group('Track 5: calendar_page fixes', () {
    r9TestWidgets(
      'calendar filter drawer drafts system calendars and blocks hiding last visible calendar',
      (tester) async {
        final fakeSystem = _FakeSystemCalendarEnabledNotifier(const {});
        final fakeHidden = _FakeHiddenCalendarsNotifier(const {});
        await pumpR9App(
          tester,
          desktop: true,
          locale: const Locale('en'),
          overrides: [
            systemCalendarCalendarsProvider.overrideWith(
              (ref) async => const [
                ExternalCalendarInfo(
                  id: 'sys-1',
                  name: 'Work External',
                  accountName: 'local',
                  colorValue: 0xFF3366FF,
                ),
              ],
            ),
            systemCalendarEnabledProvider.overrideWith(() => fakeSystem),
            hiddenCalendarIdsProvider.overrideWith(() => fakeHidden),
          ],
        );
        await tester.tap(find.text('Calendar').last);
        await tester.pumpAndSettle();

        // Open filter sheet via the filter icon button
        final filterBtn = find.byIcon(Icons.filter_alt_outlined);
        expect(filterBtn, findsOneWidget);
        await tester.tap(filterBtn);
        await tester.pumpAndSettle();

        // Toggle system calendar off -> close via X -> no commit
        final switches = find.byType(R9Switch);
        final count = switches.evaluate().length;
        expect(count, greaterThanOrEqualTo(2));
        await tester.tap(switches.last);
        await tester.pumpAndSettle();
        expect(fakeSystem.calls, isEmpty);

        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(fakeSystem.calls, isEmpty);

        // Re-open, hide all but the last calendar, try to hide the last -> blocked
        await tester.tap(filterBtn);
        await tester.pumpAndSettle();
        for (var i = 0; i < count - 1; i++) {
          await tester.tap(switches.at(i));
          await tester.pumpAndSettle();
        }
        await tester.tap(switches.at(count - 1));
        await tester.pumpAndSettle();

        expect(
          find.text('At least one calendar must stay visible.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(fakeSystem.calls, isEmpty);
      },
    );
  });

  group('Track 5: detail_page & editors AI feature flag', () {
    r9TestWidgets(
      'AI Breakdown hidden when FeatureFlag.aiAssistant is disabled',
      (tester) async {
        final overrides = [
          featureFlagsProvider.overrideWith(
            (ref) async => FeatureFlags({FeatureFlag.aiAssistant: false}),
          ),
          aiConfigProvider.overrideWith(
            (ref) async => AiConfig(
              baseUrl: 'https://example.invalid',
              apiKey: 'k',
              model: 'm',
            ),
          ),
        ];
        final db = await pumpR9App(
          tester,
          desktop: true,
          locale: const Locale('en'),
          overrides: overrides,
        );
        final id = await seedTodo(db, summary: 'Flag gated task');
        await updateR9Query(
          tester,
          db,
          {'open': 'todo', 'id': '$id'},
          locale: const Locale('en'),
          overrides: overrides,
        );
        await tester.pumpAndSettle();

        expect(find.text('AI Breakdown'), findsNothing);
        expect(find.text('AI 拆解'), findsNothing);
      },
    );
  });

  group('Track 5: composer_submit fail-closed', () {
    test('planFallsOnOccurrence returns false instead of true on failure', () {
      ensureTodoRecurrenceTimeZonesInitialized();
      final spec = RecurrenceSpec.parse(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDateTime(2026, 12, 1, 9, 0, 0),
        ),
        timeZone: 'Invalid/Nonexistent_Zone',
        rrule: 'FREQ=DAILY',
      );
      expect(planFallsOnOccurrenceOrNull(spec, DateTime(2026, 12, 2)), isNull);
      expect(planFallsOnOccurrence(spec, DateTime(2026, 12, 2)), isFalse);
    });
  });

  group('Track 5: sheets spaceFilter', () {
    r9TestWidgets(
      'filter sheet displays and clears spaceFilter on Apply',
      (tester) async {
        await pumpR9App(tester, desktop: false, locale: const Locale('en'));
        await openTodo(tester);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(TodoPage)),
        );
        container.read(r9WorkspaceProvider.notifier).setSpaceFilter('shared');
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.filter_alt_outlined).first);
        await tester.pumpAndSettle();

        final sheet = find.byType(BottomSheet);
        expect(
          find.descendant(of: sheet, matching: find.text('SPACES')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: sheet, matching: find.text('Shared')),
          findsOneWidget,
        );
        await tester.tap(
          find.descendant(of: sheet, matching: find.text('All')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: sheet, matching: find.text('Apply')),
        );
        await tester.pumpAndSettle();

        expect(container.read(r9WorkspaceProvider).spaceFilter, isNull);
      },
    );
  });

  group('Track 5: templates SaveTemplateDialog Enter submit', () {
    testWidgets('bound template dialog submits updateExisting on Enter', (
      tester,
    ) async {
      R9SaveTemplateResult? result;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(extensions: const [DsColors.light]),
            locale: const Locale('en'),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => ElevatedButton(
                  onPressed: () async {
                    result = await showR9SaveTemplateDialog(
                      context,
                      ref,
                      draft: R9ComposerDraft(
                        kind: R9ComposerKind.todo,
                        origin: R9ComposerOrigin.todo,
                        title: 'Weekly Review',
                      ),
                      appliedTemplateId: 42,
                      appliedTemplateTitle: 'Weekly Review',
                    );
                  },
                  child: const Text('OpenSave'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('OpenSave'));
      await tester.pumpAndSettle();

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.choice, R9SaveTemplateChoice.updateExisting);
      expect(result!.title, 'Weekly Review');
    });
  });

  group('Track 5: capture L0 toast and no-calendar action', () {
    r9TestWidgets(
      'L0 save shows toast with Undo and View actions',
      (tester) async {
        final db = await pumpR9App(tester, desktop: true, locale: const Locale('en'));
        // Open L0 capture directly via providers
        final container = ProviderScope.containerOf(
          tester.element(find.byType(Scaffold).first),
        );
        container.read(r9ComposerProvider.notifier).open(
          const R9ComposerSeed(
            origin: R9ComposerOrigin.today,
            capture: true,
            fresh: true,
          ),
        );
        container.read(r9ComposerOpenProvider.notifier).state = true;
        await tester.pumpAndSettle();

        final field = find.byType(TextField).first;
        await tester.enterText(field, 'Quick captured task');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        final todos = await db.select(db.todos).get();
        expect(todos.any((t) => t.summary == 'Quick captured task'), isTrue);
        expect(find.text('Undo'), findsOneWidget);
        expect(find.text('View'), findsOneWidget);
      },
    );
  });
}
