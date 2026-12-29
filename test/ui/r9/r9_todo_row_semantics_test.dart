import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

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

/// Native UI automation (Windows UIA AutomationId) reads the semantics
/// identifier of each row to observe the exact rendered todo IDs without
/// tapping titles or guessing from scroll position.
void main() {
  List<String> renderedIdentifiers(WidgetTester tester) => find
      .bySemanticsIdentifier(RegExp(r'^r9-todo-row-\d+$'))
      .evaluate()
      .map((element) {
        final node =
            (element as RenderObjectElement).renderObject.debugSemantics;
        return node!.identifier;
      })
      .toList();

  Future<void> tapScope(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(
        of: find.byType(R9Segmented<bool>),
        matching: find.text(label),
      ),
    );
    await tester.pumpAndSettle();
  }

  r9TestWidgets('flat todo rows expose stable r9-todo-row-<id> identifiers', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final calendarId = (await db.select(db.calendars).get()).first.id;
    final rootId = await seedTodo(db, summary: 'Root task');
    final childId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Child task',
            parentId: Value(rootId),
          ),
        );
    final grandchildId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Grandchild task',
            parentId: Value(childId),
          ),
        );
    await tester.pumpAndSettle();
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();

    final expected = {
      'r9-todo-row-$rootId',
      'r9-todo-row-$childId',
      'r9-todo-row-$grandchildId',
    };
    final identifiers = renderedIdentifiers(tester);
    expect(identifiers.toSet(), expected);
    expect(identifiers, hasLength(expected.length));
    for (final id in expected) {
      final node = tester.getSemantics(find.bySemanticsIdentifier(id));
      expect(node.identifier, id);
      expect(node.isMergedIntoParent, isFalse);
      expect(node.childrenCount, greaterThan(0));
    }

    // Top-level-only scope hides nested rows from the semantics tree too.
    await tapScope(tester, 'Top level only');
    expect(renderedIdentifiers(tester), ['r9-todo-row-$rootId']);

    await tapScope(tester, 'Include subtasks');
    expect(renderedIdentifiers(tester).toSet(), expected);
    handle.dispose();
  });

  r9TestWidgets(
    'detail subtask rows expose stable r9-todo-row-<id> identifiers',
    (tester) async {
      final handle = tester.ensureSemantics();
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );
      final calendarId = (await db.select(db.calendars).get()).first.id;
      final parentId = await seedTodo(db, summary: 'Parent task');
      final subtaskId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'Detail subtask',
              parentId: Value(parentId),
            ),
          );
      await tester.tap(find.text('To-dos').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Parent task').first);
      await tester.pumpAndSettle();
      await scrollDetailTo(tester, find.text('Detail subtask'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(renderedIdentifiers(tester), contains('r9-todo-row-$subtaskId'));
      handle.dispose();
    },
  );
}
