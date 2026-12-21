import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/pages/stats_page.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets('review page shows local completion and overdue numbers', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final cal = (await db.select(db.calendars).get()).first.id;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: cal,
            summary: 'Finished today',
            dueDate: Value(today),
            dueHasTime: const Value(false),
            completedAt: Value(now),
            status: const Value('COMPLETED'),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: cal,
            summary: 'Still open',
            dueDate: Value(today),
            dueHasTime: const Value(false),
          ),
        );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review & stats').first);
    await tester.pumpAndSettle();

    expect(find.byType(R9StatsPage), findsOneWidget);
    expect(find.byKey(const ValueKey('stats:completed')), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('1/2'), findsWidgets);
    expect(find.text('Overdue now'), findsOneWidget);
    expect(find.textContaining('Open backlog'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stats:period:week')));
    await tester.pumpAndSettle();
    expect(find.text('Completed · last 8 weeks'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stats:period:month')));
    await tester.pumpAndSettle();
    expect(find.text('Completed · last 6 months'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
