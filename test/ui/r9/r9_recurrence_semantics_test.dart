import 'package:flutter_test/flutter_test.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';

import 'package:dayspark/ui/r9/pages/editors.dart';

void main() {
  group('R9RepeatDraft keeps rules the editor cannot express', () {
    test('DAILY with BYDAY is unsupported instead of dropped on save', () {
      const raw = 'FREQ=DAILY;BYDAY=MO,WE';
      final draft = R9RepeatDraft.fromRule(raw);
      expect(draft.isUnsupported, isTrue);
      expect(draft.unsupportedRule, raw);
    });

    test('MONTHLY with BYDAY is unsupported instead of a silent rewrite', () {
      const raw = 'FREQ=MONTHLY;BYDAY=1MO';
      final draft = R9RepeatDraft.fromRule(raw);
      expect(draft.isUnsupported, isTrue);
      expect(draft.unsupportedRule, raw);
    });

    test('WEEKLY BYDAY remains editable and round-trips', () {
      const raw = 'FREQ=WEEKLY;BYDAY=MO,WE';
      final draft = R9RepeatDraft.fromRule(raw);
      expect(draft.isUnsupported, isFalse);
      expect(
        draft.toRrule(
          valueType: RecurrenceValueType.date,
          anchor: DateTime(2026, 12, 7),
        ),
        raw,
      );
    });

    test('unknown keys and invalid UNTIL stay read-only and preserve raw rule', () {
      const unknown = 'RRULE:FREQ=WEEKLY;WKST=SU;X-CUSTOM=1';
      final unknownDraft = R9RepeatDraft.fromRule(unknown);
      expect(unknownDraft.isUnsupported, isTrue);
      expect(unknownDraft.unsupportedRule, unknown);
      expect(
        unknownDraft.toRrule(
          valueType: RecurrenceValueType.date,
          anchor: DateTime(2026, 12, 7),
        ),
        unknown,
      );

      const badUntil = 'FREQ=DAILY;UNTIL=20260230';
      final badUntilDraft = R9RepeatDraft.fromRule(badUntil);
      expect(badUntilDraft.isUnsupported, isTrue);
      expect(badUntilDraft.unsupportedRule, badUntil);
      expect(
        badUntilDraft.toRrule(
          valueType: RecurrenceValueType.date,
          anchor: DateTime(2026, 12, 7),
        ),
        badUntil,
      );
    });

    test('case-insensitive RRULE prefix parses editable rules', () {
      final draft = R9RepeatDraft.fromRule('rrule:freq=daily;until=20261231');
      expect(draft.isUnsupported, isFalse);
      expect(draft.frequency, R9RepeatFrequency.daily);
      expect(draft.endMode, R9RepeatEndMode.onDate);
      expect(draft.until, DateTime(2026, 12, 31));
    });
  });
}
