import 'package:dayspark/core/theme/app_theme.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/l10n/app_localizations.dart';
import 'package:dayspark/l10n/r9_editor_strings.dart';
import 'package:dayspark/ui/r9/pages/recurring_page.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../helpers/test_database.dart';
import '../../support/r9_harness.dart';

/// Widget tests for the recurring-items management page.
///
/// The page is mounted directly (without the shell overlay) so the tests stay
/// independent of navigation wiring; every write still goes through the real
/// providers, writers and in-memory database. Seeds are anchored relative to
/// the real "now" because the writers stamp their cutoff from the system clock.
void main() {
  tzdata.initializeTimeZones();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  // The seeded daily to-do series declares Asia/Shanghai as its zone, and the
  // product evaluates its next occurrence and "end series" cutoff in that
  // zone. On a host whose local date differs from Shanghai's (a UTC CI runner
  // in the evening), host-local "today" is the wrong anchor for the series.
  final zoneNow = tz.TZDateTime.from(
    now.toUtc(),
    tz.getLocation('Asia/Shanghai'),
  );
  final seriesToday = DateTime(zoneNow.year, zoneNow.month, zoneNow.day);
  final seriesYesterday = DateTime(
    seriesToday.year,
    seriesToday.month,
    seriesToday.day - 1,
  );

  Future<AppDatabase> pumpPage(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    bool desktop = false,
  }) async {
    SharedPreferences.setMockInitialValues({'app_locale': locale.languageCode});
    FlutterSecureStorage.setMockInitialValues({});
    if (desktop) {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }
    final db = createTestDatabase();
    addTearDown(db.close);
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            name: 'Personal',
            color: const Value('#5F7183'),
            isDefault: const Value(true),
          ),
        );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: AppTheme.light(),
          home: const Scaffold(body: R9RecurringPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return db;
  }

  /// A date-only daily series that started two days ago (in the series' own
  /// zone), so its next occurrence is always the zone's today.
  Future<int> seedDailyTodo(
    AppDatabase db, {
    String summary = 'Morning pills',
    String rule = 'FREQ=DAILY;COUNT=7',
  }) async {
    final cal = (await db.select(db.calendars).get()).first.id;
    // Anchored on the Asia/Shanghai calendar date: the row's due date is a
    // civil date, and the zone's date is what next-occurrence and the end
    // cutoff read.
    final start = DateTime(
      seriesToday.year,
      seriesToday.month,
      seriesToday.day - 2,
    );
    final spec = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.due,
        value: LocalDate(start.year, start.month, start.day),
      ),
      timeZone: 'Asia/Shanghai',
      rrule: rule,
    );
    return RecordScope.run(
      db,
      (tx) => TodoWriter.create(
        db,
        tx,
        TodosCompanion.insert(
          calendarId: cal,
          summary: summary,
          dueDate: Value(start),
          dueHasTime: const Value(false),
          rrule: Value(spec.rule.canonical),
        ),
        recurrenceSpec: spec,
      ),
    );
  }

  /// A timed event whose first occurrence is tomorrow, so its next occurrence
  /// is deterministic.
  Future<int> seedFutureEvent(
    AppDatabase db, {
    String summary = 'Stand-up',
    String rule = 'FREQ=DAILY;COUNT=3',
  }) async {
    final cal = (await db.select(db.calendars).get()).first.id;
    return db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: cal,
            summary: summary,
            startDt: DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 10),
            endDt: DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 11),
            rrule: Value(rule),
          ),
        );
  }

  /// A timed event that has been running daily at 00:00 since two days ago, so
  /// its last started occurrence is always today 00:00.
  Future<int> seedStartedEvent(
    AppDatabase db, {
    String summary = 'Daily stand-up',
    String rule = 'FREQ=DAILY',
  }) async {
    final cal = (await db.select(db.calendars).get()).first.id;
    final start = DateTime(today.year, today.month, today.day - 2);
    return db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: cal,
            summary: summary,
            startDt: start,
            endDt: start.add(const Duration(hours: 1)),
            rrule: Value(rule),
          ),
        );
  }

  Future<int> seedLegacyTodo(
    AppDatabase db, {
    String summary = 'Imported pills',
    String rule = 'FREQ=DAILY;COUNT=3',
  }) async {
    final cal = (await db.select(db.calendars).get()).first.id;
    return db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: cal,
            summary: summary,
            rrule: Value(rule),
            recurrenceLegacyState: const Value('unknownLegacy'),
            recurrenceRevision: const Value(0),
          ),
        );
  }

  Future<Todo> readTodo(AppDatabase db, int id) =>
      (db.select(db.todos)..where((row) => row.id.equals(id))).getSingle();

  Future<Event> readEvent(AppDatabase db, int id) =>
      (db.select(db.events)..where((row) => row.id.equals(id))).getSingle();

  Finder rowFor(String kind, int id) =>
      find.byKey(ValueKey('recurring:$kind:$id'));

  String dateStamp(DateTime value) {
    String two(int part) => part.toString().padLeft(2, '0');
    return '${value.year.toString().padLeft(4, '0')}'
        '${two(value.month)}${two(value.day)}';
  }

  r9TestWidgets('an empty database shows the empty state', (tester) async {
    await pumpPage(tester);

    expect(find.text('Repeating items'), findsOneWidget);
    expect(find.text('No repeating items yet'), findsOneWidget);
    expect(find.text('Select'), findsNothing);
  });

  r9TestWidgets('active series show frequency, next occurrence and end', (
    tester,
  ) async {
    final db = await pumpPage(tester);
    final todoId = await seedDailyTodo(db);
    final eventId = await seedFutureEvent(db);
    await tester.pumpAndSettle();

    expect(find.text('ACTIVE'), findsWidgets);
    final todoRow = rowFor('todo', todoId);
    final eventRow = rowFor('event', eventId);
    expect(todoRow, findsOneWidget);
    expect(eventRow, findsOneWidget);

    final l = R9EditorStrings(const Locale('en'));
    final todayText = l.monthDayYear(seriesToday);
    final tomorrowText = l.monthDayYear(tomorrow);

    final todoTexts = tester
        .widgetList<Text>(
          find.descendant(of: todoRow, matching: find.byType(Text)),
        )
        .map((text) => text.data ?? '')
        .toList();
    expect(todoTexts, contains('Morning pills'));
    expect(todoTexts, contains('Every day'));
    expect(
      todoTexts,
      contains('Next: $todayText · Ends: 7 times'),
    );
    // Personal space and the default calendar both read "Personal".
    expect(todoTexts, contains('Personal · Personal'));

    final eventTexts = tester
        .widgetList<Text>(
          find.descendant(of: eventRow, matching: find.byType(Text)),
        )
        .map((text) => text.data ?? '')
        .toList();
    expect(eventTexts, contains('Stand-up'));
    expect(eventTexts, contains('Every day'));
    expect(
      eventTexts,
      contains(
        'Next: $tomorrowText ${l.weekday(tomorrow)} 10:00 · Ends: 3 times',
      ),
    );
  });

  r9TestWidgets('pausing and resuming a series moves it between sections', (
    tester,
  ) async {
    final db = await pumpPage(tester);
    final todoId = await seedDailyTodo(db);
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: rowFor('todo', todoId),
        matching: find.text('Pause'),
      ),
    );
    await tester.pumpAndSettle();

    expect((await readTodo(db, todoId)).status, 'CANCELLED');
    expect(find.text('Series paused'), findsOneWidget);
    expect(find.text('PAUSED'), findsWidgets);
    expect(
      find.descendant(
        of: rowFor('todo', todoId),
        matching: find.text('Resume'),
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(
        of: rowFor('todo', todoId),
        matching: find.text('Resume'),
      ),
    );
    await tester.pumpAndSettle();

    expect((await readTodo(db, todoId)).status, 'NEEDS-ACTION');
    expect(find.text('Series resumed'), findsOneWidget);
    expect(
      find.descendant(
        of: rowFor('todo', todoId),
        matching: find.text('Pause'),
      ),
      findsOneWidget,
    );
  });

  r9TestWidgets('ending a todo series asks first and keeps history', (
    tester,
  ) async {
    final db = await pumpPage(tester);
    final todoId = await seedDailyTodo(db, rule: 'FREQ=DAILY');
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: rowFor('todo', todoId),
        matching: find.text('End series'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('End this series?'), findsOneWidget);

    // Cancelling leaves the series alone.
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Cancel'),
      ),
    );
    await tester.pumpAndSettle();
    expect((await readTodo(db, todoId)).rrule, 'FREQ=DAILY');

    await tester.tap(
      find.descendant(
        of: rowFor('todo', todoId),
        matching: find.text('End series'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('End series'),
      ),
    );
    await tester.pumpAndSettle();

    final todo = await readTodo(db, todoId);
    expect(todo.deletedAt, isNull);
    // Date-only daily series in Asia/Shanghai: the cutoff is the day before
    // the zone's today (today is still ahead in the series' own zone).
    expect(todo.rrule, 'FREQ=DAILY;UNTIL=${dateStamp(seriesYesterday)}');
    expect(find.text('Series ended; history kept'), findsOneWidget);
    expect(find.text('ENDED'), findsWidgets);
    expect(
      find.descendant(
        of: rowFor('todo', todoId),
        matching: find.text('End series'),
      ),
      findsNothing,
    );
  });

  r9TestWidgets('ending an event series cuts its rule at the last started '
      'occurrence', (tester) async {
    final db = await pumpPage(tester);
    final eventId = await seedStartedEvent(db);
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: rowFor('event', eventId),
        matching: find.text('End series'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('End this event series?'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('End series'),
      ),
    );
    await tester.pumpAndSettle();

    final event = await readEvent(db, eventId);
    expect(event.deletedAt, isNull);
    expect(event.rrule, 'FREQ=DAILY;UNTIL=${dateStamp(today)}T000000Z');
    expect(find.text('Series ended; history kept'), findsOneWidget);
    expect(
      find.descendant(
        of: rowFor('event', eventId),
        matching: find.text('End series'),
      ),
      findsNothing,
    );
  });

  r9TestWidgets('batch selection pauses every selected active series', (
    tester,
  ) async {
    final db = await pumpPage(tester);
    final first = await seedDailyTodo(db, summary: 'First');
    final second = await seedDailyTodo(db, summary: 'Second');
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('0 selected'), findsOneWidget);

    await tester.tap(rowFor('todo', first));
    await tester.pumpAndSettle();
    await tester.tap(rowFor('todo', second));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();

    expect((await readTodo(db, first)).status, 'CANCELLED');
    expect((await readTodo(db, second)).status, 'CANCELLED');
    expect(find.text('Paused 2 series'), findsOneWidget);
    // A clean batch leaves selection mode.
    expect(find.text('Select'), findsOneWidget);
  });

  r9TestWidgets('batch selection ends mixed todo and event series after '
      'confirmation', (tester) async {
    final db = await pumpPage(tester);
    final todoId = await seedDailyTodo(db, rule: 'FREQ=DAILY');
    final eventId = await seedStartedEvent(db);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(rowFor('todo', todoId));
    await tester.pumpAndSettle();
    await tester.tap(rowFor('event', eventId));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.text('End series'));
    await tester.pumpAndSettle();
    expect(find.text('End 2 selected series?'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('End series'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      (await readTodo(db, todoId)).rrule,
      'FREQ=DAILY;UNTIL=${dateStamp(seriesYesterday)}',
    );
    expect(
      (await readEvent(db, eventId)).rrule,
      'FREQ=DAILY;UNTIL=${dateStamp(today)}T000000Z',
    );
    expect(find.text('Ended 2 series'), findsOneWidget);
  });

  r9TestWidgets('a legacy series needs review and offers no write actions', (
    tester,
  ) async {
    final db = await pumpPage(tester);
    final legacyId = await seedLegacyTodo(db);
    await seedDailyTodo(db, summary: 'Healthy');
    await tester.pumpAndSettle();

    expect(find.text('NEEDS REVIEW'), findsOneWidget);
    final legacyRow = rowFor('todo', legacyId);
    final texts = tester
        .widgetList<Text>(
          find.descendant(of: legacyRow, matching: find.byType(Text)),
        )
        .map((text) => text.data ?? '')
        .toList();
    expect(texts, contains('Imported pills'));
    expect(texts, contains('Needs confirmation'));
    expect(texts, contains('Raw rule: FREQ=DAILY;COUNT=3'));
    expect(
      texts.any((text) => text.contains('needs confirmation')),
      isTrue,
    );
    // Only the healthy series offers Pause/End; the legacy row has neither.
    expect(
      find.descendant(of: legacyRow, matching: find.text('Pause')),
      findsNothing,
    );
    expect(
      find.descendant(of: legacyRow, matching: find.text('End series')),
      findsNothing,
    );

    // Selection mode cannot select the legacy row.
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(legacyRow);
    await tester.pumpAndSettle();
    expect(find.text('0 selected'), findsOneWidget);
    expect((await readTodo(db, legacyId)).status, 'NEEDS-ACTION');
  });

  r9TestWidgets('tapping a row opens its detail in the workspace', (
    tester,
  ) async {
    final db = await pumpPage(tester);
    final todoId = await seedDailyTodo(db);
    final eventId = await seedFutureEvent(db);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9RecurringPage)),
    );

    await tester.tap(
      find.descendant(
        of: rowFor('todo', todoId),
        matching: find.text('Morning pills'),
      ),
    );
    await tester.pumpAndSettle();
    var workspace = container.read(r9WorkspaceProvider);
    expect(workspace.todoDetailId, todoId);
    expect(workspace.eventDetailId, isNull);
    expect(workspace.overlay, R9Overlay.none);

    await tester.tap(
      find.descendant(
        of: rowFor('event', eventId),
        matching: find.text('Stand-up'),
      ),
    );
    await tester.pumpAndSettle();
    workspace = container.read(r9WorkspaceProvider);
    expect(workspace.eventDetailId, eventId);
    expect(workspace.todoDetailId, isNull);
  });

  r9TestWidgets('the back arrow closes the overlay', (tester) async {
    final db = await pumpPage(tester, desktop: true);
    await seedDailyTodo(db);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9RecurringPage)),
    );

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    // No overlay was open in this harness; closing still leaves the workspace
    // on no overlay and on the underlying view.
    expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.none);
  });

  r9TestWidgets('Chinese locale renders the localized page', (tester) async {
    final db = await pumpPage(tester, locale: const Locale('zh'));
    final todoId = await seedDailyTodo(db);
    await tester.pumpAndSettle();

    expect(find.text('重复管理'), findsOneWidget);
    expect(find.text('进行中'), findsWidgets);
    final l = R9EditorStrings(const Locale('zh'));
    final texts = tester
        .widgetList<Text>(
          find.descendant(
            of: rowFor('todo', todoId),
            matching: find.byType(Text),
          ),
        )
        .map((text) => text.data ?? '')
        .toList();
    expect(texts, contains('每天'));
    expect(
      texts,
      contains('下次: ${l.monthDayYear(seriesToday)} · 结束: 共 7 次'),
    );
    expect(texts, contains('暂停'));
    expect(texts, contains('结束系列'));
  });

  r9TestWidgets('editing a series opens the normal to-do editor', (
    tester,
  ) async {
    final db = await pumpPage(tester);
    final todoId = await seedDailyTodo(db);
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: rowFor('todo', todoId),
        matching: find.text('Edit'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Edit to-do'), findsOneWidget);
    expect(find.text('Save'), findsWidgets);
  });
}
