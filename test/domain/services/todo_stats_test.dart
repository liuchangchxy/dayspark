import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/services/todo_stats.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late int calendarId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Default'));
  });

  tearDown(() async => db.close());

  Future<int> insertTodo({
    required String summary,
    DateTime? dueDate,
    DateTime? completedAt,
    String status = 'NEEDS-ACTION',
    String? rrule,
    DateTime? createdAt,
    DateTime? deletedAt,
    String? syncId,
    int? effortMinutes,
  }) => db
      .into(db.todos)
      .insert(
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: summary,
          dueDate: Value(dueDate),
          completedAt: Value(completedAt),
          status: Value(status),
          rrule: Value(rrule),
          createdAt: createdAt == null ? const Value.absent() : Value(createdAt),
          deletedAt: Value(deletedAt),
          syncId: Value(syncId),
          effortMinutes: Value(effortMinutes),
        ),
      );

  Future<void> insertOccurrence({
    required int todoId,
    required String todoSyncId,
    required String occurrenceId,
    DateTime? completedAt,
    String status = 'completed',
  }) => db
      .into(db.taskInstanceStates)
      .insert(
        TaskInstanceStatesCompanion.insert(
          syncId: '$todoSyncId|$occurrenceId',
          todoSyncId: todoSyncId,
          todoId: Value(todoId),
          occurrenceId: occurrenceId,
          status: Value(status),
          completedAt: Value(completedAt),
        ),
      );

  test('day period counts todo and occurrence completions', () async {
    final today = DateTime(2026, 12, 21);
    final doneToday = await insertTodo(
      summary: 'Done today',
      dueDate: today,
      completedAt: DateTime(2026, 12, 21, 9),
      status: 'COMPLETED',
    );
    await insertTodo(
      summary: 'Done yesterday',
      dueDate: DateTime(2026, 12, 20),
      completedAt: DateTime(2026, 12, 20, 9),
      status: 'COMPLETED',
    );
    await insertTodo(
      summary: 'Deleted',
      dueDate: today,
      completedAt: DateTime(2026, 12, 21, 10),
      status: 'COMPLETED',
      deletedAt: DateTime(2026, 12, 21, 11),
    );
    final seriesId = await insertTodo(
      summary: 'Daily',
      dueDate: today,
      rrule: 'FREQ=DAILY',
      syncId: 'series-sync',
    );
    await insertOccurrence(
      todoId: seriesId,
      todoSyncId: 'series-sync',
      occurrenceId: 'occ-1',
      completedAt: DateTime(2026, 12, 21, 8),
    );
    await insertOccurrence(
      todoId: seriesId,
      todoSyncId: 'series-sync',
      occurrenceId: 'occ-2',
      completedAt: DateTime(2026, 12, 20, 8),
    );

    final report = TodoStatsService.build(
      todos: await db.select(db.todos).get(),
      instanceStates: await db.select(db.taskInstanceStates).get(),
      today: today,
      period: TodoStatsPeriod.day,
    );
    expect(report.completed, 2);
    expect(report.completedTodos, 1);
    expect(report.completedOccurrences, 1);
    expect(report.periodStart, today);
    expect(report.periodEnd, DateTime(2026, 12, 22));
    expect(report.dueTotal, 1);
    expect(report.dueCompleted, 1);
    expect(report.completionRate, 1.0);
    expect(doneToday, isPositive);
  });

  test('completion rate covers non-recurring deadlines in the period', () async {
    final today = DateTime(2026, 12, 21);
    await insertTodo(
      summary: 'Done',
      dueDate: DateTime(2026, 12, 5),
      completedAt: DateTime(2026, 12, 6),
      status: 'COMPLETED',
    );
    await insertTodo(summary: 'Open', dueDate: DateTime(2026, 12, 10));
    await insertTodo(
      summary: 'Deleted open',
      dueDate: DateTime(2026, 12, 11),
      deletedAt: DateTime(2026, 12, 12),
    );
    await insertTodo(
      summary: 'Recurring',
      dueDate: DateTime(2026, 12, 12),
      rrule: 'FREQ=WEEKLY',
    );
    await insertTodo(summary: 'Next month', dueDate: DateTime(2027, 1, 2));
    await insertTodo(
      summary: 'Done but not completedAt',
      dueDate: DateTime(2026, 12, 12),
      status: 'COMPLETED',
    );

    final report = TodoStatsService.build(
      todos: await db.select(db.todos).get(),
      instanceStates: const [],
      today: today,
      period: TodoStatsPeriod.month,
    );
    expect(report.periodStart, DateTime(2026, 12, 1));
    expect(report.periodEnd, DateTime(2027, 1, 1));
    expect(report.dueTotal, 3);
    expect(report.dueCompleted, 2);
    expect(report.completionRate, closeTo(2 / 3, 1e-9));
  });

  test('completion trend buckets by day, week and month', () async {
    final today = DateTime(2026, 12, 21); // Monday
    await insertTodo(
      summary: 'Today',
      completedAt: DateTime(2026, 12, 21, 9),
      status: 'COMPLETED',
    );
    await insertTodo(
      summary: 'Two days ago',
      completedAt: DateTime(2026, 12, 19, 9),
      status: 'COMPLETED',
    );
    await insertTodo(
      summary: 'Last week',
      completedAt: DateTime(2026, 12, 10, 9),
      status: 'COMPLETED',
    );
    await insertTodo(
      summary: 'Two months ago',
      completedAt: DateTime(2026, 10, 5, 9),
      status: 'COMPLETED',
    );
    final todos = await db.select(db.todos).get();

    final dayReport = TodoStatsService.build(
      todos: todos,
      instanceStates: const [],
      today: today,
      period: TodoStatsPeriod.day,
    );
    expect(dayReport.completionTrend, hasLength(7));
    expect(dayReport.completionTrend.last.start, today);
    expect(dayReport.completionTrend.last.completed, 1);
    expect(dayReport.completionTrend[4].completed, 1);
    expect(dayReport.completed, 1);

    final weekReport = TodoStatsService.build(
      todos: todos,
      instanceStates: const [],
      today: today,
      period: TodoStatsPeriod.week,
    );
    expect(weekReport.periodStart, DateTime(2026, 12, 21));
    expect(weekReport.completionTrend, hasLength(8));
    expect(weekReport.completionTrend.last.start, DateTime(2026, 12, 21));
    expect(weekReport.completionTrend.last.completed, 1);
    expect(weekReport.completionTrend[6].completed, 1);
    expect(weekReport.completionTrend[5].completed, 1);
    expect(weekReport.completed, 1);

    final monthReport = TodoStatsService.build(
      todos: todos,
      instanceStates: const [],
      today: today,
      period: TodoStatsPeriod.month,
    );
    expect(monthReport.completionTrend, hasLength(6));
    expect(monthReport.completionTrend.last.start, DateTime(2026, 12, 1));
    expect(monthReport.completionTrend.last.completed, 3);
    expect(monthReport.completionTrend[3].start, DateTime(2026, 10, 1));
    expect(monthReport.completionTrend[3].completed, 1);
    expect(monthReport.completed, 3);
  });

  test('overdue and backlog trend snapshots each day end', () async {
    final today = DateTime(2026, 12, 21);
    final created = DateTime(2026, 12, 15, 8);
    await insertTodo(
      summary: 'Overdue open',
      dueDate: DateTime(2026, 12, 18),
      createdAt: created,
    );
    await insertTodo(
      summary: 'Completed later',
      dueDate: DateTime(2026, 12, 17),
      createdAt: created,
      completedAt: DateTime(2026, 12, 19, 12),
      status: 'COMPLETED',
    );
    await insertTodo(
      summary: 'Due today',
      dueDate: today,
      createdAt: created,
    );
    await insertTodo(
      summary: 'Future',
      dueDate: DateTime(2026, 12, 25),
      createdAt: created,
    );
    await insertTodo(
      summary: 'Created after',
      dueDate: DateTime(2026, 12, 18),
      createdAt: DateTime(2026, 12, 20, 8),
    );

    final report = TodoStatsService.build(
      todos: await db.select(db.todos).get(),
      instanceStates: const [],
      today: today,
      period: TodoStatsPeriod.day,
    );
    expect(report.overdueTrend, hasLength(14));
    expect(report.overdueTrend.last.day, today);

    TodoStatsTrendPoint point(DateTime day) =>
        report.overdueTrend.firstWhere((p) => p.day == day);

    // Dec 17 end: nothing is past due yet; two tasks due by Dec 18? Dec 17 due
    // is due on that day, not overdue yet.
    expect(point(DateTime(2026, 12, 17)).overdue, 0);
    expect(point(DateTime(2026, 12, 17)).backlog, 1);

    // Dec 18 end: Dec 17 and Dec 18 tasks are open, only Dec 17 is overdue.
    expect(point(DateTime(2026, 12, 18)).overdue, 1);
    expect(point(DateTime(2026, 12, 18)).backlog, 2);

    // Dec 19 end: Dec 17 task was completed during Dec 19.
    expect(point(DateTime(2026, 12, 19)).overdue, 1);
    expect(point(DateTime(2026, 12, 19)).backlog, 1);

    // Today end: today's due task joins backlog (2 overdue + 1 due today).
    expect(point(today).overdue, 2);
    expect(point(today).backlog, 3);
  });

  test('completed effort sums estimates inside the period only', () async {
    final today = DateTime(2026, 12, 21);
    await insertTodo(
      summary: 'Estimated today',
      completedAt: DateTime(2026, 12, 21, 9),
      status: 'COMPLETED',
      effortMinutes: 45,
    );
    await insertTodo(
      summary: 'Estimated earlier this week',
      completedAt: DateTime(2026, 12, 19, 9),
      status: 'COMPLETED',
      effortMinutes: 90,
    );
    await insertTodo(
      summary: 'Unestimated today',
      completedAt: DateTime(2026, 12, 21, 10),
      status: 'COMPLETED',
    );
    await insertTodo(
      summary: 'Zero estimate today',
      completedAt: DateTime(2026, 12, 21, 11),
      status: 'COMPLETED',
      effortMinutes: 0,
    );
    await insertTodo(
      summary: 'Open with estimate',
      effortMinutes: 120,
    );
    await insertTodo(
      summary: 'Completed last month',
      completedAt: DateTime(2026, 11, 10, 9),
      status: 'COMPLETED',
      effortMinutes: 30,
    );
    final todos = await db.select(db.todos).get();

    final dayReport = TodoStatsService.build(
      todos: todos,
      instanceStates: const [],
      today: today,
      period: TodoStatsPeriod.day,
    );
    expect(dayReport.completed, 3);
    expect(dayReport.completedEffortMinutes, 45);
    expect(dayReport.estimatedCompletions, 1);

    final weekReport = TodoStatsService.build(
      todos: todos,
      instanceStates: const [],
      today: today,
      period: TodoStatsPeriod.week,
    );
    expect(weekReport.completedEffortMinutes, 45);
    expect(weekReport.estimatedCompletions, 1);

    final monthReport = TodoStatsService.build(
      todos: todos,
      instanceStates: const [],
      today: today,
      period: TodoStatsPeriod.month,
    );
    expect(monthReport.completedEffortMinutes, 135);
    expect(monthReport.estimatedCompletions, 2);
  });

  test('completed recurring occurrences use their series estimate', () async {
    final today = DateTime(2026, 12, 21);
    final seriesId = await insertTodo(
      summary: 'Daily review',
      dueDate: today,
      rrule: 'FREQ=DAILY',
      syncId: 'series-effort',
      effortMinutes: 20,
    );
    await insertOccurrence(
      todoId: seriesId,
      todoSyncId: 'series-effort',
      occurrenceId: 'occ-effort-1',
      completedAt: DateTime(2026, 12, 21, 8),
    );
    await insertOccurrence(
      todoId: seriesId,
      todoSyncId: 'series-effort',
      occurrenceId: 'occ-effort-2',
      completedAt: DateTime(2026, 12, 20, 8),
    );
    // Completed before the period window: the series estimate must not leak in.
    await insertOccurrence(
      todoId: seriesId,
      todoSyncId: 'series-effort',
      occurrenceId: 'occ-effort-old',
      completedAt: DateTime(2026, 11, 1, 8),
    );
    final unestimatedSeries = await insertTodo(
      summary: 'No estimate series',
      dueDate: today,
      rrule: 'FREQ=DAILY',
      syncId: 'series-no-effort',
    );
    await insertOccurrence(
      todoId: unestimatedSeries,
      todoSyncId: 'series-no-effort',
      occurrenceId: 'occ-no-effort',
      completedAt: DateTime(2026, 12, 21, 9),
    );

    final report = TodoStatsService.build(
      todos: await db.select(db.todos).get(),
      instanceStates: await db.select(db.taskInstanceStates).get(),
      today: today,
      period: TodoStatsPeriod.day,
    );
    // Day window is today only: one estimated occurrence today plus one
    // unestimated occurrence from the other series.
    expect(report.completedOccurrences, 2);
    expect(report.completedEffortMinutes, 20);
    expect(report.estimatedCompletions, 1);

    // Month window covers Dec 20 and Dec 21 but not Nov 1.
    final monthReport = TodoStatsService.build(
      todos: await db.select(db.todos).get(),
      instanceStates: await db.select(db.taskInstanceStates).get(),
      today: today,
      period: TodoStatsPeriod.month,
    );
    expect(monthReport.completedEffortMinutes, 40);
    expect(monthReport.estimatedCompletions, 2);
  });
}
