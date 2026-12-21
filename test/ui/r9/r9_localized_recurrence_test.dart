import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dayspark/l10n/r9_editor_strings.dart';
import 'package:dayspark/ui/r9/pages/editors.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';

void main() {
  final anchor = DateTime(2026, 12, 21);

  String? roundTrip(R9RepeatDraft draft, {String? raw}) {
    final rule = draft.toRrule(
      valueType: RecurrenceValueType.date,
      anchor: anchor,
    );
    final again = R9RepeatDraft.fromRule(rule ?? raw, fallbackStart: anchor);
    expect(again.isUnsupported, isFalse, reason: '$rule');
    expect(
      again.toRrule(valueType: RecurrenceValueType.date, anchor: anchor),
      rule,
    );
    ValidatedRRule.parse(rule!, valueType: RecurrenceValueType.date);
    return rule;
  }

  group('R9RepeatDraft localized presets', () {
    test('workday round-trips as a standard weekly rule', () {
      expect(
        roundTrip(const R9RepeatDraft(frequency: R9RepeatFrequency.workday)),
        'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
      );
      final parsed = R9RepeatDraft.fromRule('FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR');
      expect(parsed.frequency, R9RepeatFrequency.workday);
    });

    test('monthly last day and nth weekday round-trip', () {
      expect(
        roundTrip(
          const R9RepeatDraft(frequency: R9RepeatFrequency.monthlyLastDay),
        ),
        'FREQ=MONTHLY;BYMONTHDAY=-1',
      );
      expect(
        roundTrip(
          const R9RepeatDraft(
            frequency: R9RepeatFrequency.monthlyNthWeekday,
            nthOrdinal: 5,
            nthWeekday: 5,
          ),
        ),
        'FREQ=MONTHLY;BYDAY=5FR;X-DS-KIND=MONTHLY_NTH_WEEKDAY',
      );
    });

    test('lunar, statutory workday and Ebbinghaus presets round-trip', () {
      expect(
        roundTrip(
          const R9RepeatDraft(
            frequency: R9RepeatFrequency.lunarYearly,
            endMode: R9RepeatEndMode.afterCount,
            count: 36,
          ),
        ),
        'FREQ=YEARLY;COUNT=36;X-DS-KIND=LUNAR_YEARLY',
      );
      expect(
        roundTrip(
          const R9RepeatDraft(
            frequency: R9RepeatFrequency.statutoryWorkday,
          ),
        ),
        'FREQ=DAILY;X-DS-KIND=STATUTORY_WORKDAY',
      );
      expect(
        roundTrip(
          const R9RepeatDraft(
            frequency: R9RepeatFrequency.ebbinghaus,
            endMode: R9RepeatEndMode.afterCount,
            count: 30,
          ),
        ),
        'FREQ=DAILY;COUNT=30;X-DS-KIND=EBINGHAUS',
      );
    });

    test('skip filters round-trip on standard frequencies only', () {
      expect(
        roundTrip(
          const R9RepeatDraft(
            frequency: R9RepeatFrequency.daily,
            skipWeekend: true,
            skipHoliday: true,
          ),
        ),
        'FREQ=DAILY;X-DS-SKIP=WEEKEND,HOLIDAY',
      );
      final parsed = R9RepeatDraft.fromRule(
        'FREQ=WEEKLY;BYDAY=MO,WE;X-DS-SKIP=WEEKEND',
      );
      expect(parsed.skipWeekend, isTrue);
      expect(parsed.skipHoliday, isFalse);
      expect(
        parsed.toRrule(valueType: RecurrenceValueType.date, anchor: anchor),
        'FREQ=WEEKLY;BYDAY=MO,WE;X-DS-SKIP=WEEKEND',
      );
    });

    test('unknown extension combinations stay locked and preserved', () {
      const raw = 'FREQ=DAILY;X-DS-KIND=STATUTORY_WORKDAY;X-DS-SKIP=WEEKEND';
      final draft = R9RepeatDraft.fromRule(raw);
      expect(draft.isUnsupported, isTrue);
      expect(draft.unsupportedRule, raw);
      final byMonthDay = R9RepeatDraft.fromRule('FREQ=MONTHLY;BYMONTHDAY=15');
      expect(byMonthDay.isUnsupported, isTrue);
    });
  });

  group('repeat summaries for localized rules', () {
    const l = R9EditorStrings(Locale('zh'));
    test('zh summaries describe each localized preset', () {
      expect(
        l.repeatSummary('FREQ=YEARLY;COUNT=5;X-DS-KIND=LUNAR_YEARLY'),
        contains('每年农历'),
      );
      expect(
        l.repeatSummary('FREQ=DAILY;X-DS-KIND=STATUTORY_WORKDAY'),
        '法定工作日',
      );
      expect(
        l.repeatSummary('FREQ=DAILY;COUNT=30;X-DS-KIND=EBINGHAUS'),
        contains('艾宾浩斯复习'),
      );
      expect(
        l.repeatSummary('FREQ=MONTHLY;BYMONTHDAY=-1'),
        '每月最后一天',
      );
      expect(
        l.repeatSummary(
          'FREQ=MONTHLY;BYDAY=5FR;X-DS-KIND=MONTHLY_NTH_WEEKDAY',
        ),
        contains('每月第 5 个'),
      );
      expect(
        l.repeatSummary('FREQ=DAILY;X-DS-SKIP=WEEKEND,HOLIDAY'),
        contains('跳过周末')
      );
    });
  });
}
