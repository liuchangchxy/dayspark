import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/services/recurring_overview.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

/// Pure tests for [buildRecurringOverview]: no database, just hand-built row
/// snapshots. Instants are constructed in UTC so the expectations do not depend
/// on the machine's local zone; the series themselves live in Asia/Shanghai.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  final stamp = DateTime.utc(2026, 1, 1);

  Todo todoRow({
    int id = 1,
    String summary = 'Series',
    String status = 'NEEDS-ACTION',
    String? rrule,
    String? recurrenceAnchorSource,
    String? recurrenceValueType,
    String? recurrenceAnchorValue,
    String? recurrenceTimeZone,
    String? recurrenceRule,
    String? recurrenceLegacyState,
    int recurrenceRevision = 0,
    DateTime? deletedAt,
    int calendarId = 1,
    String? spaceId = 'personal',
    String? syncId,
  }) => Todo(
    id: id,
    calendarId: calendarId,
    summary: summary,
    priority: 0,
    status: status,
    rrule: rrule,
    recurrenceAnchorSource: recurrenceAnchorSource,
    recurrenceValueType: recurrenceValueType,
    recurrenceAnchorValue: recurrenceAnchorValue,
    recurrenceTimeZone: recurrenceTimeZone,
    recurrenceRule: recurrenceRule,
    recurrenceLegacyState: recurrenceLegacyState,
    recurrenceRevision: recurrenceRevision,
    percentComplete: 0,
    createdAt: stamp,
    updatedAt: stamp,
    deletedAt: deletedAt,
    sortOrder: 0,
    syncId: syncId,
    serverRev: 0,
    spaceId: spaceId,
  );

  /// A confirmed (knownZoned) Todo built from a real [RecurrenceSpec], so the
  /// stored columns always match what the writers produce.
  Todo knownTodo({
    int id = 1,
    String summary = 'Series',
    String status = 'NEEDS-ACTION',
    required RecurrenceAnchor anchor,
    String rule = 'FREQ=DAILY;COUNT=3',
    String timeZone = 'Asia/Shanghai',
    int revision = 1,
    DateTime? deletedAt,
    int calendarId = 1,
    String? spaceId = 'personal',
    String? syncId,
  }) {
    final spec = RecurrenceSpec.parse(
      anchor: anchor,
      timeZone: timeZone,
      rrule: rule,
    );
    return todoRow(
      id: id,
      summary: summary,
      status: status,
      rrule: spec.rule.canonical,
      recurrenceAnchorSource: anchor.source.name,
      recurrenceValueType: anchor.valueType.name,
      recurrenceAnchorValue: anchor.value.canonical,
      recurrenceTimeZone: timeZone,
      recurrenceRule: spec.rule.canonical,
      recurrenceLegacyState: 'knownZoned',
      recurrenceRevision: revision,
      deletedAt: deletedAt,
      calendarId: calendarId,
      spaceId: spaceId,
      syncId: syncId,
    );
  }

  Event eventRow({
    int id = 100,
    String summary = 'Event',
    required DateTime start,
    DateTime? end,
    bool isAllDay = false,
    String? rrule,
    String? exdates,
    DateTime? deletedAt,
    int calendarId = 2,
  }) => Event(
    id: id,
    calendarId: calendarId,
    summary: summary,
    startDt: start,
    endDt: end ?? start.add(const Duration(hours: 1)),
    isAllDay: isAllDay,
    rrule: rrule,
    exdates: exdates,
    deletedAt: deletedAt,
    createdAt: stamp,
    updatedAt: stamp,
    serverRev: 0,
  );

  TaskInstanceState stateRow({
    int id = 1,
    required String todoSyncId,
    int? todoId,
    required String occurrenceId,
    String status = 'completed',
  }) => TaskInstanceState(
    id: id,
    syncId: 'state-$id',
    todoSyncId: todoSyncId,
    todoId: todoId,
    occurrenceId: occurrenceId,
    status: status,
    updatedAt: stamp,
    serverRev: 0,
  );

  group('todo series', () {
    test('an empty snapshot builds an empty overview', () {
      final overview = buildRecurringOverview(
        todos: const [],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2),
      );
      expect(overview.isEmpty, isTrue);
      expect(overview.hasSelectable, isFalse);
      expect(overview.activeCount, 0);
      expect(overview.pausedCount, 0);
      expect(overview.needsReviewCount, 0);
      expect(overview.endedCount, 0);
    });

    test('a confirmed daily series reports next occurrence, count and actions', () {
      final todo = knownTodo(
        summary: 'Morning pills',
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDateTime(2026, 12, 1, 9, 0, 0),
        ),
        rule: 'FREQ=DAILY;COUNT=3',
        spaceId: 'work',
        calendarId: 7,
      );
      // 00:30 UTC on Dec 2 is 08:30 in Asia/Shanghai.
      final now = DateTime.utc(2026, 12, 2, 0, 30);

      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: now,
      );

      final item = overview.items.single;
      expect(item.kind, RecurringKind.todo);
      expect(item.id, todo.id);
      expect(item.title, 'Morning pills');
      expect(item.rawRule, 'FREQ=DAILY;COUNT=3');
      expect(item.status, RecurringStatus.active);
      expect(item.endCondition.kind, RecurringEndKind.count);
      expect(item.endCondition.count, 3);
      expect(item.spaceSlug, 'work');
      expect(item.calendarId, 7);
      expect(item.nextOccurrence, isNotNull);
      // Dec 2 09:00 Asia/Shanghai is 01:00 UTC.
      expect(item.nextOccurrence!.toUtc(), DateTime.utc(2026, 12, 2, 1));
      expect(item.nextHasTime, isTrue);
      expect(item.canPause, isTrue);
      expect(item.canResume, isFalse);
      expect(item.canEnd, isTrue);
      expect(item.canEdit, isTrue);
      expect(item.isSelectable, isTrue);
      expect(item.key, 'todo:${todo.id}');
      expect(overview.activeCount, 1);
      expect(overview.hasSelectable, isTrue);
    });

    test('a date-only series reports next at local midnight without a time', () {
      final todo = knownTodo(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=DAILY;UNTIL=20261205',
      );
      final now = DateTime.utc(2026, 12, 2, 0, 30);

      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: now,
      );

      final item = overview.items.single;
      expect(item.status, RecurringStatus.active);
      expect(item.endCondition.kind, RecurringEndKind.until);
      expect(item.endCondition.until, DateTime(2026, 12, 5));
      expect(item.nextOccurrence, DateTime(2026, 12, 2));
      expect(item.nextHasTime, isFalse);
    });

    test('a date-time UNTIL condition is shown in local time', () {
      final todo = knownTodo(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDateTime(2026, 12, 1, 9, 0, 0),
        ),
        rule: 'FREQ=DAILY;UNTIL=20261204T010000Z',
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );

      final item = overview.items.single;
      expect(item.status, RecurringStatus.active);
      expect(item.endCondition.kind, RecurringEndKind.until);
      expect(item.endCondition.until, DateTime.utc(2026, 12, 4, 1).toLocal());
    });

    test('completed and skipped occurrences are skipped when picking next', () {
      final todo = knownTodo(
        syncId: 'todo-sync-1',
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=DAILY;COUNT=5',
      );
      final states = [
        stateRow(
          id: 1,
          todoSyncId: 'todo-sync-1',
          todoId: todo.id,
          occurrenceId: 'v2:DATE:2026-12-02',
          status: 'completed',
        ),
        stateRow(
          id: 2,
          todoSyncId: 'todo-sync-1',
          todoId: todo.id,
          occurrenceId: 'v2:DATE:2026-12-03',
          status: 'skipped',
        ),
        // A pending state never hides an occurrence.
        stateRow(
          id: 3,
          todoSyncId: 'todo-sync-1',
          todoId: todo.id,
          occurrenceId: 'v2:DATE:2026-12-04',
          status: 'pending',
        ),
      ];

      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: states,
        events: const [],
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );

      final item = overview.items.single;
      expect(item.status, RecurringStatus.active);
      expect(item.nextOccurrence, DateTime(2026, 12, 4));
      expect(item.nextHasTime, isFalse);
    });

    test('states matched by todoId work when the series has no syncId yet', () {
      final todo = knownTodo(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=DAILY;COUNT=5',
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: [
          stateRow(
            todoSyncId: 'other-sync',
            todoId: todo.id,
            occurrenceId: 'v2:DATE:2026-12-02',
          ),
        ],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );
      expect(overview.items.single.nextOccurrence, DateTime(2026, 12, 3));
    });

    test('a bounded series with no occurrence left is ended', () {
      final todo = knownTodo(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=DAILY;COUNT=2',
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 10, 0, 30),
      );

      final item = overview.items.single;
      expect(item.status, RecurringStatus.ended);
      expect(item.endCondition.kind, RecurringEndKind.count);
      expect(item.endCondition.count, 2);
      expect(item.nextOccurrence, isNull);
      expect(item.canPause, isFalse);
      expect(item.canResume, isFalse);
      expect(item.canEnd, isFalse);
      expect(item.isSelectable, isFalse);
      expect(overview.endedCount, 1);
      expect(overview.activeCount, 0);
    });

    test('an UNTIL series is ended once the last day has passed', () {
      final todo = knownTodo(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=DAILY;UNTIL=20261203',
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 10, 0, 30),
      );
      expect(overview.items.single.status, RecurringStatus.ended);
      expect(overview.items.single.nextOccurrence, isNull);
    });

    test('a bounded date series is judged ended by its own zone, not the host', () {
      // 2026-12-02 21:30 UTC is already 2026-12-03 05:30 in Asia/Shanghai.
      // The series was cut at 2026-12-02 (the zone's last occurrence before
      // "today" in Shanghai); on a host already on Dec 3 it is ended, and on a
      // UTC host still on Dec 2 it must be ended too — the zone's date is what
      // the end-series cutoff used.
      final todo = knownTodo(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=DAILY;UNTIL=20261202',
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 21, 30),
      );
      expect(overview.items.single.status, RecurringStatus.ended);
      expect(overview.items.single.nextOccurrence, isNull);
    });

    test('a date series is still active while its zone has not reached the next day', () {
      // 2026-12-02 15:30 UTC is 23:30 on Dec 2 in Asia/Shanghai: the series is
      // due today in its zone, so it is still active even on a host whose
      // local date has already rolled over to Dec 3 (e.g. a host east of the
      // series' zone).
      final todo = knownTodo(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=DAILY;COUNT=3',
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 15, 30),
      );
      expect(overview.items.single.status, RecurringStatus.active);
    });

    test('a CANCELLED series is paused and can be resumed or ended', () {
      final todo = knownTodo(
        status: 'CANCELLED',
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=DAILY',
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );

      final item = overview.items.single;
      expect(item.status, RecurringStatus.paused);
      expect(item.endCondition.kind, RecurringEndKind.never);
      expect(item.nextOccurrence, DateTime(2026, 12, 2));
      expect(item.canPause, isFalse);
      expect(item.canResume, isTrue);
      expect(item.canEnd, isTrue);
      expect(item.isSelectable, isTrue);
      expect(overview.pausedCount, 1);
    });

    test('a whole-row COMPLETED series is ended and offers no actions', () {
      final todo = knownTodo(
        status: 'COMPLETED',
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=DAILY',
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );
      final item = overview.items.single;
      expect(item.status, RecurringStatus.ended);
      expect(item.nextOccurrence, isNull);
      expect(item.canPause, isFalse);
      expect(item.canResume, isFalse);
      expect(item.canEnd, isFalse);
    });

    test('an unknownLegacy rule needs confirmation and is never guessed', () {
      final todo = todoRow(
        summary: 'Imported pills',
        rrule: 'FREQ=DAILY;COUNT=3',
        recurrenceLegacyState: 'unknownLegacy',
        recurrenceRevision: 0,
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );

      final item = overview.items.single;
      expect(item.status, RecurringStatus.needsConfirmation);
      expect(item.rawRule, 'FREQ=DAILY;COUNT=3');
      expect(item.endCondition.kind, RecurringEndKind.unknown);
      expect(item.nextOccurrence, isNull);
      expect(item.nextHasTime, isFalse);
      expect(item.canPause, isFalse);
      expect(item.canResume, isFalse);
      expect(item.canEnd, isFalse);
      expect(item.canEdit, isFalse);
      expect(item.isSelectable, isFalse);
      expect(overview.needsReviewCount, 1);
      expect(overview.hasSelectable, isFalse);
    });

    test('a malformed knownZoned row needs confirmation', () {
      final todo = todoRow(
        rrule: 'FREQ=DAILY',
        recurrenceLegacyState: 'knownZoned',
        recurrenceRevision: 1,
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );
      final item = overview.items.single;
      expect(item.status, RecurringStatus.needsConfirmation);
      expect(item.endCondition.kind, RecurringEndKind.unknown);
      expect(item.canPause, isFalse);
      expect(item.canEnd, isFalse);
    });

    test('an unsupported rule is reported as unsupported', () {
      final todo = todoRow(
        rrule: 'FREQ=HOURLY;INTERVAL=2',
        recurrenceAnchorSource: 'due',
        recurrenceValueType: 'dateTime',
        recurrenceAnchorValue: '2026-12-01T09:00:00',
        recurrenceTimeZone: 'Asia/Shanghai',
        recurrenceRule: 'FREQ=HOURLY;INTERVAL=2',
        recurrenceLegacyState: 'knownZoned',
        recurrenceRevision: 1,
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );
      final item = overview.items.single;
      expect(item.status, RecurringStatus.unsupported);
      expect(item.endCondition.kind, RecurringEndKind.unknown);
      expect(item.nextOccurrence, isNull);
      expect(item.canPause, isFalse);
      expect(item.canEnd, isFalse);
      expect(overview.needsReviewCount, 1);
    });

    test('deleted and non-recurring rows are ignored', () {
      final deleted = knownTodo(
        id: 1,
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        deletedAt: stamp,
      );
      final plain = todoRow(id: 2, summary: 'One-off');
      final overview = buildRecurringOverview(
        todos: [deleted, plain],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );
      expect(overview.isEmpty, isTrue);
    });

    test('an unbounded series reports no end condition and never ends', () {
      final todo = knownTodo(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=WEEKLY;BYDAY=MO,WE',
      );
      final overview = buildRecurringOverview(
        todos: [todo],
        instanceStates: const [],
        events: const [],
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );
      final item = overview.items.single;
      expect(item.status, RecurringStatus.active);
      expect(item.endCondition.kind, RecurringEndKind.never);
      // 2026-12-02 is a Wednesday.
      expect(item.nextOccurrence, DateTime(2026, 12, 2));
      expect(item.nextHasTime, isFalse);
    });
  });

  group('event series', () {
    test('a daily event reports next occurrence and count', () {
      final event = eventRow(
        summary: 'Stand-up',
        start: DateTime(2026, 12, 1, 10),
        rrule: 'FREQ=DAILY;COUNT=3',
      );
      final overview = buildRecurringOverview(
        todos: const [],
        instanceStates: const [],
        events: [event],
        now: DateTime(2026, 12, 2, 8),
      );

      final item = overview.items.single;
      expect(item.kind, RecurringKind.event);
      expect(item.id, event.id);
      expect(item.title, 'Stand-up');
      expect(item.rawRule, 'FREQ=DAILY;COUNT=3');
      expect(item.status, RecurringStatus.active);
      expect(item.endCondition.kind, RecurringEndKind.count);
      expect(item.endCondition.count, 3);
      expect(item.nextOccurrence, DateTime(2026, 12, 2, 10));
      expect(item.nextHasTime, isTrue);
      expect(item.canPause, isFalse);
      expect(item.canResume, isFalse);
      expect(item.canEnd, isTrue);
      expect(item.canEdit, isTrue);
      expect(item.isSelectable, isTrue);
      expect(item.calendarId, 2);
    });

    test('EXDATEs are skipped when picking the next occurrence', () {
      final event = eventRow(
        start: DateTime(2026, 12, 1, 10),
        rrule: 'FREQ=DAILY',
        exdates: '2026-12-02T10:00:00.000',
      );
      final overview = buildRecurringOverview(
        todos: const [],
        instanceStates: const [],
        events: [event],
        now: DateTime(2026, 12, 2, 8),
      );
      expect(overview.items.single.nextOccurrence, DateTime(2026, 12, 3, 10));
      expect(overview.items.single.endCondition.kind, RecurringEndKind.never);
    });

    test('a bounded event with no occurrence left is ended', () {
      final event = eventRow(
        start: DateTime(2026, 12, 1, 10),
        rrule: 'FREQ=DAILY;COUNT=2',
      );
      final overview = buildRecurringOverview(
        todos: const [],
        instanceStates: const [],
        events: [event],
        now: DateTime(2026, 12, 10, 8),
      );
      final item = overview.items.single;
      expect(item.status, RecurringStatus.ended);
      expect(item.nextOccurrence, isNull);
      expect(item.canEnd, isFalse);
      expect(item.isSelectable, isFalse);
    });

    test('an all-day event reads a DATE UNTIL as a calendar day', () {
      final event = eventRow(
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 2),
        isAllDay: true,
        rrule: 'FREQ=DAILY;UNTIL=20261205',
      );
      final overview = buildRecurringOverview(
        todos: const [],
        instanceStates: const [],
        events: [event],
        now: DateTime(2026, 12, 2, 8),
      );
      final item = overview.items.single;
      expect(item.status, RecurringStatus.active);
      expect(item.endCondition.kind, RecurringEndKind.until);
      expect(item.endCondition.until, DateTime(2026, 12, 5));
      expect(item.nextOccurrence, DateTime(2026, 12, 2));
      expect(item.nextHasTime, isFalse);
    });

    test('a DATE-TIME UNTIL is shown as its local instant', () {
      final event = eventRow(
        start: DateTime(2026, 12, 1, 10),
        rrule: 'FREQ=DAILY;UNTIL=20261204T020000Z',
      );
      final overview = buildRecurringOverview(
        todos: const [],
        instanceStates: const [],
        events: [event],
        now: DateTime(2026, 12, 2, 8),
      );
      final item = overview.items.single;
      expect(item.endCondition.kind, RecurringEndKind.until);
      expect(item.endCondition.until, DateTime.utc(2026, 12, 4, 2).toLocal());
    });

    test('an RRULE: prefixed rule is accepted', () {
      final event = eventRow(
        start: DateTime(2026, 12, 1, 10),
        rrule: 'RRULE:FREQ=WEEKLY;COUNT=2',
      );
      final overview = buildRecurringOverview(
        todos: const [],
        instanceStates: const [],
        events: [event],
        now: DateTime(2026, 12, 2, 8),
      );
      final item = overview.items.single;
      expect(item.status, RecurringStatus.active);
      expect(item.endCondition.kind, RecurringEndKind.count);
      expect(item.nextOccurrence, DateTime(2026, 12, 8, 10));
    });

    test('a malformed or unsupported rule is unsupported and read-only', () {
      final broken = eventRow(
        id: 1,
        summary: 'Broken',
        start: DateTime(2026, 12, 1, 10),
        rrule: 'FREQ=NOPE',
      );
      final secondly = eventRow(
        id: 2,
        summary: 'Too fast',
        start: DateTime(2026, 12, 1, 10),
        rrule: 'FREQ=SECONDLY',
      );
      final overview = buildRecurringOverview(
        todos: const [],
        instanceStates: const [],
        events: [broken, secondly],
        now: DateTime(2026, 12, 2, 8),
      );
      expect(overview.items, hasLength(2));
      for (final item in overview.items) {
        expect(item.status, RecurringStatus.unsupported);
        expect(item.endCondition.kind, RecurringEndKind.unknown);
        expect(item.nextOccurrence, isNull);
        expect(item.canPause, isFalse);
        expect(item.canResume, isFalse);
        expect(item.canEnd, isFalse);
        expect(item.canEdit, isFalse);
      }
      expect(overview.needsReviewCount, 2);
    });

    test('deleted and non-recurring events are ignored', () {
      final deleted = eventRow(
        id: 1,
        start: DateTime(2026, 12, 1, 10),
        rrule: 'FREQ=DAILY',
        deletedAt: stamp,
      );
      final plain = eventRow(id: 2, start: DateTime(2026, 12, 1, 10));
      final overview = buildRecurringOverview(
        todos: const [],
        instanceStates: const [],
        events: [deleted, plain],
        now: DateTime(2026, 12, 2, 8),
      );
      expect(overview.isEmpty, isTrue);
    });
  });

  group('ordering and grouping', () {
    test('items sort by lifecycle, then next occurrence, then title', () {
      final ended = knownTodo(
        id: 1,
        summary: 'Ended',
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 11, 1),
        ),
        rule: 'FREQ=DAILY;COUNT=2',
      );
      final paused = knownTodo(
        id: 2,
        summary: 'Paused',
        status: 'CANCELLED',
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
      );
      final legacy = todoRow(
        id: 3,
        summary: 'Legacy',
        rrule: 'FREQ=DAILY',
        recurrenceLegacyState: 'unknownLegacy',
      );
      final later = knownTodo(
        id: 4,
        summary: 'Later',
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
        rule: 'FREQ=WEEKLY',
      );
      final soonerB = knownTodo(
        id: 5,
        summary: 'Beta',
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
      );
      final soonerA = knownTodo(
        id: 6,
        summary: 'Alpha',
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 1),
        ),
      );
      final event = eventRow(
        id: 7,
        summary: 'Event sooner',
        start: DateTime(2026, 12, 1, 10),
        rrule: 'FREQ=DAILY',
      );

      final overview = buildRecurringOverview(
        todos: [ended, paused, legacy, later, soonerB, soonerA],
        instanceStates: const [],
        events: [event],
        // Dec 2 00:30 Shanghai: the date-only series are next due Dec 2; the
        // event at 10:00 local is due Dec 2 10:00.
        now: DateTime.utc(2026, 12, 2, 0, 30),
      );

      final labels = overview.items
          .map((item) => '${item.kind.name}:${item.title}')
          .toList();
      final active = labels.where((label) => label.contains('Alpha') ||
          label.contains('Beta') ||
          label.contains('Event sooner') ||
          label.contains('Later'));
      expect(active, hasLength(4));
      // All four are active: the date-only "next" ties (Dec 2) fall back to
      // title, then the timed event (Dec 2 10:00) and the weekly series
      // (Dec 8) follow by their later next occurrence.
      expect(overview.items.first.status, RecurringStatus.active);
      expect(labels.last, 'todo:Ended');
      expect(labels[labels.length - 2], 'todo:Legacy');
      expect(labels[labels.length - 3], 'todo:Paused');
      final activeTitles = overview.active.map((item) => item.title).toList();
      expect(activeTitles, ['Alpha', 'Beta', 'Event sooner', 'Later']);
      expect(overview.activeCount, 4);
      expect(overview.pausedCount, 1);
      expect(overview.needsReviewCount, 1);
      expect(overview.endedCount, 1);
    });
  });
}
