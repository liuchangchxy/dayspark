import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

import 'package:dayspark/domain/records/todo_series.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  RecurrenceSpec daily(LocalDate start, String rule) => RecurrenceSpec.parse(
    anchor: RecurrenceAnchor(source: RecurrenceAnchorSource.due, value: start),
    timeZone: 'Asia/Shanghai',
    rrule: rule,
  );

  RecurrenceSpec timed(LocalDateTime start, String rule) =>
      RecurrenceSpec.parse(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: start,
        ),
        timeZone: 'Asia/Shanghai',
        rrule: rule,
      );

  RecurrenceOccurrence occurrenceOn(RecurrenceSpec spec, String date) {
    final parsed = OccurrenceId.parse('v2:DATE:$date');
    return expandSeriesRange(
      spec,
      from: parsed.nominal,
      to: parsed.nominal,
      limit: 2,
    ).single;
  }

  group('truncateSpecBefore', () {
    test('cuts a COUNT series at the occurrence before the target', () {
      final spec = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY;COUNT=10');
      final target = occurrenceOn(spec, '2026-12-05');

      final truncated = truncateSpecBefore(spec, target)!;

      expect(truncated.rule.canonical, 'FREQ=DAILY;UNTIL=20261204');
      expect(truncated.rule.count, isNull);
      final kept = expandSeriesRange(
        truncated,
        to: LocalDate(2026, 12, 31),
      );
      expect(kept, hasLength(4));
      expect(kept.last.occurrenceId.value, 'v2:DATE:2026-12-04');
    });

    test('returns null when the target is the first occurrence', () {
      final spec = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY;COUNT=10');
      final target = occurrenceOn(spec, '2026-12-01');
      expect(truncateSpecBefore(spec, target), isNull);
    });

    test('cuts a DATE-TIME series on the resolved instant', () {
      final spec = timed(
        LocalDateTime(2026, 12, 1, 9, 0, 0),
        'FREQ=DAILY;COUNT=10',
      );
      final target = expandSeriesRange(
        spec,
        to: LocalDateTime(2026, 12, 5, 9, 0, 0),
      ).last;

      final truncated = truncateSpecBefore(spec, target)!;

      expect(truncated.rule.count, isNull);
      expect(truncated.rule.until, isNotNull);
      // 2026-12-04 09:00 Asia/Shanghai is 01:00 UTC.
      expect(truncated.rule.canonical, contains('UNTIL=20261204T010000Z'));
      final kept = expandSeriesRange(
        truncated,
        to: LocalDateTime(2026, 12, 31, 9, 0, 0),
      );
      expect(kept, hasLength(4));
    });

    test('keeps the boundary across a month end and a leap day', () {
      final monthEnd = daily(LocalDate(2026, 1, 30), 'FREQ=DAILY;COUNT=10');
      final cut = truncateSpecBefore(
        monthEnd,
        occurrenceOn(monthEnd, '2026-02-02'),
      )!;
      expect(cut.rule.canonical, 'FREQ=DAILY;UNTIL=20260201');

      final leap = daily(LocalDate(2028, 2, 27), 'FREQ=DAILY;COUNT=5');
      final leapCut = truncateSpecBefore(
        leap,
        occurrenceOn(leap, '2028-03-01'),
      )!;
      expect(leapCut.rule.canonical, 'FREQ=DAILY;UNTIL=20280229');
    });
  });

  group('remainderSpec', () {
    test('re-anchors a COUNT series with the remaining count', () {
      final spec = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY;COUNT=10');
      final target = occurrenceOn(spec, '2026-12-05');

      final remainder = remainderSpec(spec, target)!;

      expect(remainder.anchor.value.canonical, '2026-12-05');
      expect(remainder.rule.canonical, 'FREQ=DAILY;COUNT=6');
      final kept = expandSeriesRange(
        remainder,
        to: LocalDate(2027, 1, 31),
      );
      expect(kept, hasLength(6));
      expect(kept.first.occurrenceId.value, 'v2:DATE:2026-12-05');
      expect(kept.last.occurrenceId.value, 'v2:DATE:2026-12-10');
    });

    test('keeps an UNTIL series bounded by its original until', () {
      final spec = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY;UNTIL=20261210');
      final target = occurrenceOn(spec, '2026-12-05');

      final remainder = remainderSpec(spec, target)!;

      expect(remainder.rule.canonical, 'FREQ=DAILY;UNTIL=20261210');
      expect(
        expandSeriesRange(remainder, to: LocalDate(2027, 1, 31)),
        hasLength(6),
      );
    });

    test('returns null for an occurrence outside the series', () {
      final spec = daily(LocalDate(2026, 12, 1), 'FREQ=WEEKLY;BYDAY=MO;COUNT=4');
      final outside = RecurrenceOccurrence(
        nominal: LocalDate(2026, 12, 2),
        occurrenceId: OccurrenceId.forNominal(
          LocalDate(2026, 12, 2),
          'Asia/Shanghai',
        ),
        resolvedInstant: null,
      );
      expect(remainderSpec(spec, outside), isNull);
    });
  });

  group('seriesEndInfo', () {
    test('reports the remaining occurrences of a series about to end', () {
      final spec = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY;COUNT=3');

      final info = seriesEndInfo(
        spec,
        nowUtc: DateTime.utc(2026, 12, 1, 1),
      )!;

      expect(info.remaining, 3);
      expect(info.isLast, isFalse);
    });

    test('skipped occurrences do not count as remaining', () {
      final spec = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY;COUNT=3');

      final info = seriesEndInfo(
        spec,
        nowUtc: DateTime.utc(2026, 12, 1, 1),
        skippedOccurrenceIds: {
          'v2:DATE:2026-12-02',
          'v2:DATE:2026-12-03',
        },
      )!;

      expect(info.remaining, 1);
      expect(info.isLast, isTrue);
    });

    test('is null for an unbounded series and for a long way from the end',
        () {
      final unbounded = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY');
      expect(
        seriesEndInfo(unbounded, nowUtc: DateTime.utc(2026, 12, 1, 1)),
        isNull,
      );

      final long = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY;COUNT=30');
      expect(
        seriesEndInfo(long, nowUtc: DateTime.utc(2026, 12, 1, 1)),
        isNull,
      );
    });

    test('a finished series reports nothing left', () {
      final spec = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY;COUNT=3');
      final info = seriesEndInfo(
        spec,
        nowUtc: DateTime.utc(2026, 12, 20, 1),
      )!;
      expect(info.remaining, 0);
      expect(info.hasEnded, isTrue);
    });
  });

  group('extendSpec', () {
    test('grows a COUNT series by the requested amount', () {
      final spec = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY;COUNT=3');
      final extended = extendSpec(spec, additional: 2)!;
      expect(extended.rule.canonical, 'FREQ=DAILY;COUNT=5');
    });

    test('moves an UNTIL series by real occurrences, not by days', () {
      final spec = daily(
        LocalDate(2026, 12, 7),
        'FREQ=WEEKLY;BYDAY=MO;UNTIL=20261228',
      );
      final extended = extendSpec(spec, additional: 2)!;
      // Two more Mondays: 2027-01-04 and 2027-01-11.
      expect(extended.rule.canonical, 'FREQ=WEEKLY;BYDAY=MO;UNTIL=20270111');
    });

    test('refuses to extend an unbounded series', () {
      final spec = daily(LocalDate(2026, 12, 1), 'FREQ=DAILY');
      expect(extendSpec(spec, additional: 2), isNull);
    });
  });
}
