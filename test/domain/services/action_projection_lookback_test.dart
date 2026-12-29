import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/services/action_projection_query.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  late AppDatabase db;
  late int calendarId;
  final today = DateTime(2026, 10, 6);

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = (await db.select(db.calendars).getSingle()).id;
  });
  tearDown(() => db.close());

  Future<int> createDailySeries({required DateTime anchor}) => RecordScope.run(
    db,
    (tx) => TodoWriter.create(
      db,
      tx,
      TodosCompanion.insert(
        calendarId: calendarId,
        summary: 'Daily Habit',
        rrule: Value(
          RecurrenceSpec.parse(
            anchor: RecurrenceAnchor(
              source: RecurrenceAnchorSource.due,
              value: LocalDate(anchor.year, anchor.month, anchor.day),
            ),
            timeZone: 'Asia/Shanghai',
            rrule: 'FREQ=DAILY',
          ).rule.canonical,
        ),
      ),
      recurrenceSpec: RecurrenceSpec.parse(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(anchor.year, anchor.month, anchor.day),
        ),
        timeZone: 'Asia/Shanghai',
        rrule: 'FREQ=DAILY',
      ),
    ),
  );

  test('compute respects a 7-day lookback for missed occurrences', () async {
    await createDailySeries(anchor: today.subtract(const Duration(days: 40)));

    final wide = await ActionProjectionQuery.fetch(db, date: today);
    final narrow = await ActionProjectionQuery.fetch(
      db,
      date: today,
      overdueLookbackDays: 7,
    );

    expect(wide.missedTaskInstances, hasLength(30));
    expect(narrow.missedTaskInstances, hasLength(7));
    // Missed instances sort newest first.
    expect(
      narrow.missedTaskInstances.first.occurrenceId,
      'v2:DATE:2026-10-05',
    );
    expect(
      narrow.missedTaskInstances.last.occurrenceId,
      'v2:DATE:2026-09-29',
    );
  });

  test('compute bounds ordinary overdue to-dos by the lookback window',
      () async {
    final recentId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Recent overdue',
            dueDate: Value(DateTime(2026, 10, 3)),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Old overdue',
            dueDate: Value(DateTime(2026, 8, 20)),
          ),
        );

    final narrow = await ActionProjectionQuery.fetch(
      db,
      date: today,
      overdueLookbackDays: 7,
    );
    expect(narrow.overdueTodos.map((t) => t.id), [recentId]);

    final wide = await ActionProjectionQuery.fetch(
      db,
      date: today,
      overdueLookbackDays: 90,
    );
    expect(wide.overdueTodos, hasLength(2));
  });

  test('compute ignores a non-positive lookback by falling back to 30 days',
      () async {
    await createDailySeries(anchor: today.subtract(const Duration(days: 40)));
    final data = await ActionProjectionQuery.fetch(
      db,
      date: today,
      overdueLookbackDays: 0,
    );
    expect(data.missedTaskInstances, hasLength(30));
  });

  test('fetch keeps recurring subtasks completed today in completedTodayTaskInstances',
      () async {
    final parentId = await RecordScope.run(
      db,
      (tx) => TodoWriter.create(
        db,
        tx,
        TodosCompanion.insert(calendarId: calendarId, summary: 'Parent'),
      ),
    );
    final spec = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.due,
        value: LocalDate(today.year, today.month, today.day),
      ),
      timeZone: 'Asia/Shanghai',
      rrule: 'FREQ=DAILY',
    );
    final subtaskId = await RecordScope.run(
      db,
      (tx) => TodoWriter.create(
        db,
        tx,
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: 'Recurring subtask',
          parentId: Value(parentId),
          rrule: Value(spec.rule.canonical),
        ),
        recurrenceSpec: spec,
      ),
    );
    final subtask = await (db.select(db.todos)
          ..where((t) => t.id.equals(subtaskId)))
        .getSingle();
    await db
        .into(db.taskInstanceStates)
        .insert(
          TaskInstanceStatesCompanion.insert(
            syncId: 'state-subtask-1',
            todoSyncId: subtask.syncId!,
            todoId: Value(subtaskId),
            occurrenceId: 'v2:DATE:2026-10-06',
            status: const Value('completed'),
            completedAt: Value(DateTime(2026, 10, 6, 9, 30)),
            updatedAt: Value(DateTime(2026, 10, 6, 9, 30)),
          ),
        );

    final data = await ActionProjectionQuery.fetch(db, date: today);
    expect(
      data.completedTodayTaskInstances.map((i) => i.todo.id),
      contains(subtaskId),
    );
  });
}
