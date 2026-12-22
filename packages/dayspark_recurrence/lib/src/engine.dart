part of '../dayspark_recurrence.dart';

int? _cachedTimezoneHorizonYear;

final class RecurrenceExpansionException implements Exception {
  const RecurrenceExpansionException(this.message);

  final String message;

  @override
  String toString() => 'RecurrenceExpansionException: $message';
}

final class CappedExpansion {
  const CappedExpansion({required this.occurrences, required this.truncated});

  final List<RecurrenceOccurrence> occurrences;
  final bool truncated;
}

final class RecurrenceEngine {
  const RecurrenceEngine();

  static const maximumOccurrencesPerExpansion = 10000;
  static const maximumCalendarPeriodsToScan = 100000;

  /// Raw candidates examined before a skip filter gives up. COUNT is capped at
  /// 10000 and weekend/holiday filters skip at most about a third of daily
  /// candidates, so a well-formed filtered series stays under this; exceeding
  /// it throws instead of silently returning fewer occurrences.
  static const _filteredCandidateScanLimit = 20000;
  static const _offsetSafetyMargin = Duration(days: 2);

  List<RecurrenceOccurrence> expand(
    RecurrenceSpec spec, {
    required RecurrenceWindow window,
    required int limit,
  }) {
    return _expandInternal(
      spec,
      window: window,
      limit: limit,
      truncate: false,
    ).occurrences;
  }

  /// Expands up to [cap] occurrences in [window]. Unlike [expand], a series
  /// with more matches does not fail: the first [cap] are returned in order
  /// with [CappedExpansion.truncated] set, which lets callers bound work
  /// without turning an over-full window into an error.
  CappedExpansion expandCapped(
    RecurrenceSpec spec, {
    required RecurrenceWindow window,
    required int cap,
  }) {
    return _expandInternal(spec, window: window, limit: cap, truncate: true);
  }

  CappedExpansion _expandInternal(
    RecurrenceSpec spec, {
    required RecurrenceWindow window,
    required int limit,
    required bool truncate,
  }) {
    if (limit < 1 || limit > maximumOccurrencesPerExpansion) {
      throw ArgumentError.value(
        limit,
        'limit',
        'Must be between 1 and $maximumOccurrencesPerExpansion.',
      );
    }
    final isDate = spec.anchor.valueType == RecurrenceValueType.date;
    if ((isDate && window is! LocalDateWindow) ||
        (!isDate && window is! InstantWindow)) {
      throw ArgumentError('Window type must match the recurrence anchor.');
    }

    final location = isDate ? null : _getLocation(spec.timeZone);
    final start = spec.anchor.value._calendarCandidate;
    final candidateBounds = _candidateBounds(
      spec.anchor.value,
      window,
      location,
    );
    var before = candidateBounds.before;
    if (spec.anchor.valueType == RecurrenceValueType.dateTime &&
        spec.rule.until != null) {
      final untilLocal = _calendarFields(
        tz.TZDateTime.from(spec.rule.until!, location!),
      ).add(_offsetSafetyMargin);
      if (untilLocal.isBefore(before)) before = untilLocal;
    }
    if (before.isBefore(start) ||
        (candidateBounds.after != null &&
            !candidateBounds.after!.isBefore(before))) {
      return const CappedExpansion(occurrences: [], truncated: false);
    }
    if (!isDate && before.year > _timezoneHorizonYear()) {
      throw const RecurrenceExpansionException(
        'The query exceeds the future transition horizon in the bundled timezone database.',
      );
    }
    if (spec.rule.hasLocalizedExpansion) {
      return _expandLocalized(
        spec,
        window,
        limit,
        isDate: isDate,
        location: location,
        bounds: _CandidateBounds(candidateBounds.after, before),
        truncate: truncate,
      );
    }
    _checkScanDistance(start, candidateBounds.after, before, spec.rule);

    final instances = spec.rule.toLibraryRule().getInstances(
      start: start,
      after: candidateBounds.after,
      before: before,
      includeBefore: false,
    );
    final result = <RecurrenceOccurrence>[];
    var examined = 0;
    for (final candidate in instances) {
      examined++;
      if (examined > maximumOccurrencesPerExpansion + 4) {
        throw const RecurrenceExpansionException(
          'Candidate safety limit exceeded.',
        );
      }
      final nominal = isDate
          ? LocalDate(candidate.year, candidate.month, candidate.day)
          : LocalDateTime(
              candidate.year,
              candidate.month,
              candidate.day,
              candidate.hour,
              candidate.minute,
              candidate.second,
            );
      final resolvedInstant = switch (nominal) {
        LocalDateTime value => _resolveLocalDateTime(value, location!),
        LocalDate() => null,
      };
      if (!_insideWindow(nominal, resolvedInstant, window)) continue;
      if (!_beforeUntil(spec.rule, nominal, resolvedInstant)) continue;
      if (result.length == limit) {
        if (truncate) {
          return CappedExpansion(
            occurrences: List.unmodifiable(result),
            truncated: true,
          );
        }
        throw RecurrenceExpansionException(
          'Expansion exceeds the requested limit of $limit occurrences.',
        );
      }
      result.add(
        RecurrenceOccurrence(
          nominal: nominal,
          occurrenceId: OccurrenceId.forNominal(nominal, spec.timeZone),
          resolvedInstant: resolvedInstant,
        ),
      );
    }
    return CappedExpansion(
      occurrences: List.unmodifiable(result),
      truncated: false,
    );
  }

  tz.Location _getLocation(String timeZone) {
    IanaTimeZone.validateSyntax(timeZone);
    if (!tz.timeZoneDatabase.isInitialized) {
      throw const RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        'Timezone database is not initialized.',
      );
    }
    try {
      return tz.getLocation(timeZone);
    } on tz.LocationNotFoundException {
      throw RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        'Unknown IANA timezone: $timeZone.',
      );
    } on StateError {
      throw const RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        'Timezone database is not initialized.',
      );
    }
  }

  _CandidateBounds _candidateBounds(
    RecurrenceLocalValue anchor,
    RecurrenceWindow window,
    tz.Location? location,
  ) {
    if (window case final LocalDateWindow dateWindow) {
      final after = dateWindow.startInclusive.addDays(-1)._calendarCandidate;
      final before = dateWindow.endExclusive._calendarCandidate;
      return _CandidateBounds(
        after.isAfter(anchor._calendarCandidate) ? after : null,
        before,
      );
    }
    final instantWindow = window as InstantWindow;
    final localStart = _calendarFields(
      tz.TZDateTime.from(instantWindow.startInclusive, location!),
    );
    final localEnd = _calendarFields(
      tz.TZDateTime.from(instantWindow.endExclusive, location),
    );
    final after = localStart.subtract(_offsetSafetyMargin);
    final before = localEnd.add(_offsetSafetyMargin);
    final anchorFields = anchor._calendarCandidate;
    return _CandidateBounds(after.isAfter(anchorFields) ? after : null, before);
  }

  DateTime _calendarFields(DateTime value) => DateTime.utc(
    value.year,
    value.month,
    value.day,
    value.hour,
    value.minute,
    value.second,
  );

  int _timezoneHorizonYear() {
    final cached = _cachedTimezoneHorizonYear;
    if (cached != null) return cached;
    final counts = <int, int>{};
    for (final location in tz.timeZoneDatabase.locations.values) {
      if (location.transitionAt.isEmpty) continue;
      final last = location.transitionAt.last;
      if (last <= tz.minTime || last >= tz.maxTime) continue;
      final year = DateTime.fromMillisecondsSinceEpoch(last, isUtc: true).year;
      counts.update(year, (count) => count + 1, ifAbsent: () => 1);
    }
    if (counts.isEmpty) {
      throw const RecurrenceExpansionException(
        'Timezone database has no finite transition horizon.',
      );
    }
    final horizon = counts.entries.reduce((left, right) {
      if (left.value == right.value) {
        return left.key < right.key ? left : right;
      }
      return left.value > right.value ? left : right;
    }).key;
    _cachedTimezoneHorizonYear = horizon;
    return horizon;
  }

  void _checkScanDistance(
    DateTime start,
    DateTime? after,
    DateTime before,
    ValidatedRRule rule,
  ) {
    if (rule.count != null) return;
    final boundaries = after == null ? [before] : [after, before];
    final periods = boundaries
        .map(
          (boundary) => switch (rule.frequency) {
            'DAILY' => boundary.difference(start).inDays,
            'WEEKLY' => boundary.difference(start).inDays ~/ 7,
            'MONTHLY' =>
              (boundary.year - start.year) * 12 + boundary.month - start.month,
            'YEARLY' => boundary.year - start.year,
            _ => 0,
          },
        )
        .reduce((left, right) => left > right ? left : right);
    if (periods > 0 &&
        periods ~/ rule.interval > maximumCalendarPeriodsToScan) {
      throw const RecurrenceExpansionException(
        'Query range is too far from its anchor for a bounded expansion.',
      );
    }
  }

  bool _insideWindow(
    RecurrenceLocalValue nominal,
    DateTime? resolvedInstant,
    RecurrenceWindow window,
  ) => switch ((nominal, resolvedInstant, window)) {
    (LocalDate date, null, LocalDateWindow range) =>
      date.compareTo(range.startInclusive) >= 0 &&
          date.compareTo(range.endExclusive) < 0,
    (_, final DateTime instant, InstantWindow range) =>
      !instant.isBefore(range.startInclusive) &&
          instant.isBefore(range.endExclusive),
    _ => false,
  };

  bool _beforeUntil(
    ValidatedRRule rule,
    RecurrenceLocalValue nominal,
    DateTime? resolvedInstant,
  ) {
    if (rule.until == null) return true;
    if (rule.valueType == RecurrenceValueType.date) {
      return (nominal as LocalDate).compareTo(rule._untilDate!) <= 0;
    }
    return resolvedInstant != null && !resolvedInstant.isAfter(rule.until!);
  }

  CappedExpansion _expandLocalized(
    RecurrenceSpec spec,
    RecurrenceWindow window,
    int limit, {
    required bool isDate,
    required tz.Location? location,
    required _CandidateBounds bounds,
    required bool truncate,
  }) {
    final rule = spec.rule;
    final anchor = spec.anchor.value._calendarCandidate;
    final result = <RecurrenceOccurrence>[];
    var counted = 0;
    var scanned = 0;
    var truncated = false;

    bool addCandidate(DateTime calendarDate, {bool adjusted = false}) {
      scanned++;
      if (scanned > maximumCalendarPeriodsToScan) {
        throw const RecurrenceExpansionException(
          'Candidate safety limit exceeded.',
        );
      }
      if (calendarDate.isBefore(anchor) ||
          !calendarDate.isBefore(bounds.before)) {
        return true;
      }
      final nominal = isDate
          ? LocalDate(calendarDate.year, calendarDate.month, calendarDate.day)
          : LocalDateTime(
              calendarDate.year,
              calendarDate.month,
              calendarDate.day,
              anchor.hour,
              anchor.minute,
              anchor.second,
            );
      final resolvedInstant = switch (nominal) {
        LocalDateTime value => _resolveLocalDateTime(value, location!),
        LocalDate() => null,
      };
      if (!_insideWindow(nominal, resolvedInstant, window)) return true;
      if (!_beforeUntil(rule, nominal, resolvedInstant)) return true;
      if (result.length == limit) {
        if (truncate) {
          truncated = true;
          return false;
        }
        throw RecurrenceExpansionException(
          'Expansion exceeds the requested limit of $limit occurrences.',
        );
      }
      counted++;
      result.add(
        RecurrenceOccurrence(
          nominal: nominal,
          occurrenceId: OccurrenceId.forNominal(nominal, spec.timeZone),
          resolvedInstant: resolvedInstant,
          adjusted: adjusted,
        ),
      );
      return rule.count == null || counted < rule.count!;
    }

    Iterable<_LocalizedCandidate> candidates() sync* {
      switch (rule.localizedKind) {
        case RecurrenceLocalizedKind.statutoryWorkday:
          var cursor = anchor;
          while (cursor.isBefore(bounds.before)) {
            if (_isWorkingDay(cursor)) {
              yield _LocalizedCandidate(cursor);
            }
            cursor = cursor.add(const Duration(days: 1));
          }
        case RecurrenceLocalizedKind.ebbinghaus:
          const offsets = [0, 1, 2, 4, 7, 15];
          for (var index = 0; ; index++) {
            final offset = index < offsets.length
                ? offsets[index]
                : 15 + (index - 5) * 15;
            final candidate = anchor.add(Duration(days: offset));
            if (!candidate.isBefore(bounds.before)) break;
            yield _LocalizedCandidate(candidate);
          }
        case RecurrenceLocalizedKind.lunarYearly:
          final anchorLunar = Lunar.fromDate(anchor);
          final month = anchorLunar.getMonth().abs();
          final wantedDay = anchorLunar.getDay();
          var lunarYear = anchorLunar.getYear();
          while (true) {
            final monthInfo = LunarMonth.fromYm(lunarYear, month);
            if (monthInfo == null) {
              throw const RecurrenceExpansionException(
                'Year is outside the bundled lunar calendar data range.',
              );
            }
            final dayCount = monthInfo.getDayCount();
            final day = wantedDay > dayCount ? dayCount : wantedDay;
            final solar = Lunar.fromYmd(lunarYear, month, day).getSolar();
            final candidate = DateTime.utc(
              solar.getYear(),
              solar.getMonth(),
              solar.getDay(),
            );
            if (!candidate.isBefore(bounds.before) &&
                candidate.isAfter(anchor)) {
              break;
            }
            yield _LocalizedCandidate(candidate, adjusted: day != wantedDay);
            lunarYear++;
          }
        case RecurrenceLocalizedKind.monthlyNthWeekday:
          final token = rule.byDay.single;
          final ordinal = int.parse(token.substring(0, token.length - 2));
          final weekday = _weekdayCode(token.substring(token.length - 2));
          var monthIndex = anchor.year * 12 + anchor.month - 1;
          while (true) {
            final year = monthIndex ~/ 12;
            final month = monthIndex % 12 + 1;
            final firstOfMonth = DateTime.utc(year, month, 1);
            if (!firstOfMonth.isBefore(bounds.before)) break;
            final daysInMonth = DateTime.utc(year, month + 1, 0).day;
            final first = 1 + (weekday - firstOfMonth.weekday + 7) % 7;
            var day = first + (ordinal - 1) * 7;
            var adjusted = false;
            if (day > daysInMonth) {
              day = first + ((daysInMonth - first) ~/ 7) * 7;
              adjusted = true;
            }
            yield _LocalizedCandidate(
              DateTime.utc(year, month, day),
              adjusted: adjusted,
            );
            monthIndex += rule.interval;
          }
        case null:
          for (final instance in _filteredLibraryInstances(
            rule,
            anchor: anchor,
            bounds: bounds,
          )) {
            yield _LocalizedCandidate(instance);
          }
      }
    }

    for (final candidate in candidates()) {
      if (!addCandidate(candidate.date, adjusted: candidate.adjusted)) break;
    }
    return CappedExpansion(
      occurrences: List.unmodifiable(result),
      truncated: truncated,
    );
  }

  Iterable<DateTime> _filteredLibraryInstances(
    ValidatedRRule rule, {
    required DateTime anchor,
    required _CandidateBounds bounds,
  }) sync* {
    final countBounded = rule.count != null;
    final libraryRule = countBounded
        ? rule.toLibraryRuleOmittingCount()
        : rule.toLibraryRule();
    final Iterable<DateTime> instances;
    if (countBounded) {
      // COUNT counts emitted occurrences after filtering, so every candidate
      // from the anchor must be examined; the caller enforces the scan cap.
      instances = libraryRule.getInstances(
        start: anchor,
        before: bounds.before,
      );
    } else {
      instances = libraryRule.getInstances(
        start: anchor,
        after: bounds.after,
        before: bounds.before,
      );
    }
    var rawScanned = 0;
    for (final instance in instances) {
      rawScanned++;
      if (rawScanned > _filteredCandidateScanLimit) {
        throw const RecurrenceExpansionException(
          'Candidate safety limit exceeded.',
        );
      }
      if (_passesSkipFilters(rule, instance)) yield instance;
    }
  }

  bool _passesSkipFilters(ValidatedRRule rule, DateTime date) {
    if (rule.skipFilters.contains(RecurrenceSkipFilter.weekend) &&
        (date.weekday == DateTime.saturday ||
            date.weekday == DateTime.sunday)) {
      return false;
    }
    if (rule.skipFilters.contains(RecurrenceSkipFilter.holiday) &&
        _isRestDay(date)) {
      return false;
    }
    return true;
  }

  bool _isWorkingDay(DateTime date) => !_isRestDay(date);

  /// Chinese statutory rest days and weekends are rest days; makeup workdays
  /// (`班`, a weekend day marked as work) are working days. Days outside the
  /// bundled holiday table fall back to Monday–Friday.
  bool _isRestDay(DateTime date) {
    final mark = HolidayUtil.getHolidayByYmd(date.year, date.month, date.day);
    if (mark != null) return !mark.isWork();
    return date.weekday == DateTime.saturday || date.weekday == DateTime.sunday;
  }

  int _weekdayCode(String code) => switch (code) {
    'MO' => DateTime.monday,
    'TU' => DateTime.tuesday,
    'WE' => DateTime.wednesday,
    'TH' => DateTime.thursday,
    'FR' => DateTime.friday,
    'SA' => DateTime.saturday,
    'SU' => DateTime.sunday,
    _ => throw const RecurrenceExpansionException('Invalid weekday code.'),
  };
}

final class _LocalizedCandidate {
  const _LocalizedCandidate(this.date, {this.adjusted = false});

  final DateTime date;
  final bool adjusted;
}

final class _CandidateBounds {
  const _CandidateBounds(this.after, this.before);

  final DateTime? after;
  final DateTime before;
}
