import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/domain/providers/todos_ui_prefs_provider.dart';

import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets('todo settings rows persist lookback and upcoming choices', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'open': 'settings', 'section': 'todo'},
    );
    await tester.pumpAndSettle();

    final lookback = find.byKey(const ValueKey('settings:overdue-lookback'));
    await tester.scrollUntilVisible(
      lookback,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Overdue lookback'), findsOneWidget);
    await tester.tap(
      find.descendant(of: lookback, matching: find.text('7 d')),
    );
    await tester.pumpAndSettle();
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(todoOverdueLookbackPrefKey), 7);

    final upcoming = find.byKey(const ValueKey('settings:upcoming-window'));
    await tester.scrollUntilVisible(
      upcoming,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Upcoming preview'), findsOneWidget);
    await tester.tap(
      find.descendant(of: upcoming, matching: find.text('1y')),
    );
    await tester.pumpAndSettle();
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(todoUpcomingDaysPrefKey), 365);
  });

  r9TestWidgets('invalid stored window values fall back to defaults', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'open': 'settings', 'section': 'todo'},
      preferences: {
        todoOverdueLookbackPrefKey: 999,
        todoUpcomingDaysPrefKey: -1,
        todoSeriesCapPrefKey: 42,
      },
    );
    await tester.pumpAndSettle();

    final lookback = find.byKey(const ValueKey('settings:overdue-lookback'));
    await tester.scrollUntilVisible(
      lookback,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    // 30 days is the default and stays selected after loading.
    expect(
      find.descendant(of: lookback, matching: find.text('30 d')),
      findsOneWidget,
    );
  });

  r9TestWidgets('the overdue lookback bounds the Overdue group in To-dos', (
    tester,
  ) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: {todoOverdueLookbackPrefKey: 7},
    );
    await seedTodo(
      db,
      summary: 'Recent overdue',
      dueDate: today.subtract(const Duration(days: 3)),
    );
    await seedTodo(
      db,
      summary: 'Old overdue',
      dueDate: today.subtract(const Duration(days: 40)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();

    expect(find.text('Recent overdue'), findsOneWidget);
    expect(find.text('Old overdue'), findsNothing);
  });
}
