/// Series arithmetic for R10 scoped edits (R9.1 §13.5).
///
/// Everything here is pure: it expands a [RecurrenceSpec] and derives the
/// pieces a scoped write needs — where a series is cut, what rule the
/// remainder keeps, how many occurrences are left. No row is read or written,
/// so the same rules serve the delete path, the edit path and the UI hint.
///
/// Expansion is always bounded. An expansion that cannot complete (future
/// beyond the bundled timezone horizon, scan distance, more occurrences than
/// the limit) throws the package's exception rather than returning a short
/// list that would look like the end of the series.
library;

import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:timezone/timezone.dart' as tz;

/// Occurrences from [from] (inclusive) through [to] (inclusive), in order.
///
/// [from] defaults to the series anchor. Results are filtered on nominal
/// values, so the safety margin the engine needs around an instant window
/// never leaks an occurrence outside the requested range.
List<RecurrenceOccurrence> expandSeriesRange(
  RecurrenceSpec spec, {
  RecurrenceLocalValue? from,
  required RecurrenceLocalValue to,
  int limit = 10000,
}) {
  final window = _window(spec, from: from, to: to);
  final occurrences = const RecurrenceEngine().expand(
    spec,
    window: window,
    limit: limit,
  );
  return [
    for (final occurrence in occurrences)
      if ((from == null || _compare(occurrence.nominal, from) >= 0) &&
          _compare(occurrence.nominal, to) <= 0)
        occurrence,
  ];
}

/// The occurrence [occurrenceId] names in [spec], or null when it does not
/// belong to the series. Used by every scoped write and by the editor's scope
/// chooser so all of them agree on what "this occurrence" is.
RecurrenceOccurrence? occurrenceForId(
  RecurrenceSpec spec,
  String occurrenceId,
) {
  final parsed = OccurrenceId.parse(occurrenceId);
  final List<RecurrenceOccurrence> occurrences;
  try {
    // An instant window spans a couple of days on each side of the nominal
    // value, so a daily rule yields several candidates; ask for enough to let
    // the nominal filter pick the one asked for.
    occurrences = expandSeriesRange(
      spec,
      from: parsed.nominal,
      to: parsed.nominal,
      limit: 16,
    );
  } on RecurrenceExpansionException {
    return null;
  } on RecurrenceRuleException {
    return null;
  }
  for (final occurrence in occurrences) {
    if (occurrence.occurrenceId.value == parsed.value) return occurrence;
  }
  return null;
}

/// The occurrence immediately before [target], or null when [target] is the
/// first one or the series cannot be expanded up to it.
RecurrenceOccurrence? occurrenceBefore(
  RecurrenceSpec spec,
  RecurrenceOccurrence target,
) {
  final List<RecurrenceOccurrence> occurrences;
  try {
    occurrences = expandSeriesRange(spec, to: target.nominal);
  } on RecurrenceExpansionException {
    return null;
  } on RecurrenceRuleException {
    return null;
  }
  RecurrenceOccurrence? previous;
  for (final occurrence in occurrences) {
    if (_compare(occurrence.nominal, target.nominal) >= 0) break;
    previous = occurrence;
  }
  return previous;
}

/// 0-based position of [target] in the series, or null when the occurrence is
/// not part of it (or the series cannot be expanded that far).
int? seriesIndex(RecurrenceSpec spec, RecurrenceOccurrence target) {
  final List<RecurrenceOccurrence> occurrences;
  try {
    occurrences = expandSeriesRange(spec, to: target.nominal);
  } on RecurrenceExpansionException {
    return null;
  } on RecurrenceRuleException {
    return null;
  }
  for (var index = 0; index < occurrences.length; index++) {
    if (_compare(occurrences[index].nominal, target.nominal) == 0) {
      return index;
    }
  }
  return null;
}

/// The last occurrence of a bounded series, or null when it is unbounded or
/// cannot be expanded inside the supported range.
RecurrenceOccurrence? lastOccurrence(RecurrenceSpec spec) {
  final bound = _seriesBound(spec);
  if (bound == null) return null;
  try {
    final occurrences = expandSeriesRange(
      spec,
      to: bound,
      limit: ValidatedRRule.maximumCount,
    );
    return occurrences.isEmpty ? null : occurrences.last;
  } on RecurrenceExpansionException {
    return null;
  } on RecurrenceRuleException {
    return null;
  }
}

/// The series rule cut immediately before [target], keeping every earlier
/// occurrence. Null when [target] is the first occurrence (nothing left to
/// keep — the caller deletes the series instead of writing an empty rule).
///
/// COUNT cannot be combined with UNTIL, so a COUNT series becomes an
/// equivalent UNTIL series. A DATE series bounds on the previous nominal
/// date; a DATE-TIME series bounds on that occurrence's resolved instant,
/// which is what the expansion compares against.
RecurrenceSpec? truncateSpecBefore(
  RecurrenceSpec spec,
  RecurrenceOccurrence target,
) {
  final previous = occurrenceBefore(spec, target);
  if (previous == null) return null;
  return _boundedAt(spec, previous);
}

/// The series rule cut after [last], keeping it as the final occurrence.
RecurrenceSpec _boundedAt(
  RecurrenceSpec spec,
  RecurrenceOccurrence last,
) {
  final String rule;
  switch (last.nominal) {
    case LocalDate date:
      rule = ruleWithUntilDate(spec.rule, date);
    case LocalDateTime():
      final instant = last.resolvedInstant;
      if (instant == null) return spec;
      rule = ruleWithUntilInstant(spec.rule, instant);
  }
  return RecurrenceSpec.parse(
    anchor: spec.anchor,
    timeZone: spec.timeZone,
    rrule: rule,
  );
}

/// The series rule that ends with [last] (used by "end series, keep history").
RecurrenceSpec endSpecAt(RecurrenceSpec spec, RecurrenceOccurrence last) =>
    _boundedAt(spec, last);

/// The remainder series anchored at [target], keeping [spec]'s pattern.
///
/// A COUNT series keeps the occurrences still ahead of [target]; an UNTIL
/// series keeps its UNTIL; an unbounded series stays unbounded. Null when
/// [target] is not in the series or nothing remains after it.
RecurrenceSpec? remainderSpec(
  RecurrenceSpec spec,
  RecurrenceOccurrence target,
) {
  final index = seriesIndex(spec, target);
  if (index == null) return null;
  final String rule;
  final count = spec.rule.count;
  if (count != null) {
    final remaining = count - index;
    if (remaining <= 0) return null;
    rule = ruleWithCount(spec.rule, remaining);
  } else {
    rule = spec.rule.canonical;
  }
  return RecurrenceSpec.parse(
    anchor: RecurrenceAnchor(source: spec.anchor.source, value: target.nominal),
    timeZone: spec.timeZone,
    rrule: rule,
  );
}

/// How a series ends, for the "last one / N left" hint (R9.1 §13.5.3).
final class SeriesEndInfo {
  const SeriesEndInfo({required this.remaining, required this.isLast});

  /// Occurrences left from now on, excluding skipped ones.
  final int remaining;
  final bool isLast;

  bool get hasEnded => remaining == 0;
}

/// Remaining occurrences when the series is close to its end, else null.
///
/// "Close" means at most [threshold] occurrences from now on, matching the
/// product rule that the hint appears at three or fewer. Skipped occurrences
/// do not count as remaining. Unbounded series return null — there is nothing
/// to warn about — and so does any expansion failure: a hint is cosmetic and
/// must never turn into a broken Today page.
SeriesEndInfo? seriesEndInfo(
  RecurrenceSpec spec, {
  required DateTime nowUtc,
  Set<String> skippedOccurrenceIds = const {},
  int threshold = 3,
}) {
  final bound = _seriesBound(spec);
  if (bound == null) return null;
  final from = _nowNominal(spec, nowUtc);
  final List<RecurrenceOccurrence> occurrences;
  try {
    // limit + 1: the engine throws once the result exceeds the limit, which
    // is exactly the "more than threshold remain" answer.
    occurrences = expandSeriesRange(
      spec,
      from: from,
      to: bound,
      limit: threshold + 1,
    );
  } on RecurrenceExpansionException {
    return null;
  } on RecurrenceRuleException {
    return null;
  }
  final remaining = occurrences
      .where((o) => !skippedOccurrenceIds.contains(o.occurrenceId.value))
      .length;
  if (remaining > threshold) return null;
  return SeriesEndInfo(remaining: remaining, isLast: remaining == 1);
}

/// A copy of [spec] extended by [additional] occurrences (R9.1 §13.5.3).
///
/// COUNT grows by the requested amount. UNTIL moves to the [additional]-th
/// occurrence after the current last one, so a weekly BYDAY or monthly 31st
/// rule is extended by real occurrences rather than by a guessed number of
/// days. Unbounded series cannot be "extended" and return null.
RecurrenceSpec? extendSpec(RecurrenceSpec spec, {required int additional}) {
  if (additional <= 0) return null;
  final count = spec.rule.count;
  if (count != null) {
    final next = count + additional;
    if (next > ValidatedRRule.maximumCount) return null;
    return RecurrenceSpec.parse(
      anchor: spec.anchor,
      timeZone: spec.timeZone,
      rrule: ruleWithCount(spec.rule, next),
    );
  }
  if (spec.rule.until == null) return null;
  final last = lastOccurrence(spec);
  if (last == null) return null;
  final patternRule = ruleBase(spec.rule);
  final RecurrenceSpec pattern;
  try {
    pattern = RecurrenceSpec.parse(
      anchor: spec.anchor,
      timeZone: spec.timeZone,
      rrule: patternRule,
    );
  } on RecurrenceRuleException {
    return null;
  } on ArgumentError {
    return null;
  }
  var windowCount = additional + 2;
  while (windowCount <= ValidatedRRule.maximumCount) {
    final List<RecurrenceOccurrence> occurrences;
    try {
      occurrences = expandSeriesRange(
        pattern,
        to: _farNominal(spec, windowCount),
        limit: ValidatedRRule.maximumCount,
      );
    } on RecurrenceExpansionException {
      return null;
    } on RecurrenceRuleException {
      return null;
    }
    final lastIndex = occurrences.indexWhere(
      (o) => _compare(o.nominal, last.nominal) == 0,
    );
    if (lastIndex >= 0 && lastIndex + additional < occurrences.length) {
      return _boundedAt(spec, occurrences[lastIndex + additional]);
    }
    windowCount *= 2;
  }
  return null;
}

/// [rule] without its COUNT/UNTIL term, ready for a new bound.
String ruleBase(ValidatedRRule rule) => rule.canonical
    .split(';')
    .where((part) => !part.startsWith('COUNT=') && !part.startsWith('UNTIL='))
    .join(';');

String ruleWithCount(ValidatedRRule rule, int count) =>
    '${ruleBase(rule)};COUNT=$count';

String ruleWithUntilDate(ValidatedRRule rule, LocalDate date) =>
    '${ruleBase(rule)};UNTIL=${date.canonical.replaceAll('-', '')}';

String ruleWithUntilInstant(ValidatedRRule rule, DateTime instant) =>
    '${ruleBase(rule)};UNTIL=${utcRuleStamp(instant.toUtc())}';

/// `YYYYMMDDTHHMMSSZ`, the only UNTIL form a DATE-TIME rule accepts.
String utcRuleStamp(DateTime value) {
  final utc = value.toUtc();
  String two(int part) => part.toString().padLeft(2, '0');
  return '${utc.year.toString().padLeft(4, '0')}'
      '${two(utc.month)}${two(utc.day)}T'
      '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
}

// ── internals ────────────────────────────────────────────────────────────

int _compare(RecurrenceLocalValue left, RecurrenceLocalValue right) =>
    left.canonical.compareTo(right.canonical);

/// The last nominal value a bounded series can reach, or null when unbounded.
RecurrenceLocalValue? _seriesBound(RecurrenceSpec spec) {
  final count = spec.rule.count;
  if (count != null) {
    return _farNominal(spec, count);
  }
  final until = spec.rule.until;
  if (until == null) return null;
  if (spec.anchor.value is LocalDate) {
    return LocalDate(until.year, until.month, until.day);
  }
  final local = _localFields(spec.timeZone, until);
  return LocalDateTime(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
    local.second,
  );
}

RecurrenceWindow _window(
  RecurrenceSpec spec, {
  RecurrenceLocalValue? from,
  required RecurrenceLocalValue to,
}) {
  final anchor = spec.anchor.value;
  switch (anchor) {
    case LocalDate anchorDate:
      final start = from is LocalDate ? from : anchorDate;
      final safeStart = start.compareTo(anchorDate) < 0 ? anchorDate : start;
      final end = (to as LocalDate).addDays(1);
      return LocalDateWindow(startInclusive: safeStart, endExclusive: end);
    case LocalDateTime anchorDateTime:
      final start = from is LocalDateTime ? from : anchorDateTime;
      final startFields = start.compareTo(anchorDateTime) < 0
          ? anchorDateTime
          : start;
      final endFields = to as LocalDateTime;
      return InstantWindow(
        startInclusive: _utcFields(startFields).subtract(
          const Duration(days: 2),
        ),
        endExclusive: _utcFields(endFields).add(const Duration(days: 3)),
      );
  }
}

DateTime _utcFields(RecurrenceLocalValue value) {
  final dateTime = value as LocalDateTime;
  return DateTime.utc(
    dateTime.year,
    dateTime.month,
    dateTime.day,
    dateTime.hour,
    dateTime.minute,
    dateTime.second,
  );
}

/// Worst-case days one rule period can span, scaled by INTERVAL.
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

/// "Now" as a nominal value in the series' own terms: a local date for DATE
/// series, a wall-clock time in the series zone for DATE-TIME series.
RecurrenceLocalValue _nowNominal(RecurrenceSpec spec, DateTime nowUtc) {
  final local = _localFields(spec.timeZone, nowUtc);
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

DateTime _localFields(String timeZone, DateTime instant) {
  final location = tz.getLocation(timeZone);
  final local = tz.TZDateTime.from(instant, location);
  return DateTime(
    local.year,
    local.month,
    local.day,
    local.hour,
    local.minute,
    local.second,
  );
}

RecurrenceLocalValue _nominalAfterDays(RecurrenceLocalValue value, int days) {
  switch (value) {
    case LocalDate date:
      return date.addDays(days);
    case LocalDateTime dateTime:
      return dateTime.addCalendarDays(days);
  }
}

/// A nominal value far enough ahead to hold [occurrences] occurrences of a
/// sparse rule (5th Monday, leap-day yearly, …): eight periods per occurrence
/// plus a year of slack, clamped to a date the model can still represent.
RecurrenceLocalValue _farNominal(RecurrenceSpec spec, int occurrences) {
  final anchor = spec.anchor.value;
  final anchorYear = switch (anchor) {
    LocalDate date => date.year,
    LocalDateTime dateTime => dateTime.year,
  };
  final span = _spanDays(spec);
  final maxDays = (9999 - anchorYear) * 366;
  var days = span * (occurrences * 8 + 1) + 400;
  if (days > maxDays) days = maxDays;
  return _nominalAfterDays(anchor, days);
}
