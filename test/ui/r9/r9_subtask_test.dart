import '../../support/r9_harness.dart';
import 'package:dayspark/core/theme/app_theme.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/todo_hierarchy.dart';
import 'package:dayspark/l10n/r9_locale.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
/// Subtasks are real to-dos with a parent. The prototype does not draw them,
/// but the product's hierarchy has to keep working in the rebuilt detail pane.
void main() {
  Future<int> openParent(WidgetTester tester, AppDatabase db) async {
    final id = await seedTodo(db, summary: '写论文', dueDate: DateTime.now());
    await tester.pumpAndSettle();
    await tester.tap(find.text('写论文').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    return id;
  }

  /// The subtask block sits directly under the title/status chips. On a phone
  /// the rest of the detail page (time, organise, plan, notes) can sit below
  /// the fold, but the first subtask row must already be on screen.
  Future<void> scrollDetailTo(WidgetTester tester, Finder target) async {
    for (var i = 0; i < 8 && target.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -220));
      await tester.pumpAndSettle();
    }
    // The detail keeps a fixed footer; a row that exists but sits beneath it
    // cannot receive the tap. Scroll it fully into view.
    if (target.evaluate().isNotEmpty) {
      await tester.ensureVisible(target.first);
      await tester.pumpAndSettle();
    }
  }

  r9TestWidgets('phone detail shows subtasks without scrolling past notes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = await pumpR9App(tester);
    final parentId = await seedTodo(db, summary: '写论文', dueDate: DateTime.now());
    await db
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

    // Phone viewport: the subtask section is above the fold, so the user sees
    // it without swiping through 时间/整理/计划/内容 first.
    expect(find.text('子任务'), findsWidgets);
    expect(find.text('查资料').hitTestable(), findsOneWidget);
    final row = tester.getRect(find.text('查资料'));
    expect(row.top, greaterThan(0));
    expect(row.bottom, lessThan(844));
  });

  r9TestWidgets('a subtask can be added and lands under its parent', (
    tester,
  ) async {
    final db = await pumpR9App(tester, desktop: true);
    final parentId = await openParent(tester, db);
    expect(find.text('子任务'), findsWidgets);

    await scrollDetailTo(tester, find.text('添加子任务'));
    await tester.tap(find.text('添加子任务').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '查资料');
    // The dialog enables its confirm button on the next frame, after the
    // controller listener has run.
    await tester.pump();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('添加')),
    );
    await tester.pumpAndSettle();

    final subtasks = await (db.select(
      db.todos,
    )..where((t) => t.parentId.equals(parentId))).get();
    expect(subtasks.single.summary, '查资料');
    // detail.js `.section-h .ct`: the head carries the bare `done/total`,
    // directly above the first subtask row so it is on screen without scrolling.
    await scrollDetailTo(tester, find.text('0/1'));
    expect(find.text('0/1'), findsOneWidget);
    await scrollDetailTo(tester, find.text('查资料'));
    expect(find.text('查资料'), findsOneWidget);
  });

  r9TestWidgets('a subtask completes and deletes with undo', (tester) async {
    final db = await pumpR9App(tester, desktop: true);
    final parentId = await openParent(tester, db);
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

    await tester.tap(find.byTooltip('删除子任务'));
    await tester.pumpAndSettle();
    final deleted = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(subtaskId))).getSingle();
    expect(deleted.deletedAt, isNotNull);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    final restored = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(subtaskId))).getSingle();
    expect(restored.deletedAt, isNull);
  });

  r9TestWidgets('adding a subtask in a project space keeps parent space', (
    tester,
  ) async {
    final db = await pumpR9App(tester, desktop: true);
    final parentId = await seedTodo(
      db,
      summary: '项目任务',
      dueDate: DateTime.now(),
    );
    await (db.update(db.todos)..where((t) => t.id.equals(parentId))).write(
      const TodosCompanion(spaceId: Value('dayspark')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('项目任务').first);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    await scrollDetailTo(tester, find.text('添加子任务'));
    await tester.tap(find.text('添加子任务').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '执行项');
    await tester.pump();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('添加')),
    );
    await tester.pumpAndSettle();

    final subtasks = await (db.select(
      db.todos,
    )..where((t) => t.parentId.equals(parentId))).get();
    expect(subtasks.single.summary, '执行项');
    expect(subtasks.single.spaceId, 'dayspark');
  });

  r9TestWidgets('detail direct subtask row shows aggregated descendant badge', (
    tester,
  ) async {
    final db = await pumpR9App(tester, desktop: true);
    final parentId = await openParent(tester, db);
    final calendarId = (await db.select(db.calendars).get()).first.id;
    final childId = await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calendarId,
        summary: '查资料',
        parentId: Value(parentId),
      ),
    );
    await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: calendarId,
        summary: '读论文',
        parentId: Value(childId),
      ),
    );
    await tester.pumpAndSettle();

    await scrollDetailTo(tester, find.text('1 项未完成'));
    expect(find.text('1 项未完成'), findsOneWidget);

    // Completing the only grandchild switches the direct subtask's badge to
    // "all done" while keeping the original done/total head intact.
    final grandchild = await (db.select(
      db.todos,
    )..where((t) => t.summary.equals('读论文'))).getSingle();
    await (db.update(db.todos)..where((t) => t.id.equals(grandchild.id))).write(
      const TodosCompanion(status: Value('COMPLETED')),
    );
    await tester.pumpAndSettle();
    expect(find.text('已全部结束'), findsOneWidget);
    expect(find.text('1 项未完成'), findsNothing);
  });

  group('R9TodoRow hierarchy path and descendant badge', () {
    Widget buildRow({
      required Todo todo,
      required List<Todo> ancestorPath,
      required TodoDescendantStats stats,
      VoidCallback? onOpenParent,
      VoidCallback? onOpenSubtasks,
      bool compact = false,
      double width = 900,
    }) {
      return ProviderScope(
        child: MaterialApp(
          locale: const Locale('zh'),
          theme: AppTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(size: Size(width, 800)),
            child: Scaffold(
              body: SizedBox(
                width: width,
                child: R9TodoRow(
                  todo: todo,
                  today: DateTime(2026, 12, 29),
                  calendars: const {},
                  compact: compact,
                  ancestorPath: ancestorPath,
                  descendantStats: stats,
                  onOpenParent: onOpenParent,
                  onOpenSubtasks: onOpenSubtasks,
                ),
              ),
            ),
          ),
        ),
      );
    }

    Todo makeTodo(int id, String summary) => Todo(
      id: id,
      calendarId: 1,
      summary: summary,
      status: 'NEEDS-ACTION',
      priority: 0,
      sortOrder: 0,
      recurrenceRevision: 0,
      percentComplete: 0,
      createdAt: DateTime(2026, 12, 29),
      updatedAt: DateTime(2026, 12, 29),
      serverRev: 0,
    );

    r9TestWidgets('shows full path, descendant badge and fires callbacks', (
      tester,
    ) async {
      final root = makeTodo(1, '阶段一');
      final parent = makeTodo(2, '写论文');
      final leaf = makeTodo(3, '查资料');
      var parentOpens = 0;
      var subtaskOpens = 0;
      await tester.pumpWidget(
        buildRow(
          todo: leaf,
          ancestorPath: [root, parent],
          stats: const TodoDescendantStats(total: 10, incomplete: 3),
          onOpenParent: () => parentOpens++,
          onOpenSubtasks: () => subtaskOpens++,
        ),
      );

      expect(find.text('阶段一 › 写论文'), findsOneWidget);
      expect(find.text('3 项未完成'), findsOneWidget);
      expect(find.byTooltip('含所有层级的子任务'), findsOneWidget);

      await tester.tap(find.text('阶段一 › 写论文'));
      await tester.pump();
      expect(parentOpens, 1);

      await tester.tap(find.text('3 项未完成'));
      await tester.pump();
      expect(subtaskOpens, 1);
    });

    r9TestWidgets('compact path keeps only direct parent and ellipsises middle', (
      tester,
    ) async {
      final root = makeTodo(1, '阶段一');
      final parent = makeTodo(2, '写论文');
      final leaf = makeTodo(3, '查资料');
      await tester.pumpWidget(
        buildRow(
          todo: leaf,
          ancestorPath: [root, parent],
          stats: const TodoDescendantStats(total: 3, incomplete: 0),
          compact: true,
          width: 320,
        ),
      );
      expect(find.text('… › 写论文'), findsOneWidget);
      expect(find.text('已全部结束'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    r9TestWidgets('childless todo renders neither path nor badge', (tester) async {
      final leaf = makeTodo(3, '查资料');
      await tester.pumpWidget(
        buildRow(
          todo: leaf,
          ancestorPath: const [],
          stats: const TodoDescendantStats.empty(),
        ),
      );
      expect(find.text('查资料'), findsOneWidget);
      expect(find.byType(R9DescendantBadge), findsNothing);
      expect(find.byTooltip('含所有层级的子任务'), findsNothing);
    });

    r9TestWidgets('English copy uses the same l10n table', (tester) async {
      addTearDown(() => R9Locale.code = 'zh');
      R9Locale.code = 'en';
      final parent = makeTodo(2, 'Write paper');
      final leaf = makeTodo(3, 'Collect sources');
      await tester.pumpWidget(
        buildRow(
          todo: leaf,
          ancestorPath: [parent],
          stats: const TodoDescendantStats(total: 4, incomplete: 2),
        ),
      );
      expect(find.text('Write paper'), findsOneWidget);
      expect(find.text('2 open'), findsOneWidget);
    });
  });

  /// Flat view shows every depth on its own due/priority group, keeps
  /// unfinished children of completed ancestors visible, and passes the shared
  /// hierarchy metadata to each row.
  r9TestWidgets('flat All shows nested subtasks under completed ancestors', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final cal = (await db.select(db.calendars).get()).first.id;
    final root = await seedTodo(
      db,
      summary: 'Phase root',
      dueDate: today,
      status: 'COMPLETED',
    );
    final stageId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: cal,
            summary: 'Stage',
            dueDate: Value(today),
            status: const Value('COMPLETED'),
            parentId: Value(root),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: cal,
            summary: 'Action leaf',
            dueDate: Value(today.add(const Duration(days: 1))),
            parentId: Value(stageId),
          ),
        );
    await tester.pumpAndSettle();
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Done').last);
    await tester.pumpAndSettle();

    // Every depth is listed; the unfinished leaf outlives its completed chain.
    expect(find.text('Phase root'), findsOneWidget);
    expect(find.text('Stage'), findsOneWidget);
    expect(find.text('Action leaf'), findsOneWidget);
  });

  /// Per-task workspace filters apply to each flat row's own fields, including
  /// nested subtasks.
  r9TestWidgets('flat All filters subtasks by their own fields', (tester) async {
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final cal = (await db.select(db.calendars).get()).first.id;
    final containerId = await seedTodo(db, summary: 'Container');
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: cal,
            summary: 'Autonomous child',
            parentId: Value(containerId),
            aiAutonomy: Value(aiAutonomyAutonomous),
          ),
        );
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: cal,
            summary: 'Human child',
            parentId: Value(containerId),
            aiAutonomy: Value(aiAutonomyHumanRequired),
          ),
        );
    await tester.pumpAndSettle();

    // Open the filter sheet in All and pick the autonomous option.
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filter').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI can do it').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply').last);
    await tester.pumpAndSettle();

    expect(find.text('Autonomous child'), findsOneWidget);
    expect(find.text('Human child'), findsNothing);
    expect(find.text('Container'), findsNothing);
  });
}
