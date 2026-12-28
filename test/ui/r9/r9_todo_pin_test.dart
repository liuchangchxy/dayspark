import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/todo_pin.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

Finder rowMenuFor(String summary) => find.descendant(
  of: find.ancestor(
    of: find.text(summary),
    matching: find.byType(R9TodoRow),
  ),
  matching: find.byIcon(Icons.more_horiz),
);

Future<Todo> readTodo(AppDatabase db, int id) =>
    (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();

double rowY(WidgetTester tester, String summary) =>
    tester.getTopLeft(find.text(summary)).dy;

void main() {
  r9TestWidgets('row menu pins to top, moves to bottom, and unpins', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final alpha = await seedTodo(db, summary: 'Alpha');
    final beta = await seedTodo(db, summary: 'Beta');
    await tester.pumpAndSettle();
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();

    expect(rowY(tester, 'Alpha'), lessThan(rowY(tester, 'Beta')));

    // Pin Beta to the top.
    await tester.tap(rowMenuFor('Beta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pin to top').last);
    await tester.pumpAndSettle();
    expect(rowY(tester, 'Beta'), lessThan(rowY(tester, 'Alpha')));
    expect(r9TodoPinnedTop(await readTodo(db, beta)), isTrue);
    expect(r9TodoPinnedTop(await readTodo(db, alpha)), isFalse);
    // The row shows its pin state.
    expect(find.byIcon(Icons.push_pin), findsOneWidget);

    // A top-pinned row offers bottom and unpin, not top again.
    await tester.tap(rowMenuFor('Beta'));
    await tester.pumpAndSettle();
    expect(find.text('Pin to top'), findsNothing);
    await tester.tap(find.text('Pin to bottom').last);
    await tester.pumpAndSettle();
    expect(rowY(tester, 'Beta'), greaterThan(rowY(tester, 'Alpha')));
    expect(r9TodoPinnedBottom(await readTodo(db, beta)), isTrue);

    // Unpin returns it to the ordinary order.
    await tester.tap(rowMenuFor('Beta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unpin').last);
    await tester.pumpAndSettle();
    expect(r9TodoPinned(await readTodo(db, beta)), isFalse);
    expect(find.byIcon(Icons.push_pin), findsNothing);
  });

  r9TestWidgets('batch selection can pin and unpin several rows', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final alpha = await seedTodo(db, summary: 'Alpha');
    final beta = await seedTodo(db, summary: 'Beta');
    await tester.pumpAndSettle();
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-batch:pin-top')));
    await tester.pumpAndSettle();

    expect(r9TodoPinnedTop(await readTodo(db, alpha)), isTrue);
    expect(r9TodoPinnedTop(await readTodo(db, beta)), isTrue);
    expect(find.text('Pinned 2 to top'), findsOneWidget);
    expect(find.text('2 selected'), findsNothing);

    await tester.longPress(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('todo-batch:unpin')));
    await tester.pumpAndSettle();
    expect(r9TodoPinned(await readTodo(db, alpha)), isFalse);
    expect(r9TodoPinned(await readTodo(db, beta)), isFalse);
  });

  r9TestWidgets('settings offers created and custom order and persists them', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'open': 'settings', 'section': 'todo'},
    );
    final oldId = await seedTodo(db, summary: 'Old task');
    final newId = await seedTodo(db, summary: 'New task');
    await (db.update(db.todos)..where((t) => t.id.equals(oldId))).write(
      TodosCompanion(createdAt: Value(DateTime(2026, 1, 1))),
    );
    await (db.update(db.todos)..where((t) => t.id.equals(newId))).write(
      TodosCompanion(createdAt: Value(DateTime(2026, 12, 1))),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Newest'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Newest'));
    await tester.pumpAndSettle();
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('todo_sort_mode'), 'createdNewest');

    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('todo_sort_mode'), 'custom');
    expect(find.textContaining('drag the handle'), findsOneWidget);
  });

  r9TestWidgets('custom order persists dragged rows through the provider', (
    tester,
  ) async {
    // Flat mode disables cross-level custom dragging; custom order keeps its
    // desktop drag handle in the top-level-only ("仅顶层") scope.
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: {
        'todo_sort_mode': 'custom',
        'r9_workspace_include_subtasks': false,
      },
    );
    final a = await seedTodo(db, summary: 'First');
    final b = await seedTodo(db, summary: 'Second');
    final c = await seedTodo(db, summary: 'Third');
    await tester.pumpAndSettle();
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.drag_indicator), findsNWidgets(3));

    // Drag the last row's handle above the first row.
    final handle = find.byIcon(Icons.drag_indicator).last;
    final from = tester.getCenter(handle);
    final to = tester.getTopLeft(find.text('First')) - const Offset(0, 60);
    final gesture = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 1; i <= 10; i++) {
      await gesture.moveTo(Offset.lerp(from, to, i / 10)!);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect((await readTodo(db, c)).sortOrder, 0);
    expect((await readTodo(db, a)).sortOrder, 1);
    expect((await readTodo(db, b)).sortOrder, 2);
    expect(rowY(tester, 'Third'), lessThan(rowY(tester, 'First')));
    expect(rowY(tester, 'First'), lessThan(rowY(tester, 'Second')));
  });

  r9TestWidgets('newest-created order puts the newer to-do first', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: {'todo_sort_mode': 'createdNewest'},
    );
    final oldId = await seedTodo(db, summary: 'Old task');
    final newId = await seedTodo(db, summary: 'New task');
    await (db.update(db.todos)..where((t) => t.id.equals(oldId))).write(
      TodosCompanion(createdAt: Value(DateTime(2026, 1, 1))),
    );
    await (db.update(db.todos)..where((t) => t.id.equals(newId))).write(
      TodosCompanion(createdAt: Value(DateTime(2026, 12, 1))),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();
    expect(rowY(tester, 'New task'), lessThan(rowY(tester, 'Old task')));
  });
}
