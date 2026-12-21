import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/utils/effort.dart';

enum TodoStatsPeriod { day, week, month }

/// One point of the completion trend (a civil day, week or month).
class TodoStatsBucket {
  const TodoStatsBucket({
    required this.start,
    required this.end,
    required this.completed,
  });

  final DateTime start;
  final DateTime end;
  final int completed;
}

/// One day of the overdue/backlog trend.
class TodoStatsTrendPoint {
  const TodoStatsTrendPoint({
    required this.day,
    required this.overdue,
    required this.backlog,
  });

  final DateTime day;
  final int overdue;
  final int backlog;
}

class TodoStatsReport {
  const TodoStatsReport({
    required this.period,
    required this.periodStart,
    required this.periodEnd,
    required this.completed,
    required this.completedTodos,
    required this.completedOccurrences,
    required this.dueTotal,
    required this.dueCompleted,
    required this.completionTrend,
    required this.overdueTrend,
    this.completedEffortMinutes = 0,
    this.estimatedCompletions = 0,
  });

  final TodoStatsPeriod period;
  final DateTime periodStart;
  final DateTime periodEnd;
  final int completed;
  final int completedTodos;
  final int completedOccurrences;

  /// Non-recurring to-dos whose deadline falls in the current period.
  final int dueTotal;

  /// Of [dueTotal], those currently completed.
  final int dueCompleted;

  final List<TodoStatsBucket> completionTrend;

  /// Last 14 civil days, oldest first.
  final List<TodoStatsTrendPoint> overdueTrend;

  /// Sum of estimated effort (minutes) for items completed in the period.
  /// Ordinary to-dos use their own estimate; recurring instances use their
  /// series' estimate. Unestimated items contribute nothing.
  final int completedEffortMinutes;

  /// How many of the period's completions carried an effort estimate.
  final int estimatedCompletions;

  double? get completionRate => dueTotal == 0 ? null : dueCompleted / dueTotal;
}

/// Local-only aggregation for the review page. Nothing here leaves the
/// device and no server report DTO is involved.
class TodoStatsService {
  const TodoStatsService._();

  static const int trendDays = 14;
  static const int dayBuckets = 7;
  static const int weekBuckets = 8;
  static const int monthBuckets = 6;

  static TodoStatsReport build({
    required List<Todo> todos,
    required List<TaskInstanceState> instanceStates,
    required DateTime today,
    required TodoStatsPeriod period,
  }) {
    final day = DateTime(today.year, today.month, today.day);
    final (periodStart, periodEnd) = _periodBounds(day, period);
    final liveTodos = [
      for (final todo in todos)
        if (todo.deletedAt == null) todo,
    ];
    final liveIds = {for (final todo in liveTodos) todo.id};
    final liveSyncIds = {
      for (final todo in liveTodos)
        if (todo.syncId != null && todo.syncId!.isNotEmpty) todo.syncId!,
    };

    final todoCompletions = <DateTime>[
      for (final todo in liveTodos)
        if (todo.completedAt != null) _local(todo.completedAt!),
    ];
    final occurrenceCompletions = <DateTime>[
      for (final state in instanceStates)
        if (state.status == 'completed' &&
            state.completedAt != null &&
            _liveInstance(state, liveIds, liveSyncIds))
          _local(state.completedAt!),
    ];

    bool inPeriod(DateTime instant) =>
        !instant.isBefore(periodStart) && instant.isBefore(periodEnd);

    final completed = [
      ...todoCompletions.where(inPeriod),
      ...occurrenceCompletions.where(inPeriod),
    ].length;

    // R9.1 §13.8: completed effort for the period. Only positive estimates
    // count; missing estimates stay excluded rather than guessed.
    var completedEffortMinutes = 0;
    var estimatedCompletions = 0;
    final todoById = {for (final todo in liveTodos) todo.id: todo};
    final todoBySyncId = {
      for (final todo in liveTodos)
        if (todo.syncId != null && todo.syncId!.isNotEmpty) todo.syncId!: todo,
    };
    for (final todo in liveTodos) {
      final completedAt = todo.completedAt;
      if (completedAt == null || !inPeriod(_local(completedAt))) continue;
      final effort = normalizeEffortMinutes(todo.effortMinutes);
      if (effort != null) {
        completedEffortMinutes += effort;
        estimatedCompletions++;
      }
    }
    for (final state in instanceStates) {
      if (state.status != 'completed' || state.completedAt == null) continue;
      if (!inPeriod(_local(state.completedAt!))) continue;
      if (!_liveInstance(state, liveIds, liveSyncIds)) continue;
      final owner =
          todoBySyncId[state.todoSyncId] ??
          (state.todoId == null ? null : todoById[state.todoId]);
      final effort = normalizeEffortMinutes(owner?.effortMinutes);
      if (effort != null) {
        completedEffortMinutes += effort;
        estimatedCompletions++;
      }
    }

    var dueTotal = 0;
    var dueCompleted = 0;
    for (final todo in liveTodos) {
      if (_isRecurring(todo)) continue;
      final due = todo.dueDate;
      if (due == null) continue;
      final dueDay = _dayOf(due);
      if (dueDay.isBefore(periodStart) || !dueDay.isBefore(periodEnd)) {
        continue;
      }
      dueTotal++;
      if (todo.completedAt != null ||
          todo.status == 'COMPLETED' && todo.completedAt == null) {
        dueCompleted++;
      }
    }

    final completionEvents = [...todoCompletions, ...occurrenceCompletions];
    final completionTrend = _completionTrend(completionEvents, day, period);

    final trendStart = _addDays(day, -(trendDays - 1));
    final overdueTrend = <TodoStatsTrendPoint>[
      for (var i = 0; i < trendDays; i++)
        _trendPoint(
          liveTodos,
          _addDays(trendStart, i),
        ),
    ];

    return TodoStatsReport(
      period: period,
      periodStart: periodStart,
      periodEnd: periodEnd,
      completed: completed,
      completedTodos: todoCompletions.where(inPeriod).length,
      completedOccurrences: occurrenceCompletions.where(inPeriod).length,
      dueTotal: dueTotal,
      dueCompleted: dueCompleted,
      completionTrend: completionTrend,
      overdueTrend: overdueTrend,
      completedEffortMinutes: completedEffortMinutes,
      estimatedCompletions: estimatedCompletions,
    );
  }

  static bool _isRecurring(Todo todo) =>
      todo.rrule != null ||
      todo.recurrenceRule != null ||
      todo.recurrenceLegacyState != null;

  static bool _liveInstance(
    TaskInstanceState state,
    Set<int> liveIds,
    Set<String> liveSyncIds,
  ) {
    if (liveSyncIds.contains(state.todoSyncId)) return true;
    return state.todoId != null && liveIds.contains(state.todoId);
  }

  static DateTime _local(DateTime value) => value.toLocal();

  static DateTime _dayOf(DateTime value) {
    final local = _local(value);
    return DateTime(local.year, local.month, local.day);
  }

  static DateTime _addDays(DateTime day, int delta) =>
      DateTime(day.year, day.month, day.day + delta);

  static (DateTime, DateTime) _periodBounds(
    DateTime day,
    TodoStatsPeriod period,
  ) {
    switch (period) {
      case TodoStatsPeriod.day:
        return (day, _addDays(day, 1));
      case TodoStatsPeriod.week:
        final start = _addDays(day, -(day.weekday - 1));
        return (start, _addDays(start, 7));
      case TodoStatsPeriod.month:
        final start = DateTime(day.year, day.month);
        return (start, DateTime(day.year, day.month + 1));
    }
  }

  static List<TodoStatsBucket> _completionTrend(
    List<DateTime> events,
    DateTime day,
    TodoStatsPeriod period,
  ) {
    final buckets = <TodoStatsBucket>[];
    switch (period) {
      case TodoStatsPeriod.day:
        for (var i = dayBuckets - 1; i >= 0; i--) {
          final start = _addDays(day, -i);
          final end = _addDays(start, 1);
          buckets.add(
            TodoStatsBucket(
              start: start,
              end: end,
              completed: events.where((e) => _within(e, start, end)).length,
            ),
          );
        }
      case TodoStatsPeriod.week:
        final thisWeek = _addDays(day, -(day.weekday - 1));
        for (var i = weekBuckets - 1; i >= 0; i--) {
          final start = _addDays(thisWeek, -7 * i);
          final end = _addDays(start, 7);
          buckets.add(
            TodoStatsBucket(
              start: start,
              end: end,
              completed: events.where((e) => _within(e, start, end)).length,
            ),
          );
        }
      case TodoStatsPeriod.month:
        for (var i = monthBuckets - 1; i >= 0; i--) {
          final start = DateTime(day.year, day.month - i);
          final end = DateTime(day.year, day.month - i + 1);
          buckets.add(
            TodoStatsBucket(
              start: start,
              end: end,
              completed: events.where((e) => _within(e, start, end)).length,
            ),
          );
        }
    }
    return buckets;
  }

  static bool _within(DateTime instant, DateTime start, DateTime end) =>
      !instant.isBefore(start) && instant.isBefore(end);

  static TodoStatsTrendPoint _trendPoint(List<Todo> todos, DateTime day) {
    final nextDay = _addDays(day, 1);
    var overdue = 0;
    var backlog = 0;
    for (final todo in todos) {
      if (_isRecurring(todo)) continue;
      final due = todo.dueDate;
      if (due == null) continue;
      final dueDay = _dayOf(due);
      if (!dueDay.isBefore(nextDay)) continue;
      final created = _local(todo.createdAt);
      if (!created.isBefore(nextDay)) continue;
      final completed = todo.completedAt == null
          ? null
          : _local(todo.completedAt!);
      if (completed != null && completed.isBefore(nextDay)) continue;
      backlog++;
      if (dueDay.isBefore(day)) overdue++;
    }
    return TodoStatsTrendPoint(day: day, overdue: overdue, backlog: backlog);
  }
}
