import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/action_projection_provider.dart';
import 'package:dayspark/domain/records/todo_occurrence.dart';
import 'package:dayspark/domain/services/action_projection_query.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';

/// Which block a row is drawn under in the floating widget.
enum DesktopWidgetSection { today, overdue, completed }

/// One actionable to-do row shown in the desktop widget. [isRecurring] rows
/// carry an [occurrenceId] and complete through `target: taskInstance`.
class DesktopWidgetRow {
  const DesktopWidgetRow({
    required this.section,
    required this.todoId,
    required this.summary,
    required this.priority,
    required this.completed,
    this.todoSyncId,
    this.occurrenceId,
    this.dueAt,
    this.dueHasTime = false,
    this.overdueDays = 0,
  });

  final DesktopWidgetSection section;
  final int todoId;
  final String? todoSyncId;
  final String? occurrenceId;
  final String summary;
  final int priority;
  final bool completed;

  /// The civil day (or instant) the row belongs to, for display labels.
  final DateTime? dueAt;
  final bool dueHasTime;
  final int overdueDays;

  bool get isRecurring => occurrenceId != null && occurrenceId!.isNotEmpty;

  /// Stable identity for widget keys and async guards.
  String get key => isRecurring ? '$todoId:$occurrenceId' : '$todoId';

  /// Deep link that opens this row in the main app (translated by
  /// `widgetDeepLinkLocation`).
  Uri get deepLink {
    final query = <String, String>{
      'id': '$todoId',
      if (isRecurring) 'occurrence': occurrenceId!,
    };
    return Uri(
      scheme: 'dayspark',
      host: 'open',
      path: '/todo',
      queryParameters: query,
    );
  }
}

/// The content the floating widget renders for one civil day.
class DesktopWidgetSnapshot {
  const DesktopWidgetSnapshot({
    required this.date,
    this.today = const [],
    this.overdue = const [],
    this.completed = const [],
    this.locked = false,
  });

  factory DesktopWidgetSnapshot.locked(DateTime date) =>
      DesktopWidgetSnapshot(date: date, locked: true);

  final DateTime date;
  final List<DesktopWidgetRow> today;
  final List<DesktopWidgetRow> overdue;
  final List<DesktopWidgetRow> completed;
  final bool locked;

  bool get isEmpty => today.isEmpty && overdue.isEmpty && completed.isEmpty;
}

/// Caps the floating widget keeps small: the panel is 320x420 and scrolls.
const int kDesktopWidgetTodayCap = 30;
const int kDesktopWidgetOverdueCap = 10;
const int kDesktopWidgetCompletedCap = 10;

/// Projects the same domain truth the Action page and home widget use into the
/// desktop widget's typed rows. [locked] short-circuits to a content-free
/// placeholder so no user text is ever built while locked.
Future<DesktopWidgetSnapshot> fetchDesktopWidgetSnapshot(
  AppDatabase db, {
  required DateTime now,
  bool locked = false,
  int overdueLookbackDays = kDefaultOverdueLookbackDays,
}) async {
  final today = DateTime(now.year, now.month, now.day);
  if (locked) return DesktopWidgetSnapshot.locked(today);
  final projection = await ActionProjectionQuery.fetch(
    db,
    date: now,
    overdueLookbackDays: overdueLookbackDays,
  );
  return buildDesktopWidgetSnapshot(
    projection,
    now: now,
    overdueLookbackDays: overdueLookbackDays,
  );
}

/// Pure mapping from [ActionProjectionData] to widget rows.
DesktopWidgetSnapshot buildDesktopWidgetSnapshot(
  ActionProjectionData projection, {
  required DateTime now,
  int overdueLookbackDays = kDefaultOverdueLookbackDays,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final endOfToday = DateTime(today.year, today.month, today.day + 1);
  final lookback = overdueLookbackDays < 1
      ? kDefaultOverdueLookbackDays
      : overdueLookbackDays;
  final earliest = DateTime(today.year, today.month, today.day - lookback);

  final todayRows = <DesktopWidgetRow>[];
  for (final instance in projection.todayTaskInstances) {
    todayRows.add(_instanceRow(instance, DesktopWidgetSection.today, today));
  }
  final dueTodos = List<Todo>.of(projection.dueTodayTodos)
    ..sort((a, b) {
      final order = a.sortOrder.compareTo(b.sortOrder);
      if (order != 0) return order;
      final priority = b.priority.compareTo(a.priority);
      if (priority != 0) return priority;
      return a.id.compareTo(b.id);
    });
  for (final todo in dueTodos) {
    todayRows.add(_todoRow(todo, DesktopWidgetSection.today, today));
  }
  _sortToday(todayRows);

  final overdueRows = <DesktopWidgetRow>[];
  final overdueTodos = List<Todo>.of(projection.overdueTodos)
    ..sort((a, b) {
      final due = (a.dueDate ?? a.updatedAt).compareTo(
        b.dueDate ?? b.updatedAt,
      );
      if (due != 0) return due;
      return b.priority.compareTo(a.priority);
    });
  for (final todo in overdueTodos) {
    overdueRows.add(_todoRow(todo, DesktopWidgetSection.overdue, today));
  }
  for (final instance in projection.missedTaskInstances) {
    overdueRows.add(
      _instanceRow(instance, DesktopWidgetSection.overdue, today),
    );
  }
  _sortToday(overdueRows);

  final completedRows = <DesktopWidgetRow>[];
  for (final todo in projection.completedTodayTodos) {
    if (todo.parentId != null) continue;
    final due = todo.dueDate;
    if (due == null) continue;
    final localDue = due.toLocal();
    if (!localDue.isBefore(endOfToday)) continue;
    if (localDue.isBefore(earliest)) continue;
    completedRows.add(
      _todoRow(todo, DesktopWidgetSection.completed, today, completed: true),
    );
  }
  for (final instance in projection.completedTodayTaskInstances) {
    completedRows.add(
      _instanceRow(
        instance,
        DesktopWidgetSection.completed,
        today,
        completed: true,
      ),
    );
  }

  return DesktopWidgetSnapshot(
    date: today,
    today: todayRows.take(kDesktopWidgetTodayCap).toList(),
    overdue: overdueRows.take(kDesktopWidgetOverdueCap).toList(),
    completed: completedRows.take(kDesktopWidgetCompletedCap).toList(),
  );
}

DesktopWidgetRow _todoRow(
  Todo todo,
  DesktopWidgetSection section,
  DateTime today, {
  bool completed = false,
}) {
  final due = todo.dueDate?.toLocal();
  final hasTime = dueHasClock(todo.dueDate, explicit: todo.dueHasTime);
  return DesktopWidgetRow(
    section: section,
    todoId: todo.id,
    todoSyncId: todo.syncId,
    summary: todo.summary,
    priority: todo.priority,
    completed: completed || todo.status == 'COMPLETED',
    dueAt: due,
    dueHasTime: hasTime,
    overdueDays: due == null ? 0 : _daysBetween(due, today),
  );
}

DesktopWidgetRow _instanceRow(
  ProjectedTaskInstance instance,
  DesktopWidgetSection section,
  DateTime today, {
  bool completed = false,
}) {
  final anchor = instance.occurrence.nominalAnchor;
  DateTime? due;
  var hasTime = false;
  if (anchor is LocalDateTime) {
    due = DateTime(anchor.year, anchor.month, anchor.day, anchor.hour, anchor.minute);
    hasTime = true;
  } else if (anchor is LocalDate) {
    due = DateTime(anchor.year, anchor.month, anchor.day);
  }
  final resolved = instance.occurrence.resolvedStartInstant?.toLocal();
  if (due == null && resolved != null) due = resolved;
  return DesktopWidgetRow(
    section: section,
    todoId: instance.todo.id,
    todoSyncId: instance.todo.syncId,
    occurrenceId: instance.occurrenceId,
    summary: instance.todo.summary,
    priority: instance.todo.priority,
    completed: completed || instance.isCompleted,
    dueAt: due,
    dueHasTime: hasTime,
    overdueDays: due == null ? 0 : _daysBetween(due, today),
  );
}

int _daysBetween(DateTime due, DateTime today) {
  final dueDay = DateTime(due.year, due.month, due.day);
  final diff = today.difference(dueDay).inDays;
  return diff < 0 ? 0 : diff;
}

void _sortToday(List<DesktopWidgetRow> rows) {
  rows.sort((a, b) {
    final aDue = a.dueAt;
    final bDue = b.dueAt;
    if (aDue != null && bDue != null) {
      // Timed rows first by clock; date-only rows after them.
      if (a.dueHasTime != b.dueHasTime) return a.dueHasTime ? -1 : 1;
      final byTime = a.dueHasTime
          ? (aDue.hour * 60 + aDue.minute).compareTo(
              bDue.hour * 60 + bDue.minute,
            )
          : 0;
      if (byTime != 0) return byTime;
    } else if (aDue != null) {
      return -1;
    } else if (bDue != null) {
      return 1;
    }
    final priority = b.priority.compareTo(a.priority);
    if (priority != 0) return priority;
    return a.todoId.compareTo(b.todoId);
  });
}
