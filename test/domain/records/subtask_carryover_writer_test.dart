import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/subtask_carryover_writer.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  Future<int> seed({
    required String summary,
    int? parentId,
    String status = 'NEEDS-ACTION',
    DateTime? due,
    int priority = 0,
    int sortOrder = 0,
  }) => db
      .into(db.todos)
      .insert(
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: summary,
          status: Value(status),
          parentId: Value(parentId),
          dueDate: Value(due),
          priority: Value(priority),
          sortOrder: Value(sortOrder),
        ),
      );

  Future<Todo> read(int id) =>
      (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();

  Future<SubtaskCarryoverResult> carry(
    int parentId,
    DateTime targetDate,
  ) => RecordScope.run(
    db,
    (tx) => SubtaskCarryoverWriter.carryOver(
      db,
      tx,
      parentId: parentId,
      targetDate: targetDate,
    ),
  );

  test('unfinished subtasks move to a new dated parent; finished stay', () async {
    final parentId = await seed(
      summary: '写论文',
      due: DateTime(2026, 12, 1),
      priority: 2,
    );
    final doneId = await seed(
      summary: '查资料',
      parentId: parentId,
      status: 'COMPLETED',
      sortOrder: 0,
    );
    final openId = await seed(summary: '写提纲', parentId: parentId, sortOrder: 1);
    final progressId = await seed(
      summary: '写初稿',
      parentId: parentId,
      status: 'IN-PROCESS',
      sortOrder: 2,
    );
    final cancelledId = await seed(
      summary: '旧标题',
      parentId: parentId,
      status: 'CANCELLED',
      sortOrder: 3,
    );

    final target = DateTime(2026, 12, 2);
    final result = await carry(parentId, target);

    expect(result.didCarry, isTrue);
    expect(result.movedIds, [openId, progressId]);
    expect(result.keptIds, [doneId, cancelledId]);

    final newParent = await read(result.newParentId!);
    expect(newParent.summary, '写论文');
    expect(newParent.calendarId, calendarId);
    expect(newParent.priority, 2);
    expect(newParent.status, 'NEEDS-ACTION');
    expect(newParent.dueDate, target);
    expect(newParent.dueHasTime, isFalse);
    expect(newParent.parentId, isNull);

    final open = await read(openId);
    expect(open.parentId, newParent.id);
    expect(open.dueDate, target);
    expect(open.dueHasTime, isFalse);
    expect(open.sortOrder, 0);
    expect(open.status, 'NEEDS-ACTION');

    final progress = await read(progressId);
    expect(progress.parentId, newParent.id);
    expect(progress.status, 'IN-PROCESS');
    expect(progress.sortOrder, 1);

    final done = await read(doneId);
    expect(done.parentId, parentId);
    expect(done.status, 'COMPLETED');

    final cancelled = await read(cancelledId);
    expect(cancelled.parentId, parentId);

    final original = await read(parentId);
    expect(original.status, 'NEEDS-ACTION');
    expect(original.deletedAt, isNull);
  });

  test('new parent copies tags and enqueues upserts for every moved row', () async {
    final parentId = await seed(summary: '发布版本', due: DateTime(2026, 12, 1));
    await seed(summary: '写变更', parentId: parentId);
    await seed(summary: '打标签', parentId: parentId, status: 'COMPLETED');
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: '工作'));
    await db
        .into(db.todoTags)
        .insert(TodoTagsCompanion.insert(todoId: parentId, tagId: tagId));

    final result = await carry(parentId, DateTime(2026, 12, 3));

    final newTags = await (db.select(
      db.todoTags,
    )..where((t) => t.todoId.equals(result.newParentId!))).get();
    expect(newTags.map((t) => t.tagId), [tagId]);

    final outbox = await db.select(db.syncOutbox).get();
    final todoOps = outbox
        .where(
          (row) =>
              row.op == OpType.upsert.name &&
              row.type == RecordType.todo.wireName,
        )
        .map((row) => row.recordId)
        .toSet();
    final newParentSyncId = (await read(result.newParentId!)).syncId;
    final movedSyncId = (await read(result.movedIds.single)).syncId;
    expect(todoOps, containsAll([newParentSyncId, movedSyncId]));
    expect(
      outbox.where(
        (row) =>
            row.op == OpType.upsert.name &&
            row.type == RecordType.tagAssociation.wireName,
      ),
      hasLength(1),
    );
  });

  test('nothing unfinished is a no-op with no new rows or outbox ops', () async {
    final parentId = await seed(summary: '全部完成');
    await seed(summary: 'A', parentId: parentId, status: 'COMPLETED');
    await seed(summary: 'B', parentId: parentId, status: 'CANCELLED');
    final before = await db.select(db.todos).get();
    final outboxBefore = await db.select(db.syncOutbox).get();

    final result = await carry(parentId, DateTime(2026, 12, 2));

    expect(result.didCarry, isFalse);
    expect(result.newParentId, isNull);
    expect(result.movedIds, isEmpty);
    expect(result.keptIds, hasLength(2));
    expect(await db.select(db.todos).get(), hasLength(before.length));
    expect(await db.select(db.syncOutbox).get(), hasLength(outboxBefore.length));
  });

  test('a parent without subtasks is a no-op', () async {
    final parentId = await seed(summary: '没有子任务');
    final result = await carry(parentId, DateTime(2026, 12, 2));
    expect(result.didCarry, isFalse);
    expect(await db.select(db.todos).get(), hasLength(1));
  });

  test('recurring series and deleted parents are rejected', () async {
    final seriesId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: '每日重复',
            rrule: const Value('FREQ=DAILY;COUNT=3'),
          ),
        );
    await seed(summary: '子', parentId: seriesId);
    await expectLater(
      carry(seriesId, DateTime(2026, 12, 2)),
      throwsStateError,
    );

    final deletedId = await seed(summary: '已删除');
    await db
        .update(db.todos)
        .write(TodosCompanion(deletedAt: Value(DateTime(2026, 12, 1))));
    await expectLater(
      carry(deletedId, DateTime(2026, 12, 2)),
      throwsStateError,
    );
  });

  test('carried children keep their own tags and original parent tags stay', () async {
    final parentId = await seed(summary: '父');
    final childId = await seed(summary: '子', parentId: parentId);
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: '子标签'));
    await db
        .into(db.todoTags)
        .insert(TodoTagsCompanion.insert(todoId: childId, tagId: tagId));

    final result = await carry(parentId, DateTime(2026, 12, 2));
    expect((await read(childId)).parentId, result.newParentId);

    final childTags = await (db.select(
      db.todoTags,
    )..where((t) => t.todoId.equals(childId))).get();
    expect(childTags.map((t) => t.tagId), [tagId]);
    final parentTags = await (db.select(
      db.todoTags,
    )..where((t) => t.todoId.equals(parentId))).get();
    expect(parentTags, isEmpty);
  });

  test('writer runs inside the caller transaction and rolls back as one', () async {
    final parentId = await seed(summary: '原子');
    await seed(summary: '子', parentId: parentId);

    await expectLater(
      RecordScope.run(db, (tx) async {
        await SubtaskCarryoverWriter.carryOver(
          db,
          tx,
          parentId: parentId,
          targetDate: DateTime(2026, 12, 2),
        );
        throw StateError('boom');
      }),
      throwsStateError,
    );
    expect(await db.select(db.todos).get(), hasLength(2));
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });
}
