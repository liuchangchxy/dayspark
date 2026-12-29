import 'dart:convert';

import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../db.dart';

const int windowExpansionCap = 500;

const String _fallbackTimeZone = 'UTC';

class WindowInstance {
  const WindowInstance({
    required this.master,
    required this.start,
    required this.end,
  });

  final RecordRow master;
  final DateTime start;
  final DateTime end;
}

class WindowExpansion {
  const WindowExpansion({
    required this.instances,
    required this.truncated,
    required this.invalidRruleIds,
  });

  final List<WindowInstance> instances;
  final bool truncated;
  final List<String> invalidRruleIds;
}

// Half-open [from, to) expansion over rows already window-filtered by
// queryRecords: recurring masters (payload.rrule set) generate one instance
// per occurrence overlapping the window, non-recurring rows contribute their
// raw interval when it overlaps. Expansion uses the shared recurrence engine
// so wall-clock zone rules and DST gap/fold semantics match the clients:
// payload.timezone is the series IANA zone when present and valid; legacy
// payloads without it expand in UTC. payload.exdates removes individual
// occurrences in that zone. Invalid or unsupported rrule strings fall back to
// the raw [start, end) overlap and are listed in invalidRruleIds so callers
// can surface degraded recurrence. Total instances are capped (500 by
// default); truncated tells the caller the window held more.
WindowExpansion expandRecordsInWindow(
  Iterable<RecordRow> rows, {
  required DateTime from,
  required DateTime to,
  int cap = windowExpansionCap,
}) {
  final fromUtc = from.toUtc();
  final toUtc = to.toUtc();
  final instances = <WindowInstance>[];
  final invalidRruleIds = <String>[];
  var truncated = false;

  for (final row in rows) {
    if (truncated) {
      break;
    }
    if (row.type != 'event') {
      continue;
    }
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    final start = _parseUtc(payload['startDt']);
    if (start == null || !start.isBefore(toUtc)) {
      continue;
    }
    final isAllDay = payload['isAllDay'] == true;
    final duration = effectiveEventEnd(
      start,
      _parseUtc(payload['endDt']) ?? start,
      isAllDay: isAllDay,
    ).difference(start);

    final rawRrule = payload['rrule'];
    if (rawRrule is! String || rawRrule.isEmpty) {
      if (_overlaps(start, duration, fromUtc, toUtc)) {
        instances.add(
          WindowInstance(master: row, start: start, end: start.add(duration)),
        );
      }
      continue;
    }

    final zone = isAllDay
        ? _resolveTimeZone(_fallbackTimeZone)
        : _resolveTimeZone(payload['timezone']);
    final exdates = _parseExdates(payload['exdates'], zone.location);

    final String normalizedRule;
    final RecurrenceSpec spec;
    try {
      normalizedRule = _normalizeRule(rawRrule);
      // All-day events encode civil dates at UTC midnight (00:00Z); keep
      // the UTC calendar date instead of shifting it into a negative zone.
      final LocalDateTime anchorValue;
      if (isAllDay) {
        anchorValue = LocalDateTime(start.year, start.month, start.day, 0, 0, 0);
      } else {
        final localStart = tz.TZDateTime.from(start, zone.location);
        anchorValue = LocalDateTime(
          localStart.year,
          localStart.month,
          localStart.day,
          localStart.hour,
          localStart.minute,
          localStart.second,
        );
      }
      spec = RecurrenceSpec.parse(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.start,
          value: anchorValue,
        ),
        timeZone: zone.name,
        rrule: normalizedRule,
      );
    } on Object {
      invalidRruleIds.add(row.id);
      if (_overlaps(start, duration, fromUtc, toUtc)) {
        instances.add(
          WindowInstance(master: row, start: start, end: start.add(duration)),
        );
      }
      continue;
    }

    // Occurrences run from DTSTART forward, so the search starts at the first
    // instant that could still overlap the window; before=to keeps infinite
    // rules finite. One microsecond past from-duration drops an occurrence
    // that ends exactly at the window start (half-open overlap excludes it).
    final searchStart = fromUtc
        .subtract(duration)
        .add(const Duration(microseconds: 1));
    if (!searchStart.isBefore(toUtc)) {
      continue;
    }
    // Leave room for every EXDATE plus one extra so the probe still sees an
    // occurrence beyond the total cap after exclusions are applied.
    final remaining = cap - instances.length;
    final probeCap = remaining + exdates.length + 1;
    if (probeCap < 1) {
      continue;
    }
    final CappedExpansion expansion;
    try {
      expansion = const RecurrenceEngine().expandCapped(
        spec,
        window: InstantWindow(startInclusive: searchStart, endExclusive: toUtc),
        cap: probeCap > RecurrenceEngine.maximumOccurrencesPerExpansion
            ? RecurrenceEngine.maximumOccurrencesPerExpansion
            : probeCap,
      );
    } on Object {
      invalidRruleIds.add(row.id);
      if (_overlaps(start, duration, fromUtc, toUtc)) {
        instances.add(
          WindowInstance(master: row, start: start, end: start.add(duration)),
        );
      }
      continue;
    }

    for (final occurrence in expansion.occurrences) {
      final nominal = occurrence.nominal;
      if (nominal is! LocalDateTime) continue;
      if (exdates.contains(_minuteKey(nominal))) continue;
      final instanceStart = occurrence.resolvedInstant?.toUtc();
      if (instanceStart == null) continue;
      if (!_overlaps(instanceStart, duration, fromUtc, toUtc)) continue;

      if (instances.length >= cap) {
        truncated = true;
        break;
      }
      instances.add(
        WindowInstance(
          master: row,
          start: instanceStart,
          end: instanceStart.add(duration),
        ),
      );
    }
    if (truncated) {
      break;
    }
    // `expandCapped` stopped because the row held more candidates than the
    // probe requested. Since the probe included room for every EXDATE, that
    // means there are more real occurrences past the total cap.
    if (expansion.truncated) {
      truncated = true;
      break;
    }
  }

  instances.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    return byStart != 0 ? byStart : a.master.id.compareTo(b.master.id);
  });
  return WindowExpansion(
    instances: instances,
    truncated: truncated,
    invalidRruleIds: invalidRruleIds,
  );
}

// Exclusive-end view of a record's raw interval: end wins when it is after
// start, otherwise a zero-length all-day row occupies its day and any other
// zero-length row gets a 1h floor (same S1 guard as the client calendar).
// record_query.dart mirrors this rule in SQL.
DateTime effectiveEventEnd(
  DateTime start,
  DateTime end, {
  required bool isAllDay,
}) {
  if (end.isAfter(start)) {
    return end;
  }
  return isAllDay
      ? start.add(const Duration(days: 1))
      : start.add(const Duration(hours: 1));
}

bool _overlaps(DateTime start, Duration duration, DateTime from, DateTime to) =>
    start.isBefore(to) && start.add(duration).isAfter(from);

DateTime? _parseUtc(Object? raw) {
  if (raw is! String) {
    return null;
  }
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) {
    return null;
  }
  return parsed.toUtc();
}

String _normalizeRule(String raw) {
  final trimmed = raw.trim();
  final bare = trimmed.toUpperCase().startsWith('RRULE:')
      ? trimmed.substring(6).trim()
      : trimmed;
  // Legacy MCP payloads stored UNTIL without the UTC Z suffix because the
  // rrule library defaulted to local-time formatting. The stored startDt was
  // always UTC and old expansion treated those fields as UTC, so restore Z.
  return bare.replaceAllMapped(
    RegExp(r'UNTIL=(\d{8}T\d{6})(?=;|$)', caseSensitive: false),
    (match) => 'UNTIL=${match.group(1)}Z',
  );
}

bool _timezoneDataReady = false;

void _ensureTimezoneData() {
  if (_timezoneDataReady) return;
  if (!tz.timeZoneDatabase.isInitialized) {
    tzdata.initializeTimeZones();
  }
  _timezoneDataReady = true;
}

({String name, tz.Location location}) _resolveTimeZone(Object? raw) {
  _ensureTimezoneData();
  if (raw is String) {
    final name = raw.trim();
    try {
      IanaTimeZone.validateSyntax(name);
      return (name: name, location: tz.getLocation(name));
    } on Object {
      // Unknown or malformed legacy metadata: fall through to UTC.
    }
  }
  return (name: _fallbackTimeZone, location: tz.getLocation(_fallbackTimeZone));
}

/// EXDATE keys are nominal wall-clock minutes in the series zone so a local
/// date-time matches the occurrence's local date-time, while an offset/Z
/// value is converted to the series zone first. Malformed lines are ignored
/// like the client parser does.
Set<String> _parseExdates(Object? raw, tz.Location location) {
  if (raw is! String || raw.trim().isEmpty) return const <String>{};
  final keys = <String>{};
  for (final line in raw.split('\n')) {
    final value = line.trim();
    if (value.isEmpty) continue;
    try {
      if (RegExp(r'(?:[zZ]|[+-]\d{2}:?\d{2})$').hasMatch(value)) {
        final instant = DateTime.parse(value).toUtc();
        final local = tz.TZDateTime.from(instant, location);
        keys.add(
          _key(local.year, local.month, local.day, local.hour, local.minute),
        );
      } else {
        final match = RegExp(
          r'^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2}))?',
        ).firstMatch(value);
        if (match == null) continue;
        keys.add(
          _key(
            int.parse(match.group(1)!),
            int.parse(match.group(2)!),
            int.parse(match.group(3)!),
            int.parse(match.group(4) ?? '0'),
            int.parse(match.group(5) ?? '0'),
          ),
        );
      }
    } on Object {
      // Drop a bad line rather than failing the whole series.
    }
  }
  return keys;
}

String _minuteKey(LocalDateTime value) =>
    _key(value.year, value.month, value.day, value.hour, value.minute);

String _key(int year, int month, int day, int hour, int minute) =>
    '$year-$month-$day $hour:$minute';
