import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dayspark/data/local/database/app_database.dart';

void main() {
  late AppDatabase db;
  late int calId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Test'));
  });

  tearDown(() async {
    await db.close();
  });

  group('TodosDao', () {
    test('watchPending returns only non-completed todos', () async {
      await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Pending task',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
            ),
          );
      await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Done task',
              priority: const Value(5),
              status: const Value('COMPLETED'),
            ),
          );

      final todos = await db.todosDao.watchPending().first;
      expect(todos.length, 1);
      expect(todos.first.summary, 'Pending task');
    });

    test('markComplete sets status and completedAt', () async {
      final todoId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'To complete',
              priority: const Value(5),
              status: const Value('NEEDS-ACTION'),
            ),
          );
      await db.todosDao.markComplete(todoId);
      final todo = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(todoId))).getSingle();
      expect(todo.status, 'COMPLETED');
      expect(todo.completedAt, isNotNull);
    });

    test('watchByDueDate returns todos due on specific date', () async {
      final dueDate = DateTime(2026, 4, 20);
      await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Due today',
              priority: const Value(5),
              status: const Value('NEEDS-ACTION'),
              dueDate: Value(dueDate),
            ),
          );

      final todos = await db.todosDao
          .watchByDueDate(DateTime(2026, 4, 20))
          .first;
      expect(todos.length, 1);
      expect(todos.first.summary, 'Due today');
    });

    test(
      'watchAllIncludingSubtasks returns all non-deleted levels while legacy queries stay top-level',
      () async {
        final rootPendingId = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calId,
                summary: 'Root pending',
                sortOrder: const Value(1),
                priority: const Value(2),
                status: const Value('NEEDS-ACTION'),
              ),
            );
        final rootDoneId = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calId,
                summary: 'Root done',
                sortOrder: const Value(2),
                priority: const Value(1),
                status: const Value('COMPLETED'),
              ),
            );
        final phaseId = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calId,
                summary: 'Phase child',
                sortOrder: const Value(3),
                priority: const Value(1),
                status: const Value('NEEDS-ACTION'),
                parentId: Value(rootDoneId),
              ),
            );
        final leafCancelledId = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calId,
                summary: 'Leaf cancelled',
                sortOrder: const Value(4),
                priority: const Value(1),
                status: const Value('CANCELLED'),
                parentId: Value(phaseId),
              ),
            );
        final deletedChildId = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calId,
                summary: 'Deleted child',
                sortOrder: const Value(5),
                status: const Value('NEEDS-ACTION'),
                parentId: Value(rootPendingId),
                deletedAt: Value(DateTime(2026, 12, 29)),
              ),
            );
        final orphanId = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calId,
                summary: 'Orphan child',
                sortOrder: const Value(6),
                status: const Value('NEEDS-ACTION'),
                parentId: Value(deletedChildId),
              ),
            );

        final allIncluding = await db.todosDao
            .watchAllIncludingSubtasks()
            .first;
        expect(
          allIncluding.map((t) => t.id),
          [rootPendingId, rootDoneId, phaseId, leafCancelledId, orphanId],
        );

        // Existing top-level queries keep parentId.isNull() unchanged.
        final pending = await db.todosDao.watchPending().first;
        expect(pending.map((t) => t.id), [rootPendingId]);

        final completed = await db.todosDao.watchCompleted().first;
        expect(completed.map((t) => t.id), [rootDoneId]);

        final topLevelAll = await db.todosDao.watchAllNotDeleted().first;
        expect(
          topLevelAll.map((t) => t.id),
          unorderedEquals([rootPendingId, rootDoneId]),
        );
      },
    );
  });
}
