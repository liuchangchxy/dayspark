import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/pages/today_page.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

void main() {
  Future<int> seedOverdue(AppDatabase db, String summary, DateTime due) async {
    final cal = (await db.select(db.calendars).get()).first.id;
    return db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: cal,
            summary: summary,
            dueDate: Value(due),
            dueHasTime: const Value(false),
          ),
        );
  }

  r9TestWidgets('overdue rollover banner moves unfinished tasks to today', (
    tester,
  ) async {
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final db = await pumpR9App(tester, locale: const Locale('zh'));
    final firstId = await seedOverdue(db, '昨天没做完', yesterday);
    final secondId = await seedOverdue(db, '前天没做完', DateTime(
      now.year,
      now.month,
      now.day - 2,
    ));
    await tester.pumpAndSettle();

    expect(find.byType(TodayPage), findsOneWidget);
    expect(find.byKey(const ValueKey('today:rollover')), findsOneWidget);
    expect(find.text('有 2 项昨日未完成'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rollover:all')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('today:rollover')), findsNothing);
    final rows = {
      for (final row in await db.select(db.todos).get()) row.id: row,
    };
    expect(rows[firstId]!.dueDate, DateTime(now.year, now.month, now.day));
    expect(rows[secondId]!.dueDate, DateTime(now.year, now.month, now.day));
    expect(find.text('昨天没做完'), findsWidgets);
    expect(find.text('前天没做完'), findsWidgets);
  });

  r9TestWidgets('rollover prompt stays hidden for the rest of the day', (
    tester,
  ) async {
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final db = await pumpR9App(tester, locale: const Locale('zh'));
    final id = await seedOverdue(db, '昨天没做完', yesterday);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('rollover:dismiss')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('today:rollover')), findsNothing);
    final row = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(row.dueDate, yesterday);
  });
}
