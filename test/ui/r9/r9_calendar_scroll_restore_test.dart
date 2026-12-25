import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// Desktop Calendar scroll restoration: leaving Calendar for another page and
/// returning lands the Month agenda rail and the Week / Day time grid where
/// they were, while a different period still starts at its own initial offset.
void main() {
  const double hourHeight = 54;

  Finder verticalScrollable() => find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  );

  Future<void> seedTimedEvent(
    AppDatabase db,
    String summary,
    DateTime start, {
    int durationMinutes = 40,
  }) async {
    final calendarId = (await db.select(db.calendars).get()).first.id;
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendarId,
            summary: summary,
            startDt: start,
            endDt: start.add(Duration(minutes: durationMinutes)),
          ),
        );
  }

  Future<void> openCalendar(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('r9-top-tab-calendar')));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);
  }

  Future<void> leaveCalendar(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('r9-top-tab-today')));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsNothing);
  }

  r9TestWidgets(
    'desktop month agenda restores scroll position after returning to Calendar',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'calendar_view_mode': 'month'},
      );
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      for (var hour = 0; hour < 24; hour++) {
        await seedTimedEvent(
          db,
          'Agenda entry $hour',
          DateTime(today.year, today.month, today.day, hour, 10),
        );
      }
      await tester.pumpAndSettle();
      await openCalendar(tester);

      // Desktop Month keeps the agenda in its own right-rail ListView.
      final agenda = verticalScrollable();
      expect(agenda, findsOneWidget);
      expect(tester.state<ScrollableState>(agenda).position.pixels, 0);

      await tester.drag(agenda, const Offset(0, -320));
      await tester.pumpAndSettle();
      final offset = tester.state<ScrollableState>(agenda).position.pixels;
      expect(offset, greaterThan(100));

      await leaveCalendar(tester);
      await openCalendar(tester);

      final restored = verticalScrollable();
      expect(restored, findsOneWidget);
      expect(
        tester.state<ScrollableState>(restored).position.pixels,
        closeTo(offset, 1),
      );
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets(
    'desktop week time grid restores scroll position after returning to Calendar',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'calendar_view_mode': 'week'},
      );
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      await seedTimedEvent(
        db,
        'Morning standup',
        DateTime(today.year, today.month, today.day, 10),
      );
      await tester.pumpAndSettle();
      await openCalendar(tester);

      final grid = verticalScrollable();
      expect(grid, findsOneWidget);
      // The grid opens one hour before its earliest event (10:00 → 09:00).
      final initial = tester.state<ScrollableState>(grid).position.pixels;
      expect(initial, closeTo(9 * hourHeight, 1));

      await tester.drag(grid, const Offset(0, -80));
      await tester.pumpAndSettle();
      final offset = tester.state<ScrollableState>(grid).position.pixels;
      expect(offset, greaterThan(initial + 20));

      await leaveCalendar(tester);
      await openCalendar(tester);

      final restored = verticalScrollable();
      expect(restored, findsOneWidget);
      expect(
        tester.state<ScrollableState>(restored).position.pixels,
        closeTo(offset, 1),
      );

      // A new week has no stored offset and starts at its own initial hour.
      await tester.tap(find.byTooltip('Next'));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(verticalScrollable()).position.pixels,
        closeTo(8 * hourHeight, 1),
      );
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets(
    'desktop day time grid restores scroll position after returning to Calendar',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        preferences: const {'calendar_view_mode': 'day'},
      );
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      await seedTimedEvent(
        db,
        'Design review',
        DateTime(today.year, today.month, today.day, 10),
        durationMinutes: 60,
      );
      await tester.pumpAndSettle();
      await openCalendar(tester);

      final grid = verticalScrollable();
      expect(grid, findsOneWidget);
      final initial = tester.state<ScrollableState>(grid).position.pixels;
      expect(initial, closeTo(9 * hourHeight, 1));

      await tester.drag(grid, const Offset(0, -80));
      await tester.pumpAndSettle();
      final offset = tester.state<ScrollableState>(grid).position.pixels;
      expect(offset, greaterThan(initial + 20));

      await leaveCalendar(tester);
      await openCalendar(tester);

      final restored = verticalScrollable();
      expect(restored, findsOneWidget);
      expect(
        tester.state<ScrollableState>(restored).position.pixels,
        closeTo(offset, 1),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
