import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/locale_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/sync/sync_applier.dart';
import 'package:dayspark/domain/sync/sync_engine.dart';
import 'package:dayspark/domain/sync/sync_payload.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

import 'sync_test_support.dart';

/// S-10: a guest's pre-login rows receive sync identities and reach the server
/// on the first round; a row the server already holds under the same `icsUid`
/// is folded onto the canonical record instead of duplicated.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeSyncApiClient api;
  late MemoryCursorStore cursors;
  late MemoryTokenStore tokens;
  late MemorySnapshotStore snapshots;
  late SyncEngine engine;
  late int calendarId;

  setUp(() async {
    SharedPreferences.setMockInitialValues({appLocalePrefKey: 'en'});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    api = FakeSyncApiClient();
    cursors = MemoryCursorStore();
    tokens = MemoryTokenStore(access: 'access-1', refresh: 'refresh-1');
    snapshots = MemorySnapshotStore();
    calendarId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
  });

  tearDown(() async {
    await engine.stop();
    await api.cursorController.close();
    await db.close();
  });

  SyncEngine buildEngine() {
    engine = SyncEngine(
      db: db,
      api: api,
      cursorStore: cursors,
      tokenStore: tokens,
      snapshots: snapshots,
      deviceId: 'device-under-test',
    );
    return engine;
  }

  Map<String, Object?> remoteTodoPayload({
    required String summary,
    String? icsUid,
    String dueDate = '2026-09-24T10:00:00.000Z',
  }) => <String, Object?>{
    'calendarId': calendarId,
    'summary': summary,
    'dueDate': dueDate,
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
    'parentSyncId': null,
    'icsUid': icsUid,
  };

  Map<String, Object?> remoteEventPayload({
    required String summary,
    String? icsUid,
    String startDt = '2026-09-24T10:00:00.000Z',
  }) => <String, Object?>{
    'calendarId': calendarId,
    'summary': summary,
    'startDt': startDt,
    'endDt': '2026-09-24T11:00:00.000Z',
    'isAllDay': false,
    'description': null,
    'location': null,
    'rrule': null,
    'deletedAt': null,
    'createdAt': '2026-09-01T00:00:00.000Z',
    'updatedAt': '2026-09-22T00:00:00.000Z',
    'icsUid': icsUid,
  };

  test('baseline sweep queues pre-existing tags, links, reminders and '
      'attachments alongside events and todos', () async {
    final eventId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendarId,
            summary: 'legacy event',
            startDt: DateTime(2026, 9, 24, 10),
            endDt: DateTime(2026, 9, 24, 11),
            icsUid: const Value('legacy-uid'),
          ),
        );
    final todoId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'legacy todo',
            dueDate: Value(DateTime(2026, 9, 24, 10)),
            icsUid: const Value('legacy-todo-uid'),
          ),
        );
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: 'legacy tag'));
    await db
        .into(db.eventTags)
        .insert(EventTagsCompanion.insert(eventId: eventId, tagId: tagId));
    await db
        .into(db.todoTags)
        .insert(TodoTagsCompanion.insert(todoId: todoId, tagId: tagId));
    await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'todo',
            parentId: todoId,
            triggerTime: DateTime(2026, 9, 24, 9),
            offsetSeconds: const Value(3600),
          ),
        );
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            parentType: 'todo',
            parentId: todoId,
            filePath: '/tmp/a.pdf',
            fileName: 'a.pdf',
            fileSize: const Value(1234),
          ),
        );
    // Orphans never reach the server: a reminder of a trashed-never-synced
    // todo has no parent identity to reference.
    final trashedId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'legacy trash',
            deletedAt: Value(DateTime(2026, 9, 1)),
          ),
        );
    await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'todo',
            parentId: trashedId,
            triggerTime: DateTime(2026, 9, 1, 8),
          ),
        );

    api.onPush = (request) => PushResponse(
      results: [
        for (final op in request.ops)
          OpResult(
            opId: op.opId,
            status: OpStatus.applied,
            serverRecord: SyncRecord(
              id: op.recordId,
              type: op.type,
              payload: op.fields ?? const <String, Object?>{},
              rev: 1,
              deleted: false,
              serverTs: DateTime.utc(2026, 9, 23, 10),
            ),
          ),
      ],
      piggyback: const [],
      cursor: request.cursor ?? 0,
    );

    await buildEngine().start();

    final ops = api.pushCalls.single.ops;
    final types = ops.map((o) => o.type).toList();
    expect(types, contains(RecordType.event));
    expect(types, contains(RecordType.todo));
    expect(types, contains(RecordType.tag));
    expect(types, contains(RecordType.reminder));
    expect(types, contains(RecordType.attachment));
    expect(
      ops.where((o) => o.type == RecordType.tagAssociation),
      hasLength(2),
      reason: 'both the event link and the todo link travel',
    );
    expect(
      ops.where((o) => o.type == RecordType.reminder),
      hasLength(1),
      reason: 'the orphan reminder of a never-synced trashed todo is skipped',
    );
    expect(
      ops.where((o) => o.type == RecordType.attachment),
      hasLength(1),
    );

    final eventOp = ops.singleWhere((o) => o.type == RecordType.event);
    expect(eventOp.fields!['icsUid'], 'legacy-uid');
    final todoOp = ops.singleWhere((o) => o.type == RecordType.todo);
    expect(todoOp.fields!['icsUid'], 'legacy-todo-uid');
    final reminderOp = ops.singleWhere((o) => o.type == RecordType.reminder);
    expect(reminderOp.fields!['parentSyncId'], todoOp.recordId);
    final attachmentOp = ops.singleWhere((o) => o.type == RecordType.attachment);
    expect(attachmentOp.fields!['parentSyncId'], todoOp.recordId);
    for (final assoc in ops.where((o) => o.type == RecordType.tagAssociation)) {
      expect(assoc.fields!['tagSyncId'], ops.singleWhere((o) => o.type == RecordType.tag).recordId);
    }
    // Every pre-existing live row now has an identity.
    expect(
      (await db.select(db.tags).getSingle()).syncId,
      isNotNull,
    );
    expect(await (db.select(db.syncOutbox)).get(), isEmpty);
    expect(cursors.value, isNotNull);
  });

  test('server duplicate answers with the canonical record: local row folds '
      'onto it, children are repointed and queued, old ops and snapshots go',
      () async {
    final localTodoId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'guest todo',
            dueDate: Value(DateTime(2026, 9, 24, 10)),
            icsUid: const Value('uid-shared'),
          ),
        );
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: 'work'));
    await db
        .into(db.todoTags)
        .insert(TodoTagsCompanion.insert(todoId: localTodoId, tagId: tagId));
    await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'todo',
            parentId: localTodoId,
            triggerTime: DateTime(2026, 9, 24, 9),
            offsetSeconds: const Value(3600),
          ),
        );
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            parentType: 'todo',
            parentId: localTodoId,
            filePath: '/tmp/a.pdf',
            fileName: 'a.pdf',
            fileSize: const Value(10),
          ),
        );
    final childId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'guest subtask',
            parentId: Value(localTodoId),
          ),
        );

    // First configure: baseline sweep gives the guest todo an identity.
    String? guestSyncId;
    final serverPayloads = <String, Map<String, Object?>>{};
    api.onPush = (request) {
      PushOp? todoOp;
      for (final op in request.ops) {
        if (op.type == RecordType.todo && op.fields?['icsUid'] == 'uid-shared') {
          todoOp = op;
          break;
        }
      }
      if (todoOp != null) guestSyncId = todoOp.recordId;
      return PushResponse(
        results: [
          for (final op in request.ops)
            if (todoOp != null && op.opId == todoOp.opId)
              OpResult(
                opId: op.opId,
                status: OpStatus.duplicate,
                serverRecord: SyncRecord(
                  id: 'todo-server',
                  type: RecordType.todo,
                  payload: remoteTodoPayload(
                    summary: 'server todo',
                    icsUid: 'uid-shared',
                    dueDate: '2026-09-24T10:00:00.000Z',
                  ),
                  rev: 5,
                  deleted: false,
                  serverTs: DateTime.utc(2026, 9, 23, 10),
                ),
              )
            else
              OpResult(
                opId: op.opId,
                status: OpStatus.applied,
                serverRecord: SyncRecord(
                  id: op.recordId,
                  type: op.type,
                  payload: serverPayloads[op.recordId] = {
                    ...?serverPayloads[op.recordId],
                    ...?op.fields,
                  },
                  rev: 1,
                  deleted: false,
                  serverTs: DateTime.utc(2026, 9, 23, 10),
                ),
              ),
        ],
        piggyback: const [],
        cursor: request.cursor ?? 0,
      );
    };

    await buildEngine().start();
    // Let the follow-up round (kicked by the children queued during the fold)
    // settle too.
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(guestSyncId, isNotNull);
    final todos = await db.select(db.todos).get();
    expect(todos, hasLength(2), reason: 'no second copy of the shared item');
    final canonical = todos.singleWhere((t) => t.id == localTodoId);
    expect(canonical.syncId, 'todo-server');
    expect(canonical.serverRev, 5);
    expect(canonical.summary, 'server todo');
    expect(canonical.icsUid, 'uid-shared');

    final child = todos.singleWhere((t) => t.id == childId);
    expect(child.parentId, localTodoId);

    // Children now point at the canonical identity and were queued for push.
    final reminder = (await db.select(db.reminders).get()).single;
    expect(reminder.parentSyncId, 'todo-server');
    expect(reminder.parentId, localTodoId);
    expect(reminder.offsetSeconds, 3600);
    expect(reminder.triggerTime.toUtc(), DateTime.utc(2026, 9, 24, 9));

    final attachment = (await db.select(db.attachments).get()).single;
    expect(attachment.parentSyncId, 'todo-server');
    expect(attachment.parentId, localTodoId);

    final pushed = api.pushCalls.expand((c) => c.ops).toList();
    expect(
      pushed.where((o) => o.recordId == guestSyncId),
      hasLength(1),
      reason: 'only the first round carried the guest identity',
    );
    final assocOps = pushed
        .where((o) => o.type == RecordType.tagAssociation)
        .toList();
    // The guest association was acknowledged in the same round as the
    // duplicate answer; the fold re-points it to the canonical id and
    // tombstones the orphaned guest association.
    final guestAssoc = assocOps.where((o) => o.recordId.contains(guestSyncId!));
    expect(
      guestAssoc.map((o) => o.op).toSet(),
      {OpType.upsert, OpType.delete},
      reason: 'guest upsert in round 1, then a tombstone once folded',
    );
    final canonicalAssoc = assocOps
        .where((o) => o.op == OpType.upsert && o.recordId.contains('todo-server'))
        .single;
    expect(canonicalAssoc.recordId, startsWith('tagassoc_todo_todo-server_'));
    expect(canonicalAssoc.fields!['parentSyncId'], 'todo-server');
    // Round 1 pushed the guest parent id; after the fold the children are
    // re-pointed and pushed again with the canonical parent id (the server
    // merges fields, so the last write wins).
    final reminderParents = pushed
        .where((o) => o.type == RecordType.reminder)
        .map((o) => o.fields!['parentSyncId'])
        .toList();
    expect(reminderParents, contains('todo-server'));
    expect(reminderParents.last, 'todo-server');
    final attachmentParents = pushed
        .where((o) => o.type == RecordType.attachment)
        .map((o) => o.fields!['parentSyncId'])
        .toList();
    expect(attachmentParents, contains('todo-server'));
    expect(attachmentParents.last, 'todo-server');
    final subtaskPushes = pushed
        .where((o) => o.type == RecordType.todo && o.recordId != guestSyncId)
        .toList();
    expect(subtaskPushes, isNotEmpty);
    expect(
      subtaskPushes.last.fields!['parentSyncId'],
      'todo-server',
      reason: 'the subtask is repointed at the canonical parent',
    );
    expect(await (db.select(db.syncOutbox)).get(), isEmpty);
    expect(snapshots.values['todo-server']?.rev, 5);
    expect(snapshots.values[guestSyncId], isNull);
  });

  test('pull of a server event carrying an icsUid adopts the local guest row '
      'and its tag link instead of inserting a duplicate', () async {
    final localEventId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendarId,
            summary: 'guest event',
            startDt: DateTime(2026, 9, 24, 10),
            endDt: DateTime(2026, 9, 24, 11),
            icsUid: const Value('uid-event'),
          ),
        );
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: 'life'));
    await db
        .into(db.eventTags)
        .insert(EventTagsCompanion.insert(eventId: localEventId, tagId: tagId));
    cursors.value = 0;
    api.onPull = (cursor) => PullResponse(
      changes: [
        SyncRecord(
          id: 'event-server',
          type: RecordType.event,
          payload: remoteEventPayload(summary: 'server event', icsUid: 'uid-event'),
          rev: 3,
          deleted: false,
          serverTs: DateTime.utc(2026, 9, 23, 10),
        ),
      ],
      nextCursor: 1,
      hasMore: false,
    );

    await buildEngine().start();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final events = await db.select(db.events).get();
    expect(events, hasLength(1));
    final row = events.single;
    expect(row.id, localEventId);
    expect(row.syncId, 'event-server');
    expect(row.serverRev, 3);
    expect(row.summary, 'server event');
    expect(row.icsUid, 'uid-event');
    final link = (await db.select(db.eventTags).get()).single;
    expect(link.eventId, localEventId);
    expect(link.syncId, 'tagassoc_event_event-server_${(await db.select(db.tags).getSingle()).syncId}');
  });

  test('icsUid round-trips through payloads and an absent snapshot key is not '
      'a dirty edit', () async {
    final now = DateTime.utc(2026, 9, 1);
    final todo = Todo(
      id: 1,
      calendarId: calendarId,
      summary: 'imported',
      status: 'NEEDS-ACTION',
      priority: 0,
      recurrenceRevision: 0,
      percentComplete: 0,
      sortOrder: 0,
      serverRev: 0,
      icsUid: 'uid-todo',
      createdAt: now,
      updatedAt: now,
    );
    final event = Event(
      id: 1,
      calendarId: calendarId,
      summary: 'imported event',
      startDt: now,
      endDt: now.add(const Duration(hours: 1)),
      isAllDay: false,
      createdAt: now,
      updatedAt: now,
      serverRev: 0,
      icsUid: 'uid-event',
    );
    final todoPayload = await todoToPayload(db, todo);
    final eventPayload = await eventToPayload(db, event);
    expect(todoPayload['icsUid'], 'uid-todo');
    expect(eventPayload['icsUid'], 'uid-event');

    // A snapshot written before icsUid existed lacks the key. A null uid is
    // "absent" (no dirty edit); a non-null uid the snapshot never saw IS a
    // difference to send.
    final legacySnapshot = Map<String, Object?>.of(todoPayload)
      ..remove('icsUid');
    final withoutUid = Map<String, Object?>.of(todoPayload)..['icsUid'] = null;
    expect(dirtyFields(withoutUid, legacySnapshot), isEmpty);
    expect(
      dirtyFields({...todoPayload, 'icsUid': 'uid-new'}, legacySnapshot),
      {'icsUid': 'uid-new'},
    );
  });

  test('applier writes icsUid from a payload and preserves it when absent',
      () async {
    final applier = SyncApplier(db);
    Future<bool> apply(SyncRecord record) =>
        RecordScope.run(db, (tx) => applier.apply(record, tx));
    expect(
      await apply(
        SyncRecord(
          id: 'todo-ics',
          type: RecordType.todo,
          payload: remoteTodoPayload(summary: 'with uid', icsUid: 'uid-1'),
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 9, 23),
        ),
      ),
      isTrue,
    );
    var row = (await db.select(db.todos).get()).single;
    expect(row.icsUid, 'uid-1');

    // An older-client update without the key keeps the existing uid.
    final legacy = Map<String, Object?>.of(
      remoteTodoPayload(summary: 'older client update'),
    )..remove('icsUid');
    expect(
      await apply(
        SyncRecord(
          id: 'todo-ics',
          type: RecordType.todo,
          payload: legacy,
          rev: 2,
          deleted: false,
          serverTs: DateTime.utc(2026, 9, 24),
        ),
      ),
      isTrue,
    );
    row = (await db.select(db.todos).get()).single;
    expect(row.summary, 'older client update');
    expect(row.icsUid, 'uid-1');
  });
}
