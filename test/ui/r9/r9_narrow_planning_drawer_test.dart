import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/pages/planning_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// SPEC §10.3: at the 1000–1179 narrow-desktop width Planning opens as an
/// overlay drawer on top of the time grid instead of taking a column from it.
/// The grid keeps its full width while the drawer floats over its right edge,
/// and the drawer closes from its own close button, the scrim, or Escape.
void main() {
  const en = Locale('en');

  Future<void> pumpNarrowWeek(
    WidgetTester tester, {
    double width = 1100,
    bool planOpen = true,
    Locale locale = const Locale('zh'),
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: locale,
      // The narrow-desktop viewport is set above; `desktop: true` would
      // overwrite it with the harness's 1440×960 default.
      desktop: false,
      // Deep-link straight into Calendar/Week: the Calendar tab sits under
      // the Search button in the 1000–1179 top bar, which is a separate
      // top-bar layout question covered by the R13 header tests.
      initialQuery: const {'tab': '1', 'calview': 'week'},
      preferences: {
        'calendar_view_mode': 'week',
        'r9_workspace_plan_open': planOpen,
      },
    );
    await seedTodo(db, summary: '写季度复盘', dueDate: DateTime.now());
    await tester.pumpAndSettle();
  }

  /// The week grid's Monday column header; its x tracks the grid's column
  /// layout, so it shows whether the grid was squeezed or shifted.
  Finder mondayHeader(String label) => find.text(label);

  r9TestWidgets('1000–1179 opens Planning as an overlay drawer, not a rail', (
    tester,
  ) async {
    await pumpNarrowWeek(tester);

    expect(find.byType(CalendarPage), findsOneWidget);
    expect(find.byType(R9PlanningPanel), findsOneWidget);
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsOneWidget,
    );
    expect(find.text('写季度复盘'), findsWidgets);

    // Overlay, not a docked column: the week grid keeps its full-window
    // column pitch (7 columns across 1100px minus the time gutter) instead
    // of being squeezed into 1100 - 272px, and the drawer floats over the
    // grid's right edge.
    final pitch =
        tester.getRect(mondayHeader('周二')).left -
        tester.getRect(mondayHeader('周一')).left;
    expect(pitch, greaterThan(140));
    final scrim = find.byKey(const ValueKey('calendar-planning-drawer-scrim'));
    expect(scrim, findsOneWidget);
    expect(tester.getRect(scrim).width, 1100);
    final drawer = tester.getRect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
    );
    expect(drawer.right, 1100);
    expect(drawer.width, 272);
  });

  r9TestWidgets('drawer closes from its close button and the planning toggle', (
    tester,
  ) async {
    await pumpNarrowWeek(tester);

    await tester.tap(find.byTooltip('收起待安排'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsNothing,
    );
    expect(find.byType(R9PlanningPanel), findsNothing);
    expect(find.text('待安排 1'), findsOneWidget);

    // The header toggle opens it again.
    await tester.tap(find.text('待安排 1'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsOneWidget,
    );
  });

  r9TestWidgets('tapping the scrim closes the drawer', (tester) async {
    await pumpNarrowWeek(tester, locale: en);

    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsOneWidget,
    );
    await tester.tapAt(const Offset(100, 400));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsNothing,
    );
  });

  r9TestWidgets('Escape closes the drawer', (tester) async {
    await pumpNarrowWeek(tester, locale: en);

    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsNothing,
    );
  });

  r9TestWidgets('closing the drawer leaves the week grid and its header intact', (
    tester,
  ) async {
    await pumpNarrowWeek(tester, locale: en);

    final headerBefore = tester.getRect(mondayHeader('Mon'));
    await tester.tapAt(const Offset(100, 400));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);
    expect(tester.getRect(mondayHeader('Mon')), headerBefore);
    expect(find.text('To schedule 1'), findsOneWidget);
  });

  r9TestWidgets('1180–1439 keeps Planning docked as a 272px rail', (
    tester,
  ) async {
    await pumpNarrowWeek(tester, width: 1280, locale: en);

    expect(find.byType(R9PlanningPanel), findsOneWidget);
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer-scrim')),
      findsNothing,
    );
    final panel = tester.getRect(find.byType(R9PlanningPanel));
    expect(panel.width, 272);
    expect(panel.right, 1280);
  });

  r9TestWidgets('narrow desktop with Planning closed shows no drawer', (
    tester,
  ) async {
    await pumpNarrowWeek(tester, planOpen: false, locale: en);

    expect(find.byType(R9PlanningPanel), findsNothing);
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer-scrim')),
      findsNothing,
    );
  });
}
