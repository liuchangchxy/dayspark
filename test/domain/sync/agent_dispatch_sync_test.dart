import 'dart:convert';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/locale_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/agent_run_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/services/backup_service.dart';
import 'package:dayspark/domain/sync/sync_applier.dart';
import 'package:dayspark/domain/sync/sync_config.dart';
import 'package:dayspark/domain/sync/sync_engine.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark/domain/sync/sync_payload.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sync_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late int calendarId;

  final t0 = DateTime.utc(2027, 1, 2, 10, 0);
  final t5 = DateTime.utc(2027, 1, 2, 10, 5);
  final t10 = DateTime.utc(2027, 1, 2, 10, 10);
  final t15 = DateTime.utc(2027, 1, 2, 10, 15);
  final t20 = DateTime.utc(2027, 1, 2, 10, 20);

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

  Future<Todo> insertTodo({
    String summary = 'Dispatch task',
    String? syncId,
    int serverRev = 0,
    int? effortMinutes,
    String? claimedByAgent,
    String? claimedByModel,
    String? claimToken,
    DateTime? claimedAt,
    DateTime? claimExpiresAt,
    DateTime? deletedAt,
  }) async {
    final id = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: summary,
            syncId: Value(syncId),
            serverRev: Value(serverRev),
            effortMinutes: Value(effortMinutes),
            claimedByAgent: Value(claimedByAgent),
            claimedByModel: Value(claimedByModel),
            claimToken: Value(claimToken),
            claimedAt: Value(claimedAt),
            claimExpiresAt: Value(claimExpiresAt),
            deletedAt: Value(deletedAt),
            createdAt: Value(t0),
            updatedAt: Value(t0),
          ),
        );
    return (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();
  }

  Map<String, Object?> baseTodoPayload({
    String summary = 'Dispatch task',
    bool includeLease = false,
    String? claimedByAgent,
    String? claimedByModel,
    String? claimToken,
    DateTime? claimedAt,
    DateTime? claimExpiresAt,
  }) => <String, Object?>{
    'calendarId': calendarId,
    'summary': summary,
    'status': 'NEEDS-ACTION',
    'priority': 0,
    'createdAt': isoOf(t0),
    'updatedAt': isoOf(t0),
    if (includeLease) ...<String, Object?>{
      'claimedByAgent': claimedByAgent,
      'claimedByModel': claimedByModel,
      'claimToken': claimToken,
      'claimedAt': isoOf(claimedAt),
      'claimExpiresAt': isoOf(claimExpiresAt),
    },
  };

  Map<String, Object?> agentRunPayloadMap({
    required String todoSyncId,
    String claimToken = 'tok-1',
    String agentName = 'codex',
    String? modelId = 'deepseek-slow',
    String spaceId = 'personal',
    String tagsJson = '["backend"]',
    int? effortMinutesSnapshot = 30,
    double? actualMinutes,
    String status = 'running',
    String? outcomeNotes,
    DateTime? startedAt,
    DateTime? leaseExpiresAt,
    DateTime? endedAt,
    DateTime? updatedAt,
  }) => <String, Object?>{
    'todoSyncId': todoSyncId,
    'claimToken': claimToken,
    'agentName': agentName,
    'modelId': modelId,
    'spaceId': spaceId,
    'tagsJson': tagsJson,
    'effortMinutesSnapshot': effortMinutesSnapshot,
    'actualMinutes': actualMinutes,
    'status': status,
    'outcomeNotes': outcomeNotes,
    'startedAt': isoOf(startedAt ?? t0),
    'leaseExpiresAt': isoOf(leaseExpiresAt ?? t15),
    'endedAt': isoOf(endedAt),
    'updatedAt': isoOf(updatedAt ?? t0),
  };

  group('todo lease payload and SyncApplier', () {
    test('todoToPayload emits all 5 lease fields and diffs cleanly', () async {
      final unclaimed = await insertTodo(summary: 'Unclaimed');
      final claimed = await insertTodo(
        summary: 'Unclaimed',
        claimedByAgent: '  codex  ',
        claimedByModel: '  deepseek-slow  ',
        claimToken: ' tok-1 ',
        claimedAt: t0,
        claimExpiresAt: t15,
      );

      final p0 = await todoToPayload(db, unclaimed);
      final p1 = await todoToPayload(db, claimed);

      for (final key in todoAgentLeaseFields) {
        expect(p0.containsKey(key), isTrue);
        expect(p0[key], isNull);
      }
      expect(p1['claimedByAgent'], 'codex');
      expect(p1['claimedByModel'], 'deepseek-slow');
      expect(p1['claimToken'], 'tok-1');
      expect(p1['claimedAt'], isoOf(t0));
      expect(p1['claimExpiresAt'], isoOf(t15));

      final dirty = dirtyFields(p1, p0);
      expect(dirty.keys.toSet(), todoAgentLeaseFields);

      // Snapshot without lease keys does not treat null lease fields as dirty.
      final legacy = Map<String, dynamic>.from(p0)
        ..removeWhere((key, _) => todoAgentLeaseFields.contains(key));
      expect(dirtyFields(p0, legacy), isEmpty);
    });

    test('applier handles full claim, partial heartbeat, legacy omit, and clear',
        () async {
      final applier = SyncApplier(db);
      Future<bool> apply(SyncRecord record) =>
          RecordScope.run(db, (tx) => applier.apply(record, tx));

      // 1. Full remote claim creates row with 5 lease columns.
      expect(
        await apply(
          SyncRecord(
            id: 'todo-lease-1',
            type: RecordType.todo,
            payload: baseTodoPayload(
              includeLease: true,
              claimedByAgent: 'codex',
              claimedByModel: 'gemini-helium',
              claimToken: 'tok-abc',
              claimedAt: t0,
              claimExpiresAt: t15,
            ),
            rev: 1,
            deleted: false,
            serverTs: t0,
          ),
        ),
        isTrue,
      );
      var row = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-lease-1'))).getSingle();
      expect(row.claimedByAgent, 'codex');
      expect(row.claimedByModel, 'gemini-helium');
      expect(row.claimToken, 'tok-abc');
      expect(row.claimedAt!.toUtc(), t0);
      expect(row.claimExpiresAt!.toUtc(), t15);

      // 2. Heartbeat payload touching only claimExpiresAt preserves other 4.
      expect(
        await apply(
          SyncRecord(
            id: 'todo-lease-1',
            type: RecordType.todo,
            payload: {
              ...baseTodoPayload(),
              'claimExpiresAt': isoOf(t20),
            },
            rev: 2,
            deleted: false,
            serverTs: t5,
          ),
        ),
        isTrue,
      );
      row = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-lease-1'))).getSingle();
      expect(row.claimedByAgent, 'codex');
      expect(row.claimToken, 'tok-abc');
      expect(row.claimExpiresAt!.toUtc(), t20);

      // 3. Legacy payload without lease keys leaves active lease intact.
      expect(
        await apply(
          SyncRecord(
            id: 'todo-lease-1',
            type: RecordType.todo,
            payload: baseTodoPayload(summary: 'Renamed on old client'),
            rev: 3,
            deleted: false,
            serverTs: t10,
          ),
        ),
        isTrue,
      );
      row = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-lease-1'))).getSingle();
      expect(row.summary, 'Renamed on old client');
      expect(row.claimedByAgent, 'codex');
      expect(row.claimToken, 'tok-abc');

      // 4. Explicit nulls clear all 5 lease columns.
      expect(
        await apply(
          SyncRecord(
            id: 'todo-lease-1',
            type: RecordType.todo,
            payload: baseTodoPayload(
              summary: 'Released',
              includeLease: true,
            ),
            rev: 4,
            deleted: false,
            serverTs: t15,
          ),
        ),
        isTrue,
      );
      row = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-lease-1'))).getSingle();
      expect(row.claimedByAgent, isNull);
      expect(row.claimedByModel, isNull);
      expect(row.claimToken, isNull);
      expect(row.claimedAt, isNull);
      expect(row.claimExpiresAt, isNull);
    });
  });

  group('agent_run sync applier and LWW', () {
    test('inserts, relinks todoId, protects terminal states, and deletes',
        () async {
      final applier = SyncApplier(db);
      Future<bool> apply(SyncRecord record) =>
          RecordScope.run(db, (tx) => applier.apply(record, tx));

      // Arrives before parent todo -> todoId is null.
      expect(
        await apply(
          SyncRecord(
            id: 'run-sync-1',
            type: RecordType.agentRun,
            payload: agentRunPayloadMap(
              todoSyncId: 'todo-sync-later',
              status: 'running',
              updatedAt: t0,
            ),
            rev: 1,
            deleted: false,
            serverTs: t0,
          ),
        ),
        isTrue,
      );
      var run = await (db.select(
        db.agentRuns,
      )..where((r) => r.syncId.equals('run-sync-1'))).getSingle();
      expect(run.todoId, isNull);
      expect(run.status, 'running');

      // Parent todo arrives -> todoId is backfilled automatically.
      expect(
        await apply(
          SyncRecord(
            id: 'todo-sync-later',
            type: RecordType.todo,
            payload: baseTodoPayload(summary: 'Arrived later'),
            rev: 1,
            deleted: false,
            serverTs: t5,
          ),
        ),
        isTrue,
      );
      final todo = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals('todo-sync-later'))).getSingle();
      run = await (db.select(
        db.agentRuns,
      )..where((r) => r.syncId.equals('run-sync-1'))).getSingle();
      expect(run.todoId, todo.id);

      // Terminal state wins over running.
      expect(
        await apply(
          SyncRecord(
            id: 'run-sync-1',
            type: RecordType.agentRun,
            payload: agentRunPayloadMap(
              todoSyncId: 'todo-sync-later',
              status: 'completed',
              actualMinutes: 12.5,
              outcomeNotes: 'all green',
              endedAt: t10,
              updatedAt: t10,
            ),
            rev: 2,
            deleted: false,
            serverTs: t10,
          ),
        ),
        isTrue,
      );
      run = await (db.select(
        db.agentRuns,
      )..where((r) => r.syncId.equals('run-sync-1'))).getSingle();
      expect(run.status, 'completed');
      expect(run.actualMinutes, 12.5);
      expect(run.outcomeNotes, 'all green');

      // Later stale running heartbeat cannot revert a terminal state.
      expect(
        await apply(
          SyncRecord(
            id: 'run-sync-1',
            type: RecordType.agentRun,
            payload: agentRunPayloadMap(
              todoSyncId: 'todo-sync-later',
              status: 'running',
              leaseExpiresAt: t20,
              updatedAt: t20,
            ),
            rev: 3,
            deleted: false,
            serverTs: t20,
          ),
        ),
        isTrue,
      );
      run = await (db.select(
        db.agentRuns,
      )..where((r) => r.syncId.equals('run-sync-1'))).getSingle();
      expect(run.status, 'completed');
      expect(run.outcomeNotes, 'all green');

      // Older terminal update cannot overwrite newer terminal update.
      expect(
        await apply(
          SyncRecord(
            id: 'run-sync-1',
            type: RecordType.agentRun,
            payload: agentRunPayloadMap(
              todoSyncId: 'todo-sync-later',
              status: 'failed',
              outcomeNotes: 'stale failure',
              endedAt: t5,
              updatedAt: t5,
            ),
            rev: 4,
            deleted: false,
            serverTs: t5,
          ),
        ),
        isTrue,
      );
      run = await (db.select(
        db.agentRuns,
      )..where((r) => r.syncId.equals('run-sync-1'))).getSingle();
      expect(run.status, 'completed');
      expect(run.outcomeNotes, 'all green');

      // Remote tombstone deletes local run without echoing outbox.
      expect(
        await apply(
          SyncRecord(
            id: 'run-sync-1',
            type: RecordType.agentRun,
            payload: const {},
            rev: 5,
            deleted: true,
            serverTs: t20,
          ),
        ),
        isTrue,
      );
      expect(await db.select(db.agentRuns).get(), isEmpty);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });
  });

  group('capability gating in SyncEngine', () {
    late FakeSyncApiClient api;
    late MemoryCursorStore cursors;
    late MemoryTokenStore tokens;
    late MemorySnapshotStore snapshots;
    SyncEngine? engine;

    setUp(() {
      api = FakeSyncApiClient();
      cursors = MemoryCursorStore(0);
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
        deviceId: 'device-dispatch',
      );
      return engine!;
    }

    test(
      'skips agent_run and strips todo lease fields on legacy server, then backfills after upgrade',
      () async {
        // Legacy server does not advertise agent_dispatch_v1.
        api.serverCapabilities = const [
          SyncCapability.taskAllocationV1,
          SyncCapability.todoRecurrenceV1,
          SyncCapability.reminderTagAttachmentV1,
          SyncCapability.calendarV1,
        ];
        cursors.agentDispatchCapabilityEnabled = false;
        cursors.value = 5;

        final todo = await insertTodo(
          syncId: 'todo-gated-1',
          serverRev: 1,
          summary: 'Gated task',
          claimedByAgent: 'codex',
          claimedByModel: 'deepseek-slow',
          claimToken: 'tok-gated',
          claimedAt: t0,
          claimExpiresAt: t15,
        );
        await RecordScope.run(db, (tx) async {
          await SyncOutbox.enqueueUpsert(db, RecordType.todo, todo.id);
          await AgentRunWriter.create(
            db,
            tx,
            syncId: 'run-gated-1',
            todoSyncId: 'todo-gated-1',
            todoId: todo.id,
            claimToken: 'tok-gated',
            agentName: 'codex',
            modelId: 'deepseek-slow',
            startedAt: t0,
            leaseExpiresAt: t15,
          );
        });

        final pushedOps = <PushOp>[];
        api.onPush = (request) {
          expect(request.capabilities, contains(SyncCapability.agentDispatchV1));
          pushedOps.addAll(request.ops);
          return PushResponse(
            results: answerOps(request),
            piggyback: const [],
            cursor: request.cursor ?? 0,
          );
        };

        await buildEngine().start();

        // Legacy round: agent_run stayed queued; todo op had lease keys stripped.
        expect(pushedOps.where((op) => op.type == RecordType.agentRun), isEmpty);
        final todoOp = pushedOps.singleWhere((op) => op.type == RecordType.todo);
        for (final key in todoAgentLeaseFields) {
          expect(todoOp.fields!.containsKey(key), isFalse);
        }
        final remaining = await db.select(db.syncOutbox).get();
        expect(
          remaining.map((e) => e.type),
          contains(RecordType.agentRun.wireName),
        );
        expect(cursors.agentDispatchCapabilityEnabled, isFalse);

        // Now server upgrades and advertises agent_dispatch_v1.
        api.serverCapabilities = const [
          ...<String>[
            SyncCapability.taskAllocationV1,
            SyncCapability.todoRecurrenceV1,
            SyncCapability.reminderTagAttachmentV1,
            SyncCapability.calendarV1,
            SyncCapability.agentDispatchV1,
          ],
        ];
        pushedOps.clear();
        api.pullCalls.clear();

        await engine!.requestRound();

        // Backfill rescans from cursor 0 and drains the queued agent_run op.
        expect(api.pullCalls.first, 0);
        expect(
          pushedOps.where((op) => op.type == RecordType.agentRun),
          hasLength(1),
        );
        expect(cursors.agentDispatchCapabilityEnabled, isTrue);
      },
    );

    test('lease-only todo edit stays queued on legacy server', () async {
      api.serverCapabilities = const [
        SyncCapability.taskAllocationV1,
        SyncCapability.todoRecurrenceV1,
        SyncCapability.reminderTagAttachmentV1,
        SyncCapability.calendarV1,
      ];
      cursors.agentDispatchCapabilityEnabled = false;

      final todo = await insertTodo(
        syncId: 'todo-lease-only',
        serverRev: 1,
        summary: 'Same title',
        claimedByAgent: 'codex',
        claimToken: 'tok-only',
        claimedAt: t0,
        claimExpiresAt: t15,
      );
      final base = await todoToPayload(db, todo);
      for (final key in todoAgentLeaseFields) {
        base[key] = null;
      }
      await snapshots.write('todo-lease-only', SyncSnapshot(rev: 1, payload: base));
      await SyncOutbox.enqueueUpsert(db, RecordType.todo, todo.id);

      final pushedOps = <PushOp>[];
      api.onPush = (request) {
        pushedOps.addAll(request.ops);
        return PushResponse(
          results: answerOps(request),
          piggyback: const [],
          cursor: request.cursor ?? 0,
        );
      };

      await buildEngine().start();

      expect(pushedOps, isEmpty);
      expect(await db.select(db.syncOutbox).get(), hasLength(1));
    });
  });

  group('TodoWriter forceReleaseClaim and delete semantics', () {
    test('forceReleaseClaim clears 5 lease cols and marks running run force_released',
        () async {
      final todo = await insertTodo(
        syncId: 'todo-force-1',
        claimedByAgent: 'codex',
        claimedByModel: 'deepseek-slow',
        claimToken: 'tok-force',
        claimedAt: t0,
        claimExpiresAt: t15,
      );
      await RecordScope.run(db, (tx) async {
        await AgentRunWriter.create(
          db,
          tx,
          syncId: 'run-force-1',
          todoSyncId: 'todo-force-1',
          todoId: todo.id,
          claimToken: 'tok-force',
          agentName: 'codex',
          modelId: 'deepseek-slow',
          startedAt: t0,
          leaseExpiresAt: t15,
        );
      });
      await SyncOutbox.clearAll(db);

      final released = await TodoWriter.forceReleaseClaim(
        db,
        todo.id,
        now: t10,
      );
      expect(released, isTrue);

      final refreshedTodo = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(todo.id))).getSingle();
      expect(refreshedTodo.claimedByAgent, isNull);
      expect(refreshedTodo.claimedByModel, isNull);
      expect(refreshedTodo.claimToken, isNull);
      expect(refreshedTodo.claimedAt, isNull);
      expect(refreshedTodo.claimExpiresAt, isNull);

      final run = await (db.select(
        db.agentRuns,
      )..where((r) => r.syncId.equals('run-force-1'))).getSingle();
      expect(run.status, AgentRunStatus.forceReleased.wireName);
      expect(run.endedAt!.toUtc(), t10);
      expect(run.updatedAt.toUtc(), t10);

      final outbox = await db.select(db.syncOutbox).get();
      expect(outbox.map((e) => (e.type, e.recordId, e.op)).toSet(), {
        ('todo', 'todo-force-1', 'upsert'),
        ('agent_run', 'run-force-1', 'upsert'),
      });

      // Second call on an unclaimed todo is a no-op.
      expect(await TodoWriter.forceReleaseClaim(db, todo.id, now: t15), isFalse);
    });

    test('setCompletion and CANCELLED clear orphan lease and settle running run',
        () async {
      final completedTodo = await insertTodo(
        syncId: 'todo-complete-lease-1',
        claimedByAgent: 'codex',
        claimedByModel: 'deepseek-slow',
        claimToken: 'tok-complete',
        claimedAt: t0,
        claimExpiresAt: t15,
      );
      final cancelledTodo = await insertTodo(
        syncId: 'todo-cancel-lease-1',
        claimedByAgent: 'codex',
        claimedByModel: 'deepseek-slow',
        claimToken: 'tok-cancel',
        claimedAt: t0,
        claimExpiresAt: t15,
      );
      await RecordScope.run(db, (tx) async {
        await AgentRunWriter.create(
          db,
          tx,
          syncId: 'run-complete-lease-1',
          todoSyncId: 'todo-complete-lease-1',
          todoId: completedTodo.id,
          claimToken: 'tok-complete',
          agentName: 'codex',
          modelId: 'deepseek-slow',
          startedAt: t0,
          leaseExpiresAt: t15,
        );
        await AgentRunWriter.create(
          db,
          tx,
          syncId: 'run-cancel-lease-1',
          todoSyncId: 'todo-cancel-lease-1',
          todoId: cancelledTodo.id,
          claimToken: 'tok-cancel',
          agentName: 'codex',
          modelId: 'deepseek-slow',
          startedAt: t0,
          leaseExpiresAt: t15,
        );
      });
      await SyncOutbox.clearAll(db);

      await RecordScope.run(
        db,
        (tx) => TodoWriter.setCompletion(
          db,
          tx,
          completedTodo.id,
          isCompleted: true,
        ),
      );
      await RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          cancelledTodo.id,
          const TodosCompanion(status: Value('CANCELLED')),
        ),
      );

      for (final id in [completedTodo.id, cancelledTodo.id]) {
        final refreshed = await (db.select(
          db.todos,
        )..where((t) => t.id.equals(id))).getSingle();
        expect(refreshed.claimedByAgent, isNull);
        expect(refreshed.claimedByModel, isNull);
        expect(refreshed.claimToken, isNull);
        expect(refreshed.claimedAt, isNull);
        expect(refreshed.claimExpiresAt, isNull);
      }

      for (final runSyncId in ['run-complete-lease-1', 'run-cancel-lease-1']) {
        final run = await (db.select(
          db.agentRuns,
        )..where((r) => r.syncId.equals(runSyncId))).getSingle();
        expect(run.status, AgentRunStatus.forceReleased.wireName);
        expect(run.endedAt, isNotNull);
      }

      final outbox = await db.select(db.syncOutbox).get();
      expect(outbox.map((e) => (e.type, e.recordId, e.op)).toSet(), {
        ('todo', 'todo-complete-lease-1', 'upsert'),
        ('agent_run', 'run-complete-lease-1', 'upsert'),
        ('todo', 'todo-cancel-lease-1', 'upsert'),
        ('agent_run', 'run-cancel-lease-1', 'upsert'),
      });
    });

    test('softDelete keeps agent_runs while permanentDelete cascades with outbox',
        () async {
      final todo = await insertTodo(syncId: 'todo-del-1');
      await RecordScope.run(db, (tx) async {
        await AgentRunWriter.create(
          db,
          tx,
          syncId: 'run-del-1',
          todoSyncId: 'todo-del-1',
          todoId: todo.id,
          claimToken: 'tok-del',
          agentName: 'codex',
          status: AgentRunStatus.completed,
          startedAt: t0,
          leaseExpiresAt: t15,
          endedAt: t10,
          actualMinutes: 10,
        );
      });
      await SyncOutbox.clearAll(db);

      await RecordScope.run(db, (tx) => TodoWriter.softDelete(db, tx, todo.id));
      expect(await db.select(db.agentRuns).get(), hasLength(1));

      await SyncOutbox.clearAll(db);
      await RecordScope.run(
        db,
        (tx) => TodoWriter.permanentDelete(db, tx, todo.id),
      );
      expect(await db.select(db.agentRuns).get(), isEmpty);
      final outbox = await db.select(db.syncOutbox).get();
      expect(outbox.any((e) => e.type == 'agent_run' && e.op == 'delete' && e.recordId == 'run-del-1'), isTrue);
      expect(outbox.any((e) => e.type == 'todo' && e.op == 'delete' && e.recordId == 'todo-del-1'), isTrue);
    });

    test('emptyTrash and applyRemoteHardDelete cascade agent_runs', () async {
      final todo1 = await insertTodo(syncId: 'todo-trash-1', deletedAt: t0);
      final todo2 = await insertTodo(syncId: 'todo-remote-hd-1');
      await RecordScope.run(db, (tx) async {
        await AgentRunWriter.create(
          db,
          tx,
          syncId: 'run-trash-1',
          todoSyncId: 'todo-trash-1',
          todoId: todo1.id,
          claimToken: 'tok-t1',
          agentName: 'codex',
          status: AgentRunStatus.completed,
          startedAt: t0,
          leaseExpiresAt: t15,
          endedAt: t5,
        );
        await AgentRunWriter.create(
          db,
          tx,
          syncId: 'run-remote-hd-1',
          todoSyncId: 'todo-remote-hd-1',
          todoId: todo2.id,
          claimToken: 'tok-r1',
          agentName: 'codex',
          status: AgentRunStatus.failed,
          startedAt: t0,
          leaseExpiresAt: t15,
          endedAt: t5,
        );
      });
      await SyncOutbox.clearAll(db);

      final purged = await RecordScope.run(
        db,
        (tx) => TodoWriter.emptyTrash(db, tx),
      );
      expect(purged, 1);
      expect(
        await (db.select(
          db.agentRuns,
        )..where((r) => r.syncId.equals('run-trash-1'))).get(),
        isEmpty,
      );
      final outbox = await db.select(db.syncOutbox).get();
      expect(
        outbox.any(
          (e) =>
              e.type == 'agent_run' &&
              e.op == 'delete' &&
              e.recordId == 'run-trash-1',
        ),
        isTrue,
      );

      await SyncOutbox.clearAll(db);
      final applied = await RecordScope.run(
        db,
        (tx) => TodoWriter.applyRemoteHardDelete(
          db,
          tx,
          syncId: 'todo-remote-hd-1',
          localId: todo2.id,
        ),
      );
      expect(applied, isTrue);
      expect(await db.select(db.agentRuns).get(), isEmpty);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });
  });

  group('BackupService agent dispatch round trip', () {
    test('round-trips todo lease columns and agentRuns; tolerates legacy backups',
        () async {
      final todo = await insertTodo(
        syncId: 'todo-bk-1',
        summary: 'Backup leased todo',
        effortMinutes: 25,
        claimedByAgent: 'codex',
        claimedByModel: 'gemini-helium',
        claimToken: 'tok-bk-1',
        claimedAt: t0,
        claimExpiresAt: t15,
      );
      await RecordScope.run(db, (tx) async {
        await AgentRunWriter.create(
          db,
          tx,
          syncId: 'run-bk-1',
          todoSyncId: 'todo-bk-1',
          todoId: todo.id,
          claimToken: 'tok-bk-1',
          agentName: 'codex',
          modelId: 'gemini-helium',
          tags: const ['backend', 'sync'],
          effortMinutesSnapshot: 25,
          actualMinutes: 18.5,
          status: AgentRunStatus.completed,
          outcomeNotes: 'shipped',
          startedAt: t0,
          leaseExpiresAt: t15,
          endedAt: t10,
          updatedAt: t10,
        );
      });

      final backup = BackupService(db, localFiles: false);
      final exported = await backup.exportData();

      // Restore into a fresh DB.
      final target = AppDatabase.forTesting(NativeDatabase.memory());
      try {
        await BackupService(target, localFiles: false).restoreData(exported);
        final restoredTodo = (await target.select(target.todos).get()).single;
        expect(restoredTodo.claimedByAgent, 'codex');
        expect(restoredTodo.claimedByModel, 'gemini-helium');
        expect(restoredTodo.claimToken, 'tok-bk-1');
        expect(restoredTodo.claimedAt!.toUtc(), t0);
        expect(restoredTodo.claimExpiresAt!.toUtc(), t15);

        final restoredRun =
            (await target.select(target.agentRuns).get()).single;
        expect(restoredRun.syncId, 'run-bk-1');
        expect(restoredRun.todoId, restoredTodo.id);
        expect(restoredRun.todoSyncId, 'todo-bk-1');
        expect(restoredRun.agentName, 'codex');
        expect(restoredRun.modelId, 'gemini-helium');
        expect(jsonDecode(restoredRun.tagsJson), ['backend', 'sync']);
        expect(restoredRun.effortMinutesSnapshot, 25);
        expect(restoredRun.actualMinutes, 18.5);
        expect(restoredRun.status, 'completed');
        expect(restoredRun.outcomeNotes, 'shipped');
      } finally {
        await target.close();
      }

      // Legacy backup lacking lease keys and agentRuns restores cleanly.
      final legacyJson = jsonDecode(jsonEncode(exported)) as Map<String, dynamic>;
      legacyJson.remove('agentRuns');
      for (final item in (legacyJson['todos'] as List)) {
        final todoMap = item as Map<String, dynamic>;
        for (final key in todoAgentLeaseFields) {
          todoMap.remove(key);
        }
      }
      final legacyTarget = AppDatabase.forTesting(NativeDatabase.memory());
      try {
        await BackupService(legacyTarget, localFiles: false)
            .restoreData(legacyJson);
        final restoredTodo =
            (await legacyTarget.select(legacyTarget.todos).get()).single;
        expect(restoredTodo.summary, 'Backup leased todo');
        expect(restoredTodo.claimedByAgent, isNull);
        expect(restoredTodo.claimToken, isNull);
        expect(await legacyTarget.select(legacyTarget.agentRuns).get(), isEmpty);
      } finally {
        await legacyTarget.close();
      }
    });
  });
}
