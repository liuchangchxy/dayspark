import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/domain/records/reminder_summary.dart';

void main() {
  final now = DateTime(2026, 12, 25, 10);

  test('empty, past-only and now-exact fire times have no next ring', () {
    expect(summarizeReminders(const <DateTime>[], now: now), isNull);
    expect(
      summarizeReminders(<DateTime>[
        now.subtract(const Duration(minutes: 1)),
      ], now: now),
      isNull,
    );
    expect(summarizeReminders(<DateTime>[now], now: now), isNull);
  });

  test('counts every future fire time and picks the earliest as next', () {
    final summary = summarizeReminders(<DateTime>[
      now.add(const Duration(hours: 3)),
      now.subtract(const Duration(hours: 1)),
      now.add(const Duration(minutes: 20)),
      now.add(const Duration(minutes: 20)),
    ], now: now);
    expect(summary, isNotNull);
    expect(summary!.count, 3);
    expect(summary.nextAt, now.add(const Duration(minutes: 20)));
    expect(summary.lastAt, now.add(const Duration(hours: 3)));
  });

  test('lastAt reports the scheduling horizon and equals nextAt for one ring',
      () {
    final single = summarizeReminders(<DateTime>[
      now.add(const Duration(minutes: 20)),
    ], now: now)!;
    expect(single.nextAt, single.lastAt);

    final multi = summarizeReminders(<DateTime>[
      now.add(const Duration(days: 16)),
      now.add(const Duration(days: 2)),
      now.subtract(const Duration(days: 1)),
    ], now: now)!;
    expect(multi.nextAt, now.add(const Duration(days: 2)));
    expect(multi.lastAt, now.add(const Duration(days: 16)));
  });
}
