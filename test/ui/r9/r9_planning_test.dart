import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/pages/planning_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// The Calendar's 待安排 rail is a real feature, not decoration: it must list
/// every to-do without planned time and its ＋ button must write a real
/// TaskAllocation through the arrange sheet.
void main() {
  r9TestWidgets('planning rail lists unscheduled to-dos and schedules one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(tester, locale: const Locale('zh'), desktop: true);
    await seedTodo(db, summary: '写季度复盘');
    await tester.pumpAndSettle();

    // Navigate to Calendar and switch to Week, where planning is offered.
    await tester.tap(find.text('日历'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('周'));
    await tester.pumpAndSettle();

    expect(find.byType(CalendarPage), findsOneWidget);
    expect(find.byType(R9PlanningPanel), findsOneWidget);
    expect(find.text('待安排'), findsWidgets);
    expect(find.text('写季度复盘'), findsWidgets);

    // Tapping ＋ on the row opens the arrange sheet; confirming writes the row.
    final before = await db.select(db.taskAllocations).get();
    expect(before, isEmpty);

    // The ＋ button carries an accessible label naming the to-do.
    final addButton = find.byTooltip('安排 写季度复盘');
    expect(addButton, findsOneWidget);
    await tester.tap(addButton);
    await tester.pumpAndSettle();

    // The arrange sheet confirms by writing a TaskAllocation.
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();

    final after = await db.select(db.taskAllocations).get();
    expect(after, hasLength(1));
    expect(after.single.todoId, isNotNull);
  });

  r9TestWidgets('Escape cancels planning row drag without writing or keeping highlight', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(tester, locale: const Locale('zh'), desktop: true);
    final todoId = await seedTodo(db, summary: '拖拽Esc待办');
    await tester.pumpAndSettle();

    await tester.tap(find.text('日历'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('周'));
    await tester.pumpAndSettle();

    expect(find.byType(R9PlanningPanel), findsOneWidget);
    final rowFinder = find.byKey(ValueKey('plan-$todoId'));
    expect(rowFinder, findsOneWidget);
    final restCount = find.text('拖拽Esc待办').evaluate().length;

    bool hasHotColumn() => tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .any((box) {
          final dec = box.decoration;
          return dec is BoxDecoration &&
              dec.color != null &&
              dec.color!.a > 0 &&
              dec.color!.a < 0.1;
        });

    // Drag the planning row over a weekday column on the time grid.
    final startCenter = tester.getCenter(rowFinder);
    final gesture = await tester.startGesture(startCenter);
    await tester.pump();
    await gesture.moveTo(const Offset(600, 420));
    await tester.pump();

    expect(find.text('拖拽Esc待办'), findsNWidgets(restCount + 1));
    expect(hasHotColumn(), isTrue);

    // Press Escape while holding the pointer down.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    // Drag feedback and column drop highlight must disappear immediately.
    expect(find.text('拖拽Esc待办'), findsNWidgets(restCount));
    expect(hasHotColumn(), isFalse);

    // Releasing the pointer must not write a TaskAllocation.
    await gesture.up();
    await tester.pumpAndSettle();

    final allocations = await db.select(db.taskAllocations).get();
    expect(allocations, isEmpty);
  });

  r9TestWidgets('Escape cancels drag inside narrow planning drawer without closing it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('zh'),
      desktop: false,
      initialQuery: const {'tab': '1', 'calview': 'week'},
      preferences: const {
        'calendar_view_mode': 'week',
        'r9_workspace_plan_open': true,
      },
    );
    final todoId = await seedTodo(db, summary: '抽屉拖拽待办');
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsOneWidget,
    );
    final rowFinder = find.byKey(ValueKey('plan-$todoId'));
    expect(rowFinder, findsOneWidget);
    final restCount = find.text('抽屉拖拽待办').evaluate().length;

    final startCenter = tester.getCenter(rowFinder);
    final gesture = await tester.startGesture(startCenter);
    await tester.pump();
    await gesture.moveTo(const Offset(500, 400));
    await tester.pump();
    expect(find.text('抽屉拖拽待办'), findsNWidgets(restCount + 1));

    // First Escape cancels the active drag and leaves the drawer open.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('抽屉拖拽待办'), findsNWidgets(restCount));
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsOneWidget,
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(await db.select(db.taskAllocations).get(), isEmpty);

    // Second Escape with no active drag closes the drawer as before.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('calendar-planning-drawer')),
      findsNothing,
    );
  });
}
