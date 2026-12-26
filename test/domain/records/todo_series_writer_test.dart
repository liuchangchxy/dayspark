import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/records/todo_series.dart';
import 'package:dayspark/domain/records/todo_series_writer.dart';
import 'package:dayspark/domain/records/writers/task_instance_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';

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

  tearDown(() async {
    await db.close();
  });

  RecurrenceSpec specOf(String rule, DateTime due) => RecurrenceSpec.parse(
    anchor: RecurrenceAnchor(
      source: RecurrenceAnchorSource.due,
      value: LocalDate(due.year, due.month, due.day),
    ),
    timeZone: 'Asia/Shanghai',
    rrule: rule,
  );

  Future<int> createSeries({
    DateTime? start,
    String rule = 'FREQ=DAILY;COUNT=10',
  }) {
    final due = start ?? DateTime(2026, 12, 1, 9);
    final spec = specOf(rule, due);
    return RecordScope.run(
      db,
      (tx) => TodoWriter.create(
        db,
        tx,
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: 'Morning pills',
          rrule: Value(spec.rule.canonical),
          dueDate: Value(due),
          dueHasTime: const Value(true),
        ),
        recurrenceSpec: spec,
      ),
    );
  }

  Future<Todo> readTodo(int id) =>
      (db.select(db.todos)..where((row) => row.id.equals(id))).getSingle();

  Future<RecurrenceOccurrence> occurrenceAt(int todoId, String date) async {
    final todo = await readTodo(todoId);
    final spec = TodoRecurrence.fromTodo(todo).spec!;
    final parsed = OccurrenceId.parse('v2:DATE:$date');
    return expandSeriesRange(
      spec,
      from: parsed.nominal,
      to: parsed.nominal,
      limit: 2,
    ).single;
  }

  test('R-20: completing a recurring Todo needs an explicit occurrence', () async {
    final todoId = await createSeries();
    final occurrence = await occurrenceAt(todoId, '2026-12-02');

    await expectLater(
      RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          todoId,
          const TodosCompanion(status: Value('COMPLETED')),
        ),
      ),
      throwsA(isA<StateError>()),
    );

    // With the occurrence it is the sparse state, never the series row.
    await RecordScope.run(
      db,
      (tx) => TaskInstanceWriter.setCompletion(
        db,
        tx,
        todoId: todoId,
        occurrenceId: occurrence.occurrenceId.value,
        completed: true,
      ),
    );
    final state =
        await (db.select(db.taskInstanceStates)..where(
              (row) => row.occurrenceId.equals(occurrence.occurrenceId.value),
            ))
            .getSingle();
    expect(state.status, 'completed');
    expect((await readTodo(todoId)).status, isNot('COMPLETED'));
  });

  test('R-21: a projection edit needs a spec and bumps the revision', () async {
    final todoId = await createSeries();
    final before = TodoRecurrence.fromTodo(await readTodo(todoId));

    await expectLater(
      RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          todoId,
          TodosCompanion(dueDate: Value(DateTime(2026, 12, 1, 10))),
        ),
      ),
      throwsA(isA<StateError>()),
    );

    final moved = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.due,
        value: LocalDate(2026, 12, 1),
      ),
      timeZone: 'Asia/Shanghai',
      rrule: 'FREQ=DAILY;COUNT=12',
    );
    await RecordScope.run(
      db,
      (tx) => TodoWriter.updateTodo(
        db,
        tx,
        todoId,
        TodosCompanion(dueDate: Value(DateTime(2026, 12, 1, 10))),
        recurrenceSpec: moved,
        replaceRecurrence: true,
      ),
    );
    final after = TodoRecurrence.fromTodo(await readTodo(todoId));
    expect(after.revision, before.revision + 1);
  });

  test('this occurrence: skips it and creates one standalone Todo', () async {
    final todoId = await createSeries();
    final occurrence = await occurrenceAt(todoId, '2026-12-03');
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: 'health'));

    await RecordScope.run(db, (tx) async {
      await db
          .into(db.todoTags)
          .insert(TodoTagsCompanion.insert(todoId: todoId, tagId: tagId));
      await SyncOutbox.enqueueTagAssociationUpsert(
        db,
        parentType: 'todo',
        parentId: todoId,
        tagId: tagId,
      );
    });
    final reminderId = await RecordScope.run(
      db,
      (tx) async {
        final id = await db
            .into(db.reminders)
            .insert(
              RemindersCompanion.insert(
                parentType: 'todo',
                parentId: todoId,
                triggerTime: DateTime(2026, 12, 1, 8, 30),
                offsetSeconds: const Value(-1800),
              ),
            );
        return id;
      },
    );
    expect(reminderId, isPositive);

    final newId = await RecordScope.run(
      db,
      (tx) => TodoSeriesWriter.splitThisOccurrence(
        db,
        tx,
        todoId: todoId,
        occurrenceId: occurrence.occurrenceId.value,
        edits: TodosCompanion(
          summary: const Value('Morning pills (double)'),
          dueDate: Value(DateTime(2026, 12, 3, 11)),
          dueHasTime: const Value(true),
        ),
      ),
    );

    final series = await readTodo(todoId);
    expect(series.rrule, 'FREQ=DAILY;COUNT=10');
    expect(series.summary, 'Morning pills');
    final skipped =
        await (db.select(db.taskInstanceStates)..where(
              (row) =>
                  row.occurrenceId.equals(occurrence.occurrenceId.value) &
                  row.todoId.equals(todoId),
            ))
            .getSingle();
    expect(skipped.status, 'skipped');

    final single = await readTodo(newId);
    expect(single.summary, 'Morning pills (double)');
    expect(single.rrule, isNull);
    expect(single.dueDate, DateTime(2026, 12, 3, 11));
    expect(single.syncId, isNotNull);
    expect(single.syncId, isNot(series.syncId));

    final tags = await (db.select(
      db.todoTags,
    )..where((row) => row.todoId.equals(newId))).get();
    expect(tags.map((row) => row.tagId), [tagId]);
    final reminders = await (db.select(db.reminders)..where(
          (row) => row.parentType.equals('todo') & row.parentId.equals(newId),
        ))
        .get();
    expect(reminders, hasLength(1));
    expect(reminders.single.offsetSeconds, -1800);

    // Both the skip and the new Todo are queued for sync.
    final ops = await db.select(db.syncOutbox).get();
    expect(
      ops.any(
        (op) =>
            op.type == RecordType.taskInstanceState.wireName &&
            op.payloadJson!.contains(occurrence.occurrenceId.value),
      ),
      isTrue,
    );
    expect(
      ops.any(
        (op) =>
            op.type == RecordType.todo.wireName &&
            op.recordId == single.syncId,
      ),
      isTrue,
    );
  });

  test('this occurrence refuses a completed instance', () async {
    final todoId = await createSeries();
    final occurrence = await occurrenceAt(todoId, '2026-12-02');
    await RecordScope.run(
      db,
      (tx) => TaskInstanceWriter.setCompletion(
        db,
        tx,
        todoId: todoId,
        occurrenceId: occurrence.occurrenceId.value,
        completed: true,
      ),
    );

    await expectLater(
      RecordScope.run(
        db,
        (tx) => TodoSeriesWriter.splitThisOccurrence(
          db,
          tx,
          todoId: todoId,
          occurrenceId: occurrence.occurrenceId.value,
          edits: const TodosCompanion(),
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect((await db.select(db.todos).get()).length, 1);
  });

  test('this and following: cuts the series and continues it as a new one',
      () async {
    final todoId = await createSeries();
    final target = await occurrenceAt(todoId, '2026-12-05');
    final spec = TodoRecurrence.fromTodo(await readTodo(todoId)).spec!;
    final remainder = remainderSpec(spec, target)!;

    final newId = await RecordScope.run(
      db,
      (tx) => TodoSeriesWriter.splitThisAndFollowing(
        db,
        tx,
        todoId: todoId,
        occurrenceId: target.occurrenceId.value,
        edits: TodosCompanion(
          summary: const Value('Morning pills (new dose)'),
          dueDate: Value(DateTime(2026, 12, 5, 10)),
          dueHasTime: const Value(true),
        ),
        remainder: remainder,
      ),
    );

    final old = await readTodo(todoId);
    final oldSpec = TodoRecurrence.fromTodo(old).spec!;
    expect(oldSpec.rule.count, isNull);
    expect(oldSpec.rule.canonical, 'FREQ=DAILY;UNTIL=20261204');
    expect(old.summary, 'Morning pills');

    final fresh = await readTodo(newId);
    final freshSpec = TodoRecurrence.fromTodo(fresh).spec!;
    expect(fresh.summary, 'Morning pills (new dose)');
    expect(freshSpec.rule.canonical, 'FREQ=DAILY;COUNT=6');
    expect(freshSpec.anchor.value.canonical, '2026-12-05');
    expect(fresh.syncId, isNot(old.syncId));

    final oldOccurrences = expandSeriesRange(
      oldSpec,
      to: LocalDate(2026, 12, 31),
    );
    expect(oldOccurrences, hasLength(4));
    expect(oldOccurrences.last.occurrenceId.value, 'v2:DATE:2026-12-04');
  });

  test('this and following moves completed instances to the new series',
      () async {
    final todoId = await createSeries();
    final completed = await occurrenceAt(todoId, '2026-12-06');
    await RecordScope.run(
      db,
      (tx) => TaskInstanceWriter.setCompletion(
        db,
        tx,
        todoId: todoId,
        occurrenceId: completed.occurrenceId.value,
        completed: true,
      ),
    );
    final target = await occurrenceAt(todoId, '2026-12-05');
    final spec = TodoRecurrence.fromTodo(await readTodo(todoId)).spec!;

    final newId = await RecordScope.run(
      db,
      (tx) => TodoSeriesWriter.splitThisAndFollowing(
        db,
        tx,
        todoId: todoId,
        occurrenceId: target.occurrenceId.value,
        edits: const TodosCompanion(),
        remainder: remainderSpec(spec, target)!,
      ),
    );

    final fresh = await readTodo(newId);
    final old = await readTodo(todoId);
    final states =
        await (db.select(db.taskInstanceStates)..where(
              (row) => row.todoSyncId.equals(fresh.syncId!),
            ))
            .get();
    expect(states, hasLength(1));
    expect(states.single.status, 'completed');
    expect(states.single.occurrenceId, completed.occurrenceId.value);
    // The history is not duplicated on the old series.
    expect(
      await (db.select(db.taskInstanceStates)..where(
            (row) => row.todoSyncId.equals(old.syncId!),
          ))
          .get(),
      isEmpty,
    );
  });

  test('this and following refuses when the new rule cannot keep history',
      () async {
    final todoId = await createSeries();
    final completed = await occurrenceAt(todoId, '2026-12-06');
    await RecordScope.run(
      db,
      (tx) => TaskInstanceWriter.setCompletion(
        db,
        tx,
        todoId: todoId,
        occurrenceId: completed.occurrenceId.value,
        completed: true,
      ),
    );
    final target = await occurrenceAt(todoId, '2026-12-05');
    // A rule that no longer contains 2026-12-06 cannot carry that completion.
    final shifted = RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: RecurrenceAnchorSource.due,
        value: LocalDate(2026, 12, 5),
      ),
      timeZone: 'Asia/Shanghai',
      rrule: 'FREQ=DAILY;INTERVAL=2;COUNT=3',
    );

    await expectLater(
      RecordScope.run(
        db,
        (tx) => TodoSeriesWriter.splitThisAndFollowing(
          db,
          tx,
          todoId: todoId,
          occurrenceId: target.occurrenceId.value,
          edits: const TodosCompanion(),
          remainder: shifted,
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect((await db.select(db.todos).get()).length, 1);
  });

  test('C-05: ending a series keeps history and stops the rule', () async {
    final todoId = await createSeries();
    final completed = await occurrenceAt(todoId, '2026-12-03');
    await RecordScope.run(
      db,
      (tx) => TaskInstanceWriter.setCompletion(
        db,
        tx,
        todoId: todoId,
        occurrenceId: completed.occurrenceId.value,
        completed: true,
      ),
    );

    final outcome = await RecordScope.run(
      db,
      (tx) => TodoSeriesWriter.endSeries(
        db,
        tx,
        todoId: todoId,
        now: DateTime(2026, 12, 4, 12),
      ),
    );

    expect(outcome.deleted, isFalse);
    expect(outcome.lastOccurrenceId, completed.occurrenceId.value);
    final series = await readTodo(todoId);
    final spec = TodoRecurrence.fromTodo(series).spec!;
    expect(spec.rule.canonical, 'FREQ=DAILY;UNTIL=20261203');
    expect(series.deletedAt, isNull);
    final state =
        await (db.select(db.taskInstanceStates)..where(
              (row) => row.occurrenceId.equals(completed.occurrenceId.value),
            ))
            .getSingle();
    expect(state.status, 'completed');
  });

  test('C-05: ending a series with nothing completed cuts before today',
      () async {
    final todoId = await createSeries();

    await RecordScope.run(
      db,
      (tx) => TodoSeriesWriter.endSeries(
        db,
        tx,
        todoId: todoId,
        now: DateTime(2026, 12, 4, 12),
      ),
    );

    final spec = TodoRecurrence.fromTodo(await readTodo(todoId)).spec!;
    expect(spec.rule.canonical, 'FREQ=DAILY;UNTIL=20261203');
  });

  test('C-05: deleting this and following cuts the rule', () async {
    final todoId = await createSeries();
    final target = await occurrenceAt(todoId, '2026-12-04');

    await RecordScope.run(
      db,
      (tx) => TodoSeriesWriter.deleteThisAndFollowing(
        db,
        tx,
        todoId: todoId,
        occurrenceId: target.occurrenceId.value,
      ),
    );

    final spec = TodoRecurrence.fromTodo(await readTodo(todoId)).spec!;
    expect(spec.rule.canonical, 'FREQ=DAILY;UNTIL=20261203');
    expect(
      expandSeriesRange(spec, to: LocalDate(2026, 12, 31)),
      hasLength(3),
    );
  });

  test('C-05: deleting this and following from the first instance trashes '
      'the series', () async {
    final todoId = await createSeries();
    final target = await occurrenceAt(todoId, '2026-12-01');

    await RecordScope.run(
      db,
      (tx) => TodoSeriesWriter.deleteThisAndFollowing(
        db,
        tx,
        todoId: todoId,
        occurrenceId: target.occurrenceId.value,
      ),
    );

    final series = await readTodo(todoId);
    expect(series.deletedAt, isNotNull);
  });

  test('R-22: the end hint follows the remaining count', () async {
    final todoId = await createSeries(rule: 'FREQ=DAILY;COUNT=4');
    final spec = TodoRecurrence.fromTodo(await readTodo(todoId)).spec!;

    final info = seriesEndInfo(spec, nowUtc: DateTime.utc(2026, 12, 2, 2))!;
    expect(info.remaining, 3);
    expect(info.isLast, isFalse);

    final extended = extendSpec(spec, additional: 3)!;
    await RecordScope.run(
      db,
      (tx) => TodoWriter.updateTodo(
        db,
        tx,
        todoId,
        TodosCompanion(updatedAt: Value(DateTime.now())),
        recurrenceSpec: extended,
        replaceRecurrence: true,
      ),
    );
    final after = TodoRecurrence.fromTodo(await readTodo(todoId)).spec!;
    expect(after.rule.canonical, 'FREQ=DAILY;COUNT=7');
    expect(seriesEndInfo(after, nowUtc: DateTime.utc(2026, 12, 2, 2)), isNull);
  });

  test('scoped splits create new tasks in the same space with human provenance',
      () async {
    final todoId = await createSeries();
    await RecordScope.run(
      db,
      (tx) => TodoWriter.updateTodo(
        db,
        tx,
        todoId,
        const TodosCompanion(spaceId: Value('dayspark')),
      ),
    );

    final target = await occurrenceAt(todoId, '2026-12-02');
    final singleId = await RecordScope.run(
      db,
      (tx) => TodoSeriesWriter.splitThisOccurrence(
        db,
        tx,
        todoId: todoId,
        occurrenceId: target.occurrenceId.value,
        edits: const TodosCompanion(),
      ),
    );
    final single = await readTodo(singleId);
    expect(single.spaceId, 'dayspark');
    expect(single.createdBy, 'human');
    expect(single.lastModifiedBy, 'human');

    final series = await readTodo(todoId);
    final remainder = TodoRecurrence.fromTodo(series).spec!;
    final next = await occurrenceAt(todoId, '2026-12-04');
    final splitSeriesId = await RecordScope.run(
      db,
      (tx) => TodoSeriesWriter.splitThisAndFollowing(
        db,
        tx,
        todoId: todoId,
        occurrenceId: next.occurrenceId.value,
        edits: const TodosCompanion(),
        remainder: remainder,
      ),
    );
    final splitSeries = await readTodo(splitSeriesId);
    expect(splitSeries.spaceId, 'dayspark');
    expect(splitSeries.createdBy, 'human');
    expect(splitSeries.lastModifiedBy, 'human');
  });
}
