import 'package:drift/drift.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';

/// Pure rules for moving unfinished, non-recurring deadlines to today.
///
/// Recurring series are deliberately excluded: their missed occurrences are
/// virtual instances and are made up by completing the occurrence, never by
/// rewriting the series anchor.
class TodoRollover {
  const TodoRollover._();

  static DateTime _civil(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  /// Pending, live, non-recurring to-dos whose civil deadline is before [today].
  static bool isCandidate(Todo todo, DateTime today) {
    if (todo.deletedAt != null) return false;
    if (todo.status == 'COMPLETED' || todo.status == 'CANCELLED') return false;
    if (todo.rrule != null ||
        todo.recurrenceRule != null ||
        todo.recurrenceLegacyState != null) {
      return false;
    }
    final due = todo.dueDate;
    if (due == null) return false;
    return _civil(due).isBefore(_civil(today));
  }

  /// Keeps the deadline's clock time when the to-do has one; date-only
  /// deadlines stay date-only at local midnight.
  static DateTime movedDueDate(Todo todo, DateTime today) {
    final due = todo.dueDate!;
    final day = _civil(today);
    if (!dueHasClock(due, explicit: todo.dueHasTime)) return day;
    return DateTime(
      day.year,
      day.month,
      day.day,
      due.hour,
      due.minute,
      due.second,
    );
  }

  static TodosCompanion companion(
    Todo todo,
    DateTime today, {
    required int sortOrder,
  }) => TodosCompanion(
    dueDate: Value(movedDueDate(todo, today)),
    dueHasTime: Value(todo.dueHasTime),
    sortOrder: Value(sortOrder),
  );
}
