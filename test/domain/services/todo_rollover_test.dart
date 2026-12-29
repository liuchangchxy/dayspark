import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/todos_provider.dart';
import 'package:dayspark/domain/providers/todos_ui_prefs_provider.dart';
import 'package:dayspark/domain/services/todo_rollover.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final today = DateTime(2026, 12, 21);

  late AppDatabase db;
  late int calendarId;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Default'));
  });

  tearDown(() async {
    await db.close();
  });

  Future<int> insertTodo({
    required String summary,
    DateTime? dueDate,
    bool? dueHasTime,
    String status = 'NEEDS-ACTION',
    String? rrule,
    String? recurrenceRule,
    DateTime? deletedAt,
    int sortOrder = 0,
  }) => db
      .into(db.todos)
      .insert(
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: summary,
          dueDate: Value(dueDate),
          dueHasTime: Value(dueHasTime),
          status: Value(status),
          rrule: Value(rrule),
          recurrenceRule: Value(recurrenceRule),
          deletedAt: Value(deletedAt),
          sortOrder: Value(sortOrder),
        ),
      );

  group('TodoRollover rules', () {
    test('only live, pending, non-recurring past deadlines qualify', () async {
      final overdueId = await insertTodo(
        summary: 'Overdue',
        dueDate: DateTime(2026, 12, 20),
        dueHasTime: false,
      );
      final todayId = await insertTodo(
        summary: 'Today',
        dueDate: today,
        dueHasTime: false,
      );
      final doneId = await insertTodo(
        summary: 'Done',
        dueDate: DateTime(2026, 12, 20),
        status: 'COMPLETED',
      );
      final cancelledId = await insertTodo(
        summary: 'Cancelled',
        dueDate: DateTime(2026, 12, 20),
        status: 'CANCELLED',
      );
      final deletedId = await insertTodo(
        summary: 'Deleted',
        dueDate: DateTime(2026, 12, 20),
        deletedAt: DateTime(2026, 12, 20, 8),
      );
      final recurringId = await insertTodo(
        summary: 'Recurring rrule',
        dueDate: DateTime(2026, 12, 20),
        rrule: 'FREQ=DAILY',
      );
      final seriesId = await insertTodo(
        summary: 'Recurring series',
        dueDate: DateTime(2026, 12, 20),
        recurrenceRule: 'FREQ=WEEKLY',
      );
      final undatedId = await insertTodo(summary: 'Undated');

      final rows = {for (final row in await db.select(db.todos).get()) row.id: row};
      bool qualifies(int id) => TodoRollover.isCandidate(rows[id]!, today);

      expect(qualifies(overdueId), isTrue);
      expect(qualifies(todayId), isFalse);
      expect(qualifies(doneId), isFalse);
      expect(qualifies(cancelledId), isFalse);
      expect(qualifies(deletedId), isFalse);
      expect(qualifies(recurringId), isFalse);
      expect(qualifies(seriesId), isFalse);
      expect(qualifies(undatedId), isFalse);
    });

    test('moved deadline keeps the clock only when it has one', () async {
      final dateOnlyId = await insertTodo(
        summary: 'Date only',
        dueDate: DateTime(2026, 12, 18),
        dueHasTime: false,
      );
      final timedId = await insertTodo(
        summary: 'Timed',
        dueDate: DateTime(2026, 12, 18, 9, 45),
        dueHasTime: true,
      );
      final rows = {for (final row in await db.select(db.todos).get()) row.id: row};
      expect(
        TodoRollover.movedDueDate(rows[dateOnlyId]!, today),
        DateTime(2026, 12, 21),
      );
      expect(
        TodoRollover.movedDueDate(rows[timedId]!, today),
        DateTime(2026, 12, 21, 9, 45),
      );

      final legacyTimedId = await insertTodo(
        summary: 'Legacy timed',
        dueDate: DateTime(2026, 12, 18, 14, 30),
        dueHasTime: null,
      );
      final legacyDateOnlyId = await insertTodo(
        summary: 'Legacy date only',
        dueDate: DateTime(2026, 12, 18),
        dueHasTime: null,
      );
      final legacyRows = {
        for (final row in await db.select(db.todos).get()) row.id: row,
      };
      expect(
        TodoRollover.movedDueDate(legacyRows[legacyTimedId]!, today),
        DateTime(2026, 12, 21, 14, 30),
      );
      expect(
        TodoRollover.movedDueDate(legacyRows[legacyDateOnlyId]!, today),
        DateTime(2026, 12, 21),
      );
    });
  });

  group('rolloverTodosProvider', () {
    test('moves selected candidates to today and pins them on top', () async {
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);

      final overdueId = await insertTodo(
        summary: 'Overdue timed',
        dueDate: DateTime(2026, 12, 19, 8, 15),
        dueHasTime: true,
        sortOrder: 3,
      );
      final dateOnlyId = await insertTodo(
        summary: 'Overdue date only',
        dueDate: DateTime(2026, 12, 20),
        dueHasTime: false,
        sortOrder: 4,
      );
      final doneId = await insertTodo(
        summary: 'Done',
        dueDate: DateTime(2026, 12, 20),
        status: 'COMPLETED',
      );
      final existingTodayId = await insertTodo(
        summary: 'Today task',
        dueDate: today,
        dueHasTime: false,
        sortOrder: 1,
      );

      final rows = {for (final row in await db.select(db.todos).get()) row.id: row};
      final request = [
        rows[overdueId]!,
        rows[dateOnlyId]!,
        rows[doneId]!,
      ];

      final moved = await container.read(rolloverTodosProvider)(
        todos: request,
        today: today,
      );
      expect(moved, 2);

      final after = {
        for (final row in await db.select(db.todos).get()) row.id: row,
      };
      expect(after[overdueId]!.dueDate, DateTime(2026, 12, 21, 8, 15));
      expect(after[overdueId]!.dueHasTime, isTrue);
      expect(after[dateOnlyId]!.dueDate, DateTime(2026, 12, 21));
      expect(after[dateOnlyId]!.dueHasTime, isFalse);
      expect(after[overdueId]!.sortOrder, lessThan(1));
      expect(after[dateOnlyId]!.sortOrder, lessThan(1));
      expect(after[overdueId]!.sortOrder, isNot(after[dateOnlyId]!.sortOrder));
      // Non-candidates are left untouched.
      expect(after[doneId]!.dueDate, DateTime(2026, 12, 20));
      expect(after[doneId]!.sortOrder, 0);
      expect(after[existingTodayId]!.dueDate, today);
      expect(after[existingTodayId]!.sortOrder, 1);
    });

    test('prompt handled date round-trips through preferences', () async {
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);

      expect(container.read(todoRolloverPromptProvider), isNull);
      await pumpEventQueue();
      expect(container.read(todoRolloverPromptProvider), '');

      await container
          .read(todoRolloverPromptProvider.notifier)
          .markHandled(today);
      expect(container.read(todoRolloverPromptProvider), '2026-12-21');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('todo_rollover_prompt_date'), '2026-12-21');
      expect(rolloverPromptDateKey(today), '2026-12-21');
    });
  });
}
