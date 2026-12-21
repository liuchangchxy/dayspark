import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/ai_scheduler_provider.dart';
import 'package:dayspark/domain/records/todo_occurrence.dart';
import 'package:dayspark/ui/r9/pages/stats_page.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

void main() {
  Future<Todo> readTodo(AppDatabase db, int id) =>
      (db.select(db.todos)..where((row) => row.id.equals(id))).getSingle();

  Future<void> setEffort(AppDatabase db, int id, int? minutes) async {
    await (db.update(db.todos)..where((row) => row.id.equals(id))).write(
      TodosCompanion(effortMinutes: Value(minutes)),
    );
  }

  Future<void> scrollDetailTo(WidgetTester tester, Finder target) async {
    for (var i = 0; i < 10 && target.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -220));
      await tester.pumpAndSettle();
    }
    expect(target, findsWidgets);
    await tester.ensureVisible(target.first);
    await tester.pumpAndSettle();
  }

  Future<void> openEditor(WidgetTester tester) async {
    await tester.tap(find.byTooltip('更多动作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑').last);
    await tester.pumpAndSettle();
  }

  r9TestWidgets('editor preset saves an effort estimate and detail can clear it', (
    tester,
  ) async {
    final db = await pumpR9App(tester, desktop: true);
    final id = await seedTodo(db, summary: '写方案', dueDate: DateTime.now());
    await tester.pumpAndSettle();

    await tester.tap(find.text('写方案').first);
    await tester.pumpAndSettle();
    await scrollDetailTo(tester, find.text('预计工作量'));
    expect(find.text('预计工作量'), findsWidgets);
    expect(find.text('未估算'), findsWidgets);

    await openEditor(tester);
    await tester.tap(find.text('预计工作量').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('effort:preset:45')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('effort:apply')));
    await tester.pumpAndSettle();
    expect(find.text('45 分钟'), findsWidgets);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect((await readTodo(db, id)).effortMinutes, 45);
    await scrollDetailTo(tester, find.text('45 分钟'));
    expect(find.text('45 分钟'), findsWidgets);

    // The detail field opens the same picker; clearing saves null.
    await tester.ensureVisible(find.text('45 分钟').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('45 分钟').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('effort:clear')));
    await tester.pumpAndSettle();
    expect((await readTodo(db, id)).effortMinutes, isNull);
    await scrollDetailTo(tester, find.text('未估算'));
    expect(find.text('未估算'), findsWidgets);
  });

  r9TestWidgets('editor custom effort rejects zero and saves minutes', (
    tester,
  ) async {
    final db = await pumpR9App(tester, desktop: true);
    final id = await seedTodo(db, summary: '做设计', dueDate: DateTime.now());
    await tester.pumpAndSettle();

    await tester.tap(find.text('做设计').first);
    await tester.pumpAndSettle();
    await openEditor(tester);
    await tester.tap(find.text('预计工作量').last);
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('effort:input')), '0');
    await tester.tap(find.byKey(const ValueKey('effort:apply')));
    await tester.pumpAndSettle();
    expect(find.text('请输入大于 0 的整数分钟'), findsOneWidget);
    expect(find.byKey(const ValueKey('effort:apply')), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('effort:input')), '75');
    await tester.tap(find.byKey(const ValueKey('effort:apply')));
    await tester.pumpAndSettle();
    expect(find.text('1 小时 15 分钟'), findsWidgets);

    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect((await readTodo(db, id)).effortMinutes, 75);
  });

  r9TestWidgets('a series occurrence locks the effort field to the series', (
    tester,
  ) async {
    final db = await pumpR9App(tester, desktop: true);
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final id = await seedRecurringTodo(
      db,
      summary: '每日站会',
      start: day.add(const Duration(hours: 9)),
    );
    final todo = await readTodo(db, id);
    final occurrence = expandTodoOccurrences(
      todo,
      startInclusive: day,
      endExclusive: day.add(const Duration(days: 7)),
    ).occurrences.first;
    await setEffort(db, id, 30);

    await updateR9Query(tester, db, {
      'tab': '2',
      'open': 'todo',
      'id': '$id',
      'occurrence': occurrence.occurrenceId,
    }, locale: const Locale('zh'));
    await tester.pumpAndSettle();

    await scrollDetailTo(tester, find.text('30 分钟'));
    expect(find.text('30 分钟'), findsWidgets);
    await tester.ensureVisible(find.text('30 分钟').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 分钟').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('属于整个系列'), findsWidgets);
    expect(find.byKey(const ValueKey('effort:apply')), findsNothing);
    expect((await readTodo(db, id)).effortMinutes, 30);
  });

  r9TestWidgets('the to-do order setting reorders rows and persists', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final longId = await seedTodo(db, summary: 'Long task');
    final shortId = await seedTodo(db, summary: 'Short task');
    final midId = await seedTodo(db, summary: 'Mid task');
    await seedTodo(db, summary: 'No estimate');
    await setEffort(db, longId, 90);
    await setEffort(db, shortId, 10);
    await setEffort(db, midId, 45);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    final todoEntry = find.descendant(
      of: find.byType(ListView),
      matching: find.text('Todos'),
    );
    await tester.scrollUntilVisible(
      todoEntry,
      140,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(todoEntry.first);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Low → High'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Low → High'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('todo_sort_mode'), 'effortAsc');

    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('To-dos').first);
    await tester.pumpAndSettle();

    double y(String label) => tester.getTopLeft(find.text(label)).dy;
    expect(y('Short task'), lessThan(y('Mid task')));
    expect(y('Mid task'), lessThan(y('Long task')));
    expect(y('Long task'), lessThan(y('No estimate')));
  });

  r9TestWidgets('the stats page shows completed effort for the period', (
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
            summary: 'Estimated done',
            dueDate: Value(today),
            dueHasTime: const Value(false),
            effortMinutes: const Value(45),
            completedAt: Value(now),
            status: const Value('COMPLETED'),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: cal,
            summary: 'Plain done',
            dueDate: Value(today),
            dueHasTime: const Value(false),
            completedAt: Value(now),
            status: const Value('COMPLETED'),
          ),
        );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review & stats').first);
    await tester.pumpAndSettle();

    expect(find.byType(R9StatsPage), findsOneWidget);
    expect(find.byKey(const ValueKey('stats:effort')), findsOneWidget);
    expect(find.text('Effort completed'), findsOneWidget);
    expect(find.text('45 min'), findsOneWidget);
    expect(find.text('1 of 2 with an estimate'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('detail suggest-times passes the to-do effort estimate', (
    tester,
  ) async {
    int? capturedEffort;
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      overrides: [
        suggestTimeSlotsProvider.overrideWithValue(({
          required taskDescription,
          required rangeStart,
          required rangeEnd,
          slotDuration = const Duration(hours: 1),
          int? effortMinutes,
        }) async {
          capturedEffort = effortMinutes;
          return const [];
        }),
      ],
    );
    final id = await seedTodo(
      db,
      summary: 'Plan me',
      dueDate: DateTime.now(),
    );
    await setEffort(db, id, 30);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Plan me').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Suggest times'));
    await tester.pumpAndSettle();

    expect(capturedEffort, 30);
  });
}
