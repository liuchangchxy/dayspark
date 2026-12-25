import 'dart:math' as math;

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/records/todo_series.dart';
import 'package:dayspark/domain/utils/recurring_event_helper.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:rrule/rrule.dart';
import 'package:timezone/timezone.dart' as tz;

/// What kind of record a repeating series lives on.
enum RecurringKind { todo, event }

/// Lifecycle a series shows in the management page.
///
/// - [active]: produces upcoming occurrences.
/// - [paused]: a recurring Todo whose status is CANCELLED; no occurrences
///   appear in Today, Calendar, reminders or allocations until resumed.
/// - [ended]: a bounded rule with no occurrence left, or a Todo completed as a
///   whole row.
/// - [needsConfirmation]: an imported legacy rule whose time semantics were
///   never confirmed; never guessed or edited from here.
/// - [unsupported]: a rule this version cannot expand or express.
enum RecurringStatus { active, paused, ended, needsConfirmation, unsupported }

enum RecurringEndKind { never, count, until, unknown }

final class RecurringEndCondition {
  const RecurringEndCondition._(this.kind, {this.count, this.until});

  const RecurringEndCondition.never() : this._(RecurringEndKind.never);
  const RecurringEndCondition.unknown() : this._(RecurringEndKind.unknown);
  const RecurringEndCondition.count(int value)
    : this._(RecurringEndKind.count, count: value);
  const RecurringEndCondition.until(DateTime value)
    : this._(RecurringEndKind.until, until: value);

  final RecurringEndKind kind;
  final int? count;

  /// Local display value: a civil date at midnight for DATE rules, the local
  /// instant for DATE-TIME rules.
  final DateTime? until;
}

/// One repeating series as the management page presents it.
final class RecurringSeriesItem {
  const RecurringSeriesItem({
    required this.kind,
    required this.id,
    required this.title,
    required this.rawRule,
    required this.status,
    required this.endCondition,
    required this.calendarId,
    this.spaceSlug,
    this.nextOccurrence,
    this.nextHasTime = false,
    this.canPause = false,
    this.canResume = false,
    this.canEnd = false,
    this.canEdit = false,
  });

  final RecurringKind kind;
  final int id;
  final String title;

  /// The stored rule, untouched. Legacy rows keep whatever they were imported
  /// with; the page never synthesizes a replacement.
  final String rawRule;
  final RecurringStatus status;
  final RecurringEndCondition endCondition;
  final int calendarId;
  final String? spaceSlug;

  /// The next pending occurrence in local time, or null when there is none.
  final DateTime? nextOccurrence;
  final bool nextHasTime;

  final bool canPause;
  final bool canResume;
  final bool canEnd;
  final bool canEdit;

  String get key => '${kind.name}:$id';

  bool get isSelectable => canEnd;

  RecurringSeriesItem copyWith({
    RecurringStatus? status,
    RecurringEndCondition? endCondition,
    DateTime? nextOccurrence,
    bool? nextHasTime,
    bool? canPause,
    bool? canResume,
    bool? canEnd,
    bool? canEdit,
  }) {
    return RecurringSeriesItem(
      kind: kind,
      id: id,
      title: title,
      rawRule: rawRule,
      status: status ?? this.status,
      endCondition: endCondition ?? this.endCondition,
      calendarId: calendarId,
      spaceSlug: spaceSlug,
      nextOccurrence: nextOccurrence ?? this.nextOccurrence,
      nextHasTime: nextHasTime ?? this.nextHasTime,
      canPause: canPause ?? this.canPause,
      canResume: canResume ?? this.canResume,
      canEnd: canEnd ?? this.canEnd,
      canEdit: canEdit ?? this.canEdit,
    );
  }
}

/// Everything the management page shows, already grouped and counted.
final class RecurringOverview {
  const RecurringOverview(this.items);

  static const empty = RecurringOverview(<RecurringSeriesItem>[]);

  final List<RecurringSeriesItem> items;

  Iterable<RecurringSeriesItem> get active =>
      items.where((item) => item.status == RecurringStatus.active);
  Iterable<RecurringSeriesItem> get paused =>
      items.where((item) => item.status == RecurringStatus.paused);
  Iterable<RecurringSeriesItem> get needsReview => items.where(
    (item) =>
        item.status == RecurringStatus.needsConfirmation ||
        item.status == RecurringStatus.unsupported,
  );
  Iterable<RecurringSeriesItem> get ended =>
      items.where((item) => item.status == RecurringStatus.ended);

  int get activeCount => active.length;
  int get pausedCount => paused.length;
  int get needsReviewCount => needsReview.length;
  int get endedCount => ended.length;
  bool get isEmpty => items.isEmpty;
  bool get hasSelectable => items.any((item) => item.isSelectable);
}

/// Builds the overview from a snapshot at [now] (local time). Pure: tests can
/// call it with hand-built rows instead of opening a database.
RecurringOverview buildRecurringOverview({
  required List<Todo> todos,
  required List<TaskInstanceState> instanceStates,
  required List<Event> events,
  required DateTime now,
}) {
  final items = <RecurringSeriesItem>[];
  for (final todo in todos) {
    if (todo.deletedAt != null) continue;
    final item = _todoItem(todo, instanceStates, now);
    if (item != null) items.add(item);
  }
  for (final event in events) {
    if (event.deletedAt != null) continue;
    final item = _eventItem(event, now);
    if (item != null) items.add(item);
  }
  items.sort((left, right) {
    final byStatus = _statusRank(
      left.status,
    ).compareTo(_statusRank(right.status));
    if (byStatus != 0) return byStatus;
    final leftNext = left.nextOccurrence;
    final rightNext = right.nextOccurrence;
    if (leftNext != null && rightNext != null) {
      final byNext = leftNext.compareTo(rightNext);
      if (byNext != 0) return byNext;
    } else if (leftNext != null) {
      return -1;
    } else if (rightNext != null) {
      return 1;
    }
    final byTitle = left.title.toLowerCase().compareTo(
      right.title.toLowerCase(),
    );
    if (byTitle != 0) return byTitle;
    return left.key.compareTo(right.key);
  });
  return RecurringOverview(List.unmodifiable(items));
}

int _statusRank(RecurringStatus status) => switch (status) {
  RecurringStatus.active => 0,
  RecurringStatus.paused => 1,
  RecurringStatus.needsConfirmation => 2,
  RecurringStatus.unsupported => 3,
  RecurringStatus.ended => 4,
};

// ── Todos ────────────────────────────────────────────────────────────────

RecurringSeriesItem? _todoItem(
  Todo todo,
  List<TaskInstanceState> states,
  DateTime now,
) {
  final rawRule = todo.rrule ?? todo.recurrenceRule;
  if (rawRule == null || rawRule.isEmpty) return null;

  final base = _baseTodoItem(todo, rawRule);

  TodoRecurrence recurrence;
  try {
    recurrence = TodoRecurrence.fromTodo(todo);
  } on RecurrenceRuleException catch (error) {
    return base.copyWith(
      status: error.kind == RecurrenceRuleErrorKind.unsupported
          ? RecurringStatus.unsupported
          : RecurringStatus.needsConfirmation,
      endCondition: const RecurringEndCondition.unknown(),
    );
  } catch (_) {
    return base.copyWith(
      status: RecurringStatus.needsConfirmation,
      endCondition: const RecurringEndCondition.unknown(),
    );
  }
  if (recurrence.isUnknownLegacy) {
    return base.copyWith(
      status: RecurringStatus.needsConfirmation,
      endCondition: const RecurringEndCondition.unknown(),
    );
  }
  final spec = recurrence.spec;
  if (spec == null) return null;

  final count = spec.rule.count;
  final until = spec.rule.until;
  final endCondition = count != null
      ? RecurringEndCondition.count(count)
      : until != null
      ? RecurringEndCondition.until(_todoUntilLocal(spec, until))
      : const RecurringEndCondition.never();

  final syncId = todo.syncId;
  final excluded = <String>{
    for (final state in states)
      if ((syncId != null && syncId.isNotEmpty
              ? state.todoSyncId == syncId
              : state.todoId == todo.id) &&
          (state.status == 'completed' || state.status == 'skipped'))
        state.occurrenceId,
  };

  RecurrenceOccurrence? next;
  var endedByRule = false;
  try {
    ensureTodoRecurrenceTimeZonesInitialized();
    final from = _nowNominalInZone(spec, now);
    final bounded = count != null || until != null;
    final last = bounded ? lastOccurrence(spec) : null;
    next = _nextTodoOccurrence(spec, from, excluded, bound: last?.nominal);
    if (bounded && next == null) {
      if (last == null) {
        endedByRule = true;
      } else {
        endedByRule = _isOccurrencePast(last, spec, now);
      }
    }
  } on RecurrenceRuleException catch (error) {
    return base.copyWith(
      status: error.kind == RecurrenceRuleErrorKind.unsupported
          ? RecurringStatus.unsupported
          : RecurringStatus.needsConfirmation,
      endCondition: const RecurringEndCondition.unknown(),
    );
  } on RecurrenceExpansionException {
    // The rule is confirmed, but its next occurrence lies beyond what this
    // window can expand. Keep the lifecycle honest and never guess a date.
    return _confirmedWithoutNext(todo, base, endCondition);
  } catch (_) {
    return base.copyWith(
      status: RecurringStatus.needsConfirmation,
      endCondition: const RecurringEndCondition.unknown(),
    );
  }

  final RecurringStatus status;
  if (endedByRule || todo.status == 'COMPLETED') {
    status = RecurringStatus.ended;
  } else if (todo.status == 'CANCELLED') {
    status = RecurringStatus.paused;
  } else {
    status = RecurringStatus.active;
  }

  final nextLocal = next == null ? null : _seriesOccurrenceLocal(next, spec);
  final nextHasTime =
      next != null &&
      spec.anchor.valueType == RecurrenceValueType.dateTime;

  return base.copyWith(
    status: status,
    endCondition: endCondition,
    nextOccurrence: status == RecurringStatus.ended ? null : nextLocal,
    nextHasTime: nextHasTime,
    canPause: status == RecurringStatus.active,
    canResume: status == RecurringStatus.paused,
    canEnd:
        status == RecurringStatus.active || status == RecurringStatus.paused,
    canEdit: true,
  );
}

RecurringSeriesItem _baseTodoItem(Todo todo, String rawRule) =>
    RecurringSeriesItem(
      kind: RecurringKind.todo,
      id: todo.id,
      title: todo.summary,
      rawRule: rawRule,
      status: RecurringStatus.needsConfirmation,
      endCondition: const RecurringEndCondition.unknown(),
      calendarId: todo.calendarId,
      spaceSlug: todo.spaceId,
    );

RecurringSeriesItem _confirmedWithoutNext(
  Todo todo,
  RecurringSeriesItem base,
  RecurringEndCondition endCondition,
) {
  final status = todo.status == 'COMPLETED'
      ? RecurringStatus.ended
      : todo.status == 'CANCELLED'
      ? RecurringStatus.paused
      : RecurringStatus.active;
  return base.copyWith(
    status: status,
    endCondition: endCondition,
    canPause: status == RecurringStatus.active,
    canResume: status == RecurringStatus.paused,
    // Ending needs an expandable cutoff; a series whose window failed is not
    // silently sent to Trash.
    canEnd: false,
    canEdit: true,
  );
}

/// First pending occurrence at or after [from], searching a few rule periods
/// ahead so sparse rules (monthly 31st, leap-day yearly) are not missed.
/// A bounded series never searches past [bound], so a finished series is
/// reported as ended without scanning to the far future.
RecurrenceOccurrence? _nextTodoOccurrence(
  RecurrenceSpec spec,
  RecurrenceLocalValue from,
  Set<String> excluded, {
  RecurrenceLocalValue? bound,
}) {
  final span = _spanDays(spec).clamp(1, 3660);
  var days = span * 3 + 2;
  for (var attempt = 0; attempt < 4; attempt++) {
    var to = _addDays(from, math.min(days, 3660));
    if (bound != null && to.canonical.compareTo(bound.canonical) > 0) {
      to = bound;
    }
    if (to.canonical.compareTo(from.canonical) < 0) return null;
    try {
      final occurrences = expandSeriesRange(
        spec,
        from: from,
        to: to,
        limit: 1000,
      );
      for (final occurrence in occurrences) {
        if (!excluded.contains(occurrence.occurrenceId.value)) {
          return occurrence;
        }
      }
      if (bound != null && to.canonical.compareTo(bound.canonical) == 0) {
        return null;
      }
    } on RecurrenceExpansionException {
      // The window holds more occurrences than the expansion limit; a wider
      // one cannot help, so report "no known next" instead of guessing.
      return null;
    }
    days *= 4;
  }
  return null;
}

RecurrenceLocalValue _nowNominalInZone(RecurrenceSpec spec, DateTime now) {
  final location = tz.getLocation(spec.timeZone);
  final local = tz.TZDateTime.from(now.toUtc(), location);
  if (spec.anchor.value is LocalDate) {
    return LocalDate(local.year, local.month, local.day);
  }
  return LocalDateTime(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
    local.second,
  );
}

RecurrenceLocalValue _addDays(RecurrenceLocalValue value, int days) =>
    switch (value) {
      LocalDate date => date.addDays(days),
      LocalDateTime dateTime => dateTime.addCalendarDays(days),
    };

DateTime _todoUntilLocal(RecurrenceSpec spec, DateTime until) {
  if (spec.anchor.valueType == RecurrenceValueType.date) {
    return DateTime(until.year, until.month, until.day);
  }
  return until.toLocal();
}

bool _isOccurrencePast(
  RecurrenceOccurrence occurrence,
  RecurrenceSpec spec,
  DateTime now,
) {
  final local = _seriesOccurrenceLocal(occurrence, spec);
  if (spec.anchor.valueType == RecurrenceValueType.date) {
    // The series lives in its own zone: "today" for a finished date series is
    // the zone's civil date, the same date the next-occurrence search and the
    // end-series cutoff use. Comparing against the host's local date would
    // keep a series active until the host reaches the zone's next day.
    final today = _nowNominalInZone(spec, now);
    final todayDate = switch (today) {
      LocalDate date => DateTime(date.year, date.month, date.day),
      LocalDateTime value => DateTime(value.year, value.month, value.day),
    };
    return local.isBefore(todayDate);
  }
  return !local.isAfter(now);
}

DateTime _seriesOccurrenceLocal(
  RecurrenceOccurrence occurrence,
  RecurrenceSpec spec,
) {
  final nominal = occurrence.nominal;
  if (nominal is LocalDate) {
    return DateTime(nominal.year, nominal.month, nominal.day);
  }
  final instant = occurrence.resolvedInstant;
  if (instant != null) return instant.toLocal();
  final value = nominal as LocalDateTime;
  return DateTime(
    value.year,
    value.month,
    value.day,
    value.hour,
    value.minute,
    value.second,
  );
}

int _spanDays(RecurrenceSpec spec) {
  final perPeriod = switch (spec.rule.frequency) {
    'DAILY' => 1,
    'WEEKLY' => 7,
    'MONTHLY' => 31,
    'YEARLY' => 366,
    _ => 366,
  };
  return perPeriod * spec.rule.interval;
}

// ── Events ───────────────────────────────────────────────────────────────

RecurringSeriesItem? _eventItem(Event event, DateTime now) {
  final rawRule = event.rrule?.trim();
  if (rawRule == null || rawRule.isEmpty) return null;

  RecurrenceRule rule;
  try {
    rule = _eventRule(rawRule);
  } catch (_) {
    return RecurringSeriesItem(
      kind: RecurringKind.event,
      id: event.id,
      title: event.summary,
      rawRule: rawRule,
      status: RecurringStatus.unsupported,
      endCondition: const RecurringEndCondition.unknown(),
      calendarId: event.calendarId,
    );
  }
  if (!_standardEventFrequency(rule.frequency)) {
    return RecurringSeriesItem(
      kind: RecurringKind.event,
      id: event.id,
      title: event.summary,
      rawRule: rawRule,
      status: RecurringStatus.unsupported,
      endCondition: const RecurringEndCondition.unknown(),
      calendarId: event.calendarId,
    );
  }

  final count = rule.count;
  final until = rule.until;
  final endCondition = count != null
      ? RecurringEndCondition.count(count)
      : until != null
      ? RecurringEndCondition.until(_eventUntilLocal(rawRule, until))
      : const RecurringEndCondition.never();

  final exdates = parseExdates(event.exdates);
  final startFields = _wallFields(event.startDt);
  final DateTime after;
  final DateTime compare;
  if (event.isAllDay) {
    compare = DateTime(now.year, now.month, now.day);
    after = DateTime.utc(now.year, now.month, now.day);
  } else {
    compare = now;
    after = _wallFields(now);
  }
  DateTime? next;
  var expanded = false;
  try {
    var scanned = 0;
    for (final instance in rule.getInstances(
      start: startFields,
      after: after.isAfter(startFields) ? after : null,
      includeAfter: true,
    )) {
      if (++scanned > 10000) break;
      final local = _fromWallFields(instance);
      if (local.isBefore(compare)) continue;
      if (isExcludedOccurrence(exdates, local)) continue;
      next = local;
      break;
    }
    expanded = true;
  } catch (_) {
    expanded = false;
  }
  if (!expanded) {
    return RecurringSeriesItem(
      kind: RecurringKind.event,
      id: event.id,
      title: event.summary,
      rawRule: rawRule,
      status: RecurringStatus.unsupported,
      endCondition: const RecurringEndCondition.unknown(),
      calendarId: event.calendarId,
    );
  }

  final bounded = count != null || until != null;
  final endedByRule = bounded && next == null;
  final status = endedByRule ? RecurringStatus.ended : RecurringStatus.active;
  return RecurringSeriesItem(
    kind: RecurringKind.event,
    id: event.id,
    title: event.summary,
    rawRule: rawRule,
    status: status,
    endCondition: endCondition,
    calendarId: event.calendarId,
    nextOccurrence: status == RecurringStatus.ended ? null : next,
    nextHasTime: !event.isAllDay,
    canEnd: status == RecurringStatus.active,
    canEdit: true,
  );
}

RecurrenceRule _eventRule(String rawRule) => RecurrenceRule.fromString(
  rawRule.startsWith('RRULE:') ? rawRule : 'RRULE:$rawRule',
);

bool _standardEventFrequency(Frequency frequency) =>
    frequency == Frequency.daily ||
    frequency == Frequency.weekly ||
    frequency == Frequency.monthly ||
    frequency == Frequency.yearly;

DateTime _eventUntilLocal(String rawRule, DateTime until) {
  final parts = rawRule.startsWith('RRULE:')
      ? rawRule.substring(6)
      : rawRule;
  String? rawUntil;
  for (final component in parts.split(';')) {
    final index = component.indexOf('=');
    if (index <= 0) continue;
    if (component.substring(0, index).toUpperCase() == 'UNTIL') {
      rawUntil = component.substring(index + 1).trim().toUpperCase();
    }
  }
  final dateOnly = rawUntil != null && RegExp(r'^\d{8}$').hasMatch(rawUntil);
  if (dateOnly) {
    return DateTime(until.year, until.month, until.day);
  }
  // The repeat picker stores a DATE-TIME UNTIL as end-of-day local converted
  // to UTC; convert the parsed instant back to local for display.
  return until.toLocal();
}

DateTime _wallFields(DateTime value) => DateTime.utc(
  value.year,
  value.month,
  value.day,
  value.hour,
  value.minute,
  value.second,
);

DateTime _fromWallFields(DateTime value) => DateTime(
  value.year,
  value.month,
  value.day,
  value.hour,
  value.minute,
  value.second,
);
