import 'dart:convert';

import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:dayspark_server/server.dart';
import 'package:test/test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

/// Differential check between the two recurrence implementations that ship:
/// the client/share package's [RecurrenceEngine] and the server's event
/// window expander (which backs busy intervals and MCP calendar windows).
///
/// The server receives bare RRULE values from event rows (`FREQ=...`), not
/// iCalendar content lines, so these cases intentionally use the wire form
/// that real clients persist and sync.
void main() {
  setUpAll(tzdata.initializeTimeZones);

  RecordRow eventRow({
    required String id,
    required DateTime start,
    required DateTime end,
    required String rrule,
    bool allDay = false,
  }) => RecordRow(
    userId: 'u1',
    id: id,
    type: 'event',
    payloadJson: jsonEncode({
      'summary': id,
      'startDt': start.toUtc().toIso8601String(),
      'endDt': end.toUtc().toIso8601String(),
      'isAllDay': allDay,
      'rrule': rrule,
    }),
    rev: 1,
    deleted: false,
    serverTs: DateTime.utc(2026, 1, 1),
    seq: 1,
    lastOpId: 'op',
  );

  final cases = <({String name, DateTime start, String rrule})>[
    (
      name: 'weekly BYDAY with COUNT',
      start: DateTime.utc(2026, 10, 5, 9),
      rrule: 'FREQ=WEEKLY;BYDAY=MO,WE;COUNT=4',
    ),
    (
      name: 'daily with interval and COUNT',
      start: DateTime.utc(2026, 10, 1, 9),
      rrule: 'FREQ=DAILY;INTERVAL=2;COUNT=3',
    ),
    (
      name: 'monthly BYMONTHDAY skips absent days',
      start: DateTime.utc(2026, 1, 31, 8, 30),
      rrule: 'FREQ=MONTHLY;BYMONTHDAY=31;COUNT=4',
    ),
    (
      name: 'inclusive UTC UNTIL',
      start: DateTime.utc(2026, 10, 1, 9),
      rrule: 'FREQ=DAILY;UNTIL=20261003T090000Z',
    ),
  ];

  for (final testCase in cases) {
    test('client and server agree: ${testCase.name}', () {
      final windowStart = DateTime.utc(2025, 12, 1);
      final windowEnd = DateTime.utc(2027, 2, 1);
      final spec = RecurrenceSpec.parse(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.start,
          value: LocalDateTime(
            testCase.start.year,
            testCase.start.month,
            testCase.start.day,
            testCase.start.hour,
            testCase.start.minute,
            testCase.start.second,
          ),
        ),
        timeZone: 'Etc/UTC',
        rrule: testCase.rrule,
      );
      final client = const RecurrenceEngine()
          .expand(
            spec,
            window: InstantWindow(
              startInclusive: windowStart,
              endExclusive: windowEnd,
            ),
            limit: 100,
          )
          .map((occurrence) => occurrence.resolvedInstant!.toUtc())
          .toList();

      final expansion = expandRecordsInWindow(
        [
          eventRow(
            id: 'ev',
            start: testCase.start,
            end: testCase.start.add(const Duration(minutes: 30)),
            rrule: testCase.rrule,
          ),
        ],
        from: windowStart,
        to: windowEnd,
      );
      final server = expansion.instances
          .map((instance) => instance.start.toUtc())
          .toList();

      expect(expansion.invalidRruleIds, isEmpty);
      expect(server, client, reason: testCase.name);
    });
  }

  test('server parses an iCalendar-prefixed rule too', () {
    final start = DateTime.utc(2026, 10, 1, 9);
    final expansion = expandRecordsInWindow(
      [
        eventRow(
          id: 'ev',
          start: start,
          end: start.add(const Duration(minutes: 30)),
          rrule: 'RRULE:FREQ=DAILY;COUNT=3',
        ),
      ],
      from: DateTime.utc(2026, 10, 1),
      to: DateTime.utc(2026, 10, 10),
    );
    expect(expansion.invalidRruleIds, isEmpty);
    expect(
      expansion.instances.map((instance) => instance.start.toUtc()),
      [
        DateTime.utc(2026, 10, 1, 9),
        DateTime.utc(2026, 10, 2, 9),
        DateTime.utc(2026, 10, 3, 9),
      ],
    );
  });
}
