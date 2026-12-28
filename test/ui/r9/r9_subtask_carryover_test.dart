import 'package:dayspark/data/local/database/app_database.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// P2-2 / benchmark C-08: carry unfinished subtasks over to a new parent.
void main() {
  Future<int> seedChild(
    AppDatabase db, {
    required int parentId,
    required String summary,
    String status = 'NEEDS-ACTION',
    int sortOrder = 0,
  }) async {
    final calendarId = (await db.select(db.calendars).get()).first.id;
    return db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: summary,
            parentId: Value(parentId),
            status: Value(status),
            sortOrder: Value(sortOrder),
          ),
        );
  }

  Future<void> openParent(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.tap(find.text('写论文').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  r9TestWidgets('unfinished subtasks carry over to tomorrow and the new parent opens', (
    tester,
  ) async {
    final db = await pumpR9App(tester, desktop: true);
    final parentId = await seedTodo(db, summary: '写论文', dueDate: DateTime.now());
    final doneId = await seedChild(
      db,
      parentId: parentId,
      summary: '查资料',
      status: 'COMPLETED',
      sortOrder: 0,
    );
    final openId = await seedChild(
      db,
      parentId: parentId,
      summary: '写提纲',
      sortOrder: 1,
    );
    await openParent(tester);

    final action = find.text('结转未完成');
    expect(action, findsOneWidget);
    await tester.ensureVisible(action);
    await tester.tap(action);
    await tester.pumpAndSettle();

    expect(find.text('结转未完成子任务'), findsOneWidget);
    expect(find.text('明天'), findsOneWidget);
    await tester.tap(find.text('结转未完成').last);
    await tester.pumpAndSettle();

    final todos = await db.select(db.todos).get();
    final newParent = todos.where(
      (t) => t.parentId == null && t.id != parentId && t.deletedAt == null,
    );
    expect(newParent, hasLength(1));
    final carried = newParent.single;
    expect(carried.summary, '写论文');
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    expect(
      carried.dueDate,
      DateTime(tomorrow.year, tomorrow.month, tomorrow.day),
    );
    expect(carried.dueHasTime, isFalse);

    final moved = todos.firstWhere((t) => t.id == openId);
    expect(moved.parentId, carried.id);
    expect(moved.dueDate, DateTime(tomorrow.year, tomorrow.month, tomorrow.day));

    final kept = todos.firstWhere((t) => t.id == doneId);
    expect(kept.parentId, parentId);
    expect(kept.status, 'COMPLETED');

    // The original parent keeps its status; the snackbar offers to open the
    // new parent.
    final original = todos.firstWhere((t) => t.id == parentId);
    expect(original.status, 'NEEDS-ACTION');
    expect(find.textContaining('已结转 1 个未完成子任务'), findsOneWidget);
    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    expect(find.text('写提纲'), findsOneWidget);
    expect(find.text('查资料'), findsNothing);
  });

  r9TestWidgets('the carry-over action is hidden when nothing is unfinished', (
    tester,
  ) async {
    final db = await pumpR9App(tester, desktop: true);
    final parentId = await seedTodo(db, summary: '写论文', dueDate: DateTime.now());
    await seedChild(
      db,
      parentId: parentId,
      summary: '查资料',
      status: 'COMPLETED',
    );
    await openParent(tester);
    expect(find.text('结转未完成'), findsNothing);
  });
}
