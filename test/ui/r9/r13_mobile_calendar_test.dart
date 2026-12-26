import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R13-7 / P2-3 / P2-2: phone Week vs Day are distinct, Day has a visible
/// “新建时段” entry and prominent blank-hour “+”, and the desktop time grid
/// starts at the earliest event (or 08:00) instead of now − 2h.
void main() {
  Future<void> seedEvent(
    AppDatabase db,
    String summary,
    DateTime start, {
    int durationHours = 1,
  }) async {
    final calendar = (await db.select(db.calendars).get()).first.id;
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendar,
            summary: summary,
            startDt: start,
            endDt: start.add(Duration(hours: durationHours)),
          ),
        );
  }

  r9TestWidgets(
    'phone week shows a 7-day overview and entering a day switches to Day',
    (tester) async {
      tester.view.physicalSize = const Size(420, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = await pumpR9App(
        tester,
        locale: const Locale('zh'),
        preferences: {'calendar_view_mode': 'week'},
      );
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final monday = today.subtract(Duration(days: today.weekday - 1));
      await seedEvent(
        db,
        '周一早会',
        DateTime(monday.year, monday.month, monday.day, 9),
      );
      await seedEvent(
        db,
        '周三评审',
        DateTime(monday.year, monday.month, monday.day + 2, 14),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('日历').last);
      await tester.pumpAndSettle();

      // Week overview replaces the single-day agenda.
      expect(find.text('周总览'), findsOneWidget);
      expect(find.text('点某天进入日视图'), findsOneWidget);
      expect(find.text('周一早会'), findsOneWidget);
      expect(find.text('周三评审'), findsOneWidget);
      expect(find.text('无安排'), findsWidgets);
      expect(find.byKey(const ValueKey('mobile-new-time-slot')), findsNothing);
      expect(tester.takeException(), isNull);

      // Tapping a day group selects that day and enters the Day view.
      await tester.tap(find.text('周三评审'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('mobile-new-time-slot')),
        findsOneWidget,
      );
      expect(find.text('周总览'), findsNothing);
      expect(find.text('周三评审'), findsWidgets);
      expect(find.text('空白时段'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets(
    'phone day has a visible New time slot button and tappable blank hours',
    (tester) async {
      tester.view.physicalSize = const Size(420, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await pumpR9App(
        tester,
        locale: const Locale('zh'),
        preferences: {'calendar_view_mode': 'day'},
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('日历').last);
      await tester.pumpAndSettle();

      final button = find.byKey(const ValueKey('mobile-new-time-slot'));
      expect(button, findsOneWidget);
      expect(find.text('新建时段'), findsOneWidget);
      // Visible without scrolling on 420×860.
      expect(tester.getRect(button).top, lessThan(400));
      expect(tester.getRect(button).bottom, lessThan(860));

      // The primary button opens the slot actions sheet.
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('新建日程'), findsWidgets);
      expect(find.text('新建待办'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets('phone day blank hour plus is visible and opens slot actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      preferences: {'calendar_view_mode': 'day'},
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('日历').last);
    await tester.pumpAndSettle();
    expect(find.text('新建时段'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'entry');
    // Scroll the 09:00–10:00 blank hour row into view inside the day list.
    final vertical = find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.text('09:00–10:00').first,
      160,
      scrollable: vertical.first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('09:00–10:00').first);
    await tester.pumpAndSettle();
    expect(find.text('新建日程'), findsWidgets);
    expect(find.text('新建待办'), findsWidgets);
    // Report any overflow separately.
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets(
    'desktop time grid starts at earliest event or 08:00 after midnight',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: {'calendar_view_mode': 'week'},
      );
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final midnight = DateTime(today.year, today.month, today.day, 0, 30);
      await seedEvent(
        db,
        'Morning standup',
        DateTime(today.year, today.month, today.day, 9),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell)),
      );
      // Override the clock before the calendar page mounts so the grid builds
      // with the midnight value from the start.
      container.read(r9ClockProvider.notifier).state = midnight;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Calendar').last);
      await tester.pumpAndSettle();

      // The grid's vertical Scrollable starts at 08:00 (8 * 54 = 432),
      // not 00:00 from `now.hour - 2`.
      final scrollable = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      );
      final scrollState = tester.state<ScrollableState>(scrollable.first);
      expect(scrollState.position.pixels, closeTo(8 * 54, 1));
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets(
    'desktop time grid falls back to 08:00 when there are no events after midnight',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: {'calendar_view_mode': 'week'},
      );
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell)),
      );
      container.read(r9ClockProvider.notifier).state = DateTime(
        today.year,
        today.month,
        today.day,
        0,
        15,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Calendar').last);
      await tester.pumpAndSettle();

      final scrollable = find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      );
      final scrollState = tester.state<ScrollableState>(scrollable.first);
      expect(scrollState.position.pixels, closeTo(8 * 54, 1));
      expect(tester.takeException(), isNull);
    },
  );
}
