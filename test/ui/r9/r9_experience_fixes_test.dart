import 'package:dayspark/domain/providers/theme_provider.dart';
import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/pages/today_page.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets('empty mobile Today hides zero-count groups and keeps the hint', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));

    // No "Due today 0" or "Today's schedule 0" headings on an empty day.
    expect(find.text('Due today'), findsNothing);
    expect(find.text("Today's schedule"), findsNothing);
    expect(find.text("Today's timeline"), findsNothing);
    // The one-line hint and the calendar doorway remain.
    expect(find.text('Nothing on today’s timeline.'), findsOneWidget);
    expect(find.text('Open calendar'), findsOneWidget);
  });

  r9TestWidgets('reminder entry points are clearly discoverable', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));

    await tester.tap(find.text('Jot something down…'));
    await tester.pumpAndSettle();
    expect(find.text('Add reminder'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Me').last);
    await tester.pumpAndSettle();
    final entry = find.descendant(
      of: find.byType(ListView),
      matching: find.text('Notifications & ringing'),
    );
    await tester.scrollUntilVisible(
      entry,
      140,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reminders · ringing'), findsOneWidget);

    await tester.tap(entry.first);
    await tester.pumpAndSettle();
    expect(find.text('Notifications & ringing'), findsWidgets);
    expect(find.textContaining('Add reminder'), findsOneWidget);
    expect(find.textContaining('Reminder ringing'), findsWidgets);
  });

  r9TestWidgets('system back returns to Today after in-page jumps', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    await seedTodo(db, summary: 'Loose item');
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );

    // Today → Todo (unscheduled) records Today; back returns there.
    await tester.tap(find.textContaining('unscheduled to-dos waiting'));
    await tester.pumpAndSettle();
    expect(find.byType(TodoPage), findsOneWidget);
    expect(container.read(r9WorkspaceProvider).viewStack, [R9View.today]);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TodayPage), findsOneWidget);
    expect(container.read(r9WorkspaceProvider).viewStack, isEmpty);

    // Today → Calendar records Today; back returns there.
    await tester.tap(find.text('Open calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);
    expect(container.read(r9WorkspaceProvider).viewStack, [R9View.today]);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TodayPage), findsOneWidget);

    // Direct dock navigation clears the stack instead of stacking tabs.
    await tester.tap(find.textContaining('unscheduled to-dos waiting'));
    await tester.pumpAndSettle();
    expect(container.read(r9WorkspaceProvider).viewStack, [R9View.today]);
    final calendarDock = find.descendant(
      of: find.byKey(const ValueKey('r9-dock-calendar')),
      matching: find.byType(InkWell),
    );
    await tester.tap(calendarDock);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);
    expect(container.read(r9WorkspaceProvider).viewStack, isEmpty);
  });

  r9TestWidgets('bottom navigation reorders by long press and persists', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final todoDock = find.byKey(const ValueKey('r9-dock-todo'));
    final calendarDock = find.byKey(const ValueKey('r9-dock-calendar'));
    expect(
      tester.getCenter(todoDock).dx,
      lessThan(tester.getCenter(calendarDock).dx),
    );

    final start = tester.getCenter(todoDock);
    final distance = tester.getCenter(calendarDock).dx - start.dx;
    final gesture = await tester.startGesture(start);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    for (var i = 1; i <= 8; i++) {
      await gesture.moveBy(Offset(distance / 8, 0));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    expect(container.read(r9WorkspaceProvider).dockOrder, [
      R9View.today,
      R9View.calendar,
      R9View.todo,
      R9View.me,
    ]);
    expect(
      tester.getCenter(find.byKey(const ValueKey('r9-dock-calendar'))).dx,
      lessThan(tester.getCenter(find.byKey(const ValueKey('r9-dock-todo'))).dx),
    );

    await tester.pump(const Duration(milliseconds: 50));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('r9_workspace_dock_order'), 'today,calendar,todo,me');

    // A fresh shell restores the saved order.
    await updateR9Query(tester, db, const {}, locale: const Locale('en'));
    final restored = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    expect(restored.read(r9WorkspaceProvider).dockOrder, [
      R9View.today,
      R9View.calendar,
      R9View.todo,
      R9View.me,
    ]);
  });

  r9TestWidgets('theme style selection persists and applies its accent', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    await updateR9Query(
      tester,
      db,
      const {'open': 'settings', 'section': 'appearance'},
      locale: const Locale('en'),
    );

    expect(find.text('THEME STYLE'), findsOneWidget);
    expect(find.text('Warm paper'), findsOneWidget);
    await tester.tap(find.text('Mist'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme_style'), 'mist');
    expect(prefs.getString('theme_color'), 'blue');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    expect(container.read(themeStyleProvider), AppThemeStyle.mist);
    expect(container.read(themeColorProvider), AppAccent.blue);

    await updateR9Query(
      tester,
      db,
      const {'open': 'settings', 'section': 'appearance'},
      locale: const Locale('en'),
    );
    final restored = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    expect(restored.read(themeStyleProvider), AppThemeStyle.mist);
    expect(restored.read(themeColorProvider), AppAccent.blue);
  });

  r9TestWidgets('text size selection persists and scales the app', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    await updateR9Query(
      tester,
      db,
      const {'open': 'settings', 'section': 'appearance'},
      locale: const Locale('en'),
    );

    expect(find.text('TEXT SIZE'), findsOneWidget);
    expect(find.text('Extra large'), findsOneWidget);
    await tester.tap(find.text('Extra large'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('text_scale'), 'xlarge');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    expect(container.read(textScaleOptionProvider), TextScaleOption.xlarge);
    final scaled = MediaQuery.of(
      tester.element(find.byType(R9AppShell)),
    ).textScaler.scale(14);
    expect(scaled, closeTo(14 * 1.25, 0.01));

    await updateR9Query(
      tester,
      db,
      const {'open': 'settings', 'section': 'appearance'},
      locale: const Locale('en'),
    );
    final restored = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    expect(restored.read(textScaleOptionProvider), TextScaleOption.xlarge);
  });
}
