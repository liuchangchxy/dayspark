import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

void main() {
  Future<void> openTodo(WidgetTester tester) async {
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();
  }

  r9TestWidgets('R9TodoRow prints a readable label for each priority level', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    await seedTodo(db, summary: 'High priority item', dueDate: today, priority: 3);
    await seedTodo(db, summary: 'Medium priority item', dueDate: today, priority: 2);
    await seedTodo(db, summary: 'Low priority item', dueDate: today, priority: 1);
    await seedTodo(db, summary: 'No priority item', dueDate: today, priority: 0);
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(find.byType(R9TodoRow), findsWidgets);
    expect(find.text('High'), findsWidgets);
    expect(find.text('Medium'), findsWidgets);
    expect(find.text('Low'), findsWidgets);
    expect(find.text('None'), findsNothing);
  });

  r9TestWidgets('todo page has a single filter entry on desktop', ((
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    await openTodo(tester);

    expect(find.byType(TodoPage), findsOneWidget);
    expect(
      find.widgetWithText(R9Button, 'Filter'),
      findsOneWidget,
      reason: 'Only the rail keeps a filter button',
    );
    expect(
      find.byTooltip('Filter'),
      findsNothing,
      reason: 'The desktop toolbar must not repeat the filter entry',
    );
    expect(find.text('Unscheduled 0'), findsOneWidget);
  }));
}
