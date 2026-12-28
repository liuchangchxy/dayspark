import 'package:dayspark/domain/providers/theme_provider.dart';
import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/pages/today_page.dart';
import 'package:dayspark/ui/r9/pages/settings/settings_common.dart';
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

  r9TestWidgets('desktop top-bar tabs reorder by drag and share the dock order', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final todoTab = find.byKey(const ValueKey('r9-top-tab-todo'));
    final calendarTab = find.byKey(const ValueKey('r9-top-tab-calendar'));
    expect(todoTab, findsOneWidget);
    expect(
      tester.getCenter(todoTab).dx,
      lessThan(tester.getCenter(calendarTab).dx),
    );

    // A plain click still switches workspace; the drag listener must not
    // swallow taps on the tab.
    await tester.tap(find.text('To-dos').first);
    await tester.pumpAndSettle();
    expect(find.byType(TodoPage), findsOneWidget);

    final start = tester.getCenter(todoTab);
    final distance = tester.getCenter(calendarTab).dx - start.dx;
    final gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 80));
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
      tester.getCenter(calendarTab).dx,
      lessThan(tester.getCenter(todoTab).dx),
    );

    await tester.pump(const Duration(milliseconds: 50));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('r9_workspace_dock_order'), 'today,calendar,todo,me');
  });

  r9TestWidgets('reorderTabs preserves the hidden Me dock slot', (tester) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    // Start from a phone-like order where Me sits in the middle.
    container.read(r9WorkspaceProvider.notifier).reorderDock(0, 2);
    await tester.pumpAndSettle();
    expect(container.read(r9WorkspaceProvider).dockOrder, [
      R9View.todo,
      R9View.calendar,
      R9View.today,
      R9View.me,
    ]);

    // Drag on the desktop tabs (visible order: todo, calendar, today):
    // moving calendar to the first slot keeps Me at the end.
    container
        .read(r9WorkspaceProvider.notifier)
        .reorderTabs(
          const [R9View.today, R9View.todo, R9View.calendar],
          1,
          0,
        );
    await tester.pumpAndSettle();
    expect(container.read(r9WorkspaceProvider).dockOrder, [
      R9View.calendar,
      R9View.todo,
      R9View.today,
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
    await tester.scrollUntilVisible(
      find.text('Extra large'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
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

  r9TestWidgets(
    'language and start page live in General and follow the dock order',
    (tester) async {
      final db = await pumpR9App(tester, locale: const Locale('en'));
      await updateR9Query(
        tester,
        db,
        const {'open': 'settings', 'section': 'general'},
        locale: const Locale('en'),
      );

      // F-11: General owns language and start page, not Appearance.
      expect(find.text('LANGUAGE'), findsOneWidget);
      expect(find.text('START PAGE'), findsOneWidget);
      expect(find.text('NAVIGATION ORDER'), findsOneWidget);

      // F-09: every workspace view, including Me, is a start-page option in
      // the shared dock order.
      for (final label in ['Today', 'Todos', 'Calendars', 'Me']) {
        expect(find.text(label), findsWidgets, reason: label);
      }

      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell)),
      );
      container
          .read(r9WorkspaceProvider.notifier)
          .reorderDock(3, 0);
      await tester.pumpAndSettle();
      // The start-page row reflects the new order: Me is now before Today.
      final mePill = find.descendant(
        of: find.byType(R9QuickRow<R9View>),
        matching: find.text('Me'),
      );
      final todayPill = find.descendant(
        of: find.byType(R9QuickRow<R9View>),
        matching: find.text('Today'),
      );
      expect(tester.getCenter(mePill).dx, lessThan(tester.getCenter(todayPill).dx));

      await tester.tap(mePill);
      await tester.pumpAndSettle();
      expect(container.read(r9WorkspaceProvider).startView, R9View.me);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('default_tab'), 'me');

      await tester.tap(find.byKey(const ValueKey('settings:reset-nav-order')));
      await tester.pumpAndSettle();
      expect(
        container.read(r9WorkspaceProvider).dockOrder,
        R9Workspace.defaultDockOrder,
      );
    },
  );

  r9TestWidgets('Appearance no longer carries language or start page', (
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
    expect(find.text('LANGUAGE'), findsNothing);
    expect(find.text('START PAGE'), findsNothing);
  });

  r9TestWidgets('theme style and accent are independent after a manual pick', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    await updateR9Query(
      tester,
      db,
      const {'open': 'settings', 'section': 'appearance'},
      locale: const Locale('en'),
    );

    // A fresh install follows the style's suggested accent.
    await tester.tap(find.text('Mist'));
    await tester.pumpAndSettle();
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme_color'), 'blue');

    // Once the user picks an accent by hand, switching style keeps it.
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    await container
        .read(themeColorProvider.notifier)
        .setAccent(AppAccent.terracotta);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sage'));
    await tester.pumpAndSettle();
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme_style'), 'sage');
    expect(prefs.getString('theme_color'), 'terracotta');
    expect(container.read(themeStyleProvider), AppThemeStyle.sage);
    expect(container.read(themeColorProvider), AppAccent.terracotta);
  });
}
