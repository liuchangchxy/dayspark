import 'dart:convert';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_server/server.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:test/test.dart';

PushOp _upsert(
  String opId, {
  required String recordId,
  Map<String, dynamic>? fields,
  int? baseRev,
  RecordType type = RecordType.todo,
}) => PushOp(
  opId: opId,
  op: OpType.upsert,
  recordId: recordId,
  type: type,
  fields: fields,
  baseRev: baseRev,
);

void main() {
  late AppServer app;

  setUp(() {
    app = AppServer(
      const Config(
        dbPath: ':memory:',
        port: 0,
        jwtSecret: 'test-secret',
        allowOpenRegister: true,
      ),
    );
  });

  tearDown(() async {
    await app.close();
  });

  Map<String, dynamic> tuple({
    required int revision,
    String? zone,
    String anchor = '2026-10-05T09:00:00',
    String rule = 'FREQ=DAILY;COUNT=4',
  }) => <String, dynamic>{
    'recurrenceSpec': zone == null
        ? null
        : <String, dynamic>{
            'anchor': <String, dynamic>{
              'source': 'start',
              'valueType': 'dateTime',
              'value': anchor,
            },
            'timeZone': zone,
            'rrule': rule,
          },
    'recurrenceRevision': revision,
    'recurrenceLegacyState': zone == null ? null : 'knownZoned',
    'rrule': zone == null ? null : rule,
  };

  Future<Map<String, dynamic>> apply(
    AppServer target,
    String opId,
    Map<String, dynamic> fields,
  ) async {
    final result = await applyInternalOp(
      db: target.db,
      userId: 'recurrence-user',
      op: _upsert(opId, recordId: 'todo-series', fields: fields),
      notify: (id, seq) {},
    );
    return result.serverRecord!.payload;
  }

  test(
    'Case A concurrent anchor/rule and timezone writes choose a whole tuple',
    () async {
      Future<Map<String, dynamic>> run(bool reverse) async {
        final target = AppServer(
          const Config(
        dbPath: ':memory:',
        port: 0,
        jwtSecret: 'test-secret',
        allowOpenRegister: true,
      ),
        );
        try {
          await apply(target, 'a0', {
            'summary': 'series',
            ...tuple(revision: 1, zone: 'Asia/Shanghai'),
          });
          final candidateA = tuple(
            revision: 2,
            zone: 'Asia/Shanghai',
            anchor: '2026-10-05T10:00:00',
            rule: 'FREQ=DAILY;COUNT=5',
          );
          final candidateB = tuple(
            revision: 2,
            zone: 'Asia/Tokyo',
            anchor: '2026-10-05T09:00:00',
            rule: 'FREQ=WEEKLY;COUNT=4',
          );
          if (reverse) {
            await apply(target, 'aB', candidateB);
            await apply(target, 'aA', candidateA);
          } else {
            await apply(target, 'aA', candidateA);
            await apply(target, 'aB', candidateB);
          }
          return (await (target.db.select(
            target.db.records,
          )..where((row) => row.id.equals('todo-series'))).getSingle().then(
            (row) => jsonDecode(row.payloadJson) as Map<String, dynamic>,
          ));
        } finally {
          await target.close();
        }
      }

      final ab = await run(false);
      final ba = await run(true);
      expect(ab['recurrenceSpec'], ba['recurrenceSpec']);
      expect(ab['recurrenceRevision'], 2);
      final spec = ab['recurrenceSpec'] as Map<String, dynamic>;
      final anchor = spec['anchor'] as Map<String, dynamic>;
      final isWholeA =
          spec['timeZone'] == 'Asia/Shanghai' &&
          anchor['value'] == '2026-10-05T10:00:00' &&
          spec['rrule'] == 'FREQ=DAILY;COUNT=5';
      final isWholeB =
          spec['timeZone'] == 'Asia/Tokyo' &&
          anchor['value'] == '2026-10-05T09:00:00' &&
          spec['rrule'] == 'FREQ=WEEKLY;COUNT=4';
      expect(isWholeA || isWholeB, isTrue);
    },
  );

  test(
    'Case B title LWW is independent from recurrence group resolution',
    () async {
      await apply(app, 'b0', {
        'summary': 'before',
        ...tuple(revision: 1, zone: 'Asia/Shanghai'),
      });
      await apply(app, 'b-rec', tuple(revision: 2, zone: 'Asia/Tokyo'));
      final result = await apply(app, 'b-title', {'summary': 'after'});
      expect(result['summary'], 'after');
      expect(result['recurrenceRevision'], 2);
      expect((result['recurrenceSpec'] as Map)['timeZone'], 'Asia/Tokyo');
    },
  );

  test(
    'Case C recurrence removal and concurrent zone edit settle as one valid state',
    () async {
      await apply(app, 'c0', {
        'summary': 'series',
        ...tuple(revision: 1, zone: 'Asia/Shanghai'),
      });
      await apply(app, 'c-remove', tuple(revision: 2));
      final afterOldEdit = await apply(
        app,
        'c-old-zone',
        tuple(revision: 2, zone: 'Asia/Tokyo'),
      );
      expect(afterOldEdit['recurrenceRevision'], 2);
      if (afterOldEdit['recurrenceSpec'] == null) {
        expect(afterOldEdit['rrule'], isNull);
        expect(afterOldEdit['recurrenceLegacyState'], isNull);
      } else {
        final spec = afterOldEdit['recurrenceSpec'] as Map;
        expect(spec['timeZone'], 'Asia/Tokyo');
        expect(afterOldEdit['recurrenceLegacyState'], 'knownZoned');
        expect(afterOldEdit['rrule'], spec['rrule']);
      }
    },
  );

  test('losing recurrence tuple still merges ordinary fields', () async {
    await apply(app, 'l0', {
      'summary': 'before',
      ...tuple(revision: 2, zone: 'Asia/Shanghai', rule: 'FREQ=DAILY;COUNT=5'),
    });
    final losing = await applyInternalOp(
      db: app.db,
      userId: 'recurrence-user',
      op: _upsert(
        'l1',
        recordId: 'todo-series',
        fields: {
          'summary': 'title kept',
          ...tuple(revision: 1, zone: 'Asia/Tokyo', rule: 'FREQ=WEEKLY;COUNT=2'),
        },
      ),
      notify: (id, seq) {},
    );
    expect(losing.status, OpStatus.conflict);
    final payload = losing.serverRecord!.payload;
    expect(payload['summary'], 'title kept');
    expect(payload['recurrenceRevision'], 2);
    expect((payload['recurrenceSpec'] as Map)['timeZone'], 'Asia/Shanghai');
    expect(payload['rrule'], 'FREQ=DAILY;COUNT=5');
  });

  test('hard-deleted todo is not resurrected by a stale upsert', () async {
    final created = await applyInternalOp(
      db: app.db,
      userId: 'hard-user',
      op: _upsert('h0', recordId: 'todo-hard', fields: {'summary': 'gone'}),
      notify: (id, seq) {},
    );
    expect(created.status, OpStatus.applied);
    final deleted = await applyInternalOp(
      db: app.db,
      userId: 'hard-user',
      op: PushOp(
        opId: 'h1',
        op: OpType.delete,
        recordId: 'todo-hard',
        type: RecordType.todo,
        fields: const {'hardDelete': true},
        baseRev: 1,
      ),
      notify: (id, seq) {},
    );
    expect(deleted.status, OpStatus.applied);

    // Later server second: a stale offline upsert must still be refused.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final stale = await applyInternalOp(
      db: app.db,
      userId: 'hard-user',
      op: _upsert(
        'h2',
        recordId: 'todo-hard',
        fields: {'summary': 'back'},
        baseRev: 1,
      ),
      notify: (id, seq) {},
    );
    expect(stale.status, OpStatus.conflict);
    expect(stale.serverRecord!.deleted, isTrue);
    final row = await (app.db.select(
      app.db.records,
    )..where((r) => r.id.equals('todo-hard'))).getSingle();
    expect(row.deleted, isTrue);
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    expect(payload['hardDelete'], isTrue);
    expect(payload['summary'], 'gone');
  });

  test('Case D legacy confirmation merges with a normal title edit', () async {
    await apply(app, 'd0', {'summary': 'old', 'rrule': 'FREQ=DAILY'});
    final confirmed = await apply(app, 'd-confirm', {
      'summary': 'confirmed title',
      ...tuple(revision: 1, zone: 'America/New_York', rule: 'FREQ=DAILY'),
    });
    expect(confirmed['recurrenceLegacyState'], 'knownZoned');
    final title = await apply(app, 'd-title', {'summary': 'title edit'});
    expect(title['summary'], 'title edit');
    expect(title['recurrenceLegacyState'], 'knownZoned');
    expect((title['recurrenceSpec'] as Map)['timeZone'], 'America/New_York');
  });

  test(
    'Case E two legacy confirmations converge deterministically as full specs',
    () async {
      Future<Map<String, dynamic>> run(bool reverse) async {
        final target = AppServer(
          const Config(
        dbPath: ':memory:',
        port: 0,
        jwtSecret: 'test-secret',
        allowOpenRegister: true,
      ),
        );
        try {
          await apply(target, 'e0', {'summary': 'old', 'rrule': 'FREQ=DAILY'});
          final shanghai = tuple(
            revision: 1,
            zone: 'Asia/Shanghai',
            rule: 'FREQ=DAILY',
          );
          final tokyo = tuple(
            revision: 1,
            zone: 'Asia/Tokyo',
            rule: 'FREQ=DAILY',
          );
          if (reverse) {
            await apply(target, 'e-tokyo', tokyo);
            await apply(target, 'e-shanghai', shanghai);
          } else {
            await apply(target, 'e-shanghai', shanghai);
            await apply(target, 'e-tokyo', tokyo);
          }
          final row = await (target.db.select(
            target.db.records,
          )..where((item) => item.id.equals('todo-series'))).getSingle();
          return jsonDecode(row.payloadJson) as Map<String, dynamic>;
        } finally {
          await target.close();
        }
      }

      final firstOrder = await run(false);
      final reverseOrder = await run(true);
      expect(firstOrder['recurrenceSpec'], reverseOrder['recurrenceSpec']);
      expect(firstOrder['recurrenceLegacyState'], 'knownZoned');
      expect(firstOrder['recurrenceRevision'], 1);
    },
  );

  test(
    'applyInternalOp advances seq, stores sync_ops, notifies once post-commit',
    () async {
      final notifies = <(String, int)>[];
      final result = await applyInternalOp(
        db: app.db,
        userId: 'user-w1',
        op: _upsert(
          'op-w-1',
          recordId: 'rec-w-1',
          fields: {'summary': 'hello'},
        ),
        notify: (id, seq) => notifies.add((id, seq)),
      );

      expect(result.status, OpStatus.applied);
      expect(result.serverRecord!.rev, 1);
      expect(result.serverRecord!.payload, {'summary': 'hello'});

      expect(notifies, [('user-w1', 1)]);

      final revision = await (app.db.select(
        app.db.revisions,
      )..where((t) => t.userId.equals('user-w1'))).getSingle();
      expect(revision.seq, 1);

      final row =
          await (app.db.select(app.db.records)..where(
                (t) => t.userId.equals('user-w1') & t.id.equals('rec-w-1'),
              ))
              .getSingle();
      expect(row.seq, 1);
      expect(row.rev, 1);
      expect(row.deleted, isFalse);

      final stored = await (app.db.select(
        app.db.syncOps,
      )..where((t) => t.opId.equals('op-w-1'))).getSingle();
      expect(stored.userId, 'user-w1');
      expect(
        jsonDecode(stored.resultJson),
        jsonDecode(jsonEncode(result.toJson())),
      );
    },
  );

  test(
    'idempotent opId replay returns the stored result with no state change or re-notify',
    () async {
      final notifies = <(String, int)>[];
      Future<OpResult> run(PushOp op) => applyInternalOp(
        db: app.db,
        userId: 'user-w2',
        op: op,
        notify: (id, seq) => notifies.add((id, seq)),
      );

      final first = await run(
        _upsert(
          'op-w-idem',
          recordId: 'rec-w-idem',
          fields: {'summary': 'first'},
        ),
      );
      expect(first.status, OpStatus.applied);
      expect(notifies, [('user-w2', 1)]);

      final replay = await run(
        _upsert(
          'op-w-idem',
          recordId: 'rec-w-idem',
          fields: {'summary': 'different replay payload'},
        ),
      );
      expect(replay.status, first.status);
      expect(replay.serverRecord!.rev, first.serverRecord!.rev);
      expect(replay.serverRecord!.payload, {'summary': 'first'});
      expect(
        jsonDecode(jsonEncode(replay.toJson())),
        jsonDecode(jsonEncode(first.toJson())),
      );
      expect(notifies, [
        ('user-w2', 1),
      ], reason: 'replay must not re-fire the seq-advanced seam');

      final row = await (app.db.select(
        app.db.records,
      )..where((t) => t.id.equals('rec-w-idem'))).getSingle();
      expect(row.rev, 1);
      expect(row.seq, 1);

      final opRows = await (app.db.select(
        app.db.syncOps,
      )..where((t) => t.opId.equals('op-w-idem'))).get();
      expect(opRows, hasLength(1));
    },
  );

  test(
    'rejected op stores its verdict without advancing seq or notifying',
    () async {
      final notifies = <(String, int)>[];
      final result = await applyInternalOp(
        db: app.db,
        userId: 'user-w3',
        op: _upsert('op-w-rej', recordId: 'rec-w-rej', fields: null),
        notify: (id, seq) => notifies.add((id, seq)),
      );

      expect(result.status, OpStatus.rejected);
      expect(result.code, errValidation);
      expect(notifies, isEmpty);

      final revision = await (app.db.select(
        app.db.revisions,
      )..where((t) => t.userId.equals('user-w3'))).getSingleOrNull();
      expect(revision, isNull, reason: 'a rejected op never touches the feed');

      final stored = await (app.db.select(
        app.db.syncOps,
      )..where((t) => t.opId.equals('op-w-rej'))).getSingle();
      expect(
        jsonDecode(stored.resultJson),
        jsonDecode(jsonEncode(result.toJson())),
      );

      final replay = await applyInternalOp(
        db: app.db,
        userId: 'user-w3',
        op: _upsert('op-w-rej', recordId: 'rec-w-rej', fields: null),
        notify: (id, seq) => notifies.add((id, seq)),
      );
      expect(replay.status, OpStatus.rejected);
      expect(notifies, isEmpty);
    },
  );

  group('LWW merge semantics identical to HTTP push', () {
    test(
      'internal stale-baseRev merge matches the push field-merge ruling',
      () async {
        final account = await _register(app, 'lww-internal@example.com');
        final userId = account['userId']!;
        final token = account['token']!;

        await _push(
          app,
          token,
          op: {
            'opId': 'op-http-create',
            'op': 'upsert',
            'recordId': 'rec-lww',
            'type': 'todo',
            'fields': {'summary': 'base', 'start': 's0'},
          },
        );

        final result = await applyInternalOp(
          db: app.db,
          userId: userId,
          op: _upsert(
            'op-ai-merge',
            recordId: 'rec-lww',
            baseRev: 1,
            fields: {'start': 'from AI'},
          ),
          notify: (id, seq) {},
        );

        expect(result.status, OpStatus.applied);
        // Same ruling as the stale device-B case in the HTTP push suite:
        // keys the op sets win, keys it does not set keep server values.
        expect(result.serverRecord!.rev, 2);
        expect(result.serverRecord!.payload, {
          'summary': 'base',
          'start': 'from AI',
        });
      },
    );

    test(
      'HTTP push stale-baseRev merge onto an internally created record',
      () async {
        final account = await _register(app, 'lww-http@example.com');
        final userId = account['userId']!;
        final token = account['token']!;

        final created = await applyInternalOp(
          db: app.db,
          userId: userId,
          op: _upsert(
            'op-ai-create',
            recordId: 'rec-lww-2',
            fields: {'summary': 'from AI', 'start': 'ai-start'},
          ),
          notify: (id, seq) {},
        );
        expect(created.status, OpStatus.applied);
        expect(created.serverRecord!.rev, 1);

        final push = await _push(
          app,
          token,
          op: {
            'opId': 'op-http-merge',
            'op': 'upsert',
            'recordId': 'rec-lww-2',
            'type': 'todo',
            'baseRev': 1,
            'fields': {'start': 'from device'},
          },
        );
        final pushed = (push['results'] as List).single as Map<String, dynamic>;
        expect(pushed['status'], 'applied');
        final record = pushed['serverRecord'] as Map<String, dynamic>;
        expect(record['rev'], 2);
        expect(record['payload'], {
          'summary': 'from AI',
          'start': 'from device',
        });
      },
    );

    test('internal write is visible to a device pull', () async {
      final account = await _register(app, 'lww-pull@example.com');
      final token = account['token']!;

      await applyInternalOp(
        db: app.db,
        userId: account['userId']!,
        op: _upsert(
          'op-ai-visible',
          recordId: 'rec-visible',
          fields: {'summary': 'written by AI'},
        ),
        notify: (id, seq) {},
      );

      final pull = await _pull(app, token);
      final changes = pull['changes'] as List<dynamic>;
      expect(changes, hasLength(1));
      final record = changes.single as Map<String, dynamic>;
      expect(record['id'], 'rec-visible');
      expect(record['payload'], {'summary': 'written by AI'});
      expect(record['rev'], 1);
    });

    test('S-10: a guest row with the same icsUid answers duplicate '
        'with the canonical server record', () async {
      final account = await _register(app, 'ics-dup-todo@example.com');
      final token = account['token']!;

      final first = await applyInternalOp(
        db: app.db,
        userId: account['userId']!,
        op: _upsert(
          'op-ics-1',
          recordId: 'todo-server',
          fields: {
            'summary': 'from server',
            'icsUid': 'uid-shared-1',
            'status': 'NEEDS-ACTION',
          },
        ),
        notify: (id, seq) {},
      );
      expect(first.status, OpStatus.applied);

      final push = await _push(
        app,
        token,
        op: {
          'opId': 'op-ics-2',
          'op': 'upsert',
          'recordId': 'todo-guest',
          'type': 'todo',
          'baseRev': 0,
          'fields': {
            'summary': 'from guest',
            'icsUid': 'uid-shared-1',
            'status': 'NEEDS-ACTION',
          },
        },
      );
      final pushed = (push['results'] as List).single as Map<String, dynamic>;
      expect(pushed['status'], 'duplicate');
      expect(pushed['code'], isNull);
      final canonical = pushed['serverRecord'] as Map<String, dynamic>;
      expect(canonical['id'], 'todo-server');
      expect(canonical['rev'], 1);
      expect(canonical['payload']['summary'], 'from server');

      // No second copy was created; the next pull does not mention the guest id.
      final pull = await _pull(app, token);
      final changes = pull['changes'] as List<dynamic>;
      expect(changes, hasLength(1));
      expect((changes.single as Map<String, dynamic>)['id'], 'todo-server');
    });

    test('S-10: icsUid dedup matches the same type only and ignores '
        'tombstones', () async {
      final account = await _register(app, 'ics-dup-event@example.com');
      final userId = account['userId']!;
      final token = account['token']!;

      await applyInternalOp(
        db: app.db,
        userId: userId,
        op: _upsert(
          'op-ics-ev-1',
          recordId: 'event-server',
          type: RecordType.event,
          fields: {
            'summary': 'server event',
            'icsUid': 'uid-event-1',
            'startDt': '2026-09-24T10:00:00.000Z',
            'endDt': '2026-09-24T11:00:00.000Z',
          },
        ),
        notify: (id, seq) {},
      );

      // Same uid, different type: not a duplicate.
      final otherType = await applyInternalOp(
        db: app.db,
        userId: userId,
        op: _upsert(
          'op-ics-other-type',
          recordId: 'todo-other-type',
          fields: {'summary': 'a todo', 'icsUid': 'uid-event-1'},
        ),
        notify: (id, seq) {},
      );
      expect(otherType.status, OpStatus.applied);

      // Same uid, same type: duplicate of the event.
      final duplicate = await _push(
        app,
        token,
        op: {
          'opId': 'op-ics-ev-2',
          'op': 'upsert',
          'recordId': 'event-guest',
          'type': 'event',
          'baseRev': 0,
          'fields': {
            'summary': 'guest event',
            'icsUid': 'uid-event-1',
            'startDt': '2026-09-24T10:00:00.000Z',
            'endDt': '2026-09-24T11:00:00.000Z',
          },
        },
      );
      final duplicateResult =
          (duplicate['results'] as List).single as Map<String, dynamic>;
      expect(duplicateResult['status'], 'duplicate');
      expect(
        (duplicateResult['serverRecord'] as Map<String, dynamic>)['id'],
        'event-server',
      );

      // Delete the canonical event; its tombstone no longer blocks a new row.
      final deleted = await applyInternalOp(
        db: app.db,
        userId: userId,
        op: PushOp(
          opId: 'op-ics-ev-del',
          op: OpType.delete,
          recordId: 'event-server',
          type: RecordType.event,
          fields: const {},
          baseRev: 1,
        ),
        notify: (id, seq) {},
      );
      expect(deleted.status, OpStatus.applied);

      final recreated = await _push(
        app,
        token,
        op: {
          'opId': 'op-ics-ev-3',
          'op': 'upsert',
          'recordId': 'event-new',
          'type': 'event',
          'baseRev': 0,
          'fields': {
            'summary': 're-imported',
            'icsUid': 'uid-event-1',
            'startDt': '2026-09-24T10:00:00.000Z',
            'endDt': '2026-09-24T11:00:00.000Z',
          },
        },
      );
      final recreatedResult =
          (recreated['results'] as List).single as Map<String, dynamic>;
      expect(recreatedResult['status'], 'applied');
    });

    test('S-10: invalid icsUid type is rejected as validation', () async {
      final account = await _register(app, 'ics-invalid@example.com');
      final push = await _push(
        app,
        account['token']!,
        op: {
          'opId': 'op-ics-bad',
          'op': 'upsert',
          'recordId': 'todo-bad',
          'type': 'todo',
          'baseRev': 0,
          'fields': {'summary': 'bad', 'icsUid': 42},
        },
      );
      final result = (push['results'] as List).single as Map<String, dynamic>;
      expect(result['status'], 'rejected');
      expect(result['code'], errValidation);
    });

    test('S-10: an update carrying icsUid keeps the canonical row', () async {
      final account = await _register(app, 'ics-merge@example.com');
      final token = account['token']!;
      await applyInternalOp(
        db: app.db,
        userId: account['userId']!,
        op: _upsert(
          'op-ics-m-1',
          recordId: 'todo-merge',
          fields: {'summary': 'v1', 'icsUid': 'uid-merge'},
        ),
        notify: (id, seq) {},
      );
      final updated = await _push(
        app,
        token,
        op: {
          'opId': 'op-ics-m-2',
          'op': 'upsert',
          'recordId': 'todo-merge',
          'type': 'todo',
          'baseRev': 1,
          'fields': {'summary': 'v2', 'icsUid': 'uid-merge'},
        },
      );
      final result = (updated['results'] as List).single as Map<String, dynamic>;
      expect(result['status'], 'applied');
      final record = result['serverRecord'] as Map<String, dynamic>;
      expect(record['rev'], 2);
      expect(record['payload']['summary'], 'v2');
      expect(record['payload']['icsUid'], 'uid-merge');
    });
  });
}

Future<Map<String, String>> _register(AppServer app, String email) async {
  final response = await _request(
    app.handler,
    'POST',
    '/auth/register',
    body: {'email': email, 'password': 'password123'},
  );
  if (response.statusCode != 201) {
    fail('register must succeed: ${await response.readAsString()}');
  }
  final body = await _json(response);
  return {
    'userId': body['userId'] as String,
    'token': body['accessToken'] as String,
  };
}

Future<Map<String, dynamic>> _push(
  AppServer app,
  String token, {
  required Map<String, Object?> op,
}) async {
  final response = await _request(
    app.handler,
    'POST',
    '/sync/push',
    token: token,
    body: {
      'deviceId': 'device-1',
      'ops': [op],
    },
  );
  final text = await response.readAsString();
  expect(response.statusCode, 200, reason: text);
  return jsonDecode(text) as Map<String, dynamic>;
}

Future<Map<String, dynamic>> _pull(AppServer app, String token) async {
  final response = await _request(
    app.handler,
    'GET',
    '/sync/pull?cursor=0',
    token: token,
  );
  final text = await response.readAsString();
  expect(response.statusCode, 200, reason: text);
  return jsonDecode(text) as Map<String, dynamic>;
}

Uri _uri(String path) => Uri.parse('http://localhost$path');

Future<Response> _request(
  Handler handler,
  String method,
  String path, {
  Map<String, Object?>? body,
  String? token,
}) async {
  return await handler(
    Request(
      method,
      _uri(path),
      headers: {
        if (body != null) 'content-type': 'application/json',
        if (token != null) 'authorization': 'Bearer $token',
      },
      body: body == null ? null : jsonEncode(body),
    ),
  );
}

Future<Map<String, dynamic>> _json(Response response) async {
  return jsonDecode(await response.readAsString()) as Map<String, dynamic>;
}
