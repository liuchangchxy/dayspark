import 'package:drift/drift.dart' hide Column, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/locale_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/sync/sync_applier.dart';
import 'package:dayspark/domain/sync/sync_engine.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

import 'sync_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late int calendarId;

  setUp(() async {
    SharedPreferences.setMockInitialValues({appLocalePrefKey: 'en'});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
  });

  tearDown(() async {
    await db.close();
  });

  Map<String, Object?> todoPayload({
    required String summary,
    int? effortMinutes,
    String? effortKey = 'effortMinutes',
  }) => <String, Object?>{
    'calendarId': calendarId,
    'summary': summary,
    'status': 'NEEDS-ACTION',
    'priority': 0,
    if (effortKey != null) effortKey: effortMinutes,
    'createdAt': '2026-09-01T00:00:00.000Z',
    'updatedAt': '2026-09-02T00:00:00.000Z',
  };

  group('SyncApplier effortMinutes', () {
    test('applies a remote estimate and normalises zero to null', () async {
      final applier = SyncApplier(db);
      Future<bool> apply(SyncRecord record) =>
          RecordScope.run(db, (tx) => applier.apply(record, tx));

      expect(
        await apply(
          SyncRecord(
            id: 'todo-effort-1',
            type: RecordType.todo,
            payload: todoPayload(summary: 'Remote 45', effortMinutes: 45),
            rev: 1,
            deleted: false,
            serverTs: DateTime.utc(2026, 9, 23),
          ),
        ),
        isTrue,
      );
      expect(
        await apply(
          SyncRecord(
            id: 'todo-effort-2',
            type: RecordType.todo,
            payload: todoPayload(summary: 'Remote zero', effortMinutes: 0),
            rev: 1,
            deleted: false,
            serverTs: DateTime.utc(2026, 9, 23),
          ),
        ),
        isTrue,
      );
      final todos = await db.select(db.todos).get();
      final first = todos.singleWhere((t) => t.syncId == 'todo-effort-1');
      final second = todos.singleWhere((t) => t.syncId == 'todo-effort-2');
      expect(first.effortMinutes, 45);
      expect(second.effortMinutes, isNull);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test('an old payload without effortMinutes clears the local estimate', () async {
      final localId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'Local 60',
              effortMinutes: const Value(60),
              syncId: const Value('todo-legacy-effort'),
              serverRev: const Value(1),
            ),
          );
      final applier = SyncApplier(db);
      final applied = await RecordScope.run(
        db,
        (tx) => applier.apply(
          SyncRecord(
            id: 'todo-legacy-effort',
            type: RecordType.todo,
            payload: todoPayload(
              summary: 'Legacy server',
              effortKey: null,
            ),
            rev: 2,
            deleted: false,
            serverTs: DateTime.utc(2026, 9, 24),
          ),
          tx,
        ),
      );
      expect(applied, isTrue);
      final row = (await (db.select(
        db.todos,
      )..where((t) => t.id.equals(localId))).getSingle());
      expect(row.summary, 'Legacy server');
      expect(row.effortMinutes, isNull);
    });
  });

  group('SyncEngine effortMinutes', () {
    late FakeSyncApiClient api;
    late MemoryCursorStore cursors;
    late MemoryTokenStore tokens;
    late MemorySnapshotStore snapshots;
    SyncEngine? engine;

    setUp(() {
      api = FakeSyncApiClient();
      cursors = MemoryCursorStore();
      tokens = MemoryTokenStore(access: 'access-1', refresh: 'refresh-1');
      snapshots = MemorySnapshotStore();
    });

    tearDown(() async {
      await engine?.stop();
      await api.cursorController.close();
    });

    SyncEngine buildEngine() {
      engine = SyncEngine(
        db: db,
        api: api,
        cursorStore: cursors,
        tokenStore: tokens,
        snapshots: snapshots,
        deviceId: 'device-effort',
      );
      return engine!;
    }

    test('push declares todo_effort_v1 and sends only the dirty effort field', () async {
      final id = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'Estimate me',
              effortMinutes: const Value(30),
            ),
          );
      await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
      var pushes = 0;

      api.onPush = (request) {
        pushes++;
        expect(
          request.capabilities,
          contains(SyncCapability.todoEffortV1),
          reason: 'the client must advertise the field it is writing',
        );
        final op = request.ops.singleWhere((op) => op.type == RecordType.todo);
        if (pushes == 1) {
          expect(op.fields!['effortMinutes'], 30);
          return PushResponse(
            results: answerOps(
              request,
              focus: RecordType.todo,
              onFocus: (op) => OpResult(
                opId: op.opId,
                status: OpStatus.applied,
                serverRecord: SyncRecord(
                  id: op.recordId,
                  type: RecordType.todo,
                  payload: op.fields!,
                  rev: 1,
                  deleted: false,
                  serverTs: DateTime.utc(2026, 9, 23, 10),
                ),
              ),
            ),
            piggyback: const [],
            cursor: request.cursor ?? 0,
          );
        }
        // Second round: another device's fields stay untouched because this
        // device only sends what it changed since the last server truth.
        expect(op.baseRev, 1);
        expect(op.fields!.keys.toSet(), {'effortMinutes', 'updatedAt'});
        expect(op.fields!['effortMinutes'], 90);
        return PushResponse(
          results: answerOps(
            request,
            focus: RecordType.todo,
            onFocus: (op) => OpResult(
              opId: op.opId,
              status: OpStatus.applied,
              serverRecord: SyncRecord(
                id: op.recordId,
                type: RecordType.todo,
                payload: {
                  ...todoPayload(summary: 'Estimate me'),
                  ...op.fields!,
                },
                rev: 2,
                deleted: false,
                serverTs: DateTime.utc(2026, 9, 23, 11),
              ),
            ),
          ),
          piggyback: const [],
          cursor: request.cursor ?? 0,
        );
      };

      await buildEngine().start();
      expect(pushes, 1);

      await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
        TodosCompanion(
          effortMinutes: const Value(90),
          updatedAt: Value(DateTime.utc(2030, 1, 1)),
        ),
      );
      await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
      await engine!.requestRound();

      expect(pushes, 2);
      expect(await (db.select(db.syncOutbox)).get(), isEmpty);
      expect(engine!.status.lastError, isNull);
    });

    test('pull applies a remote effort estimate from another device', () async {
      cursors.value = 0;
      api.onPull = (cursor) => PullResponse(
        changes: [
          SyncRecord(
            id: 'remote-effort-todo',
            type: RecordType.todo,
            payload: todoPayload(summary: 'Remote effort', effortMinutes: 25),
            rev: 1,
            deleted: false,
            serverTs: DateTime.utc(2026, 9, 23, 12),
          ),
        ],
        nextCursor: 1,
        hasMore: false,
      );

      await buildEngine().start();

      final todo = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('remote-effort-todo'))).getSingle();
      expect(todo.effortMinutes, 25);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });
  });
}
