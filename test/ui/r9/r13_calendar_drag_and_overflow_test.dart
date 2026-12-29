import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

void main() {
  final anchor = DateTime(2026, 12, 24, 10, 0);

  Future<AppDatabase> pumpCalendar(
    WidgetTester tester, {
    required Size size,
    double dpr = 1.0,
    Locale locale = const Locale('zh'),
    String view = 'week',
    String textScale = 'standard',
  }) async {
    final db = await pumpR9App(
      tester,
      locale: locale,
      desktop: false,
      preferences: {
        'calendar_view_mode': view,
        'text_scale': textScale,
      },
      overrides: [r9ClockProvider.overrideWith((ref) => anchor)],
    );
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpAndSettle();

    final tabLabel = locale.languageCode == 'zh' ? '日历' : 'Calendar';
    await tester.tap(find.text(tabLabel).last);
    await tester.pumpAndSettle();
    return db;
  }

  Future<int> seedEvent(
    AppDatabase db, {
    required String summary,
    required DateTime start,
    required DateTime end,
  }) async {
    final calendar = (await db.select(db.calendars).get()).first;
    return db.into(db.events).insert(
      EventsCompanion.insert(
        calendarId: calendar.id,
        summary: summary,
        startDt: start,
        endDt: end,
      ),
    );
  }

  Future<void> seedPlan(
    AppDatabase db, {
    required String summary,
    required DateTime start,
    required DateTime end,
  }) async {
    final todoId = await seedTodo(db, summary: summary);
    await db.into(db.taskAllocations).insert(
      TaskAllocationsCompanion.insert(
        todoId: Value(todoId),
        startAt: start,
        endAt: end,
        createdAt: Value(anchor),
        updatedAt: Value(anchor),
      ),
    );
  }

  r9TestWidgets('desktop Escape cancels active calendar drag without writing', (
    tester,
  ) async {
    final db = await pumpCalendar(
      tester,
      size: const Size(1600, 900),
      view: 'week',
    );
    final origStart = DateTime(2026, 12, 23, 10, 0);
    final origEnd = DateTime(2026, 12, 23, 11, 0);
    final eventId = await seedEvent(
      db,
      summary: 'DragEscEvent',
      start: origStart,
      end: origEnd,
    );
    await tester.pumpAndSettle();

    final blockFinder = find.text('DragEscEvent');
    expect(blockFinder, findsOneWidget);
    final startCenter = tester.getCenter(blockFinder);

    // Drag left onto Monday column (well away from Wednesday).
    final gesture = await tester.startGesture(startCenter);
    await tester.pump();
    await gesture.moveTo(startCenter + const Offset(-280, 30));
    await tester.pump();

    // While dragging, the overlay feedback duplicates the title widget and
    // the hovered day column wears a primary tint highlight.
    expect(find.text('DragEscEvent'), findsNWidgets(2));
    bool hasHotColumn() => tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .any((box) {
          final dec = box.decoration;
          return dec is BoxDecoration &&
              dec.color != null &&
              dec.color!.a > 0 &&
              dec.color!.a < 0.1;
        });
    expect(hasHotColumn(), isTrue);

    // Press Escape while the mouse button is still held down.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    // Feedback card and column highlight must disappear immediately.
    expect(find.text('DragEscEvent'), findsOneWidget);
    expect(hasHotColumn(), isFalse);

    // Releasing the mouse button must NOT commit a move.
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.textContaining('已移动'), findsNothing);
    final row = await (db.select(db.events)
          ..where((e) => e.id.equals(eventId)))
        .getSingle();
    expect(row.startDt, origStart);
    expect(row.endDt, origEnd);
  });

  r9TestWidgets('desktop drag released outside target does not write', (
    tester,
  ) async {
    final db = await pumpCalendar(
      tester,
      size: const Size(1600, 900),
      view: 'week',
    );
    final origStart = DateTime(2026, 12, 23, 10, 0);
    final origEnd = DateTime(2026, 12, 23, 11, 0);
    final eventId = await seedEvent(
      db,
      summary: 'DragOutEvent',
      start: origStart,
      end: origEnd,
    );
    await tester.pumpAndSettle();

    final startCenter = tester.getCenter(find.text('DragOutEvent'));
    final gesture = await tester.startGesture(startCenter);
    await tester.pump();
    // Move to the top window bar, outside any day column DragTarget.
    await gesture.moveTo(const Offset(400, 20));
    await tester.pump();
    expect(find.text('DragOutEvent'), findsNWidgets(2));

    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.textContaining('已移动'), findsNothing);
    final row = await (db.select(db.events)
          ..where((e) => e.id.equals(eventId)))
        .getSingle();
    expect(row.startDt, origStart);
    expect(row.endDt, origEnd);
  });

  r9TestWidgets('narrow planning drawer still closes on Escape when not dragging', (
    tester,
  ) async {
    // Below R9Size.narrowDesktop (1180), the planning panel renders as an
    // overlay drawer wrapped in _DrawerDismissHost.
    final db = await pumpCalendar(
      tester,
      size: const Size(1100, 800),
      view: 'week',
    );
    await seedTodo(db, summary: 'DrawerTodo');
    await seedEvent(
      db,
      summary: 'DrawerDragEvent',
      start: DateTime(2026, 12, 23, 10, 0),
      end: DateTime(2026, 12, 23, 11, 0),
    );
    await tester.pumpAndSettle();

    // Open the narrow planning drawer if it is not already open by default.
    if (find
        .byKey(const ValueKey('calendar-planning-drawer'))
        .evaluate()
        .isEmpty) {
      await tester.tap(find.textContaining('待安排').first);
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const ValueKey('calendar-planning-drawer')), findsOneWidget);
    expect(find.text('DrawerTodo'), findsOneWidget);

    // Pressing Escape when no drag is active still dismisses the drawer.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('calendar-planning-drawer')), findsNothing);
    expect(find.text('DrawerTodo'), findsNothing);

    // Afterward, dragging on the grid still cancels cleanly on Escape.
    final startCenter = tester.getCenter(find.text('DrawerDragEvent'));
    final gesture = await tester.startGesture(startCenter);
    await tester.pump();
    await gesture.moveTo(startCenter + const Offset(-160, 20));
    await tester.pump();
    expect(find.text('DrawerDragEvent'), findsNWidgets(2));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('DrawerDragEvent'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  for (final (label, size, dpr, locale, textScale) in [
    ('1600x900@1.25 zh standard', const Size(1600, 900), 1.25, const Locale('zh'), 'standard'),
    ('1600x868@1.25 zh standard', const Size(1600, 868), 1.25, const Locale('zh'), 'standard'),
    ('1600x900@1.0 zh standard', const Size(1600, 900), 1.0, const Locale('zh'), 'standard'),
    ('1280x680@1.0 zh standard', const Size(1280, 680), 1.0, const Locale('zh'), 'standard'),
    ('1600x900@1.25 en large', const Size(1600, 900), 1.25, const Locale('en'), 'large'),
  ]) {
    r9TestWidgets('month view has no overflow with 4+ entries ($label)', (
      tester,
    ) async {
      final db = await pumpCalendar(
        tester,
        size: size,
        dpr: dpr,
        locale: locale,
        view: 'month',
        textScale: textScale,
      );
      for (final day in [27, 28, 29, 30, 31]) {
        for (var i = 1; i <= 4; i++) {
          await seedEvent(
            db,
            summary: 'D$day-E$i',
            start: DateTime(2026, 12, day, 8 + i, 0),
            end: DateTime(2026, 12, day, 8 + i, 30),
          );
        }
      }
      await tester.pumpAndSettle();

      expect(find.byType(CalendarPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (label, size, locale, textScale) in [
    ('1600x900 zh standard', const Size(1600, 900), const Locale('zh'), 'standard'),
    ('1600x868 zh standard', const Size(1600, 868), const Locale('zh'), 'standard'),
    ('1600x900 en large', const Size(1600, 900), const Locale('en'), 'large'),
  ]) {
    r9TestWidgets('week view short plan block has no overflow ($label)', (
      tester,
    ) async {
      final db = await pumpCalendar(
        tester,
        size: size,
        locale: locale,
        view: 'week',
        textScale: textScale,
      );
      await seedPlan(
        db,
        summary: '01.01 | Short plan',
        start: DateTime(2026, 12, 27, 13, 30),
        end: DateTime(2026, 12, 27, 13, 50),
      );
      await seedPlan(
        db,
        summary: '01.02 | 15m plan',
        start: DateTime(2026, 12, 27, 14, 0),
        end: DateTime(2026, 12, 27, 14, 15),
      );
      await seedPlan(
        db,
        summary: '01.03 | 35m plan',
        start: DateTime(2026, 12, 27, 15, 0),
        end: DateTime(2026, 12, 27, 15, 35),
      );
      await seedEvent(
        db,
        summary: 'ShortEvent20m',
        start: DateTime(2026, 12, 26, 10, 0),
        end: DateTime(2026, 12, 26, 10, 20),
      );
      await tester.pumpAndSettle();

      expect(find.text('01.01 | Short plan'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  r9TestWidgets('resize preview capsule does not overlap block time text', (
    tester,
  ) async {
    final db = await pumpCalendar(
      tester,
      size: const Size(1600, 900),
      view: 'week',
    );
    await seedEvent(
      db,
      summary: 'ResizeCapEvent',
      start: DateTime(2026, 12, 23, 10, 0),
      end: DateTime(2026, 12, 23, 11, 0),
    );
    await tester.pumpAndSettle();

    final titleRect = tester.getRect(find.text('ResizeCapEvent'));
    final metaRect = tester.getRect(find.textContaining('10:00–11:00'));
    // The 1-hour block is 52px tall starting ~3px above the title text.
    final blockTop = titleRect.top - 3;
    final handleStart = Offset(titleRect.center.dx, blockTop + 48);
    final gesture = await tester.startGesture(handleStart);
    await tester.pump();
    // First move crosses kTouchSlop and begins the vertical drag; second move
    // drags down by one hour (54px).
    await gesture.moveBy(const Offset(0, 20));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 54));
    await tester.pump();

    final previewFinder = find.text('10:00–12:00');
    expect(previewFinder, findsOneWidget);
    final previewRect = tester.getRect(previewFinder);
    expect(previewRect.overlaps(metaRect), isFalse);
    expect(previewRect.top, greaterThanOrEqualTo(blockTop + 52));

    await gesture.cancel();
    await tester.pumpAndSettle();
  });

  r9TestWidgets('resizing event starting at 23:50 clamps to 24:00 without throwing', (
    tester,
  ) async {
    final db = await pumpCalendar(
      tester,
      size: const Size(1600, 900),
      view: 'week',
    );
    await seedEvent(
      db,
      summary: 'LateNightEvent',
      start: DateTime(2026, 12, 23, 23, 50),
      end: DateTime(2026, 12, 23, 23, 59),
    );
    await tester.pumpAndSettle();

    final timelineScroll = find.byType(SingleChildScrollView).first;
    final scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: timelineScroll,
        matching: find.byType(Scrollable),
      ).first,
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pumpAndSettle();

    final titleFinder = find.text('LateNightEvent');
    expect(titleFinder, findsOneWidget);
    final handleFinder = find.descendant(
      of: find.ancestor(of: titleFinder, matching: find.byType(Stack)).at(1),
      matching: find.byWidgetPredicate(
        (w) => w is MouseRegion && w.cursor == SystemMouseCursors.resizeUpDown,
      ),
    );
    expect(handleFinder, findsOneWidget);
    final handleRect = tester.getRect(handleFinder);
    final handleStart = Offset(handleRect.center.dx, handleRect.top + 1);
    final gesture = await tester.startGesture(handleStart);
    await tester.pump();
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 48));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('23:50–24:00'), findsOneWidget);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
