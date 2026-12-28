import 'dart:convert';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/recurring_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/records/writers/event_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/services/recurring_overview.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rrule/rrule.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  late AppDatabase db;
  late int calendarId;
  late ProviderContainer container;

  Future<void> waitUntil(bool Function() condition) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await pumpEventQueue(times: 5);
    }
  }

  Future<void> clearOutbox() => db.delete(db.syncOutbox).go();

  Future<List<SyncOutboxEntry>> outboxOf(String type) async {
    final rows = await db.select(db.syncOutbox).get();
    return rows.where((row) => row.type == type).toList();
  }

  Future<Todo> readTodo(int id) =>
      (db.select(db.todos)..where((row) => row.id.equals(id))).getSingle();

  Future<Event> readEvent(int id) =>
      (db.select(db.events)..where((row) => row.id.equals(id))).getSingle();

  Future<int> createSeries({
    String summary = 'Morning pills',
    required DateTime start,
    bool dueHasTime = true,
    String rule = 'FREQ=DAILY;COUNT=7',
    String timeZone = 'Asia/Shanghai',
    String? spaceId,
  }) async {
    final local = start.toLocal();
    final anchorValue = dueHasTime
        ? LocalDateTime(
            local.year,
            local.month,
            local.day,
            local.hour,
            local.minute,
            0,
          )
        : LocalDate(local.year, local.month, local.day);
    final spec = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.due,
        value: anchorValue,
      ),
      timeZone: timeZone,
      rrule: rule,
    );
    return RecordScope.run(
      db,
      (tx) => TodoWriter.create(
        db,
        tx,
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: summary,
          dueDate: Value(start),
          dueHasTime: Value(dueHasTime),
          rrule: Value(spec.rule.canonical),
          spaceId: spaceId == null ? const Value.absent() : Value(spaceId),
        ),
        recurrenceSpec: spec,
      ),
    );
  }

  Future<int> createEvent({
    String summary = 'Stand-up',
    required DateTime start,
    bool isAllDay = false,
    required String rrule,
    String? exdates,
  }) async {
    final end = isAllDay
        ? start.add(const Duration(days: 1))
        : start.add(const Duration(hours: 1));
    return RecordScope.run(
      db,
      (tx) => EventWriter.create(
        db,
        tx,
        EventsCompanion.insert(
          calendarId: calendarId,
          summary: summary,
          startDt: start,
          endDt: end,
          isAllDay: Value(isAllDay),
          rrule: Value(rrule),
          exdates: exdates == null ? const Value.absent() : Value(exdates),
        ),
      ),
    );
  }

  Future<int> insertLegacyTodo({String summary = 'Imported series'}) => db
      .into(db.todos)
      .insert(
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: summary,
          rrule: const Value('FREQ=DAILY;COUNT=3'),
          recurrenceLegacyState: const Value('unknownLegacy'),
          recurrenceRevision: const Value(0),
        ),
      );

  RecurringSeriesItem itemOf(RecurringOverview overview, int todoId) =>
      overview.items.singleWhere(
        (item) => item.kind == RecurringKind.todo && item.id == todoId,
      );

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            name: 'Personal',
            color: const Value('#5F7183'),
          ),
        );
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  group('recurringOverviewProvider', () {
    test('streams the overview and refreshes after a pause write', () async {
      final start = DateTime(2026, 12, 1, 9);
      final todoId = await createSeries(start: start);
      await clearOutbox();
      final now = DateTime(2026, 12, 2, 8);
      final sub = container.listen(
        recurringOverviewProvider(now),
        (_, _) {},
      );
      addTearDown(sub.close);

      await waitUntil(
        () => container.read(recurringOverviewProvider(now)).hasValue,
      );
      var overview = container.read(recurringOverviewProvider(now)).value!;
      expect(overview.items, hasLength(1));
      expect(itemOf(overview, todoId).status, RecurringStatus.active);

      await container.read(setTodoSeriesPausedProvider)(
        todoId: todoId,
        paused: true,
      );

      await waitUntil(
        () =>
            container
                .read(recurringOverviewProvider(now))
                .value
                ?.items
                .single
                .status ==
            RecurringStatus.paused,
      );
      overview = container.read(recurringOverviewProvider(now)).value!;
      expect(itemOf(overview, todoId).status, RecurringStatus.paused);
      expect(overview.pausedCount, 1);
    });

    test('shows a seeded event series and a legacy todo together', () async {
      final eventId = await createEvent(
        start: DateTime(2026, 12, 1, 10),
        rrule: 'FREQ=DAILY;COUNT=3',
      );
      final legacyId = await insertLegacyTodo();
      final now = DateTime(2026, 12, 2, 8);
      final sub = container.listen(recurringOverviewProvider(now), (_, _) {});
      addTearDown(sub.close);

      await waitUntil(
        () => container.read(recurringOverviewProvider(now)).hasValue,
      );
      final overview = container.read(recurringOverviewProvider(now)).value!;
      expect(overview.items, hasLength(2));
      expect(
        overview.items.any(
          (item) =>
              item.kind == RecurringKind.event &&
              item.id == eventId &&
              item.status == RecurringStatus.active,
        ),
        isTrue,
      );
      expect(
        overview.items.any(
          (item) =>
              item.kind == RecurringKind.todo &&
              item.id == legacyId &&
              item.status == RecurringStatus.needsConfirmation,
        ),
        isTrue,
      );
      expect(overview.hasSelectable, isTrue);
    });
  });

  group('setTodoSeriesPausedProvider', () {
    test('pausing writes CANCELLED through the writer and outbox', () async {
      final todoId = await createSeries(start: DateTime(2026, 12, 1, 9));
      final before = await readTodo(todoId);
      await clearOutbox();

      await container.read(setTodoSeriesPausedProvider)(
        todoId: todoId,
        paused: true,
      );

      final after = await readTodo(todoId);
      expect(after.status, 'CANCELLED');
      expect(after.rrule, before.rrule);
      expect(after.recurrenceRevision, before.recurrenceRevision);
      expect(after.syncId, before.syncId);
      final ops = await outboxOf(RecordType.todo.wireName);
      expect(ops, hasLength(1));
      expect(ops.single.op, OpType.upsert.name);
      expect(ops.single.recordId, after.syncId);
      final payload = jsonDecode(ops.single.payloadJson!) as Map<String, dynamic>;
      expect(payload['status'], 'CANCELLED');
      final spec = payload['recurrenceSpec'] as Map<String, dynamic>;
      expect(spec['rrule'], before.rrule);
      expect(payload['recurrenceRevision'], before.recurrenceRevision);
    });

    test('resuming writes NEEDS-ACTION and keeps the rule', () async {
      final todoId = await createSeries(start: DateTime(2026, 12, 1, 9));
      await container.read(setTodoSeriesPausedProvider)(
        todoId: todoId,
        paused: true,
      );
      final paused = await readTodo(todoId);
      await clearOutbox();

      await container.read(setTodoSeriesPausedProvider)(
        todoId: todoId,
        paused: false,
      );

      final resumed = await readTodo(todoId);
      expect(resumed.status, 'NEEDS-ACTION');
      expect(resumed.rrule, paused.rrule);
      expect(resumed.recurrenceRevision, paused.recurrenceRevision);
      final ops = await outboxOf(RecordType.todo.wireName);
      expect(ops, hasLength(1));
      final payload = jsonDecode(ops.single.payloadJson!) as Map<String, dynamic>;
      expect(payload['status'], 'NEEDS-ACTION');
    });

    test('pausing an already paused series is a no-op', () async {
      final todoId = await createSeries(start: DateTime(2026, 12, 1, 9));
      await container.read(setTodoSeriesPausedProvider)(
        todoId: todoId,
        paused: true,
      );
      await clearOutbox();

      await container.read(setTodoSeriesPausedProvider)(
        todoId: todoId,
        paused: true,
      );

      expect((await readTodo(todoId)).status, 'CANCELLED');
      expect(await outboxOf(RecordType.todo.wireName), isEmpty);
    });

    test('refuses a legacy series without writing anything', () async {
      final legacyId = await insertLegacyTodo();
      await clearOutbox();

      await expectLater(
        container.read(setTodoSeriesPausedProvider)(
          todoId: legacyId,
          paused: true,
        ),
        throwsA(isA<StateError>()),
      );

      final todo = await readTodo(legacyId);
      expect(todo.status, 'NEEDS-ACTION');
      expect(todo.recurrenceLegacyState, 'unknownLegacy');
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test('refuses a non-recurring todo', () async {
      final plainId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'One-off',
            ),
          );
      await clearOutbox();

      await expectLater(
        container.read(setTodoSeriesPausedProvider)(
          todoId: plainId,
          paused: true,
        ),
        throwsA(isA<StateError>()),
      );
      expect((await readTodo(plainId)).status, 'NEEDS-ACTION');
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test('refuses a completed series', () async {
      final todoId = await createSeries(start: DateTime(2026, 12, 1, 9));
      await (db.update(db.todos)..where((row) => row.id.equals(todoId)))
          .write(const TodosCompanion(status: Value('COMPLETED')));
      await clearOutbox();

      await expectLater(
        container.read(setTodoSeriesPausedProvider)(
          todoId: todoId,
          paused: true,
        ),
        throwsA(isA<StateError>()),
      );
      expect((await readTodo(todoId)).status, 'COMPLETED');
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });
  });

  group('endEventSeriesProvider', () {
    test('cuts an unbounded timed event at the last started occurrence', () async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final start = DateTime(
        today.year,
        today.month,
        today.day - 2,
        10,
      );
      final eventId = await createEvent(
        start: start,
        rrule: 'FREQ=DAILY',
        exdates: DateTime(
          today.year,
          today.month,
          today.day - 1,
          10,
        ).toIso8601String(),
      );
      await clearOutbox();

      final deleted = await container.read(endEventSeriesProvider)(
        eventId: eventId,
      );

      expect(deleted, isFalse);
      final event = await readEvent(eventId);
      expect(event.deletedAt, isNull);
      final expectedLast = now.isBefore(DateTime(today.year, today.month, today.day, 10))
          ? DateTime(today.year, today.month, today.day - 1, 10)
          : DateTime(today.year, today.month, today.day, 10);
      String two(int value) => value.toString().padLeft(2, '0');
      final stamp =
          '${expectedLast.year.toString().padLeft(4, '0')}'
          '${two(expectedLast.month)}${two(expectedLast.day)}T'
          '${two(expectedLast.hour)}${two(expectedLast.minute)}'
          '${two(expectedLast.second)}Z';
      expect(event.rrule, 'FREQ=DAILY;UNTIL=$stamp');
      // EXDATE is preserved; the rule stays parseable and keeps history.
      expect(event.exdates, contains('10:00:00'));
      final rule = RecurrenceRule.fromString('RRULE:${event.rrule}');
      expect(rule.frequency, Frequency.daily);
      expect(rule.until, DateTime.utc(expectedLast.year, expectedLast.month, expectedLast.day, 10));
      final occurrences = rule
          .getInstances(start: DateTime.utc(start.year, start.month, start.day, 10))
          .toList();
      expect(occurrences.last, DateTime.utc(expectedLast.year, expectedLast.month, expectedLast.day, 10));
      // Every occurrence is at or before the cutoff.
      expect(occurrences.every((o) => !o.isAfter(rule.until!)), isTrue);

      final ops = await outboxOf(RecordType.event.wireName);
      expect(ops, hasLength(1));
      expect(ops.single.op, OpType.upsert.name);
      expect(ops.single.recordId, event.syncId);
      final payload = jsonDecode(ops.single.payloadJson!) as Map<String, dynamic>;
      expect(payload['rrule'], event.rrule);
      expect(payload['exdates'], event.exdates);
    });

    test('cuts an all-day event with a DATE UNTIL', () async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final start = DateTime(today.year, today.month, today.day - 2);
      final eventId = await createEvent(
        start: start,
        isAllDay: true,
        rrule: 'FREQ=DAILY;COUNT=10',
      );
      await clearOutbox();

      final deleted = await container.read(endEventSeriesProvider)(
        eventId: eventId,
      );

      expect(deleted, isFalse);
      final event = await readEvent(eventId);
      String two(int value) => value.toString().padLeft(2, '0');
      final stamp =
          '${today.year.toString().padLeft(4, '0')}'
          '${two(today.month)}${two(today.day)}';
      expect(event.rrule, 'FREQ=DAILY;UNTIL=$stamp');
      final rule = RecurrenceRule.fromString('RRULE:${event.rrule}');
      expect(rule.count, isNull);
      expect(rule.until, DateTime.utc(today.year, today.month, today.day));
      final ops = await outboxOf(RecordType.event.wireName);
      expect(ops, hasLength(1));
      expect(ops.single.op, OpType.upsert.name);
    });

    test('cuts a bounded event that already ended instead of trashing it', () async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      // A COUNT=2 series that finished months ago: the last occurrence is far
      // outside the lookback window of an unbounded rule.
      final start = DateTime(today.year - 1, 3, 1, 10);
      final eventId = await createEvent(
        start: start,
        rrule: 'FREQ=DAILY;COUNT=2',
      );
      await clearOutbox();

      final deleted = await container.read(endEventSeriesProvider)(
        eventId: eventId,
      );

      expect(deleted, isFalse);
      final event = await readEvent(eventId);
      expect(event.deletedAt, isNull);
      expect(event.rrule, 'FREQ=DAILY;UNTIL=${start.year}0302T100000Z');
      final ops = await outboxOf(RecordType.event.wireName);
      expect(ops, hasLength(1));
      expect(ops.single.op, OpType.upsert.name);
    });

    test('moves an event with no started occurrence to Trash', () async {
      final now = DateTime.now();
      final tomorrow = DateTime(now.year, now.month, now.day + 1, 10);
      final eventId = await createEvent(
        start: tomorrow,
        rrule: 'FREQ=DAILY;COUNT=3',
      );
      await clearOutbox();

      final deleted = await container.read(endEventSeriesProvider)(
        eventId: eventId,
      );

      expect(deleted, isTrue);
      final event = await readEvent(eventId);
      expect(event.deletedAt, isNotNull);
      expect(event.rrule, 'FREQ=DAILY;COUNT=3');
      final ops = await outboxOf(RecordType.event.wireName);
      expect(ops, hasLength(1));
      expect(ops.single.op, OpType.delete.name);
    });

    test('refuses an unsupported rule without writing', () async {
      final now = DateTime.now();
      final eventId = await createEvent(
        start: DateTime(now.year, now.month, now.day - 1, 10),
        rrule: 'FREQ=SECONDLY',
      );
      await clearOutbox();

      await expectLater(
        container.read(endEventSeriesProvider)(eventId: eventId),
        throwsA(isA<StateError>()),
      );
      final event = await readEvent(eventId);
      expect(event.rrule, 'FREQ=SECONDLY');
      expect(event.deletedAt, isNull);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test('refuses a non-recurring event', () async {
      final now = DateTime.now();
      final eventId = await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calendarId,
              summary: 'One-off',
              startDt: DateTime(now.year, now.month, now.day, 10),
              endDt: DateTime(now.year, now.month, now.day, 11),
            ),
          );
      await clearOutbox();

      await expectLater(
        container.read(endEventSeriesProvider)(eventId: eventId),
        throwsA(isA<StateError>()),
      );
      expect((await readEvent(eventId)).deletedAt, isNull);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });
  });

  group('batchRecurringActionProvider', () {
    test('pause continues past a refused item and reports it', () async {
      final todoId = await createSeries(start: DateTime(2026, 12, 1, 9));
      final legacyId = await insertLegacyTodo();
      await clearOutbox();
      final rows = await db.select(db.todos).get();
      final overview = buildRecurringOverview(
        todos: rows,
        instanceStates: const [],
        events: const [],
        now: DateTime(2026, 12, 2, 8),
      );
      final items = [
        itemOf(overview, todoId),
        itemOf(overview, legacyId),
      ];

      final outcome = await container.read(batchRecurringActionProvider)(
        items: items,
        action: RecurringAction.pause,
      );

      expect(outcome.succeeded, 1);
      expect(outcome.failed, 1);
      expect(outcome.deleted, 0);
      expect(outcome.hasFailures, isTrue);
      expect(outcome.failedKeys, {'todo:$legacyId'});
      expect((await readTodo(todoId)).status, 'CANCELLED');
      expect((await readTodo(legacyId)).status, 'NEEDS-ACTION');
      final ops = await outboxOf(RecordType.todo.wireName);
      expect(ops, hasLength(1));
      expect(ops.single.recordId, (await readTodo(todoId)).syncId);
    });

    test('resume restores paused to-dos', () async {
      final first = await createSeries(
        summary: 'First',
        start: DateTime(2026, 12, 1, 9),
      );
      final second = await createSeries(
        summary: 'Second',
        start: DateTime(2026, 12, 1, 10),
      );
      await container.read(setTodoSeriesPausedProvider)(
        todoId: first,
        paused: true,
      );
      await container.read(setTodoSeriesPausedProvider)(
        todoId: second,
        paused: true,
      );
      await clearOutbox();
      final rows = await db.select(db.todos).get();
      final overview = buildRecurringOverview(
        todos: rows,
        instanceStates: const [],
        events: const [],
        now: DateTime(2026, 12, 2, 8),
      );

      final outcome = await container.read(batchRecurringActionProvider)(
        items: [
          itemOf(overview, first),
          itemOf(overview, second),
        ],
        action: RecurringAction.resume,
      );

      expect(outcome.succeeded, 2);
      expect(outcome.failed, 0);
      expect(outcome.hasFailures, isFalse);
      expect(outcome.failedKeys, isEmpty);
      expect((await readTodo(first)).status, 'NEEDS-ACTION');
      expect((await readTodo(second)).status, 'NEEDS-ACTION');
      expect(await outboxOf(RecordType.todo.wireName), hasLength(2));
    });

    test('pause refuses event items', () async {
      final eventId = await createEvent(
        start: DateTime(2026, 12, 1, 10),
        rrule: 'FREQ=DAILY',
      );
      await clearOutbox();
      final rows = await db.select(db.events).get();
      final overview = buildRecurringOverview(
        todos: const [],
        instanceStates: const [],
        events: rows,
        now: DateTime(2026, 12, 2, 8),
      );

      final outcome = await container.read(batchRecurringActionProvider)(
        items: overview.items,
        action: RecurringAction.pause,
      );

      expect(outcome.succeeded, 0);
      expect(outcome.failed, 1);
      expect(outcome.failedKeys, {'event:$eventId'});
      expect((await readEvent(eventId)).rrule, 'FREQ=DAILY');
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test('end cuts a todo series and an event series together', () async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      // The to-do series declares Asia/Shanghai as its zone, so "today" for
      // its cutoff is the zone's calendar date, not the host's (a UTC runner
      // in the evening is already on the next day in Shanghai).
      final zoneNow = tz.TZDateTime.from(
        now.toUtc(),
        tz.getLocation('Asia/Shanghai'),
      );
      final seriesToday = DateTime(zoneNow.year, zoneNow.month, zoneNow.day);
      final todoId = await createSeries(
        summary: 'Date series',
        start: DateTime(
          seriesToday.year,
          seriesToday.month,
          seriesToday.day - 2,
        ),
        dueHasTime: false,
        rule: 'FREQ=DAILY',
      );
      final eventId = await createEvent(
        start: DateTime(today.year, today.month, today.day - 2),
        isAllDay: true,
        rrule: 'FREQ=DAILY',
      );
      await clearOutbox();
      final todos = await db.select(db.todos).get();
      final events = await db.select(db.events).get();
      final overview = buildRecurringOverview(
        todos: todos,
        instanceStates: const [],
        events: events,
        now: now,
      );
      final items = overview.items
          .where((item) => item.kind == RecurringKind.todo && item.id == todoId || item.kind == RecurringKind.event && item.id == eventId)
          .toList();
      expect(items, hasLength(2));

      final outcome = await container.read(batchRecurringActionProvider)(
        items: items,
        action: RecurringAction.end,
      );

      expect(outcome.succeeded, 2);
      expect(outcome.failed, 0);
      expect(outcome.deleted, 0);
      String two(int value) => value.toString().padLeft(2, '0');
      final seriesYesterday = DateTime(
        seriesToday.year,
        seriesToday.month,
        seriesToday.day - 1,
      );
      final todo = await readTodo(todoId);
      final spec = TodoRecurrence.fromTodo(todo).spec!;
      expect(
        spec.rule.canonical,
        'FREQ=DAILY;UNTIL=${seriesYesterday.year.toString().padLeft(4, '0')}${two(seriesYesterday.month)}${two(seriesYesterday.day)}',
      );
      expect(todo.deletedAt, isNull);
      final event = await readEvent(eventId);
      expect(
        event.rrule,
        'FREQ=DAILY;UNTIL=${today.year.toString().padLeft(4, '0')}${two(today.month)}${two(today.day)}',
      );
      expect(event.deletedAt, isNull);
      final todoOps = await outboxOf(RecordType.todo.wireName);
      final eventOps = await outboxOf(RecordType.event.wireName);
      expect(todoOps.where((op) => op.op == OpType.upsert.name), hasLength(1));
      expect(eventOps.where((op) => op.op == OpType.upsert.name), hasLength(1));
    });
  });
}
