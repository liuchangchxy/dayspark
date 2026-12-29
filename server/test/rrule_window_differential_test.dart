import 'dart:convert';

import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:dayspark_server/server.dart';
import 'package:test/test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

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
    String? timezone,
    String? exdates,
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
      if (timezone != null) 'timezone': timezone,
      if (exdates != null) 'exdates': exdates,
    }),
    rev: 1,
    deleted: false,
    serverTs: DateTime.utc(2026, 1, 1),
    seq: 1,
    lastOpId: 'op',
  );

  String minuteKey(DateTime local) =>
      '${local.year}-${local.month}-${local.day} '
      '${local.hour}:${local.minute}';

  List<DateTime> clientExpand({
    required DateTime localStart,
    required String timeZone,
    required String rrule,
    required DateTime windowStart,
    required DateTime windowEnd,
    Set<String> excludedMinutes = const {},
  }) {
    final spec = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.start,
        value: LocalDateTime(
          localStart.year,
          localStart.month,
          localStart.day,
          localStart.hour,
          localStart.minute,
          localStart.second,
        ),
      ),
      timeZone: timeZone,
      rrule: rrule,
    );
    return const RecurrenceEngine()
        .expand(
          spec,
          window: InstantWindow(
            startInclusive: windowStart,
            endExclusive: windowEnd,
          ),
          limit: 100,
        )
        .where((occurrence) {
          final nominal = occurrence.nominal as LocalDateTime;
          return !excludedMinutes.contains(
            minuteKey(
              DateTime(
                nominal.year,
                nominal.month,
                nominal.day,
                nominal.hour,
                nominal.minute,
              ),
            ),
          );
        })
        .map((occurrence) => occurrence.resolvedInstant!.toUtc())
        .toList();
  }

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
    expect(expansion.instances.map((instance) => instance.start.toUtc()), [
      DateTime.utc(2026, 10, 1, 9),
      DateTime.utc(2026, 10, 2, 9),
      DateTime.utc(2026, 10, 3, 9),
    ]);
  });

  final zoneCases =
      <
        ({
          String name,
          String zone,
          DateTime localStart,
          String rrule,
          DateTime windowStart,
          DateTime windowEnd,
          List<String> expected,
        })
      >[
        (
          name: 'daily wall clock crosses DST spring forward in New York',
          zone: 'America/New_York',
          localStart: DateTime(2026, 3, 6, 9),
          rrule: 'FREQ=DAILY;COUNT=5',
          windowStart: DateTime.utc(2026, 3, 5),
          windowEnd: DateTime.utc(2026, 3, 12),
          expected: [
            '2026-03-06T14:00:00.000Z',
            '2026-03-07T14:00:00.000Z',
            '2026-03-08T13:00:00.000Z',
            '2026-03-09T13:00:00.000Z',
            '2026-03-10T13:00:00.000Z',
          ],
        ),
        (
          name: 'daily wall clock resolves DST fold to the first instant',
          zone: 'America/New_York',
          localStart: DateTime(2026, 10, 31, 1, 30),
          rrule: 'FREQ=DAILY;COUNT=4',
          windowStart: DateTime.utc(2026, 10, 30),
          windowEnd: DateTime.utc(2026, 11, 4),
          expected: [
            '2026-10-31T05:30:00.000Z',
            '2026-11-01T05:30:00.000Z',
            '2026-11-02T06:30:00.000Z',
            '2026-11-03T06:30:00.000Z',
          ],
        ),
        (
          name: 'daily wall clock resolves DST gap with the pre-gap offset',
          zone: 'America/New_York',
          localStart: DateTime(2026, 3, 7, 2, 30),
          rrule: 'FREQ=DAILY;COUNT=3',
          windowStart: DateTime.utc(2026, 3, 6),
          windowEnd: DateTime.utc(2026, 3, 11),
          expected: [
            '2026-03-07T07:30:00.000Z',
            '2026-03-08T07:30:00.000Z',
            '2026-03-09T06:30:00.000Z',
          ],
        ),
        (
          name: 'daily wall clock in Asia/Shanghai stays at local 09:00',
          zone: 'Asia/Shanghai',
          localStart: DateTime(2026, 5, 1, 9),
          rrule: 'FREQ=DAILY;COUNT=3',
          windowStart: DateTime.utc(2026, 4, 30),
          windowEnd: DateTime.utc(2026, 5, 4),
          expected: [
            '2026-05-01T01:00:00.000Z',
            '2026-05-02T01:00:00.000Z',
            '2026-05-03T01:00:00.000Z',
          ],
        ),
        (
          name: 'weekend skip filter runs in the series wall clock zone',
          zone: 'Asia/Shanghai',
          localStart: DateTime(2026, 5, 1, 9),
          rrule: 'FREQ=DAILY;COUNT=6;X-DS-SKIP=WEEKEND',
          windowStart: DateTime.utc(2026, 4, 30),
          windowEnd: DateTime.utc(2026, 5, 12),
          expected: [
            '2026-05-01T01:00:00.000Z',
            '2026-05-04T01:00:00.000Z',
            '2026-05-05T01:00:00.000Z',
            '2026-05-06T01:00:00.000Z',
            '2026-05-07T01:00:00.000Z',
            '2026-05-08T01:00:00.000Z',
          ],
        ),
      ];

  for (final testCase in zoneCases) {
    test('client and server agree: ${testCase.name}', () {
      final location = tz.getLocation(testCase.zone);
      final start = tz.TZDateTime(
        location,
        testCase.localStart.year,
        testCase.localStart.month,
        testCase.localStart.day,
        testCase.localStart.hour,
        testCase.localStart.minute,
      ).toUtc();
      final expected = testCase.expected
          .map(DateTime.parse)
          .map((value) => value.toUtc())
          .toList();
      final client = clientExpand(
        localStart: testCase.localStart,
        timeZone: testCase.zone,
        rrule: testCase.rrule,
        windowStart: testCase.windowStart,
        windowEnd: testCase.windowEnd,
      );
      expect(client, expected, reason: 'shared engine expectation');

      final expansion = expandRecordsInWindow(
        [
          eventRow(
            id: 'ev',
            start: start,
            end: start.add(const Duration(minutes: 30)),
            rrule: testCase.rrule,
            timezone: testCase.zone,
          ),
        ],
        from: testCase.windowStart,
        to: testCase.windowEnd,
      );
      final server = expansion.instances
          .map((instance) => instance.start.toUtc())
          .toList();
      expect(expansion.invalidRruleIds, isEmpty);
      expect(server, client, reason: testCase.name);
    });
  }

  test('server applies EXDATE in the series wall clock zone', () {
    final location = tz.getLocation('America/New_York');
    final start = tz.TZDateTime(location, 2026, 3, 6, 9).toUtc();
    final windowStart = DateTime.utc(2026, 3, 5);
    final windowEnd = DateTime.utc(2026, 3, 15);
    final exdates = [
      '2026-03-08T09:00:00', // naive wall-clock minute (EDT)
      '2026-03-09T13:00:00Z', // UTC instant converted to 09:00 EDT
      '2026-03-07T09:00:00-05:00', // offset instant converted to 09:00 EST
      '2026-03-10 09:00', // space separator
      'not-a-date',
      '',
    ].join('\n');
    final excludedMinutes = {
      '2026-3-8 9:0',
      '2026-3-9 9:0',
      '2026-3-7 9:0',
      '2026-3-10 9:0',
    };
    final client = clientExpand(
      localStart: DateTime(2026, 3, 6, 9),
      timeZone: 'America/New_York',
      rrule: 'FREQ=DAILY;COUNT=6',
      windowStart: windowStart,
      windowEnd: windowEnd,
      excludedMinutes: excludedMinutes,
    );
    expect(client, [
      DateTime.utc(2026, 3, 6, 14),
      DateTime.utc(2026, 3, 11, 13),
    ]);

    final expansion = expandRecordsInWindow(
      [
        eventRow(
          id: 'ev',
          start: start,
          end: start.add(const Duration(minutes: 30)),
          rrule: 'FREQ=DAILY;COUNT=6',
          timezone: 'America/New_York',
          exdates: exdates,
        ),
      ],
      from: windowStart,
      to: windowEnd,
    );
    expect(expansion.invalidRruleIds, isEmpty);
    expect(
      expansion.instances.map((instance) => instance.start.toUtc()),
      client,
    );
  });

  test('server caps after EXDATE filtering and reports truncation', () {
    final start = DateTime.utc(2026, 1, 1, 9);
    final exdates = '2026-01-01T09:00:00\n2026-01-02T09:00:00';
    final capped = expandRecordsInWindow(
      [
        eventRow(
          id: 'ev',
          start: start,
          end: start.add(const Duration(minutes: 30)),
          rrule: 'FREQ=DAILY',
          exdates: exdates,
        ),
      ],
      from: DateTime.utc(2026, 1, 1),
      to: DateTime.utc(2026, 1, 10),
      cap: 3,
    );
    expect(capped.truncated, isTrue);
    expect(capped.instances.map((instance) => instance.start.toUtc()), [
      DateTime.utc(2026, 1, 3, 9),
      DateTime.utc(2026, 1, 4, 9),
      DateTime.utc(2026, 1, 5, 9),
    ]);

    final complete = expandRecordsInWindow(
      [
        eventRow(
          id: 'ev',
          start: start,
          end: start.add(const Duration(minutes: 30)),
          rrule: 'FREQ=DAILY;COUNT=3',
          exdates: exdates,
        ),
      ],
      from: DateTime.utc(2026, 1, 1),
      to: DateTime.utc(2026, 1, 10),
      cap: 5,
    );
    expect(complete.truncated, isFalse);
    expect(complete.instances.map((instance) => instance.start.toUtc()), [
      DateTime.utc(2026, 1, 3, 9),
    ]);
  });

  test('server falls back to UTC for invalid timezone metadata', () {
    final start = DateTime.utc(2026, 10, 1, 9);
    final expansion = expandRecordsInWindow(
      [
        eventRow(
          id: 'ev',
          start: start,
          end: start.add(const Duration(minutes: 30)),
          rrule: 'FREQ=DAILY;COUNT=3',
          timezone: 'Mars/Olympus_Mons',
        ),
      ],
      from: DateTime.utc(2026, 10, 1),
      to: DateTime.utc(2026, 10, 10),
    );
    expect(expansion.invalidRruleIds, isEmpty);
    expect(expansion.instances.map((instance) => instance.start.toUtc()), [
      DateTime.utc(2026, 10, 1, 9),
      DateTime.utc(2026, 10, 2, 9),
      DateTime.utc(2026, 10, 3, 9),
    ]);
  });

  test('server normalizes legacy RRULE prefix and naive UNTIL in UTC', () {
    final start = DateTime.utc(2026, 10, 1, 9);
    final expansion = expandRecordsInWindow(
      [
        eventRow(
          id: 'ev',
          start: start,
          end: start.add(const Duration(minutes: 30)),
          rrule: 'RRULE:FREQ=WEEKLY;UNTIL=20261022T090000;INTERVAL=1',
        ),
      ],
      from: DateTime.utc(2026, 10, 1),
      to: DateTime.utc(2026, 10, 30),
    );
    expect(expansion.invalidRruleIds, isEmpty);
    expect(expansion.instances.map((instance) => instance.start.toUtc()), [
      DateTime.utc(2026, 10, 1, 9),
      DateTime.utc(2026, 10, 8, 9),
      DateTime.utc(2026, 10, 15, 9),
      DateTime.utc(2026, 10, 22, 9),
    ]);
  });

  test('all-day recurring event keeps civil date in negative timezone', () {
    final expansion = expandRecordsInWindow(
      [
        eventRow(
          id: 'allday-ny',
          start: DateTime.utc(2026, 3, 6),
          end: DateTime.utc(2026, 3, 7),
          allDay: true,
          timezone: 'America/New_York',
          rrule: 'FREQ=DAILY;COUNT=4',
          exdates: '2026-03-08T00:00:00Z',
        ),
      ],
      from: DateTime.utc(2026, 3, 1),
      to: DateTime.utc(2026, 3, 15),
    );
    expect(expansion.invalidRruleIds, isEmpty);
    expect(expansion.instances.map((instance) => instance.start.toUtc()), [
      DateTime.utc(2026, 3, 6),
      DateTime.utc(2026, 3, 7),
      DateTime.utc(2026, 3, 9),
    ]);
    expect(expansion.instances.map((instance) => instance.end.toUtc()), [
      DateTime.utc(2026, 3, 7),
      DateTime.utc(2026, 3, 8),
      DateTime.utc(2026, 3, 10),
    ]);
  });
}
