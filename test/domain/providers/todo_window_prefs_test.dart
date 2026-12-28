import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/domain/providers/todos_ui_prefs_provider.dart';
import 'package:dayspark/domain/records/todo_occurrence.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('window preference validation', () {
    test('out-of-range and unknown values fall back to defaults', () {
      expect(normalizeSeriesCap(null), 2);
      expect(normalizeSeriesCap(-1), 2);
      expect(normalizeSeriesCap(4), 2);
      expect(normalizeSeriesCap(99), 2);
      expect(normalizeSeriesCap(0), 0);
      expect(normalizeSeriesCap(1), 1);
      expect(normalizeSeriesCap(2), 2);
      expect(normalizeSeriesCap(3), 3);

      expect(normalizeOverdueLookbackDays(null), kDefaultOverdueLookbackDays);
      expect(normalizeOverdueLookbackDays(0), 30);
      expect(normalizeOverdueLookbackDays(-30), 30);
      expect(normalizeOverdueLookbackDays(14), 30);
      expect(normalizeOverdueLookbackDays(365), 30);
      expect(normalizeOverdueLookbackDays(7), 7);
      expect(normalizeOverdueLookbackDays(30), 30);
      expect(normalizeOverdueLookbackDays(90), 90);

      expect(normalizeUpcomingDays(null), kDefaultUpcomingDays);
      expect(normalizeUpcomingDays(0), 90);
      expect(normalizeUpcomingDays(-7), 90);
      expect(normalizeUpcomingDays(60), 90);
      expect(normalizeUpcomingDays(7), 7);
      expect(normalizeUpcomingDays(30), 30);
      expect(normalizeUpcomingDays(90), 90);
      expect(normalizeUpcomingDays(365), 365);
    });

    test('defaults apply when no preference was stored (legacy installs)', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(todoSeriesCapProvider), kDefaultSeriesCap);
      expect(
        container.read(todoOverdueLookbackProvider),
        kDefaultOverdueLookbackDays,
      );
      expect(container.read(todoUpcomingDaysProvider), kDefaultUpcomingDays);
      await pumpEventQueue();
      expect(container.read(todoSeriesCapProvider), 2);
      expect(container.read(todoOverdueLookbackProvider), 30);
      expect(container.read(todoUpcomingDaysProvider), 90);
    });

    test('valid stored values load', () async {
      SharedPreferences.setMockInitialValues({
        todoSeriesCapPrefKey: 1,
        todoOverdueLookbackPrefKey: 90,
        todoUpcomingDaysPrefKey: 365,
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(todoSeriesCapProvider);
      container.read(todoOverdueLookbackProvider);
      container.read(todoUpcomingDaysProvider);
      await pumpEventQueue();

      expect(container.read(todoSeriesCapProvider), 1);
      expect(container.read(todoOverdueLookbackProvider), 90);
      expect(container.read(todoUpcomingDaysProvider), 365);
    });

    test('corrupt stored values fall back instead of leaking through', () async {
      SharedPreferences.setMockInitialValues({
        todoSeriesCapPrefKey: 9,
        todoOverdueLookbackPrefKey: -5,
        todoUpcomingDaysPrefKey: 123,
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(todoSeriesCapProvider);
      container.read(todoOverdueLookbackProvider);
      container.read(todoUpcomingDaysProvider);
      await pumpEventQueue();

      expect(container.read(todoSeriesCapProvider), 2);
      expect(container.read(todoOverdueLookbackProvider), 30);
      expect(container.read(todoUpcomingDaysProvider), 90);
    });

    test('set persists only supported choices', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final prefs = await SharedPreferences.getInstance();

      await container.read(todoOverdueLookbackProvider.notifier).set(7);
      expect(container.read(todoOverdueLookbackProvider), 7);
      expect(prefs.getInt(todoOverdueLookbackPrefKey), 7);

      await container.read(todoOverdueLookbackProvider.notifier).set(45);
      expect(container.read(todoOverdueLookbackProvider), 30);
      expect(prefs.getInt(todoOverdueLookbackPrefKey), 30);

      await container.read(todoUpcomingDaysProvider.notifier).set(365);
      expect(container.read(todoUpcomingDaysProvider), 365);
      expect(prefs.getInt(todoUpcomingDaysPrefKey), 365);

      await container.read(todoSeriesCapProvider.notifier).set(0);
      expect(container.read(todoSeriesCapProvider), 0);
      expect(prefs.getInt(todoSeriesCapPrefKey), 0);
    });
  });
}
