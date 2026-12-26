import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R13-6: checking a subtask and quick-adding a to-do both offer Undo.
void main() {
  Future<void> scrollDetailTo(WidgetTester tester, Finder target) async {
    for (var i = 0; i < 8 && target.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -220));
      await tester.pumpAndSettle();
    }
    if (target.evaluate().isNotEmpty) {
      await tester.ensureVisible(target.first);
      await tester.pumpAndSettle();
    }
  }

  r9TestWidgets('checking a subtask shows Undo and restores it on tap', (
    tester,
  ) async {
    final db = await pumpR9App(tester, desktop: true);
    final parentId = await seedTodo(
      db,
      summary: '写论文',
      dueDate: DateTime.now(),
    );
    final subtaskId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: (await db.select(db.calendars).get()).first.id,
            summary: '查资料',
            parentId: Value(parentId),
          ),
        );
    await tester.pumpAndSettle();

    await tester.tap(find.text('写论文').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    final check = find.byWidgetPredicate(
      (widget) => widget is R9Check && widget.semanticLabel == '完成子任务 查资料',
    );
    await scrollDetailTo(tester, check);
    await tester.tap(check);
    await tester.pumpAndSettle();

    final done = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(subtaskId))).getSingle();
    expect(done.status, 'COMPLETED');
    expect(find.text('撤销'), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    final restored = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(subtaskId))).getSingle();
    expect(restored.status, isNot('COMPLETED'));
  });

  r9TestWidgets('quick-adding a to-do shows Undo and deletes it on tap', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));

    await tester.tap(find.text('Jot something down…'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'Buy milk');
    await tester.tap(find.text('Create to-do').last);
    await tester.pumpAndSettle();

    final rows = await db.select(db.todos).get();
    expect(rows.map((row) => row.summary), contains('Buy milk'));
    expect(find.text('Added: Buy milk'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(find.text('View'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    final afterUndo = await db.select(db.todos).get();
    expect(afterUndo.single.deletedAt, isNotNull);
  });
}
