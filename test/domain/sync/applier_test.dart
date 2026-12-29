import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_bus.dart';
import 'package:dayspark/domain/records/record_change.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/sync/sync_applier.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

import 'sync_test_support.dart';

void main() {
  late AppDatabase db;
  late SyncApplier applier;
  late int calendarId;
  late List<List<RecordChange>> batches;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    applier = SyncApplier(db);
    // onCreate seeds exactly one Personal calendar.
    calendarId = (await db.select(db.calendars).getSingle()).id;
    batches = <List<RecordChange>>[];
    final subscription = RecordBus.of(db).changes.listen(batches.add);
    addTearDown(subscription.cancel);
  });

  tearDown(() async {
    await db.close();
  });

  Future<bool> applyRecord(SyncRecord record) =>
      RecordScope.run(db, (tx) => applier.apply(record, tx));

  Map<String, Object?> eventPayload({
    String summary = 'Server event',
    int calendarId = 1,
    String? startDt = '2026-09-24T10:00:00.000Z',
    String? endDt = '2026-09-24T11:00:00.000Z',
    String? deletedAt,
  }) => <String, Object?>{
    'calendarId': calendarId,
    'summary': summary,
    'startDt': startDt,
    'endDt': endDt,
    'isAllDay': false,
    'description': null,
    'location': null,
    'rrule': null,
    'deletedAt': deletedAt,
    'createdAt': '2026-09-01T00:00:00.000Z',
    'updatedAt': '2026-09-22T00:00:00.000Z',
  };

  test(
    'server record overwrites the matching local row (server wins LWW)',
    () async {
      final localId = await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calendarId,
              summary: 'Local edit',
              startDt: DateTime(2026, 9, 24, 10),
              endDt: DateTime(2026, 9, 24, 11),
              syncId: const Value('rec-1'),
              serverRev: const Value(2),
            ),
          );

      final applied = await applyRecord(
        SyncRecord(
          id: 'rec-1',
          type: RecordType.event,
          payload: eventPayload(summary: 'Server wins'),
          rev: 9,
          deleted: false,
          serverTs: DateTime.utc(2026, 9, 23, 8),
        ),
      );
      expect(applied, true);

      final row = await (db.select(
        db.events,
      )..where((t) => t.id.equals(localId))).getSingle();
      expect(row.summary, 'Server wins');
      expect(row.serverRev, 9);
      expect(row.syncId, 'rec-1');
      expect(row.startDt.toUtc(), DateTime.utc(2026, 9, 24, 10));
    },
  );

  test(
    'remote reminder rollback publishes no changes or outbox entries',
    () async {
      final record = SyncRecord(
        id: 'rolled-back-reminder',
        type: RecordType.reminder,
        payload: {
          'parentType': 'todo',
          'parentSyncId': 'missing',
          'triggerTime': '2026-09-24T10:00:00.000Z',
        },
        rev: 1,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23),
      );
      await expectLater(
        RecordScope.run(db, (tx) async {
          expect(await applier.apply(record, tx), isTrue);
          throw StateError('rollback');
        }),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect(await db.select(db.reminders).get(), isEmpty);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
      expect(batches, isEmpty);
    },
  );

  test('unknown record is inserted with its syncId', () async {
    await applyRecord(
      SyncRecord(
        id: 'rec-new',
        type: RecordType.event,
        payload: eventPayload(summary: 'From other device'),
        rev: 1,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 8),
      ),
    );

    final row = await (db.select(db.events)).getSingle();
    expect(row.summary, 'From other device');
    expect(row.syncId, 'rec-new');
    expect(row.serverRev, 1);
    expect(row.calendarId, calendarId);
  });

  test(
    'Todo RecurrenceSpec applies as one group without outbox echo',
    () async {
      final record = SyncRecord(
        id: 'todo-recurring',
        type: RecordType.todo,
        payload: {
          'calendarId': calendarId,
          'summary': 'Remote series',
          'rrule': 'FREQ=DAILY;COUNT=2',
          'recurrenceSpec': {
            'anchor': {
              'source': 'due',
              'valueType': 'date',
              'value': '2026-10-05',
            },
            'timeZone': 'Asia/Shanghai',
            'rrule': 'FREQ=DAILY;COUNT=2',
          },
          'recurrenceRevision': 3,
          'recurrenceLegacyState': 'knownZoned',
        },
        rev: 8,
        deleted: false,
        serverTs: DateTime.utc(2026, 10, 5),
      );
      expect(await applyRecord(record), isTrue);
      final todo = (await db.select(db.todos).get()).single;
      expect(todo.recurrenceAnchorSource, 'due');
      expect(todo.recurrenceValueType, 'date');
      expect(todo.recurrenceAnchorValue, '2026-10-05');
      expect(todo.recurrenceTimeZone, 'Asia/Shanghai');
      expect(todo.recurrenceRule, 'FREQ=DAILY;COUNT=2');
      expect(todo.recurrenceRevision, 3);
      expect(todo.recurrenceLegacyState, 'knownZoned');
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    },
  );

  test(
    'old recurring Todo payload becomes unknownLegacy without timezone guess',
    () async {
      expect(
        await applyRecord(
          SyncRecord(
            id: 'old-recurring',
            type: RecordType.todo,
            payload: {
              'calendarId': calendarId,
              'summary': 'Old series',
              'rrule': 'FREQ=WEEKLY',
              'startDate': '2026-10-05T09:00:00Z',
            },
            rev: 1,
            deleted: false,
            serverTs: DateTime.utc(2026, 10, 5),
          ),
        ),
        isTrue,
      );
      final todo = (await db.select(db.todos).get()).single;
      expect(todo.recurrenceLegacyState, 'unknownLegacy');
      expect(todo.recurrenceRevision, 0);
      expect(todo.recurrenceTimeZone, isNull);
      expect(todo.recurrenceAnchorValue, isNull);
    },
  );

  test('payload calendarId that does not exist locally falls back', () async {
    await applyRecord(
      SyncRecord(
        id: 'rec-cal',
        type: RecordType.event,
        payload: eventPayload(calendarId: 999),
        rev: 1,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 8),
      ),
    );

    final row = await (db.select(db.events)).getSingle();
    expect(row.calendarId, calendarId);
  });

  test('tombstone soft-deletes the local row instead of dropping it', () async {
    final localId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendarId,
            summary: 'Trashed remotely',
            startDt: DateTime(2026, 9, 24, 10),
            endDt: DateTime(2026, 9, 24, 11),
            syncId: const Value('rec-del'),
          ),
        );
    final serverTs = DateTime.utc(2026, 9, 23, 9);

    final applied = await applyRecord(
      SyncRecord(
        id: 'rec-del',
        type: RecordType.event,
        payload: const {},
        rev: 4,
        deleted: true,
        serverTs: serverTs,
      ),
    );
    expect(applied, true);

    final row = await (db.select(
      db.events,
    )..where((t) => t.id.equals(localId))).getSingle();
    expect(row.deletedAt, isNotNull);
    expect(row.deletedAt!.toUtc(), serverTs);
    expect(row.serverRev, 4);
  });

  test(
    'tombstone for an already-trashed row adopts the server tombstone time',
    () async {
      // A local soft delete stamped its own wall clock (truncated to seconds
      // by Drift). When the server echo arrives a second later, the row must
      // converge on the server timestamp instead of keeping the local one.
      final localStamp = DateTime.utc(2026, 9, 23, 9, 0, 31);
      final serverTs = DateTime.utc(2026, 9, 23, 9, 0, 32);
      final localId = await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calendarId,
              summary: 'Trashed locally',
              startDt: DateTime(2026, 9, 24, 10),
              endDt: DateTime(2026, 9, 24, 11),
              syncId: const Value('rec-local-del'),
              deletedAt: Value(localStamp),
              updatedAt: Value(localStamp),
            ),
          );

      final applied = await applyRecord(
        SyncRecord(
          id: 'rec-local-del',
          type: RecordType.event,
          payload: const {},
          rev: 4,
          deleted: true,
          serverTs: serverTs,
        ),
      );
      expect(applied, true);

      final row = await (db.select(
        db.events,
      )..where((t) => t.id.equals(localId))).getSingle();
      expect(row.deletedAt!.toUtc(), serverTs, reason: 'deletedAt');
      expect(row.updatedAt.toUtc(), serverTs, reason: 'updatedAt');
      expect(row.serverRev, 4);
      expect(
        batches,
        isEmpty,
        reason: 'already trashed locally: no second removed registration',
      );
    },
  );

  test('tombstone for an unknown record is a no-op', () async {
    final applied = await applyRecord(
      SyncRecord(
        id: 'rec-ghost',
        type: RecordType.event,
        payload: const {},
        rev: 1,
        deleted: true,
        serverTs: DateTime.utc(2026, 9, 23, 9),
      ),
    );
    expect(applied, false);
    expect(await (db.select(db.events)).get(), isEmpty);
  });

  test('todo parentSyncId resolves to the local parent row', () async {
    final parentId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Parent',
            syncId: const Value('parent-sync'),
          ),
        );

    await applyRecord(
      SyncRecord(
        id: 'child-sync',
        type: RecordType.todo,
        payload: <String, Object?>{
          'calendarId': calendarId,
          'summary': 'Child',
          'dueDate': null,
          'startDate': null,
          'priority': 0,
          'status': 'NEEDS-ACTION',
          'description': null,
          'rrule': null,
          'completedAt': null,
          'percentComplete': 0,
          'deletedAt': null,
          'createdAt': '2026-09-01T00:00:00.000Z',
          'updatedAt': '2026-09-22T00:00:00.000Z',
          'sortOrder': 0,
          'parentSyncId': 'parent-sync',
        },
        rev: 2,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 8),
      ),
    );

    final child = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals('child-sync'))).getSingle();
    expect(child.parentId, parentId);
    expect(child.serverRev, 2);
  });

  test('todo with a parentSyncId unknown locally stays top-level', () async {
    await applyRecord(
      SyncRecord(
        id: 'child-orphan',
        type: RecordType.todo,
        payload: <String, Object?>{
          'calendarId': calendarId,
          'summary': 'Orphan child',
          'dueDate': null,
          'startDate': null,
          'priority': 0,
          'status': 'NEEDS-ACTION',
          'description': null,
          'rrule': null,
          'completedAt': null,
          'percentComplete': 0,
          'deletedAt': null,
          'createdAt': '2026-09-01T00:00:00.000Z',
          'updatedAt': '2026-09-22T00:00:00.000Z',
          'sortOrder': 0,
          'parentSyncId': 'missing-parent',
        },
        rev: 1,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 8),
      ),
    );

    final child = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals('child-orphan'))).getSingle();
    expect(child.parentId, isNull);
  });

  test('remote parentSyncId=null detaches a locally linked child', () async {
    final parentLocalId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Parent',
            syncId: const Value('parent-unlink'),
          ),
        );
    final childLocalId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Child',
            syncId: const Value('child-unlink'),
            parentId: Value(parentLocalId),
          ),
        );
    Map<String, Object?> childPayload(String? parentSyncId) =>
        <String, Object?>{
          'calendarId': calendarId,
          'summary': 'Child',
          'dueDate': null,
          'startDate': null,
          'priority': 0,
          'status': 'NEEDS-ACTION',
          'description': null,
          'rrule': null,
          'completedAt': null,
          'percentComplete': 0,
          'deletedAt': null,
          'createdAt': '2026-09-01T00:00:00.000Z',
          'updatedAt': '2026-09-22T00:00:00.000Z',
          'sortOrder': 0,
          'parentSyncId': parentSyncId,
        };

    // Link first, then detach on the "other device".
    await applyRecord(
      SyncRecord(
        id: 'child-unlink',
        type: RecordType.todo,
        payload: childPayload('parent-unlink'),
        rev: 2,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 8),
      ),
    );
    var child = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(childLocalId))).getSingle();
    expect(child.parentId, parentLocalId);

    final applied = await applyRecord(
      SyncRecord(
        id: 'child-unlink',
        type: RecordType.todo,
        payload: childPayload(null),
        rev: 3,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 9),
      ),
    );
    expect(applied, true);
    child = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(childLocalId))).getSingle();
    expect(child.parentId, isNull);
    expect(child.serverRev, 3);
  });

  test(
    'tag association arriving before its tag and parent is re-linked once '
    'dependencies land',
    () async {
      final assoc = SyncRecord(
        id: 'tagassoc_todo_todo-late_tag-late',
        type: RecordType.tagAssociation,
        payload: const <String, Object?>{
          'parentType': 'todo',
          'parentSyncId': 'todo-late',
          'tagSyncId': 'tag-late',
        },
        rev: 1,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 8),
      );

      // Association first: neither dependency exists yet.
      expect(await applyRecord(assoc), false);
      expect(await db.select(db.todoTags).get(), isEmpty);

      // Tag arrives later on a fresh applier instance (as a new pull batch).
      final freshApplier = SyncApplier(db);
      final tagOk = await RecordScope.run(
        db,
        (tx) => freshApplier.apply(
          SyncRecord(
            id: 'tag-late',
            type: RecordType.tag,
            payload: const <String, Object?>{'name': 'late', 'color': '#111111'},
            rev: 1,
            deleted: false,
            serverTs: DateTime.utc(2026, 9, 23, 8, 0, 1),
          ),
          tx,
        ),
      );
      expect(tagOk, true);
      expect(await db.select(db.todoTags).get(), isEmpty);

      // Todo parent arrives even later: the parked association binds now.
      final todoOk = await RecordScope.run(
        db,
        (tx) => freshApplier.apply(
          SyncRecord(
            id: 'todo-late',
            type: RecordType.todo,
            payload: <String, Object?>{
              'calendarId': calendarId,
              'summary': 'Late parent',
              'priority': 0,
              'status': 'NEEDS-ACTION',
              'percentComplete': 0,
              'createdAt': '2026-09-01T00:00:00.000Z',
              'updatedAt': '2026-09-22T00:00:00.000Z',
              'sortOrder': 0,
              'parentSyncId': null,
            },
            rev: 1,
            deleted: false,
            serverTs: DateTime.utc(2026, 9, 23, 8, 0, 2),
          ),
          tx,
        ),
      );
      expect(todoOk, true);

      final todo = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-late'))).getSingle();
      final tag = await (db.select(
        db.tags,
      )..where((t) => t.syncId.equals('tag-late'))).getSingle();
      final links = await db.select(db.todoTags).get();
      expect(links, hasLength(1));
      expect(links.single.todoId, todo.id);
      expect(links.single.tagId, tag.id);
      expect(links.single.syncId, 'tagassoc_todo_todo-late_tag-late');
      expect(links.single.serverRev, 1);
    },
  );

  test('tag association arriving before its event parent re-links', () async {
    final tagId = await db
        .into(db.tags)
        .insert(
          TagsCompanion.insert(
            name: 'event-late',
            syncId: const Value('tag-event-late'),
          ),
        );
    final assoc = SyncRecord(
      id: 'tagassoc_event_ev-late_tag-event-late',
      type: RecordType.tagAssociation,
      payload: const <String, Object?>{
        'parentType': 'event',
        'parentSyncId': 'ev-late',
        'tagSyncId': 'tag-event-late',
      },
      rev: 2,
      deleted: false,
      serverTs: DateTime.utc(2026, 9, 23, 8),
    );
    expect(await applyRecord(assoc), false);
    expect(tagId, isPositive);
    expect(await db.select(db.eventTags).get(), isEmpty);

    await applyRecord(
      SyncRecord(
        id: 'ev-late',
        type: RecordType.event,
        payload: eventPayload(summary: 'Late event'),
        rev: 1,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 8, 0, 1),
      ),
    );

    final ev = await (db.select(
      db.events,
    )..where((e) => e.syncId.equals('ev-late'))).getSingle();
    final links = await db.select(db.eventTags).get();
    expect(links, hasLength(1));
    expect(links.single.eventId, ev.id);
    expect(links.single.tagId, tagId);
    expect(links.single.syncId, 'tagassoc_event_ev-late_tag-event-late');
    expect(links.single.serverRev, 2);
  });

  test('parked tag association deletion unlinks once dependencies land', () async {
    final todoId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Tagged todo',
          ),
        );
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: 'late-delete'));
    await db.into(db.todoTags).insert(
      TodoTagsCompanion.insert(todoId: todoId, tagId: tagId),
    );

    // Deletion arrives before the todo/tag carry sync identities.
    final deletion = SyncRecord(
      id: 'tagassoc_todo_todo-del_tag-del',
      type: RecordType.tagAssociation,
      payload: const <String, Object?>{
        'parentType': 'todo',
        'parentSyncId': 'todo-del',
        'tagSyncId': 'tag-del',
      },
      rev: 2,
      deleted: true,
      serverTs: DateTime.utc(2026, 9, 23, 8),
    );
    expect(await applyRecord(deletion), false);

    await RecordScope.run(db, (tx) async {
      await db.update(db.todos).write(
        const TodosCompanion(syncId: Value('todo-del')),
      );
      await db.update(db.tags).write(
        const TagsCompanion(syncId: Value('tag-del')),
      );
    });

    await applyRecord(
      SyncRecord(
        id: 'tag-del',
        type: RecordType.tag,
        payload: const <String, Object?>{'name': 'late-delete'},
        rev: 1,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 8, 0, 1),
      ),
    );

    expect(await db.select(db.todoTags).get(), isEmpty);
  });

  test('todo hard-delete tombstone removes the local row and its children', () async {
    final todoId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Purged remotely',
            syncId: const Value('todo-hard'),
            deletedAt: Value(DateTime.utc(2026, 9, 1)),
          ),
        );
    await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'todo',
            parentId: todoId,
            triggerTime: DateTime(2026, 9, 2, 8),
          ),
        );
    await db
        .into(db.taskAllocations)
        .insert(
          TaskAllocationsCompanion.insert(
            todoId: Value(todoId),
            todoSyncId: const Value('todo-hard'),
            startAt: DateTime.utc(2026, 9, 2, 9),
            endAt: DateTime.utc(2026, 9, 2, 10),
          ),
        );
    await db
        .into(db.taskInstanceStates)
        .insert(
          TaskInstanceStatesCompanion.insert(
            syncId: 'todo-hard-state',
            todoSyncId: 'todo-hard',
            todoId: Value(todoId),
            occurrenceId: 'v2:DATE:2026-09-02',
          ),
        );

    final applied = await applyRecord(
      SyncRecord(
        id: 'todo-hard',
        type: RecordType.todo,
        payload: const {'hardDelete': true},
        rev: 3,
        deleted: true,
        serverTs: DateTime.utc(2026, 9, 25),
      ),
    );
    expect(applied, true);
    expect(await db.select(db.todos).get(), isEmpty);
    expect(await db.select(db.reminders).get(), isEmpty);
    expect(await db.select(db.taskAllocations).get(), isEmpty);
    expect(await db.select(db.taskInstanceStates).get(), isEmpty);
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('malformed payload is skipped, not thrown', () async {
    final applied = await applyRecord(
      SyncRecord(
        id: 'rec-bad',
        type: RecordType.event,
        payload: const {'summary': 'no dates'},
        rev: 1,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 8),
      ),
    );
    expect(applied, false);
    expect(await (db.select(db.events)).get(), isEmpty);
  });

  test('applier 登记 applied 时携带写前参考时间（重排器的位移基准）', () async {
    final start = DateTime(2026, 6, 10, 9);
    final localId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendarId,
            summary: '本机旧值',
            startDt: start,
            endDt: start.add(const Duration(hours: 1)),
            syncId: const Value('rec-ref'),
          ),
        );

    await applyRecord(
      SyncRecord(
        id: 'rec-ref',
        type: RecordType.event,
        payload: eventPayload(
          summary: '远端改期',
          startDt: DateTime(2026, 6, 10, 11).toUtc().toIso8601String(),
          endDt: DateTime(2026, 6, 10, 12).toUtc().toIso8601String(),
        ),
        rev: 5,
        deleted: false,
        serverTs: DateTime.utc(2026, 9, 23, 8),
      ),
    );

    await waitUntil(() => batches.length == 1, reason: '提交后必须发布一批');
    final applied = batches.single.single as RecordApplied;
    expect(applied.type, RecordType.event);
    expect(applied.localId, localId);
    expect(
      applied.previousReference,
      start,
      reason: '必须是写前那一行的 startDt —— 提交后就再也读不回来了',
    );
  });

  test('applier 落地远端 tombstone：登记 removed + 该记录全部 reminder id', () async {
    final start = DateTime(2026, 6, 10, 9);
    final localId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendarId,
            summary: '远端要删',
            startDt: start,
            endDt: start.add(const Duration(hours: 1)),
            syncId: const Value('rec-del'),
          ),
        );
    final first = await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'event',
            parentId: localId,
            triggerTime: DateTime(2026, 6, 10, 8),
          ),
        );
    final second = await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'event',
            parentId: localId,
            triggerTime: DateTime(2026, 6, 10, 7),
          ),
        );

    await applyRecord(
      SyncRecord(
        id: 'rec-del',
        type: RecordType.event,
        payload: const {},
        rev: 6,
        deleted: true,
        serverTs: DateTime.utc(2026, 9, 23, 9),
      ),
    );

    await waitUntil(() => batches.length == 1, reason: '提交后必须发布一批');
    final removed = batches.single.single as RecordRemoved;
    expect(removed.type, RecordType.event);
    expect(removed.localId, localId);
    expect(removed.reminderIds, [first, second]);
    expect(
      await (db.select(db.reminders)).get(),
      hasLength(2),
      reason: '远端删除不销毁本机数据：行留作惰性，OS 通知靠 removed 携带的 id 撤',
    );
    final row = await (db.select(
      db.events,
    )..where((t) => t.id.equals(localId))).getSingle();
    expect(row.deletedAt, isNotNull);
  });

  test('enqueue assigns syncId so later applies can find the row', () async {
    final localId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendarId,
            summary: 'Enqueue me',
            startDt: DateTime(2026, 9, 24, 10),
            endDt: DateTime(2026, 9, 24, 11),
          ),
        );
    await SyncOutbox.enqueueUpsert(db, RecordType.event, localId);
    final row = await (db.select(
      db.events,
    )..where((t) => t.id.equals(localId))).getSingle();
    expect(row.syncId, isNotNull);
    final op = await (db.select(db.syncOutbox)).getSingle();
    expect(op.recordId, row.syncId);
    expect(op.baseRev, 0);
  });

  test('a calendar upsert carries its whole visible state', () async {
    final calId = await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            name: 'Study',
            color: const Value('#9333EA'),
          ),
        );
    await SyncOutbox.enqueueUpsert(db, RecordType.calendar, calId);

    final op = await (db.select(db.syncOutbox)).getSingle();
    final payload = jsonDecode(op.payloadJson!) as Map;
    expect(payload['name'], 'Study');
    expect(payload['color'], '#9333EA');
    expect(payload['isDefault'], isFalse);
  });

  group('calendar entity (§23)', () {
    SyncRecord calendarRecord({
      required String id,
      String name = 'Work',
      String color = '#16A34A',
      bool isDefault = false,
      bool deleted = false,
      int rev = 1,
    }) => SyncRecord(
      id: id,
      type: RecordType.calendar,
      payload: deleted
          ? const {}
          : {
              'name': name,
              'color': color,
              'timezone': 'UTC',
              'isDefault': isDefault,
              'isActive': true,
              'sortOrder': 0,
            },
      rev: rev,
      deleted: deleted,
      serverTs: DateTime.utc(2026, 9, 24, 9),
    );

    test(
      'a remote calendar is created with its name, colour and identity',
      () async {
        await applyRecord(calendarRecord(id: 'cal-work'));

        final row = await (db.select(
          db.calendars,
        )..where((t) => t.syncId.equals('cal-work'))).getSingle();
        expect(row.name, 'Work');
        expect(row.color, '#16A34A');
        expect(row.isDefault, isFalse);
        expect(row.serverRev, 1);
      },
    );

    test('a pre-sync local calendar is adopted, not duplicated', () async {
      // An install that created "Work" before calendars synced: same name, no
      // identity. Adoption keeps its events where they are.
      final localId = await db
          .into(db.calendars)
          .insert(CalendarsCompanion.insert(name: 'Work'));
      final eventId = await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              calendarId: localId,
              summary: 'In work',
              startDt: DateTime(2026, 9, 24, 10),
              endDt: DateTime(2026, 9, 24, 11),
            ),
          );

      await applyRecord(calendarRecord(id: 'cal-work'));

      final rows = await (db.select(db.calendars)).get();
      expect(rows.where((row) => row.name == 'Work'), hasLength(1));
      final adopted = rows.singleWhere((row) => row.syncId == 'cal-work');
      expect(adopted.id, localId);
      final event = await (db.select(
        db.events,
      )..where((t) => t.id.equals(eventId))).getSingle();
      expect(event.calendarId, localId);
    });

    test('the Default flag moves, and never leaves two defaults', () async {
      await applyRecord(calendarRecord(id: 'cal-work', isDefault: true));

      final rows = await (db.select(db.calendars)).get();
      expect(rows.where((row) => row.isDefault), hasLength(1));
      expect(rows.singleWhere((row) => row.isDefault).syncId, 'cal-work');
      expect(
        rows.firstWhere((row) => row.syncId == null).isDefault,
        isFalse,
        reason: 'the previous default must lose the flag, not share it',
      );
    });

    test(
      'a tombstone re-homes leftover rows to the Default Calendar',
      () async {
        await applyRecord(calendarRecord(id: 'cal-work'));
        final work = await (db.select(
          db.calendars,
        )..where((t) => t.syncId.equals('cal-work'))).getSingle();
        final eventId = await db
            .into(db.events)
            .insert(
              EventsCompanion.insert(
                calendarId: work.id,
                summary: 'Still here',
                startDt: DateTime(2026, 9, 24, 10),
                endDt: DateTime(2026, 9, 24, 11),
              ),
            );

        await applyRecord(
          calendarRecord(id: 'cal-work', deleted: true, rev: 2),
        );

        expect(
          await (db.select(
            db.calendars,
          )..where((t) => t.syncId.equals('cal-work'))).getSingleOrNull(),
          isNull,
        );
        final event = await (db.select(
          db.events,
        )..where((t) => t.id.equals(eventId))).getSingle();
        final fallback = await (db.select(db.calendars)).getSingle();
        expect(fallback.isDefault, isTrue);
        expect(event.calendarId, fallback.id, reason: '未到达的搬迁不能以级联删除为代价');
      },
    );
  });

  test(
    'legacy date-only due date in non-UTC sync payload applies without a clock or day shift',
    () async {
      final legacyLocalMidnightUtc = DateTime(2026, 10, 5).toUtc();

      await applyRecord(
        SyncRecord(
          id: 'todo-legacy-date-only',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 5),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Legacy date-only',
            'dueDate': legacyLocalMidnightUtc.toIso8601String(),
            'dueHasTime': null,
            'createdAt': '2026-10-01T00:00:00.000Z',
            'updatedAt': '2026-10-05T00:00:00.000Z',
          },
        ),
      );

      final legacy = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-legacy-date-only'))).getSingle();
      expect(legacy.dueHasTime, isNull);
      expect(legacy.dueDate, DateTime(2026, 10, 5));
      expect(dueHasClock(legacy.dueDate, explicit: legacy.dueHasTime), isFalse);

      // Explicit civil-day (dueHasTime: false) uses UTC calendar day.
      await applyRecord(
        SyncRecord(
          id: 'todo-legacy-date-only',
          type: RecordType.todo,
          rev: 2,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 5, 1),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Explicit civil-day',
            'dueDate': DateTime.utc(2026, 10, 5).toIso8601String(),
            'dueHasTime': false,
            'createdAt': '2026-10-01T00:00:00.000Z',
            'updatedAt': '2026-10-05T01:00:00.000Z',
          },
        ),
      );
      final civil = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-legacy-date-only'))).getSingle();
      expect(civil.dueHasTime, isFalse);
      expect(civil.dueDate, DateTime(2026, 10, 5));

      // Explicit timed midnight (dueHasTime: true) preserves the exact instant.
      await applyRecord(
        SyncRecord(
          id: 'todo-legacy-date-only',
          type: RecordType.todo,
          rev: 3,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 5, 2),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Explicit timed midnight',
            'dueDate': legacyLocalMidnightUtc.toIso8601String(),
            'dueHasTime': true,
            'createdAt': '2026-10-01T00:00:00.000Z',
            'updatedAt': '2026-10-05T02:00:00.000Z',
          },
        ),
      );
      final timed = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-legacy-date-only'))).getSingle();
      expect(timed.dueHasTime, isTrue);
      expect(timed.dueDate?.toUtc(), legacyLocalMidnightUtc);
      expect(dueHasClock(timed.dueDate, explicit: timed.dueHasTime), isTrue);
    },
  );

  test(
    'SB-02: child todo arriving before parent todo re-links when parent lands',
    () async {
      await applyRecord(
        SyncRecord(
          id: 'todo-grandchild',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Grandchild',
            'parentSyncId': 'todo-child',
          },
        ),
      );
      await applyRecord(
        SyncRecord(
          id: 'todo-child',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 1),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Child',
            'parentSyncId': 'todo-parent',
          },
        ),
      );

      final childBeforeParent = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-child'))).getSingle();
      final grandchildAfterChild = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-grandchild'))).getSingle();
      expect(childBeforeParent.parentId, isNull);
      expect(grandchildAfterChild.parentId, childBeforeParent.id);

      await applyRecord(
        SyncRecord(
          id: 'todo-parent',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 2),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Parent',
            'parentSyncId': null,
          },
        ),
      );

      final parent = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-parent'))).getSingle();
      final childAfterParent = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-child'))).getSingle();
      expect(childAfterParent.parentId, parent.id);
    },
  );

  test(
    'SB-02: attachment arriving before parent event/todo re-links when parent lands',
    () async {
      await applyRecord(
        SyncRecord(
          id: 'att-todo',
          type: RecordType.attachment,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6),
          payload: const <String, Object?>{
            'parentType': 'todo',
            'parentSyncId': 'late-todo',
            'fileName': 'note.txt',
            'fileSize': 12,
          },
        ),
      );
      await applyRecord(
        SyncRecord(
          id: 'att-event',
          type: RecordType.attachment,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6),
          payload: const <String, Object?>{
            'parentType': 'event',
            'parentSyncId': 'late-event',
            'fileName': 'agenda.pdf',
            'fileSize': 200,
          },
        ),
      );
      expect(
        (await (db.select(
          db.attachments,
        )..where((a) => a.syncId.equals('att-todo'))).getSingle()).parentId,
        0,
      );
      expect(
        (await (db.select(
          db.attachments,
        )..where((a) => a.syncId.equals('att-event'))).getSingle()).parentId,
        0,
      );

      await applyRecord(
        SyncRecord(
          id: 'late-todo',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 1),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Late todo',
          },
        ),
      );
      await applyRecord(
        SyncRecord(
          id: 'late-event',
          type: RecordType.event,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 1),
          payload: eventPayload(summary: 'Late event', calendarId: calendarId),
        ),
      );

      final todo = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('late-todo'))).getSingle();
      final event = await (db.select(
        db.events,
      )..where((e) => e.syncId.equals('late-event'))).getSingle();
      expect(
        (await (db.select(
          db.attachments,
        )..where((a) => a.syncId.equals('att-todo'))).getSingle()).parentId,
        todo.id,
      );
      expect(
        (await (db.select(
          db.attachments,
        )..where((a) => a.syncId.equals('att-event'))).getSingle()).parentId,
        event.id,
      );
    },
  );

  test(
    'SB-08: malformed dueHasTime does not throw TypeError or abort apply',
    () async {
      final applied = await applyRecord(
        SyncRecord(
          id: 'todo-bad-due-has-time',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Malformed bool',
            'dueDate': '2026-10-06T09:00:00.000Z',
            'dueHasTime': 'true',
          },
        ),
      );
      expect(applied, isTrue);
      final row = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-bad-due-has-time'))).getSingle();
      expect(row.dueHasTime, isNull);
    },
  );

  test(
    'SB-13: remote self-loop and ancestor cycles are rejected without looping',
    () async {
      await applyRecord(
        SyncRecord(
          id: 'cycle-a',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'A',
            'parentSyncId': 'cycle-a',
          },
        ),
      );
      var a = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('cycle-a'))).getSingle();
      expect(a.parentId, isNull);

      await applyRecord(
        SyncRecord(
          id: 'cycle-b',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 1),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'B',
            'parentSyncId': 'cycle-a',
          },
        ),
      );
      await applyRecord(
        SyncRecord(
          id: 'cycle-c',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 2),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'C',
            'parentSyncId': 'cycle-b',
          },
        ),
      );
      // Attempt to make A a child of C (A -> C -> B -> A).
      await applyRecord(
        SyncRecord(
          id: 'cycle-a',
          type: RecordType.todo,
          rev: 2,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 3),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'A updated',
            'parentSyncId': 'cycle-c',
          },
        ),
      );
      a = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('cycle-a'))).getSingle();
      expect(a.parentId, isNull);
      expect(a.summary, 'A updated');
    },
  );

  test(
    'SB-13: out-of-order mutual parent links do not form a cycle',
    () async {
      await applyRecord(
        SyncRecord(
          id: 'mutual-a',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Mutual A',
            'parentSyncId': 'mutual-b',
          },
        ),
      );
      await applyRecord(
        SyncRecord(
          id: 'mutual-b',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 1),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Mutual B',
            'parentSyncId': 'mutual-a',
          },
        ),
      );
      final a = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('mutual-a'))).getSingle();
      final b = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('mutual-b'))).getSingle();
      expect(b.parentId, a.id);
      expect(a.parentId, isNull);
    },
  );

  test(
    'delayed relink preserves local reparenting and pending outbox edits',
    () async {
      final otherParentId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'Local parent',
              syncId: const Value('local-parent'),
            ),
          );

      // Child 1 arrives before remote-parent, then gets reparented locally.
      await applyRecord(
        SyncRecord(
          id: 'child-reparented',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Reparented child',
            'parentSyncId': 'delayed-parent',
          },
        ),
      );
      await (db.update(db.todos)
            ..where((t) => t.syncId.equals('child-reparented')))
          .write(TodosCompanion(parentId: Value(otherParentId)));

      // Child 2 arrives before remote-parent, then gets an uncommitted local edit.
      await applyRecord(
        SyncRecord(
          id: 'child-outbox',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 1),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Outbox child',
            'parentSyncId': 'delayed-parent',
          },
        ),
      );
      await db.into(db.syncOutbox).insert(
        SyncOutboxCompanion.insert(
          opId: 'pending-op-child-outbox',
          type: RecordType.todo.wireName,
          recordId: 'child-outbox',
          op: 'upsert',
          createdAt: DateTime.utc(2026, 10, 6, 0, 1),
        ),
      );

      // Delayed parent lands now: neither child should be overwritten.
      await applyRecord(
        SyncRecord(
          id: 'delayed-parent',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 2),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Delayed parent',
          },
        ),
      );

      final child1 = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('child-reparented'))).getSingle();
      final child2 = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('child-outbox'))).getSingle();
      expect(child1.parentId, otherParentId);
      expect(child2.parentId, isNull);

      // Pending entry must have been cleared: clearing outbox and re-applying
      // the parent must not resurrect the stale link.
      await db.delete(db.syncOutbox).go();
      await applyRecord(
        SyncRecord(
          id: 'delayed-parent',
          type: RecordType.todo,
          rev: 2,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 3),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Delayed parent v2',
          },
        ),
      );
      final child2After = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('child-outbox'))).getSingle();
      expect(child2After.parentId, isNull);
    },
  );

  test(
    'cross-space parent links are rejected on both direct apply and delayed relink',
    () async {
      await applyRecord(
        SyncRecord(
          id: 'space-a-parent',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Parent A',
            'spaceId': 'work',
          },
        ),
      );
      // Direct cross-space link.
      await applyRecord(
        SyncRecord(
          id: 'space-b-direct-child',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 1),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Child B direct',
            'spaceId': 'personal',
            'parentSyncId': 'space-a-parent',
          },
        ),
      );
      final directChild = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('space-b-direct-child'))).getSingle();
      expect(directChild.parentId, isNull);

      // Delayed cross-space link.
      await applyRecord(
        SyncRecord(
          id: 'space-b-late-child',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 2),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Child B late',
            'spaceId': 'personal',
            'parentSyncId': 'space-a-late-parent',
          },
        ),
      );
      await applyRecord(
        SyncRecord(
          id: 'space-a-late-parent',
          type: RecordType.todo,
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 10, 6, 0, 3),
          payload: <String, Object?>{
            'calendarId': calendarId,
            'summary': 'Parent A late',
            'spaceId': 'work',
          },
        ),
      );
      final lateChild = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('space-b-late-child'))).getSingle();
      expect(lateChild.parentId, isNull);
    },
  );
}
