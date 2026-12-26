import 'package:drift/drift.dart' hide Column, isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/locale_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/sync/sync_applier.dart';
import 'package:dayspark/domain/sync/sync_engine.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark/domain/sync/sync_payload.dart';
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
    String? aiAutonomy,
    String? aiAutonomyReason,
    String? autonomyKey = 'aiAutonomy',
    String? reasonKey = 'aiAutonomyReason',
  }) => <String, Object?>{
    'calendarId': calendarId,
    'summary': summary,
    'status': 'NEEDS-ACTION',
    'priority': 0,
    if (autonomyKey != null) autonomyKey: aiAutonomy,
    if (reasonKey != null) reasonKey: aiAutonomyReason,
    'createdAt': '2026-12-26T00:00:00.000Z',
    'updatedAt': '2026-12-26T01:00:00.000Z',
  };

  SyncRecord todoRecord(
    String id,
    Map<String, Object?> payload, {
    int rev = 1,
  }) => SyncRecord(
    id: id,
    type: RecordType.todo,
    payload: payload,
    rev: rev,
    deleted: false,
    serverTs: DateTime.utc(2026, 12, 26, 12),
  );

  Future<Todo> rowBySyncId(String syncId) =>
      (db.select(db.todos)..where((t) => t.syncId.equals(syncId))).getSingle();

  group('todoToPayload ai autonomy', () {
    test('carries a normalized judgement and trimmed reason', () async {
      final id = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'Agent can finish',
              aiAutonomy: const Value(' autonomous '),
              aiAutonomyReason: const Value('  runs local tests  '),
            ),
          );
      final todo = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(id))).getSingle();

      final payload = await todoToPayload(db, todo);

      expect(payload.containsKey('aiAutonomy'), isTrue);
      expect(payload.containsKey('aiAutonomyReason'), isTrue);
      expect(payload['aiAutonomy'], 'autonomous');
      expect(payload['aiAutonomyReason'], 'runs local tests');
    });

    test('always emits both keys and normalizes malformed local rows', () async {
      Future<Todo> insert({String? autonomy, String? reason}) async {
        final id = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calendarId,
                summary: 'Row',
                aiAutonomy: Value(autonomy),
                aiAutonomyReason: Value(reason),
              ),
            );
        return (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();
      }

      // Not judged: reason is forced to null even if a stale reason is stored.
      final unjudged = await todoToPayload(
        db,
        await insert(autonomy: null, reason: 'stale reason'),
      );
      expect(unjudged.containsKey('aiAutonomy'), isTrue);
      expect(unjudged['aiAutonomy'], isNull);
      expect(unjudged.containsKey('aiAutonomyReason'), isTrue);
      expect(unjudged['aiAutonomyReason'], isNull);

      // Unknown token: not judged, never guessed to a nearby value.
      final unknown = await todoToPayload(
        db,
        await insert(autonomy: 'maybe_autonomous', reason: 'why'),
      );
      expect(unknown['aiAutonomy'], isNull);
      expect(unknown['aiAutonomyReason'], isNull);

      // Valid judgement with an overlong reason: reason reads as no reason.
      final overlong = await todoToPayload(
        db,
        await insert(
          autonomy: 'human_required',
          reason: 'x' * (aiAutonomyReasonMaxLength + 1),
        ),
      );
      expect(overlong['aiAutonomy'], 'human_required');
      expect(overlong['aiAutonomyReason'], isNull);

      // Blank reason trims to null beside a valid judgement.
      final blank = await todoToPayload(
        db,
        await insert(autonomy: 'human_required', reason: '   '),
      );
      expect(blank['aiAutonomy'], 'human_required');
      expect(blank['aiAutonomyReason'], isNull);
    });

    test(
      'changing the judgement and reason marks only those fields dirty',
      () async {
        // Pin the timestamps: Drift's currentDateAndTime default has second
        // precision while isoOf serialises milliseconds, so rows inserted
        // across a second boundary look dirty on createdAt/updatedAt.
        final stamp = DateTime.utc(2026, 12, 26, 5, 41, 40);
        Future<Todo> todo({String? autonomy, String? reason}) async {
          final id = await db
              .into(db.todos)
              .insert(
                TodosCompanion.insert(
                  calendarId: calendarId,
                  summary: 'Dirty check',
                  aiAutonomy: Value(autonomy),
                  aiAutonomyReason: Value(reason),
                  createdAt: Value(stamp),
                  updatedAt: Value(stamp),
                ),
              );
          return (db.select(
            db.todos,
          )..where((t) => t.id.equals(id))).getSingle();
        }

        final before = await todoToPayload(
          db,
          await todo(autonomy: 'autonomous', reason: 'local only'),
        );
        final after = await todoToPayload(
          db,
          await todo(autonomy: 'human_required', reason: 'needs a device'),
        );
        final dirty = dirtyFields(after, before);
        expect(dirty.keys.toSet(), {'aiAutonomy', 'aiAutonomyReason'});
        expect(dirty['aiAutonomy'], 'human_required');
        expect(dirty['aiAutonomyReason'], 'needs a device');

        // A snapshot written before the fields existed treats absent as null:
        // only a non-null local judgement is dirty.
        final legacySnapshot = Map<String, dynamic>.from(before)
          ..remove('aiAutonomy')
          ..remove('aiAutonomyReason');
        expect(dirtyFields(before, legacySnapshot).keys.toSet(), {
          'aiAutonomy',
          'aiAutonomyReason',
        });
        final unjudged = await todoToPayload(db, await todo());
        expect(dirtyFields(unjudged, legacySnapshot), isEmpty);
      },
    );
  });

  group('SyncApplier ai autonomy', () {
    Future<bool> apply(SyncRecord record) async {
      final applier = SyncApplier(db);
      return RecordScope.run(db, (tx) => applier.apply(record, tx));
    }

    test('applies a remote autonomous judgement with its reason', () async {
      expect(
        await apply(
          todoRecord(
            'todo-autonomy-1',
            todoPayload(
              summary: 'Remote autonomous',
              aiAutonomy: 'autonomous',
              aiAutonomyReason: '  local tests only  ',
            ),
          ),
        ),
        isTrue,
      );
      final row = await rowBySyncId('todo-autonomy-1');
      expect(row.aiAutonomy, 'autonomous');
      expect(row.aiAutonomyReason, 'local tests only');
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test('normalizes whitespace around the judgement token', () async {
      expect(
        await apply(
          todoRecord(
            'todo-autonomy-ws',
            todoPayload(
              summary: 'Human required',
              aiAutonomy: ' human_required ',
              aiAutonomyReason: 'needs a real device',
            ),
          ),
        ),
        isTrue,
      );
      final row = await rowBySyncId('todo-autonomy-ws');
      expect(row.aiAutonomy, 'human_required');
      expect(row.aiAutonomyReason, 'needs a real device');
    });

    test(
      'an unknown token or non-string judgement reads as not judged',
      () async {
        expect(
          await apply(
            todoRecord(
              'todo-autonomy-unknown',
              todoPayload(
                summary: 'Unknown token',
                aiAutonomy: 'maybe_autonomous',
                aiAutonomyReason: 'should not survive',
              ),
            ),
          ),
          isTrue,
        );
        final unknown = await rowBySyncId('todo-autonomy-unknown');
        expect(unknown.aiAutonomy, isNull);
        expect(unknown.aiAutonomyReason, isNull);

        expect(
          await apply(
            todoRecord(
              'todo-autonomy-nonstring',
              todoPayload(
                summary: 'Non-string',
                aiAutonomy: null,
                autonomyKey: 'aiAutonomy',
                aiAutonomyReason: 'should not survive',
              )..['aiAutonomy'] = 1,
            ),
          ),
          isTrue,
        );
        final nonString = await rowBySyncId('todo-autonomy-nonstring');
        expect(nonString.aiAutonomy, isNull);
        expect(nonString.aiAutonomyReason, isNull);
      },
    );

    test(
      'a valid judgement with a malformed reason keeps the judgement',
      () async {
        expect(
          await apply(
            todoRecord(
              'todo-autonomy-reason-unknown',
              todoPayload(
                summary: 'Reason is a number',
                aiAutonomy: 'autonomous',
                aiAutonomyReason: 'why',
              )..['aiAutonomyReason'] = 42,
            ),
          ),
          isTrue,
        );
        var row = await rowBySyncId('todo-autonomy-reason-unknown');
        expect(row.aiAutonomy, 'autonomous');
        expect(row.aiAutonomyReason, isNull);

        expect(
          await apply(
            todoRecord(
              'todo-autonomy-reason-overlong',
              todoPayload(
                summary: 'Reason too long',
                aiAutonomy: 'human_required',
                aiAutonomyReason: 'x' * (aiAutonomyReasonMaxLength + 1),
              ),
              rev: 2,
            ),
          ),
          isTrue,
        );
        row = await rowBySyncId('todo-autonomy-reason-overlong');
        expect(row.aiAutonomy, 'human_required');
        expect(row.aiAutonomyReason, isNull);
      },
    );

    test('an explicit null judgement clears the reason', () async {
      final localId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'Judged',
              aiAutonomy: const Value('human_required'),
              aiAutonomyReason: const Value('needs the author'),
              syncId: const Value('todo-autonomy-clear'),
              serverRev: const Value(1),
            ),
          );

      expect(
        await apply(
          todoRecord(
            'todo-autonomy-clear',
            todoPayload(
              summary: 'Cleared',
              aiAutonomy: null,
              aiAutonomyReason: 'stale reason in the same payload',
            ),
            rev: 2,
          ),
        ),
        isTrue,
      );
      final row = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(localId))).getSingle();
      expect(row.summary, 'Cleared');
      expect(row.aiAutonomy, isNull);
      expect(row.aiAutonomyReason, isNull);
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test(
      'a reason-only payload clears or updates the reason of a judged row',
      () async {
        final localId = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calendarId,
                summary: 'Reason only',
                aiAutonomy: const Value('autonomous'),
                aiAutonomyReason: const Value('old reason'),
                syncId: const Value('todo-autonomy-reason-only'),
                serverRev: const Value(1),
              ),
            );

        expect(
          await apply(
            todoRecord(
              'todo-autonomy-reason-only',
              todoPayload(
                summary: 'Reason only',
                autonomyKey: null,
                aiAutonomyReason: 'new reason',
              ),
              rev: 2,
            ),
          ),
          isTrue,
        );
        var row = await (db.select(
          db.todos,
        )..where((t) => t.id.equals(localId))).getSingle();
        expect(row.aiAutonomy, 'autonomous');
        expect(row.aiAutonomyReason, 'new reason');

        // Explicit null reason with the judgement key absent keeps the judgement
        // and clears the reason.
        expect(
          await apply(
            todoRecord(
              'todo-autonomy-reason-only',
              todoPayload(
                summary: 'Reason only',
                autonomyKey: null,
                aiAutonomyReason: null,
              ),
              rev: 3,
            ),
          ),
          isTrue,
        );
        row = await (db.select(
          db.todos,
        )..where((t) => t.id.equals(localId))).getSingle();
        expect(row.aiAutonomy, 'autonomous');
        expect(row.aiAutonomyReason, isNull);
      },
    );

    test(
      'a payload without the aiAutonomy key keeps the local judgement',
      () async {
        final localId = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calendarId,
                summary: 'Local judged',
                aiAutonomy: const Value('autonomous'),
                aiAutonomyReason: const Value('local tests only'),
                syncId: const Value('todo-autonomy-legacy'),
                serverRev: const Value(1),
              ),
            );

        expect(
          await apply(
            todoRecord(
              'todo-autonomy-legacy',
              todoPayload(
                summary: 'Legacy server',
                autonomyKey: null,
                reasonKey: null,
              ),
              rev: 2,
            ),
          ),
          isTrue,
        );
        final row = await (db.select(
          db.todos,
        )..where((t) => t.id.equals(localId))).getSingle();
        expect(row.summary, 'Legacy server');
        expect(row.aiAutonomy, 'autonomous');
        expect(row.aiAutonomyReason, 'local tests only');
        expect(await db.select(db.syncOutbox).get(), isEmpty);
      },
    );

    test('a payload without the reason key keeps the local reason', () async {
      final localId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'Local reason',
              aiAutonomy: const Value('human_required'),
              aiAutonomyReason: const Value('needs a device'),
              syncId: const Value('todo-autonomy-legacy-reason'),
              serverRev: const Value(1),
            ),
          );

      expect(
        await apply(
          todoRecord(
            'todo-autonomy-legacy-reason',
            todoPayload(
              summary: 'Changed judgement only',
              aiAutonomy: 'human_required',
              reasonKey: null,
            ),
            rev: 2,
          ),
        ),
        isTrue,
      );
      final row = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(localId))).getSingle();
      expect(row.aiAutonomy, 'human_required');
      expect(row.aiAutonomyReason, 'needs a device');
    });

    test(
      'a legacy payload creating a new row leaves both columns null',
      () async {
        expect(
          await apply(
            todoRecord(
              'todo-autonomy-legacy-new',
              todoPayload(summary: 'New from old server', autonomyKey: null),
            ),
          ),
          isTrue,
        );
        final row = await rowBySyncId('todo-autonomy-legacy-new');
        expect(row.aiAutonomy, isNull);
        expect(row.aiAutonomyReason, isNull);
      },
    );
  });

  group('SyncEngine ai autonomy', () {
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
        deviceId: 'device-autonomy',
      );
      return engine!;
    }

    test(
      'push declares todo_ai_autonomy_v1 and sends only the dirty autonomy field',
      () async {
        final id = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calendarId,
                summary: 'Judge me',
                aiAutonomy: const Value('autonomous'),
                aiAutonomyReason: const Value('local tests only'),
              ),
            );
        await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
        var pushes = 0;

        api.onPush = (request) {
          pushes++;
          expect(
            request.capabilities,
            contains(SyncCapability.todoAiAutonomyV1),
            reason: 'the client must advertise the field it is writing',
          );
          final op = request.ops.singleWhere(
            (op) => op.type == RecordType.todo,
          );
          if (pushes == 1) {
            expect(op.fields!['aiAutonomy'], 'autonomous');
            expect(op.fields!['aiAutonomyReason'], 'local tests only');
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
                      ...todoPayload(summary: 'Judge me'),
                      ...op.fields!,
                    },
                    rev: 1,
                    deleted: false,
                    serverTs: DateTime.utc(2026, 12, 26, 10),
                  ),
                ),
              ),
              piggyback: const [],
              cursor: request.cursor ?? 0,
            );
          }
          // Second round: only the judgement changed since the last server
          // truth, so the remote unchanged reason stays out of the op.
          expect(op.baseRev, 1);
          expect(op.fields!['aiAutonomy'], 'human_required');
          expect(
            op.fields!.containsKey('aiAutonomyReason'),
            isFalse,
            reason: 'unchanged reason must not be pushed',
          );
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
                    ...todoPayload(summary: 'Judge me'),
                    ...op.fields!,
                  },
                  rev: 2,
                  deleted: false,
                  serverTs: DateTime.utc(2026, 12, 26, 11),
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
            aiAutonomy: const Value('human_required'),
            updatedAt: Value(DateTime.utc(2030, 1, 1)),
          ),
        );
        await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
        await engine!.requestRound();

        expect(pushes, 2);
        expect(await (db.select(db.syncOutbox)).get(), isEmpty);
        expect(engine!.status.lastError, isNull);
      },
    );

    test(
      'pull applies a remote AI autonomy judgement from another device',
      () async {
        cursors.value = 0;
        api.onPull = (cursor) => PullResponse(
          changes: [
            SyncRecord(
              id: 'remote-autonomy-todo',
              type: RecordType.todo,
              payload: todoPayload(
                summary: 'Remote judged',
                aiAutonomy: 'autonomous',
                aiAutonomyReason: 'docs only',
              ),
              rev: 1,
              deleted: false,
              serverTs: DateTime.utc(2026, 12, 26, 12),
            ),
            SyncRecord(
              id: 'remote-autonomy-unknown',
              type: RecordType.todo,
              payload: todoPayload(
                summary: 'Remote unknown token',
                aiAutonomy: 'robot_maybe',
                aiAutonomyReason: 'dropped with the judgement',
              ),
              rev: 1,
              deleted: false,
              serverTs: DateTime.utc(2026, 12, 26, 12),
            ),
          ],
          nextCursor: 1,
          hasMore: false,
        );

        await buildEngine().start();

        final judged = await rowBySyncId('remote-autonomy-todo');
        expect(judged.aiAutonomy, 'autonomous');
        expect(judged.aiAutonomyReason, 'docs only');
        final unknown = await rowBySyncId('remote-autonomy-unknown');
        expect(unknown.aiAutonomy, isNull);
        expect(unknown.aiAutonomyReason, isNull);
        expect(await db.select(db.syncOutbox).get(), isEmpty);
      },
    );

    test(
      'push advertises todo_ai_autonomy_v1 even when the server does not',
      () async {
        // The push capability list is the client's own declaration; it must
        // not be dropped on servers that do not list the capability yet.
        api.serverCapabilities = const [];
        final id = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calendarId,
                summary: 'Old server',
                aiAutonomy: const Value('autonomous'),
              ),
            );
        await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
        List<String>? declared;

        api.onPush = (request) {
          declared = request.capabilities;
          final op = request.ops.singleWhere(
            (op) => op.type == RecordType.todo,
          );
          expect(op.fields!['aiAutonomy'], 'autonomous');
          return PushResponse(
            results: answerOps(request, focus: RecordType.todo),
            piggyback: const [],
            cursor: request.cursor ?? 0,
          );
        };

        await buildEngine().start();
        expect(declared, isNotNull);
        expect(declared, contains(SyncCapability.todoAiAutonomyV1));
        expect(declared, contains(SyncCapability.todoEffortV1));
        expect(engine!.status.lastError, isNull);
      },
    );
  });
}
