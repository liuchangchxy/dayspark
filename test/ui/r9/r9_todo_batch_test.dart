import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

Finder inDialog(Finder matching) =>
    find.descendant(of: find.byType(Dialog), matching: matching);

Future<void> openTodo(WidgetTester tester) async {
  await tester.tap(find.text('To-dos').last);
  await tester.pumpAndSettle();
}

Future<Todo> readTodo(AppDatabase db, int id) =>
    (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();

void main() {
  r9TestWidgets(
    'long press enters selection; select all skips virtual instances',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final db = await pumpR9App(tester, locale: const Locale('en'));
      await seedTodo(db, summary: 'Alpha', dueDate: today);
      await seedTodo(db, summary: 'Beta', dueDate: today);
      // Anchored today: its All-list row is a virtual instance.
      await seedRecurringTodo(
        db,
        summary: 'Daily',
        start: DateTime(today.year, today.month, today.day, 9),
      );
      await tester.pumpAndSettle();
      await openTodo(tester);

      await tester.longPress(find.text('Alpha'));
      await tester.pumpAndSettle();

      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byTooltip('Exit selection'), findsOneWidget);
      // The virtual instance row shows a locked mark instead of a selection
      // check.
      expect(find.byIcon(Icons.block), findsOneWidget);

      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.textContaining('1 repeating instances'), findsOneWidget);

      // Tapping the instance row cannot select it.
      await tester.tap(find.text('Daily'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      await tester.tap(find.text('Clear selection'));
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsOneWidget);

      // Exit restores the ordinary completion check interaction.
      await tester.tap(find.byTooltip('Exit selection'));
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is R9Check && widget.semanticLabel == 'Complete Alpha',
        ),
        findsOneWidget,
      );

      // The header button enters selection too.
      await tester.tap(find.byTooltip('Select'));
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsOneWidget);
    },
  );

  r9TestWidgets(
    'batch complete shows one undo and the recurring skip hint',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final db = await pumpR9App(tester, locale: const Locale('en'));
      final alpha = await seedTodo(db, summary: 'Alpha', dueDate: today);
      final beta = await seedTodo(db, summary: 'Beta', dueDate: today);
      // Anchored in the future: rendered as a selectable series row, which
      // complete must skip without breaking the series.
      await seedRecurringTodo(
        db,
        summary: 'Future series',
        start: DateTime(
          today.year,
          today.month,
          today.day + 3,
          9,
        ),
      );
      await tester.pumpAndSettle();
      await openTodo(tester);

      await tester.longPress(find.text('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('3 selected'), findsOneWidget);

      await tester.tap(find.widgetWithText(R9Button, 'Complete'));
      await tester.pumpAndSettle();

      expect((await readTodo(db, alpha)).status, 'COMPLETED');
      expect((await readTodo(db, beta)).status, 'COMPLETED');
      // Exactly one snackbar carries the result, the skip hint and one Undo.
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('Completed 2'), findsOneWidget);
      expect(find.textContaining('Skipped 1 recurring'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      expect(find.text('3 selected'), findsNothing);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect((await readTodo(db, alpha)).status, 'NEEDS-ACTION');
      expect((await readTodo(db, beta)).status, 'NEEDS-ACTION');
    },
  );

  r9TestWidgets(
    'batch delete confirms, trashes descendants and undoes in one click',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      // This scenario verifies cascade deletion of a parent's subtasks when
      // only top-level rows are listed; use the top-level-only scope so the
      // select-all set stays parent + unrelated row.
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        preferences: const {'r9_workspace_include_subtasks': false},
      );
      final calendarId = (await db.select(db.calendars).get()).first.id;
      final parent = await seedTodo(
        db,
        summary: 'Parent task',
        dueDate: today,
      );
      final child = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'Child task',
              parentId: Value(parent),
            ),
          );
      await seedTodo(db, summary: 'Other task', dueDate: today);
      await tester.pumpAndSettle();
      await openTodo(tester);

      await tester.longPress(find.text('Parent task'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      await tester.tap(find.widgetWithText(R9Button, 'Delete'));
      await tester.pumpAndSettle();
      expect(
        inDialog(find.text('Move 2 items to trash?')),
        findsOneWidget,
      );
      await tester.tap(inDialog(find.text('Cancel')));
      await tester.pumpAndSettle();
      expect((await readTodo(db, parent)).deletedAt, isNull);

      await tester.tap(find.widgetWithText(R9Button, 'Delete'));
      await tester.pumpAndSettle();
      await tester.tap(inDialog(find.text('Move to trash')));
      await tester.pumpAndSettle();

      expect((await readTodo(db, parent)).deletedAt, isNotNull);
      expect((await readTodo(db, child)).deletedAt, isNotNull);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('Moved 2 to trash'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect((await readTodo(db, parent)).deletedAt, isNull);
      expect((await readTodo(db, child)).deletedAt, isNull);
    },
  );

  r9TestWidgets(
    'batch change due date applies to the selection and undoes',
    (tester) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final tomorrow = today.add(const Duration(days: 1));
      // Chinese labels keep the picker's footer inside its 380px dialog under
      // the square-glyph test font.
      final db = await pumpR9App(tester, locale: const Locale('zh'));
      final alpha = await seedTodo(db, summary: 'Alpha');
      final beta = await seedTodo(db, summary: 'Beta');
      await tester.pumpAndSettle();
      await tester.tap(find.text('待办').last);
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(R9Button, '改截止日期'));
      await tester.pumpAndSettle();
      await tester.tap(inDialog(find.text('明天')));
      await tester.pumpAndSettle();
      await tester.tap(inDialog(find.text('应用')));
      await tester.pumpAndSettle();

      expect((await readTodo(db, alpha)).dueDate, tomorrow);
      expect((await readTodo(db, beta)).dueDate, tomorrow);
      expect((await readTodo(db, alpha)).dueHasTime, isFalse);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('已改截止日期 2 项'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect((await readTodo(db, alpha)).dueDate, isNull);
      expect((await readTodo(db, beta)).dueDate, isNull);
    },
  );

  r9TestWidgets(
    'batch change calendar moves the selection and undoes',
    (tester) async {
      final db = await pumpR9App(tester, locale: const Locale('en'));
      final workId = await db
          .into(db.calendars)
          .insert(CalendarsCompanion.insert(name: 'Work'));
      final alpha = await seedTodo(db, summary: 'Alpha');
      await seedTodo(db, summary: 'Beta');
      await tester.pumpAndSettle();
      await openTodo(tester);

      await tester.longPress(find.text('Alpha'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(R9Button, 'Change calendar'));
      await tester.pumpAndSettle();
      await tester.tap(inDialog(find.text('Work')));
      await tester.pumpAndSettle();

      expect((await readTodo(db, alpha)).calendarId, workId);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('Changed calendar for 2'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect((await readTodo(db, alpha)).calendarId, isNot(workId));
    },
  );
}
