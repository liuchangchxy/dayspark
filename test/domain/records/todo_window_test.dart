import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/todo_occurrence.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  late AppDatabase db;
  late int calendarId;

  setUpAll(tzdata.initializeTimeZones);
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = (await db.select(db.calendars).getSingle()).id;
  });
  tearDown(() => db.close());

  Future<Todo> createSeries(RecurrenceSpec spec) async {
    final id = await RecordScope.run(
      db,
      (tx) => TodoWriter.create(
        db,
        tx,
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: 'series',
          rrule: Value(spec.rule.canonical),
        ),
        recurrenceSpec: spec,
      ),
    );
    return (db.select(db.todos)..where((row) => row.id.equals(id))).getSingle();
  }

  ProjectedTaskInstance dateInstance(Todo todo, DateTime day) =>
      ProjectedTaskInstance(
        todo: todo,
        occurrence: TodoOccurrence(
          todoSyncId: todo.syncId!,
          occurrenceId:
              'v2:DATE:${day.year.toString().padLeft(4, '0')}-'
              '${day.month.toString().padLeft(2, '0')}-'
              '${day.day.toString().padLeft(2, '0')}',
          nominalAnchor: LocalDate(day.year, day.month, day.day),
          resolvedStartInstant: null,
          timeZone: 'Asia/Shanghai',
        ),
        status: 'pending',
      );

  test('DATE lookback boundary moves with the configured window', () async {
    final spec = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.due,
        value: LocalDate(2026, 10, 1),
      ),
      timeZone: 'Asia/Shanghai',
      rrule: 'FREQ=DAILY',
    );
    final todo = await createSeries(spec);
    final actionDate = DateTime(2026, 10, 6);

    final within7 = dateInstance(todo, DateTime(2026, 9, 29)); // today - 7
    final outside7 = dateInstance(todo, DateTime(2026, 9, 28)); // today - 8

    expect(within7.isMissedWithin30Days(actionDate, lookbackDays: 7), isTrue);
    expect(within7.isEarlierMissed(actionDate, lookbackDays: 7), isFalse);
    expect(outside7.isMissedWithin30Days(actionDate, lookbackDays: 7), isFalse);
    expect(outside7.isEarlierMissed(actionDate, lookbackDays: 7), isTrue);

    // The same occurrence sits inside the default 30-day window.
    expect(outside7.isMissedWithin30Days(actionDate), isTrue);
    expect(outside7.isEarlierMissed(actionDate), isFalse);

    // A 90-day lookback reaches a 60-day-old occurrence.
    final old = dateInstance(todo, DateTime(2026, 8, 7));
    expect(old.isMissedWithin30Days(actionDate, lookbackDays: 90), isTrue);
    expect(old.isMissedWithin30Days(actionDate, lookbackDays: 30), isFalse);
    expect(old.isEarlierMissed(actionDate, lookbackDays: 30), isTrue);
  });

  test('DATE-TIME lookback boundary moves with the configured window', () async {
    final spec = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.start,
        value: LocalDateTime(2026, 9, 1, 9, 0, 0),
      ),
      timeZone: 'UTC',
      rrule: 'FREQ=DAILY',
    );
    final todo = await createSeries(spec);
    final actionDate = DateTime.utc(2026, 10, 6);
    final instant = DateTime.utc(2026, 9, 28, 9); // today - 8 days

    final instance = ProjectedTaskInstance(
      todo: todo,
      occurrence: TodoOccurrence(
        todoSyncId: todo.syncId!,
        occurrenceId: 'v1:DT:2026-09-28T09:00:00@UTC',
        nominalAnchor: LocalDateTime(2026, 9, 28, 9, 0, 0),
        resolvedStartInstant: instant,
        timeZone: 'UTC',
      ),
      status: 'pending',
    );

    expect(instance.isMissedWithin30Days(actionDate, lookbackDays: 7), isFalse);
    expect(instance.isEarlierMissed(actionDate, lookbackDays: 7), isTrue);
    expect(instance.isMissedWithin30Days(actionDate), isTrue);
    expect(instance.isEarlierMissed(actionDate), isFalse);
  });

  test('out-of-range lookback falls back to the default instead of throwing',
      () async {
    final spec = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.due,
        value: LocalDate(2026, 10, 1),
      ),
      timeZone: 'Asia/Shanghai',
      rrule: 'FREQ=DAILY',
    );
    final todo = await createSeries(spec);
    final actionDate = DateTime(2026, 10, 6);
    final tenDaysAgo = dateInstance(todo, DateTime(2026, 9, 26));

    expect(
      tenDaysAgo.isMissedWithin30Days(actionDate, lookbackDays: 0),
      isTrue,
      reason: '0 is clamped to the default 30-day lookback',
    );
    expect(
      tenDaysAgo.isMissedWithin30Days(actionDate, lookbackDays: -5),
      isTrue,
    );
  });

  test('loadOccurrencePage uses the configured lookback and upcoming windows',
      () async {
    final today = DateTime(2026, 10, 6);
    final anchor = today.subtract(const Duration(days: 40));
    final spec = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.due,
        value: LocalDate(anchor.year, anchor.month, anchor.day),
      ),
      timeZone: 'Asia/Shanghai',
      rrule: 'FREQ=DAILY',
    );
    final todo = await createSeries(spec);

    final page1 = await loadOccurrencePage(
      db,
      todo,
      historyPage: 1,
      anchorDate: today,
      lookbackDays: 7,
      upcomingDays: 7,
    );
    final page1Ids = page1.map((i) => i.occurrenceId).toSet();
    // Past: [today - 7, today) → 7 occurrences; future: [today, today + 8) → 8.
    expect(page1, hasLength(15));
    expect(page1Ids.any((id) => id.contains('2026-09-29')), isTrue);
    expect(page1Ids.any((id) => id.contains('2026-09-28')), isFalse);
    expect(page1Ids.any((id) => id.contains('2026-10-13')), isTrue);
    expect(page1Ids.any((id) => id.contains('2026-10-14')), isFalse);
    expect(page1.any((i) => i.isToday(today)), isTrue);

    final page2 = await loadOccurrencePage(
      db,
      todo,
      historyPage: 2,
      anchorDate: today,
      lookbackDays: 7,
      upcomingDays: 7,
    );
    final page2Ids = page2.map((i) => i.occurrenceId).toSet();
    expect(page2, hasLength(7));
    expect(page2Ids.any((id) => id.contains('2026-09-22')), isTrue);
    expect(page2Ids.any((id) => id.contains('2026-09-28')), isTrue);
    expect(page2Ids.any((id) => id.contains('2026-09-29')), isFalse);
    expect(page2Ids.intersection(page1Ids), isEmpty);
  });

  test('a year-long upcoming preview does not exceed the expansion limit',
      () async {
    final today = DateTime(2026, 10, 6);
    final anchor = today.subtract(const Duration(days: 40));
    final spec = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.due,
        value: LocalDate(anchor.year, anchor.month, anchor.day),
      ),
      timeZone: 'Asia/Shanghai',
      rrule: 'FREQ=DAILY',
    );
    final todo = await createSeries(spec);

    final page1 = await loadOccurrencePage(
      db,
      todo,
      historyPage: 1,
      anchorDate: today,
      lookbackDays: 30,
      upcomingDays: 365,
    );
    final page1Ids = page1.map((i) => i.occurrenceId).toSet();
    expect(page1Ids.any((id) => id.contains('2026-09-06')), isTrue);
    expect(page1Ids.any((id) => id.contains('2026-09-05')), isFalse);
    expect(page1Ids.any((id) => id.contains('2027-10-06')), isTrue);
    expect(page1Ids.any((id) => id.contains('2027-10-07')), isFalse);
    // 30 past days + 366 future days (today through today + 365 inclusive).
    expect(page1, hasLength(396));
  });
}
