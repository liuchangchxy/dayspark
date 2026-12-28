import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:test/test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

List<RecurrenceOccurrence> expandDates(
  String rrule,
  DateTime anchor, {
  required DateTime start,
  required DateTime end,
}) {
  final spec = RecurrenceSpec.parse(
    anchor: RecurrenceAnchor(
      source: RecurrenceAnchorSource.due,
      value: LocalDate(anchor.year, anchor.month, anchor.day),
    ),
    timeZone: 'Asia/Shanghai',
    rrule: rrule,
  );
  return const RecurrenceEngine().expand(
    spec,
    window: LocalDateWindow(
      startInclusive: LocalDate(start.year, start.month, start.day),
      endExclusive: LocalDate(end.year, end.month, end.day),
    ),
    limit: 10000,
  );
}

List<String> dates(
  String rrule,
  DateTime anchor, {
  DateTime? start,
  required DateTime end,
}) => expandDates(
  rrule,
  anchor,
  start: start ?? anchor,
  end: end,
).map((o) => (o.nominal as LocalDate).canonical).toList();

void main() {
  setUpAll(tzdata.initializeTimeZones);

  group('lenient raw RRULE parsing', () {
    test('strips RRULE prefix case-insensitively and preserves unknown keys', () {
      expect(parseRawRRuleParts(null), isNull);
      expect(parseRawRRuleParts('   '), isNull);
      expect(
        parseRawRRuleParts('rrule:freq=weekly;byday=mo,we;x-custom=abc'),
        {'FREQ': 'WEEKLY', 'BYDAY': 'MO,WE', 'X-CUSTOM': 'ABC'},
      );
      expect(
        parseRawRRuleParts('FREQ=DAILY;BADCHUNK;=NOVAL;INTERVAL=2'),
        {'FREQ': 'DAILY', 'INTERVAL': '2'},
      );
    });

    test('parses valid UNTIL dates and rejects rolled-over invalid dates', () {
      expect(parseRRuleUntil('20261231'), DateTime(2026, 12, 31));
      expect(parseRRuleUntil('20260230'), isNull);
      expect(
        parseRRuleUntil('20261231T123045Z'),
        DateTime.utc(2026, 12, 31, 12, 30, 45).toLocal(),
      );
      expect(parseRRuleUntil('20261301T250000Z'), isNull);
      expect(parseRRuleUntil('not-a-date'), isNull);
      expect(parseRRuleUntil(null), isNull);
    });
  });

  group('localized rule validation', () {
    test('parses and canonicalizes X-DS components', () {
      final kind = ValidatedRRule.parse(
        'freq=monthly;x-ds-kind=monthly_nth_weekday;byday=5fr',
        valueType: RecurrenceValueType.date,
      );
      expect(
        kind.canonical,
        'FREQ=MONTHLY;BYDAY=5FR;X-DS-KIND=MONTHLY_NTH_WEEKDAY',
      );
      expect(kind.localizedKind, RecurrenceLocalizedKind.monthlyNthWeekday);
      final skip = ValidatedRRule.parse(
        'FREQ=DAILY;X-DS-SKIP=HOLIDAY,WEEKEND',
        valueType: RecurrenceValueType.date,
      );
      expect(skip.canonical, 'FREQ=DAILY;X-DS-SKIP=WEEKEND,HOLIDAY');
      expect(skip.skipFilters, {
        RecurrenceSkipFilter.weekend,
        RecurrenceSkipFilter.holiday,
      });
    });

    test('rejects incompatible or unknown X-DS components', () {
      for (final value in [
        'FREQ=DAILY;X-DS-KIND=UNKNOWN',
        'FREQ=WEEKLY;X-DS-KIND=LUNAR_YEARLY',
        'FREQ=DAILY;X-DS-KIND=STATUTORY_WORKDAY;X-DS-SKIP=WEEKEND',
        'FREQ=DAILY;INTERVAL=2;X-DS-KIND=EBINGHAUS',
        'FREQ=MONTHLY;X-DS-KIND=MONTHLY_NTH_WEEKDAY',
        'FREQ=MONTHLY;BYDAY=0FR;X-DS-KIND=MONTHLY_NTH_WEEKDAY',
        'FREQ=MONTHLY;BYDAY=6FR;X-DS-KIND=MONTHLY_NTH_WEEKDAY',
        'FREQ=DAILY;X-DS-SKIP=WEEKEND,WEEKEND',
        'FREQ=DAILY;X-DS-SKIP=SUMMER',
        'FREQ=DAILY;BYDAY=MO;X-DS-KIND=EBINGHAUS',
      ]) {
        expect(
          () => ValidatedRRule.parse(value, valueType: RecurrenceValueType.date),
          throwsA(isA<RecurrenceRuleException>()),
          reason: value,
        );
      }
    });

    test('localized occurrences validate against their occurrence ids', () {
      final spec = RecurrenceSpec.parse(
        anchor: RecurrenceAnchor(
          source: RecurrenceAnchorSource.due,
          value: LocalDate(2026, 12, 18),
        ),
        timeZone: 'Asia/Shanghai',
        rrule: 'FREQ=DAILY;X-DS-SKIP=WEEKEND;COUNT=2',
      );
      expect(
        isOccurrenceValidForSpec(spec, OccurrenceId.forNominal(LocalDate(2026, 12, 18), 'Asia/Shanghai').value),
        isTrue,
      );
      expect(
        isOccurrenceValidForSpec(spec, OccurrenceId.forNominal(LocalDate(2026, 12, 19), 'Asia/Shanghai').value),
        isFalse,
      );
    });
  });

  group('Ebbinghaus review schedule (R-01)', () {
    test('offsets 0,1,2,4,7,15 then every 15 days up to COUNT', () {
      final all = expandDates(
        'FREQ=DAILY;X-DS-KIND=EBINGHAUS;COUNT=30',
        DateTime(2026, 12, 21),
        start: DateTime(2026, 1, 1),
        end: DateTime(2028, 12, 31),
      );
      expect(all, hasLength(30));
      final anchor = DateTime.utc(2026, 12, 21);
      final offsets = all
          .map((o) => DateTime.utc((o.nominal as LocalDate).year, (o.nominal as LocalDate).month, (o.nominal as LocalDate).day).difference(anchor).inDays)
          .toList();
      expect(offsets, [0, 1, 2, 4, 7, 15, 30, 45, 60, 75, 90, 105, 120, 135, 150, 165, 180, 195, 210, 225, 240, 255, 270, 285, 300, 315, 330, 345, 360, 375]);
    });
  });

  group('monthly rules (R-02, R-03)', () {
    test('BYMONTHDAY=31 skips short months without clamping or consuming COUNT', () {
      expect(
        dates(
          'FREQ=MONTHLY;BYMONTHDAY=31;COUNT=3',
          DateTime(2026, 1, 31),
          end: DateTime(2027, 1, 1),
        ),
        ['2026-01-31', '2026-03-31', '2026-05-31'],
      );
    });

    test('BYMONTHDAY=-1 lands on the real last day including leap February', () {
      expect(
        dates(
          'FREQ=MONTHLY;BYMONTHDAY=-1',
          DateTime(2026, 1, 31),
          end: DateTime(2029, 1, 1),
        ).where((d) => d == '2026-02-28' || d == '2028-02-29' || d == '2027-02-28'),
        ['2026-02-28', '2027-02-28', '2028-02-29'],
      );
    });
  });

  group('monthly nth weekday (R-04, R-05)', () {
    const rule = 'FREQ=MONTHLY;BYDAY=5FR;X-DS-KIND=MONTHLY_NTH_WEEKDAY';

    test('falls back to the last weekday when the month has fewer than N', () {
      final all = expandDates(
        rule,
        DateTime(2026, 1, 30),
        start: DateTime(2026, 2, 1),
        end: DateTime(2026, 7, 1),
      );
      expect(
        all.map((o) => (o.nominal as LocalDate).canonical).toList(),
        ['2026-02-27', '2026-03-27', '2026-04-24', '2026-05-29', '2026-06-26'],
      );
      expect(all.map((o) => o.adjusted).toList(), [true, true, true, false, true]);
      // 2026-05-29 is the real 5th Friday, not adjusted.
      expect(all[3].resolvedInstant, isNull);
    });

    test('is correct when the anchor is already in a future month', () {
      expect(
        dates(
          rule,
          DateTime(2026, 7, 31),
          end: DateTime(2026, 10, 1),
        ),
        ['2026-07-31', '2026-08-28', '2026-09-25'],
      );
    });
  });

  group('statutory workdays (R-06, R-07)', () {
    test('skips holidays and weekends but keeps makeup workdays', () {
      expect(
        dates(
          'FREQ=DAILY;X-DS-KIND=STATUTORY_WORKDAY;COUNT=3',
          DateTime(2026, 9, 18),
          end: DateTime(2026, 10, 1),
        ),
        ['2026-09-18', '2026-09-20', '2026-09-21'],
      );
    });

    test('skips the National Day block and resumes on the first workday', () {
      expect(
        dates(
          'FREQ=DAILY;X-DS-KIND=STATUTORY_WORKDAY;COUNT=2',
          DateTime(2026, 9, 30),
          end: DateTime(2026, 10, 15),
        ),
        ['2026-09-30', '2026-10-08'],
      );
    });

    test('falls back to Monday-Friday outside the holiday data range', () {
      expect(
        dates(
          'FREQ=DAILY;X-DS-KIND=STATUTORY_WORKDAY;COUNT=4',
          DateTime(2035, 1, 5),
          end: DateTime(2035, 1, 20),
        ),
        ['2035-01-05', '2035-01-08', '2035-01-09', '2035-01-10'],
      );
    });
  });

  group('skip filters (R-08, R-09)', () {
    test('WEEKEND skips weekends and COUNT counts emitted occurrences', () {
      expect(
        dates(
          'FREQ=DAILY;X-DS-SKIP=WEEKEND;COUNT=4',
          DateTime(2026, 12, 18),
          end: DateTime(2027, 1, 1),
        ),
        ['2026-12-18', '2026-12-21', '2026-12-22', '2026-12-23'],
      );
    });

    test('HOLIDAY skips statutory rest days', () {
      expect(
        dates(
          'FREQ=DAILY;X-DS-SKIP=HOLIDAY;COUNT=3',
          DateTime(2026, 9, 30),
          end: DateTime(2026, 10, 15),
        ),
        ['2026-09-30', '2026-10-08', '2026-10-09'],
      );
    });

    test('WEEKEND,HOLIDAY combines both filters', () {
      expect(
        dates(
          'FREQ=DAILY;X-DS-SKIP=WEEKEND,HOLIDAY;COUNT=2',
          DateTime(2026, 9, 30),
          end: DateTime(2026, 10, 15),
        ),
        ['2026-09-30', '2026-10-08'],
      );
    });

    test('throws instead of silently truncating when the scan cap is hit', () {
      expect(
        () => expandDates(
          'FREQ=DAILY;BYDAY=SA;X-DS-SKIP=WEEKEND;COUNT=10000',
          DateTime(2026, 1, 1),
          start: DateTime(2026, 1, 1),
          end: DateTime(2420, 1, 1),
        ),
        throwsA(isA<RecurrenceExpansionException>()),
      );
    });
  });

  group('lunar yearly (R-10, R-11)', () {
    test('locks the lunar month and day and maps each lunar year to solar', () {
      expect(
        dates(
          'FREQ=YEARLY;X-DS-KIND=LUNAR_YEARLY',
          DateTime(2026, 2, 17),
          end: DateTime(2031, 1, 1),
        ),
        ['2026-02-17', '2027-02-06', '2028-01-26', '2029-02-13', '2030-02-03'],
      );
    });

    test('clamps lunar day 30 to the last day of a 29-day month and marks adjusted', () {
      final all = expandDates(
        'FREQ=YEARLY;X-DS-KIND=LUNAR_YEARLY',
        DateTime(2030, 2, 2),
        start: DateTime(2030, 1, 1),
        end: DateTime(2033, 1, 1),
      );
      expect(
        all.map((o) => (o.nominal as LocalDate).canonical).toList(),
        ['2030-02-02', '2031-01-22', '2032-02-10'],
      );
      expect(all.map((o) => o.adjusted).toList(), [false, true, true]);
    });
  });
}
