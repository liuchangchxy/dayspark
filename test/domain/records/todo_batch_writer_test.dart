import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/todo_batch_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  late AppDatabase db;
  late int calendarId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            name: 'Personal',
            color: const Value('#5F7183'),
          ),
        );
  });

  tearDown(() => db.close());

  Future<Todo> readTodo(int id) =>
      (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();

  Future<TaskAllocation> readAllocation(int id) =>
      (db.select(db.taskAllocations)..where((a) => a.id.equals(id)))
          .getSingle();

  Future<int> seed({
    String summary = 'Task',
    int? calendar,
    DateTime? dueDate,
    bool? dueHasTime,
    DateTime? startDate,
    String status = 'NEEDS-ACTION',
    int? parentId,
  }) {
    return db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendar ?? calendarId,
            summary: summary,
            status: Value(status),
            dueDate: Value(dueDate),
            dueHasTime: Value(dueHasTime),
            startDate: Value(startDate),
            parentId: Value(parentId),
          ),
        );
  }

  Future<int> seedSeries({DateTime? due}) {
    final start = due ?? DateTime(2026, 12, 1, 9);
    final spec = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.due,
        value: LocalDateTime(start.year, start.month, start.day, 9, 0, 0),
      ),
      timeZone: 'Asia/Shanghai',
      rrule: 'FREQ=DAILY;COUNT=7',
    );
    return RecordScope.run(
      db,
      (tx) => TodoWriter.create(
        db,
        tx,
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: 'Series',
          rrule: Value(spec.rule.canonical),
          dueDate: Value(start),
          dueHasTime: const Value(true),
        ),
        recurrenceSpec: spec,
      ),
    );
  }

  Future<TodoBatchResult> runComplete(List<int> ids) => RecordScope.run(
    db,
    (tx) => TodoBatchWriter.complete(db, tx, ids),
  );

  Future<TodoBatchResult> runDelete(List<int> ids) =>
      RecordScope.run(db, (tx) => TodoBatchWriter.delete(db, tx, ids));

  Future<TodoBatchResult> runSetDue(
    List<int> ids, {
    required DateTime? dueDate,
    bool? dueHasTime,
  }) => RecordScope.run(
    db,
    (tx) => TodoBatchWriter.setDue(
      db,
      tx,
      ids,
      dueDate: dueDate,
      dueHasTime: dueHasTime,
    ),
  );

  Future<TodoBatchResult> runSetCalendar(
    List<int> ids, {
    required int calendarId,
  }) => RecordScope.run(
    db,
    (tx) => TodoBatchWriter.setCalendar(db, tx, ids, calendarId: calendarId),
  );

  Future<TodoBatchUndoResult> runUndo(TodoBatchUndo undo) =>
      RecordScope.run(db, (tx) => TodoBatchWriter.undo(db, tx, undo));

  group('TodoBatchWriter.complete', () {
    test('completes ordinary rows and skips series and finished rows', () async {
      final a = await seed(summary: 'A');
      final b = await seed(summary: 'B');
      final series = await seedSeries();
      final done = await seed(summary: 'Done', status: 'COMPLETED');
      final cancelled = await seed(summary: 'Cancelled', status: 'CANCELLED');
      final trashed = await seed(summary: 'Trashed');
      await (db.update(db.todos)..where((t) => t.id.equals(trashed))).write(
        TodosCompanion(deletedAt: Value(DateTime(2026, 1, 1))),
      );

      final result = await runComplete([
        a,
        b,
        a,
        series,
        done,
        cancelled,
        trashed,
        999,
      ]);

      expect(result.action, TodoBatchAction.complete);
      expect(result.changedIds, [a, b]);
      expect(result.changedCount, 2);
      expect(result.skippedIds, [series, done, cancelled, trashed, 999]);
      expect(result.skippedFor(TodoBatchSkipReason.recurringSeries), 1);
      expect(result.skippedFor(TodoBatchSkipReason.alreadyCompleted), 2);
      expect(result.skippedFor(TodoBatchSkipReason.alreadyDeleted), 1);
      expect(result.skippedFor(TodoBatchSkipReason.notFound), 1);
      expect(result.undo, isNotNull);
      expect(result.undo!.length, 2);

      expect((await readTodo(a)).status, 'COMPLETED');
      expect((await readTodo(b)).status, 'COMPLETED');
      expect((await readTodo(series)).status, 'NEEDS-ACTION');
      expect((await readTodo(done)).status, 'COMPLETED');
    });

    test('each changed record is enqueued to the outbox', () async {
      final a = await seed(summary: 'A');
      final b = await seed(summary: 'B');
      await runComplete([a, b]);

      final rows = await db.select(db.syncOutbox).get();
      final syncIds = {
        (await readTodo(a)).syncId,
        (await readTodo(b)).syncId,
      };
      expect(syncIds.every((id) => id != null), isTrue);
      expect(
        rows.where(
          (row) =>
              row.op == OpType.upsert.name &&
              row.type == RecordType.todo.wireName &&
              syncIds.contains(row.recordId),
        ),
        hasLength(2),
      );
    });

    test('one undo reverses the batch and restores released plans', () async {
      final a = await seed(summary: 'A', dueDate: DateTime(2030, 1, 1));
      final b = await seed(summary: 'B', dueDate: DateTime(2030, 1, 1));
      final futureStart = DateTime.now().add(const Duration(days: 2));
      final allocationId = await db
          .into(db.taskAllocations)
          .insert(
            TaskAllocationsCompanion.insert(
              todoId: Value(a),
              startAt: futureStart,
              endAt: futureStart.add(const Duration(hours: 1)),
            ),
          );

      final result = await runComplete([a, b]);
      expect(
        (await readAllocation(allocationId)).state,
        'invalidatedByCompletion',
      );

      final undone = await runUndo(result.undo!);

      expect(undone.restoredIds, [a, b]);
      expect(undone.skippedIds, isEmpty);
      expect((await readTodo(a)).status, 'NEEDS-ACTION');
      expect((await readTodo(a)).completedAt, isNull);
      expect((await readTodo(b)).status, 'NEEDS-ACTION');
      expect((await readAllocation(allocationId)).state, 'active');
    });

    test('undo does not overwrite rows modified after the batch', () async {
      final a = await seed(summary: 'A');
      final b = await seed(summary: 'B');
      final result = await runComplete([a, b]);

      await RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          a,
          TodosCompanion(
            summary: const Value('A edited'),
            updatedAt: Value(DateTime.now()),
          ),
        ),
      );

      final undone = await runUndo(result.undo!);
      expect(undone.restoredIds, [b]);
      expect(undone.skippedIds, [a]);
      expect((await readTodo(a)).status, 'COMPLETED');
      expect((await readTodo(a)).summary, 'A edited');
      expect((await readTodo(b)).status, 'NEEDS-ACTION');
    });
  });

  group('TodoBatchWriter.delete', () {
    test('trashes descendants too and one undo restores them all', () async {
      final parent = await seed(summary: 'Parent');
      final child = await seed(summary: 'Child', parentId: parent);
      final grand = await seed(summary: 'Grand', parentId: child);
      final other = await seed(summary: 'Other');

      final result = await runDelete([parent, other]);

      expect(result.changedIds, [parent, other]);
      expect(result.skippedIds, isEmpty);
      for (final id in [parent, child, grand, other]) {
        expect((await readTodo(id)).deletedAt, isNotNull);
      }

      final undone = await runUndo(result.undo!);
      expect(undone.restoredIds.toSet(), {parent, child, grand, other});
      expect(undone.skippedIds, isEmpty);
      for (final id in [parent, child, grand, other]) {
        expect((await readTodo(id)).deletedAt, isNull);
      }
    });

    test('selecting a parent and child together still undoes fully', () async {
      final parent = await seed(summary: 'Parent');
      final child = await seed(summary: 'Child', parentId: parent);

      final result = await runDelete([parent, child]);

      expect(result.changedIds, [parent]);
      expect(
        result.skipReasons[child],
        TodoBatchSkipReason.alreadyDeleted,
        reason: 'the parent cascade already trashed the child',
      );

      final undone = await runUndo(result.undo!);
      expect(undone.restoredIds.toSet(), {parent, child});
      expect((await readTodo(parent)).deletedAt, isNull);
      expect((await readTodo(child)).deletedAt, isNull);
    });

    test('undo delete left alone when the user restored a row later', () async {
      final a = await seed(summary: 'A');
      final result = await runDelete([a]);

      await RecordScope.run(db, (tx) => TodoWriter.restore(db, tx, a));

      final undone = await runUndo(result.undo!);
      expect(undone.skippedIds, [a]);
      expect(undone.restoredIds, isEmpty);
      expect((await readTodo(a)).deletedAt, isNull);
    });

    test('delete skips already-trashed and missing rows', () async {
      final a = await seed(summary: 'A');
      final trashed = await seed(summary: 'Trashed');
      await (db.update(db.todos)..where((t) => t.id.equals(trashed))).write(
        TodosCompanion(deletedAt: Value(DateTime(2026, 1, 1))),
      );

      final result = await runDelete([a, trashed, 999]);
      expect(result.changedIds, [a]);
      expect(result.skippedFor(TodoBatchSkipReason.alreadyDeleted), 1);
      expect(result.skippedFor(TodoBatchSkipReason.notFound), 1);
    });

    test('delete terminates safely when parent links form a cycle', () async {
      final a = await seed(summary: 'A');
      final b = await seed(summary: 'B', parentId: a);
      final c = await seed(summary: 'C', parentId: b);
      // Simulate corrupted cyclic parent pointers in the database.
      await (db.update(db.todos)..where((t) => t.id.equals(a))).write(
        TodosCompanion(parentId: Value(c)),
      );

      final result = await runDelete([a]);
      expect(result.changedIds, [a]);
      for (final id in [a, b, c]) {
        expect((await readTodo(id)).deletedAt, isNotNull);
      }
    });
  });

  group('TodoBatchWriter.setDue', () {
    test(
      'applies the deadline and skips series, start-after-due and unchanged',
      () async {
        final target = DateTime(2026, 12, 20);
        final plain = await seed(
          summary: 'Plain',
          dueDate: DateTime(2026, 12, 10),
          dueHasTime: true,
        );
        final same = await seed(
          summary: 'Same',
          dueDate: target,
          dueHasTime: false,
        );
        final series = await seedSeries();
        final lateStart = await seed(
          summary: 'Late',
          startDate: DateTime(2026, 12, 25),
        );

        final result = await runSetDue(
          [plain, same, series, lateStart],
          dueDate: target,
          dueHasTime: false,
        );

        expect(result.changedIds, [plain]);
        expect(result.skippedFor(TodoBatchSkipReason.unchanged), 1);
        expect(result.skippedFor(TodoBatchSkipReason.recurringSeries), 1);
        expect(result.skippedFor(TodoBatchSkipReason.startAfterDue), 1);
        final after = await readTodo(plain);
        expect(after.dueDate, target);
        expect(after.dueHasTime, isFalse);
        expect((await readTodo(same)).dueDate, target);
        expect((await readTodo(series)).dueDate, DateTime(2026, 12, 1, 9));

        final undone = await runUndo(result.undo!);
        expect(undone.restoredIds, [plain]);
        final back = await readTodo(plain);
        expect(back.dueDate, DateTime(2026, 12, 10));
        expect(back.dueHasTime, isTrue);
      },
    );

    test('clearing the deadline is undoable', () async {
      final a = await seed(
        summary: 'A',
        dueDate: DateTime(2026, 12, 10),
        dueHasTime: true,
      );

      final result = await runSetDue([a], dueDate: null);
      expect(result.changedIds, [a]);
      expect((await readTodo(a)).dueDate, isNull);
      expect((await readTodo(a)).dueHasTime, isNull);

      await runUndo(result.undo!);
      expect((await readTodo(a)).dueDate, DateTime(2026, 12, 10));
      expect((await readTodo(a)).dueHasTime, isTrue);
    });

    test('undo leaves a later deadline edit alone', () async {
      final a = await seed(summary: 'A', dueDate: DateTime(2026, 12, 10));
      final b = await seed(summary: 'B', dueDate: DateTime(2026, 12, 10));
      final result = await runSetDue(
        [a, b],
        dueDate: DateTime(2026, 12, 20),
        dueHasTime: false,
      );

      await RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          a,
          TodosCompanion(
            dueDate: Value(DateTime(2027, 1, 2)),
            dueHasTime: const Value(false),
            updatedAt: Value(DateTime.now()),
          ),
        ),
      );

      final undone = await runUndo(result.undo!);
      expect(undone.restoredIds, [b]);
      expect(undone.skippedIds, [a]);
      expect((await readTodo(a)).dueDate, DateTime(2027, 1, 2));
      expect((await readTodo(b)).dueDate, DateTime(2026, 12, 10));
    });
  });

  group('TodoBatchWriter.setCalendar', () {
    test('moves rows and skips unchanged, undo restores', () async {
      final second = await db
          .into(db.calendars)
          .insert(CalendarsCompanion.insert(name: 'Work'));
      final a = await seed(summary: 'A');
      final b = await seed(summary: 'B', calendar: second);

      final result = await runSetCalendar([a, b], calendarId: second);
      expect(result.changedIds, [a]);
      expect(result.skippedFor(TodoBatchSkipReason.unchanged), 1);
      expect((await readTodo(a)).calendarId, second);

      final undone = await runUndo(result.undo!);
      expect(undone.restoredIds, [a]);
      expect((await readTodo(a)).calendarId, calendarId);
    });

    test('unknown calendar is rejected and nothing changes', () async {
      final a = await seed(summary: 'A');
      await expectLater(
        runSetCalendar([a], calendarId: 999),
        throwsArgumentError,
      );
      expect((await readTodo(a)).calendarId, calendarId);
    });
  });
}
