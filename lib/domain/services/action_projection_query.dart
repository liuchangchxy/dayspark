import 'package:drift/drift.dart' hide Column;
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/action_projection_provider.dart';
import 'package:dayspark/domain/providers/task_allocations_provider.dart';
import 'package:dayspark/domain/records/todo_occurrence.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/records/todo_series.dart';
import 'package:dayspark/domain/utils/recurring_event_helper.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';

/// Pure computational and direct database query seam for Action & Widget projections.
/// Ensures Action page and HomeWidget share the exact same domain truth:
/// Event recurrence expansion, TaskAllocation validity, and TaskInstance projection.
class ActionProjectionQuery {
  const ActionProjectionQuery._();

  /// Pure in-memory computation of [ActionProjectionData].
  static ActionProjectionData compute({
    required DateTime date,
    required List<Event> eventCandidates,
    required List<TaskAllocationCalendarItem> allocations,
    required List<Todo> dueTodayTodos,
    required List<Todo> overdueTodos,
    required int unplannedCount,
    required List<Todo> completedTodayTodos,
    required List<Todo> recurringTodos,
    required List<Todo> allTodos,
    required List<TaskInstanceState> instanceStates,
    DateTime? nowUtc,
    int overdueLookbackDays = kDefaultOverdueLookbackDays,
  }) {
    final lookbackDays = overdueLookbackDays < 1
        ? kDefaultOverdueLookbackDays
        : overdueLookbackDays;
    final now = nowUtc ?? DateTime.now().toUtc();
    final startOfDay = date.isUtc
        ? DateTime.utc(date.year, date.month, date.day)
        : DateTime(date.year, date.month, date.day);
    final endOfDay = date.isUtc
        ? DateTime.utc(date.year, date.month, date.day + 1)
        : DateTime(date.year, date.month, date.day + 1);

    final expanded = expandRecurringEvents(
      eventCandidates,
      before: startOfDay,
      after: endOfDay,
    );
    final todayEvents =
        expanded
            .where((e) => e.start.isBefore(endOfDay) && e.end.isAfter(startOfDay))
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));

    final todayAllocations =
        allocations
            .where((item) => item.todo.status != 'COMPLETED')
            .toList()
          ..sort((a, b) => a.allocation.startAt.compareTo(b.allocation.startAt));

    final statesMap = <String, TaskInstanceState>{
      for (final s in instanceStates) '${s.todoSyncId}:${s.occurrenceId}': s,
    };
    // Per-series skipped occurrences are the series' EXDATEs (R9.1 §13.5.2).
    // The end hint counts what is left after them, so they are gathered once.
    final skippedByTodoSyncId = <String, Set<String>>{};
    for (final state in instanceStates) {
      if (state.status != 'skipped') continue;
      skippedByTodoSyncId
          .putIfAbsent(state.todoSyncId, () => <String>{})
          .add(state.occurrenceId);
    }

    final todayTaskInstances = <ProjectedTaskInstance>[];
    final missedTaskInstances = <ProjectedTaskInstance>[];
    final unconfirmedRecurringTodos = <Todo>[];
    final recurrenceExpansionErrors = <RecurringExpansionError>[];
    final earlierMissedSeries = <Todo>[];
    final earlierHistorySeries = <Todo>[];
    final completedTodayTaskInstances = <ProjectedTaskInstance>[];
    final endInfoByTodoId = <int, SeriesEndInfo>{};

    final lookbackStart = civilDateAddDays(startOfDay, -lookbackDays);
    // Supported rules produce at most one occurrence per civil day, so the
    // recent window and each probe page need at most `lookbackDays` matches.
    final expansionLimit = lookbackDays + 2 > 200 ? lookbackDays + 2 : 200;

    for (final todo in recurringTodos) {
      final TodoRecurrence recurrence;
      try {
        recurrence = TodoRecurrence.fromTodo(todo);
      } catch (err) {
        if (todo.recurrenceLegacyState == 'knownZoned') {
          recurrenceExpansionErrors.add(
            RecurringExpansionError(todo: todo, error: err),
          );
        } else {
          unconfirmedRecurringTodos.add(todo);
        }
        continue;
      }

      if (todo.rrule != null && todo.recurrenceLegacyState != 'knownZoned') {
        unconfirmedRecurringTodos.add(todo);
        continue;
      }
      if (recurrence.isUnknownLegacy) {
        unconfirmedRecurringTodos.add(todo);
        continue;
      }
      if (recurrence.spec == null) {
        if (todo.recurrenceLegacyState == 'knownZoned') {
          recurrenceExpansionErrors.add(
            RecurringExpansionError(
              todo: todo,
              error: const FormatException('knownZoned recurrence missing spec'),
            ),
          );
        }
        continue;
      }

      if (todo.syncId == null || todo.syncId!.isEmpty) {
        continue;
      }

      final TodoOccurrenceExpansion expansion;
      try {
        expansion = expandTodoOccurrences(
          todo,
          startInclusive: lookbackStart,
          endExclusive: endOfDay,
          maxOccurrences: expansionLimit,
        );
      } on RecurrenceRuleException catch (e) {
        if (e.kind == RecurrenceRuleErrorKind.unsupported) {
          unconfirmedRecurringTodos.add(todo);
        } else {
          recurrenceExpansionErrors.add(
            RecurringExpansionError(todo: todo, error: e),
          );
        }
        continue;
      } catch (e) {
        recurrenceExpansionErrors.add(
          RecurringExpansionError(todo: todo, error: e),
        );
        continue;
      }

      if (expansion.status != TodoOccurrenceExpansionStatus.expanded) {
        if (expansion.status ==
                TodoOccurrenceExpansionStatus.requiresLegacyConfirmation ||
            expansion.status == TodoOccurrenceExpansionStatus.unsupported) {
          unconfirmedRecurringTodos.add(todo);
        } else {
          recurrenceExpansionErrors.add(
            RecurringExpansionError(todo: todo, error: expansion.status.name),
          );
        }
        continue;
      }

      for (final occurrence in expansion.occurrences) {
        final state =
            statesMap['${occurrence.todoSyncId}:${occurrence.occurrenceId}'];
        final status = state?.status ?? 'pending';
        final instance = ProjectedTaskInstance(
          todo: todo,
          occurrence: occurrence,
          status: status,
          completedAt: state?.completedAt,
        );

        if (instance.isSkipped) continue;

        if (instance.isPending) {
          if (instance.isToday(startOfDay)) {
            todayTaskInstances.add(instance);
          } else if (instance.isMissedWithin30Days(
            startOfDay,
            lookbackDays: lookbackDays,
          )) {
            missedTaskInstances.add(instance);
          }
        }
      }

      final spec = recurrence.spec!;
      final anchor = spec.anchor.value;
      final anchorDate = switch (anchor) {
        LocalDate d => startOfDay.isUtc
            ? DateTime.utc(d.year, d.month, d.day)
            : DateTime(d.year, d.month, d.day),
        LocalDateTime dt => startOfDay.isUtc
            ? DateTime.utc(
              dt.year,
              dt.month,
              dt.day,
              dt.hour,
              dt.minute,
              dt.second,
            )
            : DateTime(
              dt.year,
              dt.month,
              dt.day,
              dt.hour,
              dt.minute,
              dt.second,
            ),
      };

      // §13.5.3: a bounded series close to its end says so. A skipped
      // occurrence is an EXDATE, so it must not be counted as still ahead.
      final endInfo = seriesEndInfo(
        spec,
        nowUtc: now,
        skippedOccurrenceIds: skippedByTodoSyncId[todo.syncId!] ?? const {},
      );
      if (endInfo != null) endInfoByTodoId[todo.id] = endInfo;

      if (anchorDate.isBefore(lookbackStart)) {
        var pageEnd = lookbackStart;
        var foundPendingEarlier = false;
        var exhaustedHistory = false;
        const probeMaxPages = 24;
        for (var p = 0; p < probeMaxPages; p++) {
          final pageStart = civilDateAddDays(pageEnd, -lookbackDays);
          final effectiveStart =
              pageStart.isBefore(anchorDate) ? anchorDate : pageStart;
          try {
            final earlierExpansion = expandTodoOccurrences(
              todo,
              startInclusive: effectiveStart,
              endExclusive: pageEnd,
              maxOccurrences: expansionLimit,
            );
            if (earlierExpansion.status ==
                    TodoOccurrenceExpansionStatus.expanded &&
                earlierExpansion.occurrences.isNotEmpty) {
              final hasPending = earlierExpansion.occurrences.any((occ) {
                final st =
                    statesMap['${occ.todoSyncId}:${occ.occurrenceId}'];
                return st == null ||
                    (st.status != 'completed' && st.status != 'skipped');
              });
              if (hasPending) {
                foundPendingEarlier = true;
                break;
              }
            }
          } catch (_) {}
          if (!pageStart.isAfter(anchorDate)) {
            exhaustedHistory = true;
            break;
          }
          pageEnd = pageStart;
        }
        if (foundPendingEarlier) {
          earlierMissedSeries.add(todo);
        } else if (!exhaustedHistory) {
          earlierHistorySeries.add(todo);
        }
      }
    }

    final todosBySyncId = <String, Todo>{
      for (final t in allTodos)
        if (t.syncId != null && t.syncId!.isNotEmpty) t.syncId!: t,
    };

    // Ruling D: TaskInstances completed today belong in collapsed Completed today
    for (final state in instanceStates) {
      if (state.status == 'completed' &&
          state.completedAt != null &&
          !state.completedAt!.isBefore(startOfDay) &&
          state.completedAt!.isBefore(endOfDay)) {
        final parentTodo = todosBySyncId[state.todoSyncId];
        if (parentTodo != null && parentTodo.deletedAt == null) {
          final occurrence = resolveTodoOccurrence(
            parentTodo,
            state.occurrenceId,
          );
          if (occurrence != null) {
            completedTodayTaskInstances.add(
              ProjectedTaskInstance(
                todo: parentTodo,
                occurrence: occurrence,
                status: 'completed',
                completedAt: state.completedAt,
              ),
            );
          }
        }
      }
    }

    todayTaskInstances.sort(
      (a, b) => a.occurrence.nominalAnchor.canonical.compareTo(
        b.occurrence.nominalAnchor.canonical,
      ),
    );
    missedTaskInstances.sort(
      (a, b) => b.occurrence.nominalAnchor.canonical.compareTo(
        a.occurrence.nominalAnchor.canonical,
      ),
    );
    completedTodayTaskInstances.sort(
      (a, b) =>
          (b.completedAt ?? DateTime(0)).compareTo(a.completedAt ?? DateTime(0)),
    );

    return ActionProjectionData(
      events: todayEvents,
      allocations: todayAllocations,
      dueTodayTodos: dueTodayTodos,
      overdueTodos: overdueTodos,
      unplannedCount: unplannedCount,
      completedTodayTodos: completedTodayTodos,
      todayTaskInstances: todayTaskInstances,
      missedTaskInstances: missedTaskInstances,
      earlierMissedSeries: earlierMissedSeries,
      hasEarlierMissed: earlierMissedSeries.isNotEmpty,
      earlierHistorySeries: earlierHistorySeries,
      hasEarlierHistory: earlierHistorySeries.isNotEmpty,
      completedTodayTaskInstances: completedTodayTaskInstances,
      unconfirmedRecurringCount: unconfirmedRecurringTodos.length,
      unconfirmedRecurringTodos: unconfirmedRecurringTodos,
      recurrenceExpansionErrors: recurrenceExpansionErrors,
      seriesEndInfo: endInfoByTodoId,
    );
  }

  /// Queries [AppDatabase] directly for all underlying records and returns
  /// the unified [ActionProjectionData] for [date].
  ///
  /// [overdueLookbackDays] bounds both ordinary overdue to-dos and recurring
  /// missed occurrences to the recent civil-day window (R9.1 §43). Defaults
  /// to 30 days so older callers keep their previous behaviour.
  static Future<ActionProjectionData> fetch(
    AppDatabase db, {
    required DateTime date,
    int overdueLookbackDays = kDefaultOverdueLookbackDays,
  }) async {
    final lookbackDays = overdueLookbackDays < 1
        ? kDefaultOverdueLookbackDays
        : overdueLookbackDays;
    final startOfDay = date.isUtc
        ? DateTime.utc(date.year, date.month, date.day)
        : DateTime(date.year, date.month, date.day);
    final endOfDay = date.isUtc
        ? DateTime.utc(date.year, date.month, date.day + 1)
        : DateTime(date.year, date.month, date.day + 1);
    final lookbackStart = civilDateAddDays(startOfDay, -lookbackDays);

    final eventCandidates = await db.eventsDao.getEventCandidates(
      startOfDay,
      endOfDay,
    );
    final allocations = await fetchTaskAllocationsInDateRange(
      db,
      startOfDay,
      endOfDay,
    );

    final dueTodayTodos = await (db.select(db.todos)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                t.status.isNotIn(const ['COMPLETED', 'CANCELLED']) &
                t.rrule.isNull() &
                t.recurrenceRule.isNull() &
                t.dueDate.isBiggerOrEqualValue(startOfDay) &
                t.dueDate.isSmallerThanValue(endOfDay),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.priority),
          ]))
        .get();

    final overdueTodos = await (db.select(db.todos)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                t.status.isNotIn(const ['COMPLETED', 'CANCELLED']) &
                t.rrule.isNull() &
                t.recurrenceRule.isNull() &
                t.dueDate.isNotNull() &
                t.dueDate.isBiggerOrEqualValue(lookbackStart) &
                t.dueDate.isSmallerThanValue(startOfDay),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.dueDate),
            (t) => OrderingTerm.asc(t.priority),
          ]))
        .get();

    final plannedItems = await fetchAllActiveTaskAllocations(db);
    final plannedIds = {for (final item in plannedItems) item.todo.id};
    final unplannedRows = (await (db.select(db.todos)
              ..where(
                (t) =>
                    t.deletedAt.isNull() &
                    t.parentId.isNull() &
                    t.status.isNotIn(const ['COMPLETED', 'CANCELLED']),
              ))
            .get())
        .where((todo) => !plannedIds.contains(todo.id));

    final completedTodayTodos = await (db.select(db.todos)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                t.status.equals('COMPLETED') &
                t.rrule.isNull() &
                t.recurrenceRule.isNull() &
                t.completedAt.isBiggerOrEqualValue(startOfDay) &
                t.completedAt.isSmallerThanValue(endOfDay),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.completedAt)]))
        .get();

    final recurringTodos = await (db.select(db.todos)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                t.status.isNotIn(const ['COMPLETED', 'CANCELLED']) &
                (t.rrule.isNotNull() | t.recurrenceRule.isNotNull()),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
        .get();

    final allTodos = await (db.select(db.todos)
          ..where((t) => t.deletedAt.isNull() & t.parentId.isNull()))
        .get();

    final instanceStates = await db.select(db.taskInstanceStates).get();

    return compute(
      date: date,
      eventCandidates: eventCandidates,
      allocations: allocations,
      dueTodayTodos: dueTodayTodos,
      overdueTodos: overdueTodos,
      unplannedCount: unplannedRows.length,
      completedTodayTodos: completedTodayTodos,
      recurringTodos: recurringTodos,
      allTodos: allTodos,
      instanceStates: instanceStates,
      overdueLookbackDays: lookbackDays,
    );
  }
}
