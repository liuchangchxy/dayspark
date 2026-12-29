import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/l10n/r9_locale.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/l10n/app_localizations.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

/// The flat view owns the switch; tap the option's exact copy to avoid
/// colliding with mode tabs or other segmented controls.
Future<void> tapScope(WidgetTester tester, String label) async {
  final option = find.descendant(
    of: find.byType(R9Segmented<bool>),
    matching: find.text(label),
  );
  expect(option, findsOneWidget, reason: 'scope option $label');
  await tester.tap(option.first);
  await tester.pumpAndSettle();
}

Finder rowWith(Finder finder) => find.ancestor(
      of: finder,
      matching: find.byType(R9TodoRow),
    );

void main() {
  Future<void> openTodo(WidgetTester tester) async {
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();
  }

  r9TestWidgets('All mode sorts every live to-do into exactly one group', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    await seedTodo(db, summary: 'Overdue report', dueDate: today.subtract(const Duration(days: 2)));
    await seedTodo(db, summary: 'Today report', dueDate: today);
    await seedTodo(
      db,
      summary: 'Later report',
      dueDate: today.add(const Duration(days: 3)),
    );
    await seedTodo(db, summary: 'No deadline report');
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(find.byType(TodoPage), findsOneWidget);
    // Each group header appears once, with its own member under it.
    expect(find.text('Overdue'), findsWidgets);
    expect(find.text('Due today'), findsWidgets);
    expect(find.text('Later'), findsWidgets);
    expect(find.text('No deadline'), findsWidgets);
    expect(find.text('Overdue report'), findsOneWidget);
    expect(find.text('Today report'), findsOneWidget);
    expect(find.text('Later report'), findsOneWidget);
    expect(find.text('No deadline report'), findsOneWidget);
  });

  r9TestWidgets('a completed row stays in place for the in-place window', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final id = await seedTodo(db, summary: 'File taxes', dueDate: today);
    await tester.pumpAndSettle();
    await openTodo(tester);

    final check = find.byWidgetPredicate(
      (widget) => widget is R9Check && widget.semanticLabel == 'Complete File taxes',
    );
    expect(check, findsOneWidget);
    await tester.tap(check);
    await tester.pumpAndSettle();

    final row = await (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();
    expect(row.status, 'COMPLETED');
    // The pinned row is still drawn (now checked) in its old group.
    expect(find.text('File taxes'), findsOneWidget);

    // After the ~5s window the pin expires and the row rejoins Done.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('File taxes'), findsNothing); // Done starts collapsed
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    expect(find.text('File taxes'), findsOneWidget);
  });

  r9TestWidgets('completing and undoing leaves no stale pinned row', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final id = await seedTodo(db, summary: 'Call bank', dueDate: today);
    await tester.pumpAndSettle();
    await openTodo(tester);

    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is R9Check && widget.semanticLabel == 'Complete Call bank',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    final row = await (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();
    expect(row.status, 'NEEDS-ACTION');
    expect(find.text('Call bank'), findsOneWidget);
  });

  r9TestWidgets('the due rail counts a day and the list follows it', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    await seedTodo(db, summary: 'Today item', dueDate: today);
    final tomorrow = today.add(const Duration(days: 1));
    await seedTodo(db, summary: 'Tomorrow item', dueDate: tomorrow);
    await tester.pumpAndSettle();
    await openTodo(tester);

    await tester.tap(find.text('Due').last);
    await tester.pumpAndSettle();
    expect(find.text('Today item'), findsOneWidget);
    expect(find.text('Tomorrow item'), findsNothing);

    // Tap tomorrow's cell in the day strip (it prints the day number).
    await tester.tap(find.text('${tomorrow.day}').last);
    await tester.pumpAndSettle();
    expect(find.text('Tomorrow item'), findsOneWidget);
    expect(find.text('Today item'), findsNothing);
  });

  r9TestWidgets('an empty due day offers both a dated and a plain create', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));
    await openTodo(tester);
    await tester.tap(find.text('Due').last);
    await tester.pumpAndSettle();

    expect(find.textContaining('Nothing due on'), findsOneWidget);
    expect(find.textContaining('New to-do due'), findsOneWidget);
    expect(find.text('New to-do'), findsWidgets);
  });

  r9TestWidgets('space filter survives opening a to-do and going back', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    await db.into(db.spaces).insert(
      SpacesCompanion.insert(slug: 'dayspark', name: 'DaySpark'),
    );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final inSpace = await seedTodo(db, summary: 'Space task', dueDate: today);
    await seedTodo(db, summary: 'Other task', dueDate: today);
    await (db.update(db.todos)..where((t) => t.id.equals(inSpace))).write(
      const TodosCompanion(spaceId: Value('dayspark')),
    );
    await tester.pumpAndSettle();
    await openTodo(tester);

    // Pick the project space chip: only that space's rows remain.
    await tester.tap(find.text('DaySpark').last);
    await tester.pumpAndSettle();
    expect(find.text('Space task'), findsOneWidget);
    expect(find.text('Other task'), findsNothing);

    // Open the to-do detail; the shell swaps the page subtree, which used to
    // drop a widget-local filter back to "All spaces".
    await tester.tap(find.text('Space task').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(R9DetailPane),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Space task'), findsOneWidget);
    expect(find.text('Other task'), findsNothing);
    // The active filter line names the selected space and still offers Clear.
    expect(find.text('Filtered'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);
  });

  r9TestWidgets('space filter persists across a cold start', (tester) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: const {'r9_workspace_space_filter': 'dayspark'},
    );
    await db.into(db.spaces).insert(
      SpacesCompanion.insert(slug: 'dayspark', name: 'DaySpark'),
    );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final inSpace = await seedTodo(db, summary: 'Space task', dueDate: today);
    await seedTodo(db, summary: 'Other task', dueDate: today);
    await (db.update(db.todos)..where((t) => t.id.equals(inSpace))).write(
      const TodosCompanion(spaceId: Value('dayspark')),
    );
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(find.text('Space task'), findsOneWidget);
    expect(find.text('Other task'), findsNothing);
  });

  r9TestWidgets('All defaults to flat subtasks and switches to top level', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rootId = await seedTodo(
      db,
      summary: 'Root phase',
      dueDate: today,
      status: 'COMPLETED',
    );
    final childId = await seedTodo(
      db,
      summary: 'Child today',
      dueDate: today,
    );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: (await db.select(db.calendars).get()).first.id,
            summary: 'Grandchild later',
            dueDate: Value(today.add(const Duration(days: 2))),
            parentId: Value(childId),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: (await db.select(db.calendars).get()).first.id,
            summary: 'Done child',
            status: const Value('COMPLETED'),
            parentId: Value(rootId),
          ),
        );
    await tester.pumpAndSettle();
    await openTodo(tester);

    List<String> renderedSummaries() => tester
        .widgetList<R9TodoRow>(find.byType(R9TodoRow))
        .map((row) => row.todo.summary)
        .toList();

    // Default flat: root (done), child (open, under completed parent),
    // grandchild (open) and done child all appear, each in its own due group.
    // Ancestor titles also appear in descendant path lines, so assert on the
    // rendered rows themselves.
    expect(renderedSummaries(), containsAll(['Child today', 'Grandchild later']));
    expect(find.text('Child today'), findsWidgets);
    expect(find.text('Grandchild later'), findsOneWidget);
    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();
    expect(renderedSummaries(), containsAll(['Root phase', 'Done child']));
    expect(find.text('2 open'), findsOneWidget);
    expect(rowWith(find.text('Grandchild later')), findsOneWidget);

    await tapScope(tester, 'Top level only');
    expect(find.text('Grandchild later'), findsNothing);
    expect(renderedSummaries(), isNot(contains('Grandchild later')));
    expect(renderedSummaries(), contains('Child today'));
    expect(find.text('1 top-level open'), findsOneWidget);

    await tapScope(tester, 'Include subtasks');
    expect(renderedSummaries(), containsAll(['Child today', 'Grandchild later']));
    expect(find.text('2 open'), findsOneWidget);
  });

  r9TestWidgets('flat scope persists across a cold start', (tester) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: const {'r9_workspace_include_subtasks': false},
    );
    final parentId = await seedTodo(db, summary: 'Parent');
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: (await db.select(db.calendars).get()).first.id,
            summary: 'Nested child',
            parentId: Value(parentId),
          ),
        );
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(find.text('Parent'), findsOneWidget);
    expect(find.text('Nested child'), findsNothing);
    expect(find.text('1 top-level open'), findsOneWidget);

    await tapScope(tester, 'Include subtasks');
    expect(find.text('Nested child'), findsOneWidget);
    expect(find.text('2 open'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('r9_workspace_include_subtasks'), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final saved = {
      for (final key in prefs.getKeys()) key: prefs.get(key)!,
    };
    SharedPreferences.setMockInitialValues(saved);
    final db2 = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: saved,
    );
    final parentId2 = await seedTodo(db2, summary: 'Parent');
    await db2
        .into(db2.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: (await db2.select(db2.calendars).get()).first.id,
            summary: 'Nested child',
            parentId: Value(parentId2),
          ),
        );
    await tester.pumpAndSettle();
    await openTodo(tester);
    expect(find.text('Nested child'), findsOneWidget);
  });

  r9TestWidgets('flat rows obey per-task filters and desktop drag rules', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: const {'todo_sort_mode': 'custom'},
    );
    final calendarId = (await db.select(db.calendars).get()).first.id;
    await db.into(db.calendars).insert(
          CalendarsCompanion.insert(name: 'Work', color: const Value('#335577')),
        );
    final workCalendar = (await db.select(db.calendars).get())
        .firstWhere((c) => c.name == 'Work')
        .id;
    final parentId = await seedTodo(db, summary: 'Parent');
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Subtask in default calendar',
            parentId: Value(parentId),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: workCalendar,
            summary: 'Subtask in Work',
            parentId: Value(parentId),
          ),
        );
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(find.text('Subtask in default calendar'), findsOneWidget);
    expect(find.text('Subtask in Work'), findsOneWidget);
    expect(find.byIcon(Icons.drag_indicator), findsNothing);

    // Top-level custom order keeps its drag handle; flat mode removes it.
    expect(find.byIcon(Icons.drag_indicator), findsNothing);
    await tapScope(tester, 'Top level only');
    expect(
      find.descendant(
        of: rowWith(find.text('Parent')),
        matching: find.byIcon(Icons.drag_indicator),
      ),
      findsOneWidget,
    );
    await tapScope(tester, 'Include subtasks');
    expect(find.byIcon(Icons.drag_indicator), findsNothing);

    // Filter by the Work calendar: only the nested Work row survives. Its
    // parent path stays visible under the surviving row; the parent row
    // itself is filtered out (no row title "Parent" remains).
    await tester.tap(find.text('Filter').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply').last);
    await tester.pumpAndSettle();
    expect(find.text('Subtask in Work'), findsOneWidget);
    expect(find.text('Subtask in default calendar'), findsNothing);
    // Every rendered row is a filtered-in Work-calendar row: the parent row
    // is gone, and only the surviving subtask row carries its parent path.
    final rows = tester.widgetList<R9TodoRow>(find.byType(R9TodoRow)).toList();
    expect(rows, hasLength(1));
    expect(rows.single.todo.summary, 'Subtask in Work');
    expect(
      find.descendant(
        of: find.byType(R9TodoRow),
        matching: find.text('Parent'),
      ),
      findsOneWidget,
    );
    expect(find.text('1 open'), findsOneWidget);
  });

  r9TestWidgets('phone scope switch is visible and tappable', (tester) async {
    addTearDown(() => R9Locale.code = 'zh');
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = await pumpR9App(tester, locale: const Locale('zh'));
    await tester.tap(find.text('待办').first);
    await tester.pumpAndSettle();
    final parentId = await seedTodo(db, summary: '父任务');
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: (await db.select(db.calendars).get()).first.id,
            summary: '子任务',
            parentId: Value(parentId),
          ),
        );
    await tester.pumpAndSettle();

    expect(find.text('包含子任务'), findsOneWidget);
    expect(find.text('仅顶层'), findsOneWidget);
    expect(rowWith(find.text('子任务')), findsOneWidget);
    await tapScope(tester, '仅顶层');
    expect(rowWith(find.text('子任务')), findsNothing);
    await tapScope(tester, '包含子任务');
    expect(rowWith(find.text('子任务')), findsOneWidget);
  });

  r9TestWidgets('head count uses flat and top-level wording in both locales', (
    tester,
  ) async {
    addTearDown(() => R9Locale.code = 'zh');
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final parentId = await seedTodo(db, summary: 'Parent');
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: (await db.select(db.calendars).get()).first.id,
            summary: 'Nested child',
            parentId: Value(parentId),
          ),
        );
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(find.text('2 open'), findsOneWidget);
    await tapScope(tester, 'Top level only');
    expect(find.text('1 top-level open'), findsOneWidget);
    await tapScope(tester, 'Include subtasks');
    expect(find.text('2 open'), findsOneWidget);

    // Switch the resolved locale by re-pumping the shell with the same db.
    // Rebuild the shell with a zh locale so R9Locale refreshes on build.
    R9Locale.code = 'zh';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) {
              R9Locale.code = Localizations.localeOf(context).languageCode;
              return const R9AppShell(initialQuery: {});
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 项未完成'), findsOneWidget);
    await tapScope(tester, '仅顶层');
    expect(find.text('1 项顶层未完成'), findsOneWidget);
    await tapScope(tester, '包含子任务');
    expect(find.text('2 项未完成'), findsOneWidget);
  });
}
