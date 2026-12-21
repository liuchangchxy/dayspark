import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/domain/utils/effort.dart';

void main() {
  group('normalizeEffortMinutes', () {
    test('keeps positive estimates', () {
      expect(normalizeEffortMinutes(1), 1);
      expect(normalizeEffortMinutes(45), 45);
    });

    test('treats missing and non-positive values as not estimated', () {
      expect(normalizeEffortMinutes(null), isNull);
      expect(normalizeEffortMinutes(0), isNull);
      expect(normalizeEffortMinutes(-5), isNull);
    });
  });

  group('effortSlotDuration', () {
    test('uses the estimate as the slot length', () {
      expect(effortSlotDuration(30), const Duration(minutes: 30));
    });

    test('falls back to 60 minutes when not estimated', () {
      expect(effortSlotDuration(null), const Duration(minutes: 60));
      expect(effortSlotDuration(0), const Duration(minutes: 60));
      expect(effortSlotDuration(-10), const Duration(minutes: 60));
    });
  });
}
